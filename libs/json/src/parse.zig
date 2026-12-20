const std = @import("std");
const t = @import("types.zig");

const Allocator = std.mem.Allocator;
const Scanner = std.json.Scanner;

const Frame = struct {
    is_object: bool,
    expecting_key: bool = false,
    keys: ?std.StringHashMap(void) = null,
    duplicate: ?[]const u8 = null,
};

/// A scanner-driven reader. It turns tokens into sink events without building
/// a value tree; duplicate names and numeric policy are enforced here.
pub const Parser = struct {
    gpa: Allocator,
    scanner: Scanner,
    scanner_diagnostics: std.json.Diagnostics,
    options: t.Options,
    sink: t.Sink,
    diagnostics: *t.Diagnostics,
    frames: std.ArrayList(Frame) = .empty,
    events: usize = 0,
    items: usize = 0,

    pub fn init(
        gpa: Allocator,
        source: []const u8,
        sink: t.Sink,
        options: t.Options,
        diagnostics: *t.Diagnostics,
    ) Parser {
        const parser: Parser = .{
            .gpa = gpa,
            .scanner = Scanner.initCompleteInput(gpa, source),
            .scanner_diagnostics = .{},
            .options = options,
            .sink = sink,
            .diagnostics = diagnostics,
        };
        diagnostics.* = .{};
        return parser;
    }

    pub fn deinit(self: *Parser) void {
        for (self.frames.items) |*frame| {
            if (frame.keys) |*keys| freeKeys(self.gpa, keys);
        }
        self.frames.deinit(self.gpa);
        self.scanner.deinit();
        self.* = undefined;
    }

    /// Reads exactly one document. Trailing bytes are a syntax error.
    pub fn parse(self: *Parser) t.Error!void {
        self.scanner.enableDiagnostics(&self.scanner_diagnostics);
        while (true) {
            const token = self.scanner.nextAllocMax(self.gpa, .alloc_always, self.options.max_len) catch |err| {
                if (err == error.OutOfMemory) return self.oom();
                if (self.options.xsh_stream_diagnostics and (err == error.SyntaxError or err == error.UnexpectedEndOfInput)) {
                    return self.streamSyntaxError();
                }
                const message = if (err == error.SyntaxError and self.currentKeyPosition())
                    "expected map key"
                else if (err == error.SyntaxError and self.events != 0 and self.frames.items.len == 0)
                    "garbage after input"
                else
                    scannerMessage(err);
                return self.fail(mapScannerError(err), message);
            };
            defer switch (token) {
                .allocated_string, .allocated_number => |text| self.gpa.free(text),
                else => {},
            };
            if (self.frames.last()) |frame| {
                if (frame.expecting_key) {
                    if (frame.duplicate) |key| return self.duplicateKey(key);
                }
            }
            switch (token) {
                .end_of_document => {
                    if (self.frames.items.len != 0) return self.fail(.syntax, "unexpected end of input");
                    return;
                },
                .object_begin => try self.beginContainer(true),
                .array_begin => try self.beginContainer(false),
                .object_end => try self.endContainer(true),
                .array_end => try self.endContainer(false),
                .string, .allocated_string => |text| try self.stringValue(text),
                .number, .allocated_number => |text| try self.numberValue(text),
                .partial_string, .partial_string_escaped_1, .partial_string_escaped_2,
                .partial_string_escaped_3, .partial_string_escaped_4,
                .partial_number,
                => return self.fail(.syntax, "partial token in complete input"),
                .true => try self.scalar(.{ .boolean = true }),
                .false => try self.scalar(.{ .boolean = false }),
                .null => try self.scalar(.null),
            }
        }
    }

    fn streamSyntaxError(self: *Parser) t.Error {
        const cursor = self.scanner.cursor;
        const input = self.scanner.input;
        const eof = cursor == input.len;
        const byte = if (eof) 0 else input[cursor];
        const message: []const u8, const advance: usize = switch (self.scanner.state) {
            .number_minus => .{ "invalid integer", @intFromBool(!eof) },
            .number_post_dot => .{ "expected a digit", 0 },
            .number_post_e, .number_post_e_sign => .{ "expected digit after exponent", @intFromBool(!eof) },
            .string => .{ if (eof) "unexpected end of string" else "unexpected character in string", 0 },
            else => if (eof) .{ "unexpected end of file", 0 } else switch (self.scanner.state) {
                .object_start, .object_post_comma => .{ "expected map key", 0 },
                .value, .array_start => .{ switch (byte) {
                    ',' => "unexpected comma",
                    ':' => "unexpected colon",
                    ']', '}' => "expected a value",
                    else => "unexpected character",
                }, 0 },
                .literal_t, .literal_tr, .literal_tru, .literal_f, .literal_fa, .literal_fal, .literal_fals,
                .literal_n, .literal_nu, .literal_nul,
                => .{ "unexpected character", 1 },
                .string_backslash => .{ "invalid escape in string", 1 },
                .string_backslash_u, .string_backslash_u_1, .string_backslash_u_2, .string_backslash_u_3,
                .string_surrogate_half_backslash_u_2, .string_surrogate_half_backslash_u_3,
                => if (std.ascii.isHex(byte))
                    .{ "lone surrogate in unicode escape in string", 0 }
                else
                    .{ "invalid hex escape", 1 },
                .string_surrogate_half, .string_surrogate_half_backslash => .{ "lone surrogate in unicode escape in string", 1 },
                .string_surrogate_half_backslash_u, .string_surrogate_half_backslash_u_1 => self.lowSurrogateDiagnostic(),
                .post_value => .{ self.postValueSyntax(input, cursor), 0 },
                else => .{ "unexpected character", 0 },
            },
        };
        const err = self.fail(.syntax, message);
        self.diagnostics.column += advance;
        self.diagnostics.offset += advance;
        return err;
    }

    fn postValueSyntax(self: *const Parser, input: []const u8, cursor: usize) []const u8 {
        if (cursor != 0 and input[cursor - 1] == '0' and std.ascii.isDigit(input[cursor])) return "only a single leading 0 is allowed";
        const frame = self.frames.last() orelse return "garbage after input";
        if (frame.is_object and !frame.expecting_key) return "expected colon";
        return switch (input[cursor]) {
            ']' => "unexpected end of seq",
            '}' => "unexpected end of map",
            else => "expected a comma",
        };
    }

    fn lowSurrogateDiagnostic(self: *const Parser) struct { []const u8, usize } {
        const tail = self.scanner.input[self.scanner.cursor..];
        const remaining: usize = if (self.scanner.state == .string_surrogate_half_backslash_u) 4 else 3;
        for (tail[0..@min(tail.len, remaining)], 1..) |byte, advanced| {
            if (!std.ascii.isHex(byte)) return .{ "invalid hex escape", advanced };
        }
        if (tail.len < remaining) return .{ "unexpected end of file", tail.len };
        return .{ "lone surrogate in unicode escape in string", remaining };
    }

    fn beginContainer(self: *Parser, is_object: bool) t.Error!void {
        if (self.frames.items.len >= self.options.max_depth) {
            return self.fail(.limit, if (self.options.xsh_stream_diagnostics) "recursion limit exceeded" else "nesting exceeds the configured depth limit");
        }
        var frame: Frame = .{ .is_object = is_object, .expecting_key = is_object };
        if (is_object) frame.keys = std.StringHashMap(void).init(self.gpa);
        self.frames.append(self.gpa, frame) catch return self.oom();
        try self.deliver(if (is_object) .object_begin else .array_begin);
    }

    fn endContainer(self: *Parser, is_object: bool) t.Error!void {
        var frame = self.frames.pop() orelse return self.fail(.syntax, "unmatched container end");
        if (frame.is_object != is_object) return self.fail(.syntax, "mismatched container end");
        if (frame.keys) |*keys| freeKeys(self.gpa, keys);
        try self.deliver(if (is_object) .object_end else .array_end);
        self.markValue();
    }

    fn stringValue(self: *Parser, text: []const u8) t.Error!void {
        if (self.currentKeyPosition()) {
            const owned = self.gpa.dupe(u8, text) catch return self.oom();
            var keys = &self.frames.items[self.frames.items.len - 1].keys.?;
            const result = keys.getOrPut(owned) catch {
                self.gpa.free(owned);
                return self.oom();
            };
            if (result.found_existing) {
                self.gpa.free(owned);
                if (!self.options.xsh_stream_diagnostics) return self.duplicateKey(text);
                self.frames.items[self.frames.items.len - 1].duplicate = result.key_ptr.*;
            }
            try self.deliver(.{ .key = text });
            self.frames.items[self.frames.items.len - 1].expecting_key = false;
            return;
        }
        try self.deliver(.{ .string = text });
        self.markValue();
    }

    fn numberValue(self: *Parser, text: []const u8) t.Error!void {
        const event = classifyNumber(text, self.options.preserve_floats) catch return self.fail(.overflow, if (hasFractionOrExponent(text)) "number out of range" else "integer exceeds i64");
        try self.deliver(event);
        self.markValue();
    }

    fn scalar(self: *Parser, event: t.Event) t.Error!void {
        try self.deliver(event);
        self.markValue();
    }

    fn deliver(self: *Parser, event: t.Event) t.Error!void {
        if (self.events >= self.options.max_events) {
            return self.fail(.limit, "event budget exceeded");
        }
        self.events += 1;
        switch (event) {
            .null, .boolean, .integer, .float, .string => {
                if (self.items >= self.options.max_items) {
                    return self.fail(.limit, "item budget exceeded");
                }
                self.items += 1;
            },
            else => {},
        }
        self.sink.emit(self.sink.context, event) catch |err| {
            if (err == error.OutOfMemory) return self.oom();
            return err;
        };
    }

    fn currentKeyPosition(self: *Parser) bool {
        if (self.frames.items.len == 0) return false;
        const frame = &self.frames.items[self.frames.items.len - 1];
        return frame.is_object and frame.expecting_key;
    }

    fn markValue(self: *Parser) void {
        if (self.frames.items.len == 0) return;
        const frame = &self.frames.items[self.frames.items.len - 1];
        if (frame.is_object) frame.expecting_key = true;
    }

    fn setPosition(self: *Parser) void {
        self.diagnostics.line = @intCast(self.scanner_diagnostics.getLine());
        self.diagnostics.column = @intCast(self.scanner_diagnostics.getColumn());
        self.diagnostics.offset = @intCast(self.scanner_diagnostics.getByteOffset());
    }

    fn fail(self: *Parser, kind: t.Kind, message: []const u8) t.Error {
        self.setPosition();
        self.diagnostics.kind = kind;
        self.diagnostics.message = message;
        return switch (kind) {
            .syntax => error.Syntax,
            .duplicate_key => error.DuplicateKey,
            .overflow => error.Overflow,
            .limit => error.Limit,
            .io => error.Io,
        };
    }

    fn duplicateKey(self: *Parser, key: []const u8) t.Error {
        const message = std.fmt.bufPrint(&self.diagnostics.message_buffer, "duplicate key `{s}`", .{key}) catch
            "duplicate key";
        return self.fail(.duplicate_key, message);
    }

    fn oom(self: *Parser) t.Error {
        self.setPosition();
        self.diagnostics.kind = .limit;
        self.diagnostics.message = "allocation failed";
        return error.OutOfMemory;
    }
};

