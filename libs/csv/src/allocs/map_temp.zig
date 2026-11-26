const std = @import("std");
const column = @import("column.zig");

pub const Field = column.Field;

fn repeatUser(comptime user: anytype, comptime times: usize) [times]@TypeOf(user) {
    @setEvalBranchQuota(5_000);
    comptime var out: [times]@TypeOf(user) = undefined;
    comptime var index: usize = 0;
    inline while (index < times) : (index += 1) out[index] = user;
    return out;
}

fn repeatLiteral(comptime text: []const u8, comptime times: usize) [text.len * times]u8 {
    @setEvalBranchQuota(20_000);
    comptime var out: [text.len * times]u8 = undefined;
    comptime var index: usize = 0;
    inline while (index < times) : (index += 1) {
        @memcpy(out[index * text.len ..][0..text.len], text);
    }
    return out;
}

/// Represents a CSV row
pub const Row = @import("map.zig").Row;

/// Clones a row and its memory
fn cloneRow(self: *const column.Row, alloc: std.mem.Allocator) !column.Row {
    var new = column.Row{
        ._allocator = alloc,
        ._fields = .empty,
        ._bytes = .empty,
    };

    errdefer new.deinit();

    try new._fields.resize(alloc, self._fields.items.len);
    try new._bytes.resize(alloc, self._bytes.items.len);

    std.mem.copyForwards(column.RowField, new._fields.items, self._fields.items);
    std.mem.copyForwards(u8, new._bytes.items, self._bytes.items);

    return new;
}

/// A parser that parses a CSV file into a map with key memory shared across
/// rows.
/// The map will have each value on the heap, and the key lifetimes are the
/// same as the parser's lifetime. This avoids memory copies per row, but it
/// does mean that the parser must outlive the lifetime of each row.
pub fn Parser(comptime Reader: type) type {
    const ColParser = column.Parser(Reader);
    return struct {
        pub const Rows = Row;
        pub const Error = ColParser.Error || error{NoHeaderForColumn};
        _lineParser: ColParser,
        _header: column.Row,
        _alloc: std.mem.Allocator,
        err: ?Error = null,

        /// Creates a new map-based parser
        pub fn init(
            allocator: std.mem.Allocator,
            reader: Reader,
            opts: column.CsvOpts,
        ) !@This() {
            var parser = column.init(allocator, reader, opts);
            const row = parser.next();
            if (parser.err) |err| {
                return err;
            }

            if (row) |r| {
                return .{
                    ._lineParser = parser,
                    ._header = r,
                    ._alloc = allocator,
                };
            } else {
                return error.NoHeaderRow;
            }
        }

        /// Frees the parser-related memory
        /// Note: this will free the memory for all keys for any maps returned
        /// by next
        pub fn deinit(self: @This()) void {
            self._header.deinit();
        }

        /// Returns a map of the next row
        /// Both the map and the values of the map need to be cleaned by the
        /// caller
        pub fn next(self: *@This()) ?Row {
            if (self.err) |_| {
                return null;
            }

            var row: column.Row = self._lineParser.next() orelse {
                if (self._lineParser.err) |err| {
                    self.err = err;
                }
                return null;
            };
            defer row.deinit();

            if (self._lineParser.err) |err| {
                self.err = err;
                return null;
            }

            return nextImpl(self, &row) catch |e| {
                self.err = e;
                return null;
            };
        }

        /// Internal next method that will return errors
        /// Error returning is used so we can use errdefer to clean memory
        fn nextImpl(self: *@This(), row: *column.Row) Error!?Row {
            var res = Row{
                ._header_row = null, // sharing row data with parser
                ._map = std.StringHashMap(Field).init(self._alloc),
                ._orig_row = try cloneRow(row, self._alloc),
            };
            // Clean up our memory
            errdefer res.deinit();

            try res._map.ensureTotalCapacity(@truncate(self._header.len()));

            for (0..res._orig_row.len()) |i| {
                if (i >= self._header.len()) {
                    return Error.NoHeaderForColumn;
                }

                // Put our field in the memory and reattach memory scope
                try res._map.put(
                    (self._header.field(i) catch unreachable).data(),
                    (res._orig_row.field(i) catch unreachable),
                );
            }

            return res;
        }
    };
}

