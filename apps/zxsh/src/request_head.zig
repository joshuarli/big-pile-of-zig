//! `net.parse_request_head`: the head of an HTTP/1.1 request a server received, with the bounds
//! and refusals of XSH, whose parser is the httparse crate.
const std = @import("std");

pub const max_bytes = 64 * 1024;
pub const max_headers = 128;

pub const Header = struct { name: []const u8, value: []const u8 };

/// The request line and header section, with the bytes they took. The text borrows the input.
pub const Head = struct {
    method: []const u8,
    target: []const u8,
    version: []const u8,
    headers: []const Header,
    consumed: usize,
};

pub const Parsed = union(enum) {
    head: Head,
    incomplete,
    failure: struct { kind: []const u8, message: []const u8 },
};

const Error = error{ Incomplete, HeaderName, HeaderValue, NewLine, Token, TooManyHeaders, Version, NonAscii, OutOfMemory };

/// Parses the head that starts `bytes`. A message is allocated in `arena`.
pub fn parse(arena: std.mem.Allocator, bytes: []const u8) error{OutOfMemory}!Parsed {
    var parser: Parser = .{ .bytes = bytes[0..@min(bytes.len, max_bytes)] };
    const head = parser.head(arena) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.Incomplete => if (bytes.len < max_bytes)
            .incomplete
        else
            tooLarge(std.fmt.comptimePrint("the request head exceeds {d} bytes", .{max_bytes})),
        error.TooManyHeaders => tooLarge(std.fmt.comptimePrint("the request head has more than {d} headers", .{max_headers})),
        error.HeaderName => malformed("invalid header name"),
        error.HeaderValue => malformed("invalid header value"),
        error.NewLine => malformed("invalid new line"),
        error.Token => malformed("invalid token"),
        error.Version => malformed("invalid HTTP version"),
        error.NonAscii => malformed(try std.fmt.allocPrint(arena, "the value of header `{s}` is not ASCII", .{parser.name})),
    };
    for (head.target) |byte| if (!std.ascii.isGraphical(byte)) return malformed("the request target has a byte outside visible ASCII");
    return .{ .head = head };
}

fn malformed(message: []const u8) Parsed {
    return .{ .failure = .{ .kind = "net-malformed-head", .message = message } };
}

fn tooLarge(message: []const u8) Parsed {
    return .{ .failure = .{ .kind = "net-head-too-large", .message = message } };
}

const Parser = struct {
    bytes: []const u8,
    at: usize = 0,
    name: []const u8 = "",

    fn peek(self: *const Parser) Error!u8 {
        return if (self.at < self.bytes.len) self.bytes[self.at] else error.Incomplete;
    }

    fn take(self: *Parser) Error!u8 {
        const byte = try self.peek();
        self.at += 1;
        return byte;
    }

    /// A line feed, or a carriage return and a line feed, of which `first` was read.
    fn newLine(self: *Parser, first: u8, refusal: Error) Error!void {
        if (first == '\n') return;
        if (first != '\r' or try self.take() != '\n') return refusal;
    }

    fn head(self: *Parser, arena: std.mem.Allocator) Error!Head {
        while (true) switch (try self.peek()) {
            '\r', '\n' => |first| {
                self.at += 1;
                try self.newLine(first, error.NewLine);
            },
            else => break,
        };
        const method = try self.word(isTokenByte);
        const target = try self.word(isTargetByte);
        const version = for ("HTTP/1.") |expected| {
            if (try self.take() != expected) return error.Version;
        } else switch (try self.take()) {
            '0' => "HTTP/1.0",
            '1' => "HTTP/1.1",
            else => return error.Version,
        };
        try self.newLine(try self.take(), error.NewLine);

        var headers: std.ArrayList(Header) = .empty;
        var unreadable = false;
        while (true) {
            const first = try self.peek();
            if (first == '\r' or first == '\n') {
                self.at += 1;
                try self.newLine(first, error.NewLine);
                break;
            }
            if (!isTokenByte(first)) return error.HeaderName;
            if (headers.items.len == max_headers) return error.TooManyHeaders;
            const field = try self.header();
            for (field.value) |byte| if (byte >= 0x80 and !unreadable) {
                unreadable = true;
                self.name = field.name;
            };
            try headers.append(arena, field);
        }
        if (unreadable) return error.NonAscii;
        return .{ .method = method, .target = target, .version = version, .headers = headers.items, .consumed = self.at };
    }

    /// One or more bytes that `accepts` and the space after them.
    fn word(self: *Parser, comptime accepts: fn (u8) bool) Error![]const u8 {
        const start = self.at;
        while (accepts(try self.peek())) self.at += 1;
        if (self.at == start or self.bytes[self.at] != ' ') return error.Token;
        self.at += 1;
        return self.bytes[start .. self.at - 1];
    }

    fn header(self: *Parser) Error!Header {
        const start = self.at;
        while (isTokenByte(try self.peek())) self.at += 1;
        const name = self.bytes[start..self.at];
        if (try self.take() != ':') return error.HeaderName;
        while (isBlank(try self.peek())) self.at += 1;
        const begin = self.at;
        while (isValueByte(try self.peek())) self.at += 1;
        const value = std.mem.trimEnd(u8, self.bytes[begin..self.at], " \t");
        try self.newLine(try self.take(), error.HeaderValue);
        return .{ .name = name, .value = value };
    }
};

fn isBlank(byte: u8) bool {
    return byte == ' ' or byte == '\t';
}

fn isTokenByte(byte: u8) bool {
    return std.ascii.isAlphanumeric(byte) or std.mem.indexOfScalar(u8, "!#$%&'*+-.^_`|~", byte) != null;
}

fn isTargetByte(byte: u8) bool {
    return byte > ' ' and byte != 0x7f;
}

fn isValueByte(byte: u8) bool {
    return byte == '\t' or (byte >= ' ' and byte != 0x7f);
}

test "a head is parsed once its last byte is here" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const request = "\r\nGET /a HTTP/1.0\nA:\t b \r\n\r\nrest";
    const whole = request.len - "rest".len;
    for (0..whole) |length| try std.testing.expect(try parse(arena.allocator(), request[0..length]) == .incomplete);
    const head = (try parse(arena.allocator(), request)).head;
    try std.testing.expectEqualStrings("HTTP/1.0", head.version);
    try std.testing.expectEqualStrings("b", head.headers[0].value);
    try std.testing.expectEqual(whole, head.consumed);
}