fn freeKeys(gpa: Allocator, keys: *std.StringHashMap(void)) void {
    var iterator = keys.keyIterator();
    while (iterator.next()) |key| gpa.free(key.*);
    keys.deinit();
}

fn mapScannerError(err: anyerror) t.Kind {
    return switch (err) {
        error.ValueTooLong => .limit,
        error.OutOfMemory => .limit,
        else => .syntax,
    };
}

fn scannerMessage(err: anyerror) []const u8 {
    return switch (err) {
        error.ValueTooLong => "codec value exceeds the configured length limit",
        error.UnexpectedEndOfInput => "unexpected end of input",
        error.OutOfMemory => "allocation failed",
        else => "invalid JSON syntax",
    };
}

fn hasFractionOrExponent(text: []const u8) bool {
    return std.mem.indexOfAny(u8, text, ".eE") != null;
}

fn classifyNumber(text: []const u8, preserve_floats: bool) t.Error!t.Event {
    if (!hasFractionOrExponent(text)) {
        const exact = std.fmt.parseInt(i128, text, 10) catch return error.Overflow;
        if (exact < std.math.minInt(i64) or exact > std.math.maxInt(i64)) return error.Overflow;
        return .{ .integer = @intCast(exact) };
    }
    const value = std.fmt.parseFloat(f64, text) catch return error.Overflow;
    if (!std.math.isFinite(value)) return error.Overflow;
    if (!preserve_floats and @trunc(value) == value and
        value >= @as(f64, @floatFromInt(std.math.minInt(i64))) and
        value < 9223372036854775808.0)
    {
        return .{ .integer = @intFromFloat(value) };
    }
    return .{ .float = value };
}

/// Reads one document from `source` using `sink`. On failure `diagnostics`
/// describes the position and kind; no events are retracted from a sink that
/// already received them.
pub fn parse(
    gpa: Allocator,
    source: []const u8,
    sink: t.Sink,
    options: t.Options,
    diagnostics: *t.Diagnostics,
) t.Error!void {
    var parser = Parser.init(gpa, source, sink, options, diagnostics);
    defer parser.deinit();
    try parser.parse();
}
