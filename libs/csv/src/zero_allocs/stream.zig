const std = @import("std");
const common = @import("../common.zig");
const CsvReadError = common.CsvReadError;

const chunk_size = 64;

/// Checks the input one chunk at a time, whatever the chunks cut in two.
const Checker = struct {
    state: enum {
        field_start,
        plain,
        quoted,
        /// After a quote in quoted text: it ends the text or escapes a quote.
        quote,
        /// After text that follows the closing quote.
        stray,
        /// After the first half of a line ending.
        line_end,
    } = .field_start,

    fn check(self: *Checker, bytes: []const u8, at_end: bool, opts: common.CsvOpts) CsvReadError!void {
        for (bytes) |byte| {
            const quote = byte == opts.column_quote;
            self.state = switch (self.state) {
                .quoted => if (quote) .quote else .quoted,
                .line_end => if (byte == opts.column_line_end) .field_start else return error.InvalidLineEnding,
                .field_start, .plain, .quote, .stray => if (quote) switch (self.state) {
                    .field_start, .quote => .quoted,
                    else => return error.UnexpectedQuote,
                } else if (byte == opts.column_delim or byte == opts.column_line_end or byte == opts.column_line_end_prefix) state: {
                    if (self.state == .stray) return error.QuotePrematurelyTerminated;
                    break :state if (byte == opts.column_line_end_prefix) .line_end else .field_start;
                } else switch (self.state) {
                    .field_start, .plain => .plain,
                    else => .stray,
                },
            };
        }
        if (self.state == .stray) return error.QuotePrematurelyTerminated;
        if (at_end) switch (self.state) {
            .quoted => return error.UnexpectedEndOfFile,
            .line_end => return error.InvalidLineEnding,
            else => {},
        };
    }
};

/// Parses individual fields and marks fields at the end of a row. It reads the
/// input in small chunks, and never more than one chunk past a field. A chunk
/// that is malformed fails before any field that it completes.
pub fn Parser(comptime Reader: type, comptime Writer: type) type {
    return struct {
        pub const ReadError = Reader.Error || CsvReadError || error{EndOfStream};
        pub const WriteError = Writer.Error;
        pub const Error = ReadError || WriteError;
        _reader: Reader,
        _opts: common.CsvOpts = .{},
        _buffer: [chunk_size]u8 = undefined,
        _start: usize = 0,
        _end: usize = 0,
        _checker: Checker = .{},
        /// The chunks read for the current field.
        _chunks: usize = 0,
        _at_end: bool = false,
        /// A field comes next even when no byte does: at the start of the
        /// input and after a delimiter.
        _field_due: bool = true,
        _row_end: bool = false,
        /// A read that failed after a complete field. The next call returns it.
        _failure: ?Error = null,
        _erred: bool = false,

        /// Initializes a parser
        pub fn init(reader: Reader, opts: common.CsvOpts) @This() {
            std.debug.assert(opts.valid());
            return .{ ._reader = reader, ._opts = opts };
        }

        pub fn atRowEnd(self: *const @This()) bool {
            return self.done() or self._row_end;
        }

        /// Returns if a parser is done
        pub fn done(self: *const @This()) bool {
            if (self._erred) return true;
            if (self._field_due or self._failure != null) return false;
            return self._at_end and self._start == self._end;
        }

        /// Gets the next CSV field
        pub fn next(self: *@This(), writer: *Writer) Error!void {
            if (self.done()) return;
            self.field(writer) catch |err| {
                self._erred = true;
                return err;
            };
        }

        fn field(self: *@This(), writer: *Writer) Error!void {
            if (self._failure) |err| return err;
            self._field_due = false;
            self._chunks = 0;
            if (try self.peek() == self._opts.column_quote) {
                self._start += 1;
                try self.quotedText(writer);
            } else {
                try self.plainText(writer);
            }
            const end = try self.peek();
            if (end != null) self._start += 1;
            self._field_due = end == self._opts.column_delim;
            self._row_end = !self._field_due;
            if (end != null and end == self._opts.column_line_end_prefix) {
                _ = try self.peek();
                self._start += 1;
            }
            // `done` has to know whether anything follows.
            _ = self.peek() catch |err| {
                self._failure = err;
            };
        }

        fn quotedText(self: *@This(), writer: *Writer) Error!void {
            const quote = self._opts.column_quote;
            while (true) {
                const bytes = try self.buffered();
                const length = std.mem.indexOfScalar(u8, bytes, quote) orelse bytes.len;
                try writer.writeAll(bytes[0..length]);
                self._start += length;
                if (length == bytes.len) continue;
                self._start += 1;
                if (try self.peek() != quote) return;
                self._start += 1;
                try writer.writeByte(quote);
            }
        }

        fn plainText(self: *@This(), writer: *Writer) Error!void {
            const opts = self._opts;
            while (true) {
                const bytes = try self.buffered();
                const length = for (bytes, 0..) |byte, i| {
                    if (byte == opts.column_delim or byte == opts.column_line_end or byte == opts.column_line_end_prefix) break i;
                } else bytes.len;
                try writer.writeAll(bytes[0..length]);
                self._start += length;
                if (length < bytes.len or bytes.len == 0) return;
            }
        }

        fn peek(self: *@This()) Error!?u8 {
            const bytes = try self.buffered();
            return if (bytes.len == 0) null else bytes[0];
        }

        /// The bytes that are checked and not used yet. Empty only at the end
        /// of the input.
        fn buffered(self: *@This()) Error![]const u8 {
            if (self._start == self._end and !self._at_end) {
                if (self._chunks == self._opts.max_iter) return error.InternalLimitReached;
                self._chunks += 1;
                self._start = 0;
                self._end = 0;
                self._end = try self._reader.readSliceShort(&self._buffer);
                self._at_end = self._end < chunk_size;
                try self._checker.check(self._buffer[0..self._end], self._at_end, self._opts);
            }
            return self._buffer[self._start..self._end];
        }
    };
}

