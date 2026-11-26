//! An event reader for TOML 1.1, with the same shape as `libs/json`'s reader.
//!
//! `parseToEvents` reads one document into a flat sequence of `Event`s. A sink
//! can keep the sequence, project fields from it, or reject values the caller
//! cannot represent. Nothing about XSH's value type is required here.
//!
//! The parser enforces the TOML grammar, including duplicates and the depth
//! limits. `checkXshPolicy` applies the two representation rules XSH adds at
//! the baseline: calendar values are not representable, and a non-finite float
//! is an overflow.

const std = @import("std");
const testing = std.testing;

const Datetime = @import("Datetime.zig");
const Diagnostics = @import("Diagnostics.zig");
const Parser = @import("Parser.zig");
const Value = @import("value.zig").Value;

/// Every failure an event read can report.
pub const Error = error{
    Syntax,
    DuplicateKey,
    Overflow,
    Limit,
    UnsupportedValue,
    OutOfMemory,
};

/// The stable classification carried by `Diagnostics`.
pub const Kind = Diagnostics.Kind;

/// Budgets for one document. The defaults follow XSH at the contract baseline:
/// 127 levels of nesting, four million events, and 64 MiB of input.
// ast-grep-ignore: public-struct-field-default -- options bag: call sites override one knob
pub const Options = struct {
    max_depth: usize = 127,
    max_events: usize = 4_000_000,
    max_len: usize = 64 * 1024 * 1024,
};

/// One token handed to a `Sink`. Strings are borrowed during the parse, so a
/// sink that keeps one must copy it; `EventList` does.
pub const Event = union(enum) {
    boolean: bool,
    integer: i64,
    float: f64,
    string: []const u8,
    datetime: Datetime,
    key: []const u8,
    object_begin,
    object_end,
    array_begin,
    array_end,
};

/// Receives events in document order. `context` belongs to the caller and must
/// stay alive for the parse; `emit` must not outlive the parse call.
pub const Sink = struct {
    context: *anyopaque,
    emit: *const fn (*anyopaque, Event) Error!void,
};

/// A sink that retains a flat event sequence, copying every string it keeps.
pub const EventList = struct {
    items: std.ArrayList(Event) = .empty,
    gpa: std.mem.Allocator,

    pub fn init(gpa: std.mem.Allocator) EventList {
        return .{ .gpa = gpa };
    }

    pub fn deinit(self: *EventList) void {
        for (self.items.items) |event| switch (event) {
            .string, .key => |text| self.gpa.free(text),
            else => {},
        };
        self.items.deinit(self.gpa);
        self.* = undefined;
    }

    pub fn sink(self: *EventList) Sink {
        return .{ .context = self, .emit = append };
    }

    fn append(context: *anyopaque, event: Event) Error!void {
        const self: *EventList = @ptrCast(@alignCast(context));
        const retained = switch (event) {
            .string => |text| Event{ .string = try self.gpa.dupe(u8, text) },
            .key => |text| Event{ .key = try self.gpa.dupe(u8, text) },
            else => event,
        };
        self.items.append(self.gpa, retained) catch |err| {
            switch (retained) {
                .string, .key => |text| self.gpa.free(text),
                else => {},
            }
            return err;
        };
    }
};

/// Read one document into an owned flat event sequence. The caller owns the
/// list and releases it with `deinit`. On failure `diagnostics` says where and
/// any events collected before the failure are freed; a caller never sees a
/// partial document.
pub fn parseToEvents(
    gpa: std.mem.Allocator,
    source: []const u8,
    options: Options,
    diagnostics: *Diagnostics,
) Error!EventList {
    if (source.len > options.max_len) {
        return failAt(diagnostics, .limit, source, 0, "the input exceeds {d} bytes", .{options.max_len});
    }

    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();

    var events = EventList.init(gpa);
    errdefer events.deinit();
    var walker: Walker = .{
        .sink = events.sink(),
        .options = options,
        .diagnostics = diagnostics,
        .count = 0,
    };

    var parser: Parser = .init(arena.allocator(), source, diagnostics);
    const root = parser.parse() catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.SyntaxError => return switch (diagnostics.kind) {
            .duplicate_key => error.DuplicateKey,
            .overflow => error.Overflow,
            .limit => error.Limit,
            .syntax, .unsupported_value => error.Syntax,
        },
    };
    try walker.emitValue(root, 0);
    return events;
}