/// Initializes a parser that parses a CSV file into a map with key memory
/// shared across rows.
/// The map will have each value on the heap, and the key lifetimes are the
/// same as the parser's lifetime. This avoids memory copies per row, but it
/// does mean that the parser must outlive the lifetime of each row.
pub fn init(
    allocator: std.mem.Allocator,
    reader: anytype,
    opts: column.CsvOpts,
) !Parser(@TypeOf(reader)) {
    return Parser(@TypeOf(reader)).init(allocator, reader, opts);
}

test "csv parse into map sk" {
    const decode = @import("../decode.zig");
    const User = struct {
        id: i64,
        name: ?[]const u8,
        age: ?u32,
        active: bool,
    };

    const buffer =
        \\userid,name,age,active
        \\1,"John ""Johnny"" Doe",32,yes
        \\2,"Smith, Jack",53,no
        \\3,Peter,18,yes
        \\4,,,no
    ;

    const input = std.Io.Reader.fixed(buffer);
    var parser = try init(std.testing.allocator, input, .{});
    defer parser.deinit();

    const expected = [_]User{
        User{
            .id = 1,
            .name = "John \"Johnny\" Doe",
            .age = 32,
            .active = true,
        },
        User{ .id = 2, .name = "Smith, Jack", .age = 53, .active = false },
        User{ .id = 3, .name = "Peter", .age = 18, .active = true },
        User{ .id = 4, .name = null, .age = null, .active = false },
    };

    var ei: usize = 0;
    while (parser.next()) |row| {
        defer {
            row.deinit();
            ei += 1;
        }

        const user = User{
            .id = try decode.fieldToInt(
                i64,
                row.data().get("userid").?,
                10,
            ) orelse 0,
            .name = decode.fieldToDecodedStr(row.data().get("name").?),
            .age = try decode.fieldToInt(
                u32,
                row.data().get("age").?,
                10,
            ),
            .active = try decode.fieldToBool(
                row.data().get("active").?,
            ) orelse false,
        };

        try std.testing.expectEqualDeep(expected[ei], user);
    }
}

test "csv parse into map ck larger" {
    const decode = @import("../decode.zig");
    const User = struct {
        id: i64,
        name: ?[]const u8,
        age: ?u32,
        active: bool,
    };

    const growth = 125;

    const buffer =
        \\userid,name,age,active
        \\1,"John ""Johnny"" Doe",32,yes
        \\2,"Smith, Jack",53,no
        \\3,Peter,18,yes
        \\4,,,no
    ++ repeatLiteral("\r\n15,\"Jackary \"\"Smith\"\" Action Man Totally Real Name Don't worry about how long this is I'm just typing my totally legit name that's not meant to find overflow or weird boundary issues....\",10,yes", growth);

    const input = std.Io.Reader.fixed(buffer);
    var parser = try init(std.testing.allocator, input, .{});
    defer parser.deinit();

    const expected = [_]User{
        User{
            .id = 1,
            .name = "John \"Johnny\" Doe",
            .age = 32,
            .active = true,
        },
        User{ .id = 2, .name = "Smith, Jack", .age = 53, .active = false },
        User{ .id = 3, .name = "Peter", .age = 18, .active = true },
        User{ .id = 4, .name = null, .age = null, .active = false },
    } ++ repeatUser(User{
        .id = 15,
        .name = "Jackary \"Smith\" Action Man Totally Real Name Don't worry about how long this is I'm just typing my totally legit name that's not meant to find overflow or weird boundary issues....",
        .age = 10,
        .active = true,
    }, growth);

    var ei: usize = 0;
    while (parser.next()) |row| {
        defer {
            row.deinit();
            ei += 1;
        }

        const user = User{
            .id = try decode.fieldToInt(
                i64,
                row.data().get("userid").?,
                10,
            ) orelse 0,
            .name = decode.fieldToDecodedStr(row.data().get("name").?),
            .age = try decode.fieldToInt(
                u32,
                row.data().get("age").?,
                10,
            ),
            .active = try decode.fieldToBool(
                row.data().get("active").?,
            ) orelse false,
        };

        try std.testing.expectEqualDeep(expected[ei], user);
    }

    try std.testing.expectEqual(expected.len, ei);
}