/// Initializes parser
pub fn init(
    reader: anytype,
    comptime Writer: type,
    opts: common.CsvOpts,
) Parser(@TypeOf(reader), Writer) {
    return Parser(@TypeOf(reader), Writer).init(reader, opts);
}

test "simd array custom delims" {
    const testing = @import("std").testing;
    const csv = std.Io.Reader.fixed(
        "c1;c2;c3;c4;c5\\\tr1;'ff1;ff2';;ff3;ff4\tr2;' ';' ';' ';' '\tr3;1  ;2  ;3  ;4\tr4;   ;   ;   ;\tr5;abc;def;geh;''''\tr6;'''';' '' ';hello;'b b b'\t",
    );
    const expected_fields: usize = 35;
    const expected_lines: usize = 7;
    var fields: usize = 0;
    var lines: usize = 0;

    const expected_decoded = [35][]const u8{
        "c1", "c2",      "c3",  "c4",    "c5",
        "r1", "ff1;ff2", "",    "ff3",   "ff4",
        "r2", " ",       " ",   " ",     " ",
        "r3", "1  ",     "2  ", "3  ",   "4",
        "r4", "   ",     "   ", "   ",   "",
        "r5", "abc",     "def", "geh",   "'",
        "r6", "'",       " ' ", "hello", "b b b",
    };

    var fb_buff: [64]u8 = undefined;
    var fb_stream: std.Io.Writer = .fixed(&fb_buff);

    const parser_opts: common.CsvOpts = .{
        .column_quote = '\'',
        .column_delim = ';',
        .column_line_end = '\t',
        .column_line_end_prefix = '\\',
    };
    var parser = init(csv, @TypeOf(fb_stream), parser_opts);

    while (!parser.done()) {
        fb_stream.end = 0;
        try parser.next(&fb_stream);
        defer {
            fields += 1;
            if (parser.atRowEnd()) lines += 1;
        }
        try testing.expectEqualStrings(expected_decoded[fields], fb_stream.buffered());
    }

    try testing.expectEqual(expected_lines, lines);
    try testing.expectEqual(expected_fields, fields);
}

