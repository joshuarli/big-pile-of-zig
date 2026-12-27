const std = @import("std");

/// Every failure a JSON read can report. `OutOfMemory` comes from the caller's
/// allocator; `Io` comes from the caller's reader in the JSON Lines API.
pub const Error = error{
    Syntax,
    DuplicateKey,
    Overflow,
    Limit,
    Io,
    WriteFailed,
    OutOfMemory,
};

/// The stable classification carried by `Diagnostics`, independent of message wording.
pub const Kind = enum {
    syntax,
    duplicate_key,
    overflow,
    limit,
    io,
};

/// Where and why a read failed. The parser fills this only on failure.
pub const Diagnostics = struct {
    kind: Kind = .syntax,
    line: usize = 1,
    column: usize = 1,
    offset: usize = 0,
    message: []const u8 = "",
    /// Backing storage for `message`; the slice stays valid as long as the
    /// caller's `Diagnostics` value does, without a separate allocation.
    message_buffer: [256]u8 = undefined,
    /// 1-based item index in a JSON Lines stream, when the failure came from one.
    item: ?usize = null,
};

/// The limits applied to one document and to a JSON Lines stream. The defaults
/// match XSH at the contract baseline: 128 levels, 16 MiB per value, one
/// million items, four million events, 64 MiB per input.
pub const Options = struct {
    max_depth: usize = 128,
    max_len: usize = 16 * 1024 * 1024,
    max_items: usize = 1_000_000,
    max_events: usize = 4_000_000,
    input_limit: usize = 64 * 1024 * 1024,
    /// Report syntax and consumed-byte positions expected by XSH codec streams.
    xsh_stream_diagnostics: bool = false,
    /// Keep numbers with a fraction or exponent as floats even when integral.
    preserve_floats: bool = false,
};

/// One token handed to a `Sink`. Strings are borrowed from the reader's
/// scratch buffer: a sink that keeps one must copy it.
pub const Event = union(enum) {
    null,
    boolean: bool,
    integer: i64,
    float: f64,
    string: []const u8,
    key: []const u8,
    object_begin,
    object_end,
    array_begin,
    array_end,
};

/// Receives events in document order. `context` belongs to the caller and must
/// stay alive for the whole parse; `emit` must not outlive the parse call.
pub const Sink = struct {
    context: *anyopaque,
    emit: *const fn (*anyopaque, Event) Error!void,
};

/// A sink that retains a flat event sequence. It copies every string it keeps,
/// so the sequence outlives the source. Free it with `deinit`.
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
        try self.items.ensureUnusedCapacity(self.gpa, 1);
        self.items.appendAssumeCapacity(switch (event) {
            .string => |text| Event{ .string = try self.gpa.dupe(u8, text) },
            .key => |text| Event{ .key = try self.gpa.dupe(u8, text) },
            else => event,
        });
    }
};

fn writeEscaped(writer: *std.Io.Writer, text: []const u8) Error!void {
    try writer.writeByte('"');
    for (text) |byte| switch (byte) {
        '"' => try writer.writeAll("\\\""),
        '\\' => try writer.writeAll("\\\\"),
        '\n' => try writer.writeAll("\\n"),
        '\r' => try writer.writeAll("\\r"),
        '\t' => try writer.writeAll("\\t"),
        else => if (byte < 0x20)
            try writer.print("\\u{x:0>4}", .{byte})
        else
            try writer.writeByte(byte),
    };
    try writer.writeByte('"');
}

/// Writes the shortest digits that read back as the same float, in XSH's form.
/// A whole float keeps a fraction or an exponent: without one it would read back
/// as an integer, or as an overflow outside `i64`.
fn writeFloat(writer: *std.Io.Writer, value: f64) Error!void {
    if (!std.math.isFinite(value)) return error.Overflow;
    var buffer: [std.fmt.float.min_buffer_size]u8 = undefined;
    const scientific = std.fmt.bufPrint(&buffer, "{e}", .{value}) catch unreachable;
    const split = std.mem.indexOfScalar(u8, scientific, 'e').?;
    const exponent = std.fmt.parseInt(i32, scientific[split + 1 ..], 10) catch unreachable;
    if (exponent < -5 or exponent > 15) {
        return writer.print("{s}e{s}{d}", .{ scientific[0..split], if (exponent > 0) "+" else "", exponent });
    }
    try writer.print("{d}", .{value});
    if (@trunc(value) == value) try writer.writeAll(".0");
}

const Frame = struct {
    is_object: bool,
    first: bool = true,
};

/// Writes an event sequence as compact or two-space-indented JSON. The writer
/// never validates structure: feed it events from one completed document.
pub const EventWriter = struct {
    writer: *std.Io.Writer,
    pretty: bool = false,
    frames: std.ArrayList(Frame) = .empty,
    gpa: std.mem.Allocator,

    pub fn init(gpa: std.mem.Allocator, writer: *std.Io.Writer, pretty: bool) EventWriter {
        return .{ .writer = writer, .pretty = pretty, .gpa = gpa };
    }

    pub fn deinit(self: *EventWriter) void {
        self.frames.deinit(self.gpa);
        self.* = undefined;
    }

    pub fn sink(self: *EventWriter) Sink {
        return .{ .context = self, .emit = emit };
    }

    fn separator(self: *EventWriter, frame: *Frame) Error!void {
        if (frame.first) {
            frame.first = false;
            if (self.pretty) try self.writer.writeByte('\n');
        } else {
            try self.writer.writeByte(',');
            if (self.pretty) try self.writer.writeByte('\n');
        }
        if (self.pretty) {
            for (0..self.frames.items.len) |_| try self.writer.writeAll("  ");
        }
    }

    fn emit(context: *anyopaque, event: Event) Error!void {
        const self: *EventWriter = @ptrCast(@alignCast(context));
        switch (event) {
            .object_begin, .array_begin => {
                if (self.frames.items.len != 0) {
                    const parent = &self.frames.items[self.frames.items.len - 1];
                    if (!parent.is_object) try self.separator(parent);
                }
                try self.writer.writeByte(if (event == .object_begin) '{' else '[');
                try self.frames.append(self.gpa, .{ .is_object = event == .object_begin });
            },
            .object_end, .array_end => {
                const frame = self.frames.pop() orelse return error.Syntax;
                const is_object = event == .object_end;
                if (is_object != frame.is_object) return error.Syntax;
                if (self.pretty and !frame.first) {
                    try self.writer.writeByte('\n');
                    for (0..self.frames.items.len) |_| try self.writer.writeAll("  ");
                }
                try self.writer.writeByte(if (is_object) '}' else ']');
            },
            .key => |text| {
                const frame = &self.frames.items[self.frames.items.len - 1];
                try self.separator(frame);
                try writeEscaped(self.writer, text);
                try self.writer.writeByte(':');
                if (self.pretty) try self.writer.writeByte(' ');
            },
            else => {
                if (self.frames.items.len != 0) {
                    const frame = &self.frames.items[self.frames.items.len - 1];
                    if (!frame.is_object) try self.separator(frame);
                }
                switch (event) {
                    .null => try self.writer.writeAll("null"),
                    .boolean => |value| try self.writer.writeAll(if (value) "true" else "false"),
                    .integer => |value| try self.writer.print("{d}", .{value}),
                    .float => |value| try writeFloat(self.writer, value),
                    .string => |text| try writeEscaped(self.writer, text),
                    else => unreachable,
                }
            },
        }
    }
};