/// Apply XSH's representation policy to a completed event sequence. XSH has no
/// calendar value, and it reports a non-finite TOML float as `Overflow` rather
/// than passing `inf` or `nan` into a numeric value.
pub fn checkXshPolicy(source: []const u8, events: []const Event, diagnostics: *Diagnostics) Error!void {
    for (events) |event| switch (event) {
        .datetime => return failAt(
            diagnostics,
            .unsupported_value,
            source,
            std.mem.indexOfScalar(u8, source, '-') orelse 0,
            "calendar values are not representable",
            .{},
        ),
        .float => |value| if (!std.math.isFinite(value)) {
            const needle: []const u8 = if (std.math.isNan(value)) "nan" else "inf";
            return failAt(
                diagnostics,
                .overflow,
                source,
                std.mem.indexOf(u8, source, needle) orelse 0,
                "non-finite floats are not representable",
                .{},
            );
        },
        else => {},
    };
}

const Walker = struct {
    sink: Sink,
    options: Options,
    diagnostics: *Diagnostics,
    count: usize,

    fn emit(self: *Walker, event: Event) Error!void {
        if (self.count == self.options.max_events) {
            return failAt(self.diagnostics, .limit, "", 0, "the event limit is {d}", .{self.options.max_events});
        }
        self.count += 1;
        try self.sink.emit(self.sink.context, event);
    }

    fn emitValue(self: *Walker, value: Value, depth: usize) Error!void {
        if (depth > self.options.max_depth) {
            return failAt(self.diagnostics, .limit, "", 0, "values cannot nest more than {d} deep", .{self.options.max_depth});
        }
        switch (value) {
            .table => |table| {
                try self.emit(.object_begin);
                var it = table.iterator();
                while (it.next()) |entry| {
                    try self.emit(.{ .key = entry.key_ptr.* });
                    try self.emitValue(entry.value_ptr.*, depth + 1);
                }
                try self.emit(.object_end);
            },
            .array => |array| {
                try self.emit(.array_begin);
                for (array.items.items) |item| try self.emitValue(item, depth + 1);
                try self.emit(.array_end);
            },
            .string => |text| try self.emit(.{ .string = text }),
            .integer => |number| try self.emit(.{ .integer = number }),
            .float => |number| try self.emit(.{ .float = number }),
            .boolean => |flag| try self.emit(.{ .boolean = flag }),
            .datetime => |when| try self.emit(.{ .datetime = when }),
        }
    }
};

fn failAt(
    diagnostics: *Diagnostics,
    kind: Kind,
    source: []const u8,
    at: usize,
    comptime fmt: []const u8,
    args: anytype,
) Error {
    const offset = @min(at, source.len);
    var line: usize = 1;
    var column: usize = 1;
    for (source[0..offset]) |byte| {
        if (byte == '\n') {
            line += 1;
            column = 1;
        } else {
            column += 1;
        }
    }
    const bounded_offset: u32 = @intCast(@min(offset, std.math.maxInt(u32)));
    diagnostics.kind = kind;
    diagnostics.span = .{ .start = bounded_offset, .end = bounded_offset };
    diagnostics.line = @intCast(@min(line, std.math.maxInt(u32)));
    diagnostics.column = @intCast(@min(column, std.math.maxInt(u32)));
    diagnostics.setMessage(fmt, args);
    return switch (kind) {
        .syntax => error.Syntax,
        .duplicate_key => error.DuplicateKey,
        .overflow => error.Overflow,
        .limit => error.Limit,
        .unsupported_value => error.UnsupportedValue,
    };
}

fn eventsFor(source: []const u8, options: Options) !EventList {
    var diagnostics: Diagnostics = .empty;
    return parseToEvents(testing.allocator, source, options, &diagnostics);
}

test "events follow the document order of TOML 1.1 forms" {
    const source =
        \\title = "example"
        \\ratio = 1.0
        \\flags = [true, false]
        \\table = {
        \\  x = 1,
        \\  nested = { enabled = true },
        \\}
        \\[[services]]
        \\name = "api"
        \\[[services]]
        \\name = "worker"
        \\
    ;
    var events = try eventsFor(source, .{});
    defer events.deinit();
    const wanted = [_]Event{
        .object_begin,
        .{ .key = "title" }, .{ .string = "example" },
        .{ .key = "ratio" }, .{ .float = 1.0 },
        .{ .key = "flags" }, .array_begin, .{ .boolean = true }, .{ .boolean = false }, .array_end,
        .{ .key = "table" }, .object_begin,
        .{ .key = "x" }, .{ .integer = 1 },
        .{ .key = "nested" }, .object_begin, .{ .key = "enabled" }, .{ .boolean = true }, .object_end,
        .object_end,
        .{ .key = "services" }, .array_begin,
        .object_begin, .{ .key = "name" }, .{ .string = "api" }, .object_end,
        .object_begin, .{ .key = "name" }, .{ .string = "worker" }, .object_end,
        .array_end,
        .object_end,
    };
    try testing.expectEqual(wanted.len, events.items.items.len);
    for (wanted, events.items.items) |want, got| try testing.expectEqualDeep(want, got);
}