test "simd array" {
    const testing = @import("std").testing;
    const csv = std.Io.Reader.fixed(
        \\c1,c2,c3,c4,c5
        \\r1,"ff1,ff2",,ff3,ff4
        \\r2," "," "," "," "
        \\r3,1  ,2  ,3  ,4
        \\r4,   ,   ,   ,
        \\r5,abc,def,geh,""""
        \\r6,""""," "" ",hello,"b b b"
    );
    const expected_fields: usize = 35;
    const expected_lines: usize = 7;
    var fields: usize = 0;
    var lines: usize = 0;

    const expected_decoded = [35][]const u8{
        "c1", "c2",      "c3",   "c4",    "c5",
        "r1", "ff1,ff2", "",     "ff3",   "ff4",
        "r2", " ",       " ",    " ",     " ",
        "r3", "1  ",     "2  ",  "3  ",   "4",
        "r4", "   ",     "   ",  "   ",   "",
        "r5", "abc",     "def",  "geh",   "\"",
        "r6", "\"",      " \" ", "hello", "b b b",
    };

    var fb_buff: [64]u8 = undefined;
    var fb_stream: std.Io.Writer = .fixed(&fb_buff);

    var parser = init(csv, @TypeOf(fb_stream), .{});

    while (!parser.done()) {
        fb_stream.end = 0;
        try parser.next(&fb_stream);
        defer {
            fields += 1;
            if (parser.atRowEnd()) lines += 1;
        }
        try testing.expectEqualStrings(expected_decoded[fields], fb_stream.buffered());
    }

    try testing.expectEqual(expected_lines, lines);
    try testing.expectEqual(expected_fields, fields);
}

test "array field streamer" {
    // get our writer
    var buff: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer buff.deinit();

    const input = std.Io.Reader.fixed(
        \\userid,name,"age",active,
        \\1,"John Doe",23,no,
        \\12,"Robert ""Bobby"" Junior",98,yes,
        \\21,"Bob",24,yes,
        \\31,"New
        \\York",43,no,
        \\4,,,no,
    );

    const expected = [_][]const u8{
        "userid", "name",                    "age", "active", "",
        "1",      "John Doe",                "23",  "no",     "",
        "12",     "Robert \"Bobby\" Junior", "98",  "yes",    "",
        "21",     "Bob",                     "24",  "yes",    "",
        "31",     "New\nYork",               "43",  "no",     "",
        "4",      "",                        "",    "no",     "",
    };

    var ei: usize = 0;
    var parser = init(input, @TypeOf(buff.writer), .{});

    while (!parser.done()) {
        defer {
            buff.clearRetainingCapacity();
            ei += 1;
        }
        try parser.next(&buff.writer);
        const atEnd = ei % 5 == 4;
        const field = buff.written();
        try std.testing.expectEqualStrings(expected[ei], field);
        try std.testing.expectEqual(atEnd, parser.atRowEnd());
    }

    try std.testing.expectEqual(expected.len, ei);
}

