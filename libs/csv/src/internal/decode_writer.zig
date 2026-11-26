const std = @import("std");
const common = @import("../common.zig");

/// Decodes CSV values and writes the decoded values to an underlying writer.
/// Operates on a stream basis to avoid internal buffering.
/// Meant for internal use.
pub fn DecodeWriter(comptime UnderlyingWriter: type) type {
    const AppendErr = UnderlyingWriter.Error;
    return struct {
        pub const Error = AppendErr;
        _writer: *UnderlyingWriter,
        _start: bool = true,
        _last_was_quote: bool = false,
        _quoted: bool = false,
        _opts: common.CsvOpts = .{},

        /// Marks the end of a field so it can reset internal state
        pub fn fieldEnd(self: *@This()) void {
            if (self._quoted) {
                std.debug.assert(self._last_was_quote);
                std.debug.assert(!self._start);
            }
            self._start = true;
            self._last_was_quote = false;
            self._quoted = false;
        }

        fn append(self: *@This(), data: []const u8) AppendErr!void {
            const quote = self._opts.column_quote;
            if (self._start and data.len > 0 and data[0] == quote) {
                self._quoted = true;
            }

            if (self._quoted) {
                for (data) |datum| {
                    defer self._start = false;
                    if (datum == quote) {
                        std.debug.assert(self._quoted);
                        if (self._start) {
                            std.debug.assert(!self._last_was_quote);
                            continue;
                        } else if (!self._last_was_quote) {
                            self._last_was_quote = true;
                            continue;
                        } else {
                            self._last_was_quote = false;
                        }
                    }

                    std.debug.assert(!self._last_was_quote);
                    std.debug.assert(!self._start or datum != quote);
                    try self._writer.writeByte(datum);
                }
            } else {
                const quoted = [_]u8{self._opts.column_quote};
                std.debug.assert(std.mem.indexOf(u8, data, quoted[0..]) == null);
                try self._writer.writeAll(data);
            }
        }

        pub fn writeAll(self: *@This(), data: []const u8) AppendErr!void {
            try self.append(data);
        }

        pub fn writeByte(self: *@This(), byte: u8) AppendErr!void {
            var one = [_]u8{byte};
            try self.append(&one);
        }

        pub fn init(underlying: *UnderlyingWriter, opts: common.CsvOpts) DecodeWriter(UnderlyingWriter) {
            return .{ ._writer = underlying, ._opts = opts };
        }
    };
}

/// Creates a new CSV decode writer
pub fn init(writer: anytype, opts: common.CsvOpts) DecodeWriter(@TypeOf(writer.*)) {
    return DecodeWriter(@TypeOf(writer.*)).init(writer, opts);
}

test "with fixed buffer" {
    var buff: [100]u8 = undefined;
    var fw: std.Io.Writer = .fixed(&buff);

    var decoder = init(&fw, .{});
    try decoder.writeAll("\"hello \"\"world\"\"\"");
    try std.testing.expectEqualStrings("hello \"world\"", fw.buffered());
    decoder.fieldEnd();

    try decoder.writeAll("\"hello\"");
    try std.testing.expectEqualStrings("hello \"world\"hello", fw.buffered());
    decoder.fieldEnd();

    try decoder.writeAll("hi");
    try std.testing.expectEqualStrings("hello \"world\"hellohi", fw.buffered());
    decoder.fieldEnd();

    fw = .fixed(&buff);
    try decoder.writeAll("\"\"");
    try std.testing.expectEqualStrings("", fw.buffered());
    decoder.fieldEnd();

    try decoder.writeAll("");
    try std.testing.expectEqualStrings("", fw.buffered());
    decoder.fieldEnd();

    fw = .fixed(&buff);
    try decoder.writeAll("012345678901234567890123456789");
    try decoder.writeAll("012345678901234567890123456789");
    try std.testing.expectEqualStrings("012345678901234567890123456789012345678901234567890123456789", fw.buffered());
    decoder.fieldEnd();
}