test "escapes and optional seconds reach the sink decoded" {
    var events = try eventsFor("esc = \"a\\eb\\x41\"\nwhen = 07:32\n", .{});
    defer events.deinit();
    try testing.expectEqualStrings("a\x1bbA", events.items.items[2].string);
    const when = events.items.items[4].datetime;
    try testing.expectEqual(Datetime.Kind.local_time, when.kind);
    try testing.expectEqual(@as(u8, 7), when.hour);
    try testing.expectEqual(@as(u8, 32), when.minute);
    try testing.expectEqual(@as(u8, 0), when.second);
}

test "duplicate keys and integer overflow keep their XSH classification" {
    var diagnostics: Diagnostics = .empty;
    try testing.expectError(error.DuplicateKey, parseToEvents(
        testing.allocator,
        "a = 1\na = 2\n",
        .{},
        &diagnostics,
    ));
    try testing.expectEqual(Kind.duplicate_key, diagnostics.kind);
    try testing.expectEqual(@as(u32, 2), diagnostics.line);
    try testing.expectEqual(@as(u32, 6), diagnostics.span.start);

    try testing.expectError(error.Overflow, parseToEvents(
        testing.allocator,
        "a = 18446744073709551616\n",
        .{},
        &diagnostics,
    ));
    try testing.expectEqual(Kind.overflow, diagnostics.kind);
    try testing.expectEqual(@as(u32, 5), diagnostics.column);
}

test "XSH rejects calendar values and non-finite floats" {
    for ([_][]const u8{ "a = 1e400\n", "a = inf\n", "a = nan\n" }) |source| {
        var events = try eventsFor(source, .{});
        defer events.deinit();
        var diagnostics: Diagnostics = .empty;
        try testing.expectError(error.Overflow, checkXshPolicy(source, events.items.items, &diagnostics));
        try testing.expectEqual(Kind.overflow, diagnostics.kind);
    }

    const source = "when = 2026-10-26T12:34:56Z\n";
    var events = try eventsFor(source, .{});
    defer events.deinit();
    var diagnostics: Diagnostics = .empty;
    try testing.expectError(error.UnsupportedValue, checkXshPolicy(source, events.items.items, &diagnostics));
    try testing.expectEqual(Kind.unsupported_value, diagnostics.kind);
}

test "event, depth and input budgets reject oversized documents" {
    var small = try eventsFor("a = 1\n", .{ .max_events = 4 });
    small.deinit();
    var diagnostics: Diagnostics = .empty;
    try testing.expectError(error.Limit, parseToEvents(
        testing.allocator,
        "a = 1\n",
        .{ .max_events = 3 },
        &diagnostics,
    ));
    try testing.expectEqual(Kind.limit, diagnostics.kind);
    try testing.expectError(error.Limit, parseToEvents(
        testing.allocator,
        "a = 1\n",
        .{ .max_len = 3 },
        &diagnostics,
    ));
    try testing.expectEqual(Kind.limit, diagnostics.kind);

    const deep = try testing.allocator.alloc(u8, 261);
    defer testing.allocator.free(deep);
    @memcpy(deep[0..4], "a = ");
    @memset(deep[4..132], '[');
    deep[132] = '0';
    @memset(deep[133..], ']');
    var too_deep = parseToEvents(testing.allocator, deep, .{}, &diagnostics) catch |err| {
        try testing.expectEqual(error.Limit, err);
        try testing.expectEqual(Kind.limit, diagnostics.kind);
        return;
    };
    too_deep.deinit();
    return error.ExpectedLimit;
}

test "allocation failure during an event read leaves no allocation behind" {
    var index: usize = 0;
    while (index < 12) : (index += 1) {
        var failing = std.testing.FailingAllocator.init(testing.allocator, .{ .fail_index = index });
        var diagnostics: Diagnostics = .empty;
        const result = parseToEvents(
            failing.allocator(),
            "a = [1, \"x\"]\nb = { c = true }\n",
            .{},
            &diagnostics,
        );
        if (result) |value| {
            var events = value;
            events.deinit();
        } else |err| {
            try testing.expectEqual(error.OutOfMemory, err);
        }
        try testing.expectEqual(failing.allocated_bytes, failing.freed_bytes);
    }
}