test "slice streamer" {
    // get our writer
    var buff: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer buff.deinit();

    const input = std.Io.Reader.fixed(
        \\userid,name,"age",active,
        \\1,"John Doe",23,no,
        \\12,"Robert ""Bobby"" Junior",98,yes,
        \\21,"Bob",24,yes,
        \\31,"New
        \\York",43,no,
        \\33,"hello""world""",400,yes,
        \\34,"""world""",2,yes,
        \\35,"""""""""",1,no,
    );

    const expected = [_][]const u8{
        "userid", "name",                    "age", "active", "",
        "1",      "John Doe",                "23",  "no",     "",
        "12",     "Robert \"Bobby\" Junior", "98",  "yes",    "",
        "21",     "Bob",                     "24",  "yes",    "",
        "31",     "New\nYork",               "43",  "no",     "",
        "33",     "hello\"world\"",          "400", "yes",    "",
        "34",     "\"world\"",               "2",   "yes",    "",
        "35",     "\"\"\"\"",                "1",   "no",     "",
    };

    var ei: usize = 0;
    var parser = init(input, @TypeOf(buff.writer), .{});

    while (!parser.done()) {
        defer {
            buff.clearRetainingCapacity();
            ei += 1;
        }
        try parser.next(&buff.writer);
        const atEnd = ei % 5 == 4;
        try std.testing.expectEqualStrings(expected[ei], buff.written());
        try std.testing.expectEqual(atEnd, parser.atRowEnd());
    }

    try std.testing.expectEqual(expected.len, ei);
}

test "slice iterator" {
    const testing = @import("std").testing;

    const tests = [_]struct {
        input: []const u8,
        count: usize,
        err: ?CsvReadError = null,
    }{
        .{
            .input = "c1,c2,c3\r\nv1,v2,v3\na,b,c",
            .count = 9,
        },
        .{
            .input = "c1,c2,c3\r\nv1,v2,v3\na,b,c\r\n",
            .count = 9,
        },
        .{
            .input = "c1,c2,c3\r\nv1,v2,v3\na,b,c\n",
            .count = 9,
        },
        .{
            .input = "\",,\",",
            .count = 2,
        },
        .{
            .input =
            \\abc,"def",
            \\"def""geh",
            ,
            .count = 5,
        },
        .{
            .input =
            \\abc,"def",
            \\abc"def""geh",
            ,
            .count = 0,
            .err = CsvReadError.UnexpectedQuote,
        },
        .{
            .input =
            \\abc,"def",
            \\"def"geh",
            ,
            .count = 0,
            .err = CsvReadError.UnexpectedQuote,
        },
        .{
            .input =
            \\abc,"def",
            \\"def""geh,
            ,
            .count = 0,
            .err = CsvReadError.UnexpectedEndOfFile,
        },
        .{
            .input = "abc,serkj\r",
            .count = 0,
            .err = CsvReadError.InvalidLineEnding,
        },
        .{
            .input = "abc,serkj\r1232,232",
            .count = 0,
            .err = CsvReadError.InvalidLineEnding,
        },
    };

    for (tests) |testCase| {
        var b: [100]u8 = undefined;
        var buff: std.Io.Writer = .fixed(&b);

        var b_r: [100]u8 = undefined;
        std.mem.copyForwards(u8, &b_r, testCase.input);
        const i_b = std.Io.Reader.fixed(b_r[0..testCase.input.len]);

        var iterator = init(i_b, @TypeOf(buff), .{});
        var cnt: usize = 0;
        while (!iterator.done()) {
            buff.end = 0;
            iterator.next(&buff) catch |err| {
                if (testCase.err == null) {
                    try testing.expectFmt("", "Unexpected error: {}", .{err});
                } else {
                    try testing.expectEqual(testCase.err.?, err);
                }
                continue;
            };

            cnt += 1;
        }

        try testing.expectEqual(testCase.count, cnt);
    }
}

test "row and field iterator" {
    const testing = @import("std").testing;

    const input = std.Io.Reader.fixed(
        \\userid,name,age
        \\1,"Jonny",23
        \\2,Jack,32
    );

    const fieldCount = 9;

    var b: [100]u8 = undefined;
    var buff: std.Io.Writer = .fixed(&b);
    var parser = init(input, @TypeOf(buff), .{});
    var cnt: usize = 0;
    while (!parser.done()) {
        buff.end = 0;
        try parser.next(&buff);
        cnt += 1;
    }

    try testing.expectEqual(fieldCount, cnt);
}

test "crlf, at 63" {
    const testing = @import("std").testing;

    const input = std.Io.Reader.fixed(
        ",012345,,8901234,678901,34567890123456,890123456789012345678,,,\r\n" ++
            ",,012345678901234567890123456789012345678901234567890123456789\r\n" ++
            ",012345678901234567890123456789012345678901234567890123456789\r\n,",
    );

    const fieldCount = 17;

    var b: [150]u8 = undefined;
    var buff: std.Io.Writer = .fixed(&b);
    var parser = init(input, @TypeOf(buff), .{});
    var cnt: usize = 0;
    while (!parser.done()) {
        buff.end = 0;
        try parser.next(&buff);
        cnt += 1;
    }

    try testing.expectEqual(fieldCount, cnt);
}

test "crlf\", at 63" {
    const input = std.Io.Reader.fixed(
        ",012345,,8901234,678901,34567890123456,890123456789012345678,,,\r\n" ++
            "\"\",,012345678901234567890123456789012345678901234567890123456789\r\n" ++
            ",012345678901234567890123456789012345678901234567890123456789\r\n,",
    );

    const fieldCount = 17;

    var b: [100]u8 = undefined;
    var buff: std.Io.Writer = .fixed(&b);
    var parser = init(input, @TypeOf(buff), .{});
    var cnt: usize = 0;
    while (!parser.done()) {
        buff.end = 0;
        try parser.next(&buff);
        cnt += 1;
        try std.testing.expectEqual(null, std.mem.indexOf(u8, buff.buffered(), "\n"));
    }

    try std.testing.expectEqual(fieldCount, cnt);
}

test "crlfa, at 63" {
    const testing = @import("std").testing;

    const input = std.Io.Reader.fixed(
        ",012345,,8901234,678901,34567890123456,890123456789012345678,,,\r\n" ++
            "a,,012345678901234567890123456789012345678901234567890123456789\r\n" ++
            ",012345678901234567890123456789012345678901234567890123456789\r\n,",
    );

    const fieldCount = 17;

    var b: [100]u8 = undefined;
    var buff: std.Io.Writer = .fixed(&b);
    var parser = init(input, @TypeOf(buff), .{});
    var cnt: usize = 0;
    while (!parser.done()) {
        buff.end = 0;
        try parser.next(&buff);
        cnt += 1;
    }

    try testing.expectEqual(fieldCount, cnt);
}

test "End with quote" {
    const testing = @import("std").testing;
    var buff: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer buff.deinit();

    const input = std.Io.Reader.fixed("\"hello, world\"");

    const fieldCount = 1;

    const reader = input;
    var stream = init(
        reader,
        @TypeOf(buff.writer),
        .{},
    );

    var cnt: usize = 0;
    while (!stream.done()) {
        try stream.next(&buff.writer);
        defer {
            buff.clearRetainingCapacity();
        }
        cnt += 1;
    }

    try testing.expectEqual(fieldCount, cnt);
}

// For my own testing. I don't have the ability to distribute trips.csv at this time
// I uncomment this for testing locally against a 13MB test file

// test "csv" {
//     var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
//     defer arena.deinit();
//
//     const allocator = arena.allocator();
//     var path_buffer: [std.fs.max_path_bytes]u8 = undefined;
//     const path = try std.fs.realpathZ("trips.csv", &path_buffer);
//
//     const file = try std.fs.openFileAbsolute(path, .{});
//     defer file.close();
//
//     const mb = (1 << 10) << 10;
//     const csv = try file.readToEndAlloc(allocator, 500 * mb);
//     const input = std.Io.Reader.fixed(csv);
//     
//     var buff: std.Io.Writer.Allocating = .init(std.testing.allocator);
//     defer buff.deinit();
//
//     var stream = init(input, @TypeOf(buff.writer), .{});
//     var count: usize = 0;
//     var lines: usize = 0;
//     while (!stream.done()) {
//         defer { buff.clearRetainingCapacity(); }
//         try stream.next(&buff.writer);
//         count += 1;
//         if (stream.atRowEnd()) {
//             lines += 1;
//         }
//     }
//
//     try std.testing.expectEqual(114393, lines);
//     try std.testing.expectEqual(915144, count);
// }

