const std = @import("std");

/// An entry in a ini file. Each line that contains non-whitespace text can
/// be categorized into a record type.
pub const Record = union(enum) {
    /// A section heading enclosed in `[` and `]`. The brackets are not included.
    section: [:0]const u8,

    /// A line that contains a key-value pair separated by `=`.
    /// Both key and value have the excess whitespace trimmed.
    /// Both key and value allow escaping with C string syntax.
    property: KeyValue,

    /// A line that is either escaped as a C string or contains no `=`
    enumeration: [:0]const u8,
};

pub const KeyValue = struct {
    key: [:0]const u8,
    value: [:0]const u8,
};

const whitespace = " \r\t\x00";

pub const default_max_line_bytes: usize = 4096;

pub const Options = struct {
    /// Maximum bytes in one line, excluding the line break. A longer line
    /// fails `next` with `error.LineTooLong`.
    max_line_bytes: usize = default_max_line_bytes,
};

/// Reads one line into `writer` without consuming its line break. A line
/// longer than `max_line_bytes` fails with `error.LineTooLong`.
pub fn readLine(reader: *std.Io.Reader, writer: *std.Io.Writer, max_line_bytes: usize) !usize {
    const limit: std.Io.Limit = if (max_line_bytes == std.math.maxInt(usize))
        .unlimited
    else
        .limited(max_line_bytes + 1);
    return reader.streamDelimiterLimit(writer, '\n', limit) catch |err| switch (err) {
        error.StreamTooLong => error.LineTooLong,
        error.ReadFailed => error.ReadFailed,
        error.WriteFailed => error.WriteFailed,
    };
}

/// WARNING:
/// This function is not a general purpose function but
/// requires to be executed on slices of the line_buffer *after*
/// the NUL terminator appendix.
/// This function will override the character after the slice end,
/// so make sure there is one available!
fn insertNulTerminator(slice: []const u8) [:0]const u8 {
    const mut_ptr = @as([*]u8, @ptrFromInt(@intFromPtr(slice.ptr)));
    mut_ptr[slice.len] = 0;
    return mut_ptr[0..slice.len :0];
}

pub const Parser = struct {
    const Self = @This();

    line_writer: std.Io.Writer.Allocating,
    reader: *std.Io.Reader,
    comment_characters: []const u8,
    max_line_bytes: usize,

    pub fn deinit(self: *Self) void {
        self.line_writer.deinit();
        self.* = undefined;
    }

    pub fn next(self: *Self) !?Record {
        self.line_writer.clearRetainingCapacity();
        while (true) {
            _ = try readLine(self.reader, &self.line_writer.writer, self.max_line_bytes);

            var line: []const u8 = self.line_writer.written();

            const discarded = self.reader.discard(.limited(1)) catch |e| blk: {
                switch (e) {
                    error.EndOfStream => {
                        if (line.len == 0)
                            return null;
                        break :blk 0;
                    },
                    else => return e,
                }
            };
            if (line.len == 0 and discarded == 0)
                return null;
            try self.line_writer.writer.writeByte(0); // append guaranteed space for sentinel
            line = self.line_writer.written();

            var last_index: usize = 0;

            // handle comments and escaping
            while (last_index < line.len) {
                if (std.mem.indexOfAnyPos(u8, line, last_index, self.comment_characters)) |index| {
                    // escape character if needed, then skip it (it's not a comment)
                    if (index > 0) {
                        const previous_index = index - 1;
                        const previous_char = line[previous_index];

                        if (previous_char == '\\') {
                            var buf = self.line_writer.written();
                            @memmove(buf[previous_index .. buf.len - 1], buf[index..buf.len]);
                            self.line_writer.shrinkRetainingCapacity(buf.len - 1);

                            last_index = index + 1;
                            continue;
                        }
                    }

                    line = std.mem.trim(u8, line[0..index], whitespace);
                } else {
                    line = std.mem.trim(u8, line, whitespace);
                }

                break;
            }

            if (line.len == 0) {
                self.line_writer.clearRetainingCapacity();
                continue;
            }

            if (std.mem.startsWith(u8, line, "[") and std.mem.endsWith(u8, line, "]")) {
                return .{ .section = insertNulTerminator(line[1 .. line.len - 1]) };
            }

            if (std.mem.indexOfScalar(u8, line, '=')) |index| {
                return .{
                    .property = .{
                        // note: the key *might* replace the '=' in the slice with 0!
                        .key = insertNulTerminator(std.mem.trim(u8, line[0..index], whitespace)),
                        .value = insertNulTerminator(std.mem.trim(u8, line[index + 1 ..], whitespace)),
                    },
                };
            }

            return .{ .enumeration = insertNulTerminator(line) };
        }
    }
};

/// Returns a new parser that can read the ini structure with the default
/// line limit. The parser owns its line buffer until `deinit`.
pub fn parse(allocator: std.mem.Allocator, reader: *std.Io.Reader, comment_characters: []const u8) Parser {
    return parseWithOptions(allocator, reader, comment_characters, .{});
}

/// Returns a new parser with a caller-selected line limit. The parser owns
/// its line buffer until `deinit`; `reader` must outlive it.
pub fn parseWithOptions(
    allocator: std.mem.Allocator,
    reader: *std.Io.Reader,
    comment_characters: []const u8,
    options: Options,
) Parser {
    return .{
        .line_writer = std.Io.Writer.Allocating.init(allocator),
        .reader = reader,
        .comment_characters = comment_characters,
        .max_line_bytes = options.max_line_bytes,
    };
}
