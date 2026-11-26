const std = @import("std");

/// Slow but simple CSV parser which iterates over rows and fields.
/// Does not decode any fields, requires CSV file to be in memory.
/// #zeroallocation
pub const zero_allocs = @import("zero_allocs.zig");
/// Collection of fast CSV parsers which operate on a CSV file in memory.
/// #zeroallocation
pub const allocs = @import("allocs.zig");
/// CSV writer which writes to a writer.
/// It is able to handle many different raw Zig fields such as ints, bools,
/// floats, and []u8.
pub const writer = @import("writer.zig");

pub const ParserBuilder = @import("builder.zig").Builder;

/// Streaming CSV and TSV records with XSH's malformed-input error variants.
pub const xsh = @import("xsh.zig");

/// CSV to Zig value decoding methods.
/// These are opinionated, but the source can be useful for making your own.
pub const decode = @import("decode.zig");
pub const CsvWriteError = @import("common.zig").CsvWriteError;
pub const CsvReadError = @import("common.zig").CsvReadError;
pub const ParseBoolError = @import("common.zig").ParseBoolError;

test "parse imports" {
    var buf: [3]u8 = undefined;
    buf[0] = 'a';
    buf[1] = '\n';
    buf[2] = 'n';
    const reader = std.Io.Reader.fixed(&buf);
    _ = zero_allocs.slice.init("", .{});
    _ = zero_allocs.stream.init(reader, std.Io.Writer, .{});
    _ = allocs.column.init(std.testing.allocator, reader, .{});

    const m = try allocs.map.init(std.testing.allocator, reader, .{});
    defer m.deinit();

    const mt = try allocs.map_temporary.init(std.testing.allocator, reader, .{});
    defer mt.deinit();
}

test "write imports" {
    var buf: [500]u8 = undefined;
    const buff: std.Io.Writer = .fixed(&buf);
    _ = try writer.row(buff, .{ 1, "hello", false }, .{});
}
