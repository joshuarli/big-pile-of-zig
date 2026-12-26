//! Messages written and read back, on the wire and as JSON, on Zig's
//! coverage-guided fuzzer. `zig build fuzz` runs each target once over its
//! seeds.

const std = @import("std");
const pb = @import("protobuf");
const Smith = std.testing.Smith;
const gpa = std.testing.allocator;

const Color = enum(i32) { none = 0, green = 1, far = -5, last = std.math.maxInt(i32) };

const Inner = struct {
    pub const protobuf: pb.Descriptor(@This()) = .{
        .a = pb.sint(1),
        .text = pb.string(2),
        .list = pb.field(15),
    };
    a: i32 = 0,
    text: []const u8 = "",
    list: []const i64 = &.{},
};

const Choice = union(enum) {
    pub const protobuf: pb.Variants(@This()) = .{
        .number = pb.field(40),
        .blob = pb.bytes(41),
        .nested = pb.field(42),
    };
    number: u32,
    blob: []const u8,
    nested: Inner,
};

const Entry = struct {
    pub const protobuf: pb.Descriptor(@This()) = .{ .key = pb.field(1), .value = pb.string(2) };
    key: i32 = 0,
    value: []const u8 = "",
};

const Outer = struct {
    pub const protobuf: pb.Descriptor(@This()) = .{
        .flag = pb.field(1),
        .signed32 = pb.field(2),
        .signed64 = pb.field(3),
        .unsigned32 = pb.field(4),
        .unsigned64 = pb.field(5),
        .zigzag = pb.sint(6),
        .fixed32 = pb.fixed(7),
        .fixed64 = pb.fixed(16),
        .single = pb.field(17),
        .double = pb.field(18),
        .text = pb.string(19),
        .raw = pb.bytes(2047),
        .color = pb.field(2048),
        .maybe = pb.field(21),
        .inner = pb.field(22),
        .inners = pb.field(23),
        .numbers = pb.field(24),
        .loose = pb.unpacked(25),
        .colors = pb.field(26),
        .texts = pb.string(27),
        .entries = pb.map(28),
        .choice = pb.oneof(),
        .at = pb.field(30),
        .took = pb.field((1 << 29) - 1),
    };
    flag: bool = false,
    signed32: i32 = 0,
    signed64: i64 = 0,
    unsigned32: u32 = 0,
    unsigned64: u64 = 0,
    zigzag: i64 = 0,
    fixed32: u32 = 0,
    fixed64: i64 = 0,
    single: f32 = 0,
    double: f64 = 0,
    text: []const u8 = "",
    raw: []const u8 = "",
    color: Color = .none,
    maybe: ?u32 = null,
    inner: ?Inner = null,
    inners: []const Inner = &.{},
    numbers: []const i32 = &.{},
    loose: []const u64 = &.{},
    colors: []const Color = &.{},
    texts: []const []const u8 = &.{},
    entries: []const Entry = &.{},
    choice: ?Choice = null,
    at: ?pb.wkt.Timestamp = null,
    took: ?pb.wkt.Duration = null,
    unknown: pb.Unknown = .{},
};

const Maker = struct {
    arena: std.mem.Allocator,
    smith: *Smith,

    fn make(m: Maker, comptime T: type) !T {
        const smith = m.smith;
        switch (@typeInfo(T)) {
            .bool => return smith.value(T),
            .@"enum" => {
                const values = std.enums.values(T);
                return values[smith.index(values.len)];
            },
            .int => return if (smith.value(bool)) smith.value(T) else smith.valueRangeAtMost(u8, 0, 127),
            .float => {
                const value = smith.value(T);
                // A NaN isn't equal to itself, whatever is read back.
                return if (std.math.isNan(value)) std.math.inf(T) else value;
            },
            .optional => |optional| return if (smith.value(bool)) try m.make(optional.child) else null,
            .pointer => |pointer| {
                if (pointer.child == u8) return m.text();
                const items = try m.arena.alloc(pointer.child, smith.valueRangeAtMost(u8, 0, 3));
                for (items) |*item| item.* = try m.make(pointer.child);
                return items;
            },
            .@"union" => return switch (smith.value(std.meta.Tag(T))) {
                inline else => |tag| @unionInit(T, @tagName(tag), try m.make(@FieldType(T, @tagName(tag)))),
            },
            .@"struct" => |info| {
                if (T == pb.Unknown) return .{};
                if (T == pb.wkt.Timestamp) return .{
                    .seconds = smith.valueRangeAtMost(i64, -62_135_596_800, 253_402_300_799),
                    .nanos = m.nanos(),
                };
                if (T == pb.wkt.Duration) {
                    const sign: i32 = if (smith.value(bool)) -1 else 1;
                    return .{
                        .seconds = sign * smith.valueRangeAtMost(i64, 0, 315_576_000_000),
                        .nanos = sign * m.nanos(),
                    };
                }
                var value: T = .{};
                inline for (info.field_names, info.field_types) |name, Field| {
                    if (smith.value(bool)) @field(value, name) = try m.make(Field);
                }
                return value;
            },
            else => comptime unreachable,
        }
    }

    fn nanos(m: Maker) i32 {
        const value = m.smith.valueRangeAtMost(i32, 0, 999_999_999);
        return if (m.smith.value(bool)) @divTrunc(value, 1_000_000) * 1_000_000 else value;
    }

    /// UTF-8, which is what both forms ask of a string.
    fn text(m: Maker) ![]const u8 {
        const points = [_]u21{ 'a', '"', '\\', '/', '\n', 0, 0x1f, 0x7f, 0x80, 0x7ff, 0x800, 0x2028, 0xffff, 0x10000, 0x10ffff };
        var out: std.ArrayList(u8) = .empty;
        for (0..m.smith.valueRangeAtMost(u8, 0, 5)) |_| {
            var bytes: [4]u8 = undefined;
            const len = try std.unicode.utf8Encode(points[m.smith.index(points.len)], &bytes);
            try out.appendSlice(m.arena, bytes[0..len]);
        }
        return out.items;
    }
};

fn wireForm(_: void, smith: *Smith) !void {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const maker: Maker = .{ .arena = arena, .smith = smith };
    const value = try maker.make(Outer);
    const options: pb.EncodeOptions = .{ .write_defaults = smith.value(bool) };
    var out: std.Io.Writer.Allocating = .init(arena);
    try pb.encode(Outer, value, options, &out.writer);
    try std.testing.expectEqual(out.written().len, pb.encodedSize(Outer, value, options));

    var whole = try pb.decodeFromSlice(Outer, gpa, out.written(), .{});
    defer whole.deinit();
    try std.testing.expectEqualDeep(value, whole.value);
    // Equal numbers can be two zeros.
    try std.testing.expectEqual(@as(u32, @bitCast(value.single)), @as(u32, @bitCast(whole.value.single)));
    try std.testing.expectEqual(@as(u64, @bitCast(value.double)), @as(u64, @bitCast(whole.value.double)));

    var fixed: std.Io.Reader = .fixed(out.written());
    var step: [1]u8 = undefined;
    var limited: std.Io.Reader.Limited = .init(&fixed, .unlimited, &step);
    var pieces = try pb.decode(Outer, gpa, &limited.interface, .{});
    defer pieces.deinit();
    try std.testing.expectEqualDeep(value, pieces.value);

    // A reader that knows none of the fields passes them on.
    const Older = struct {
        pub const protobuf: pb.Descriptor(@This()) = .{};
        unknown: pb.Unknown = .{},
    };
    const older = try pb.decodeFromSliceLeaky(Older, arena, out.written(), .{});
    var again: std.Io.Writer.Allocating = .init(arena);
    try pb.encode(Older, older, .{}, &again.writer);
    try std.testing.expectEqualStrings(out.written(), again.written());
}

fn jsonForm(_: void, smith: *Smith) !void {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const maker: Maker = .{ .arena = arena, .smith = smith };
    var value = try maker.make(Outer);
    // An object has one member of a name.
    const entries = try arena.dupe(Entry, value.entries);
    for (entries, 0..) |*entry, index| entry.key = @as(i32, @intCast(index)) - 1;
    value.entries = entries;
    var out: std.Io.Writer.Allocating = .init(arena);
    try pb.json.encode(Outer, value, .{ .use_proto_names = smith.value(bool) }, &out.writer);
    try std.testing.expect(try std.json.validate(arena, out.written()));
    var read = pb.json.decode(Outer, out.written(), .{}, gpa) catch |err| {
        std.debug.print("{s}\n", .{out.written()});
        return err;
    };
    defer read.deinit();
    try std.testing.expectEqualDeep(value, read.value);
    try std.testing.expectEqual(@as(u32, @bitCast(value.single)), @as(u32, @bitCast(read.value.single)));
    try std.testing.expectEqual(@as(u64, @bitCast(value.double)), @as(u64, @bitCast(read.value.double)));
}

fn anyBytes(_: void, smith: *Smith) !void {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var out: std.Io.Writer.Allocating = .init(arena);
    var writer: pb.Writer = .init(&out.writer);
    const numbers = [_]u32{ 1, 2, 5, 6, 7, 16, 17, 18, 19, 21, 22, 23, 24, 25, 26, 27, 28, 30, 40, 41, 42, 2047, 2048, 99 };
    for (0..smith.valueRangeAtMost(u8, 0, 5)) |_| {
        const wire_types = [_]pb.WireType{ .varint, .fixed64, .fixed32, .len };
        const wire_type = wire_types[smith.index(wire_types.len)];
        try writer.writeTag(.{ .field_number = numbers[smith.index(numbers.len)], .wire_type = wire_type });
        var payload: [12]u8 = undefined;
        switch (wire_type) {
            .varint => try writer.writeVarint(u64, smith.value(u64)),
            .fixed64 => try writer.writeScalar(.fixed64, smith.value(u64)),
            .fixed32 => try writer.writeScalar(.fixed32, smith.value(u32)),
            else => try writer.writeLen(payload[0..smith.slice(&payload)]),
        }
    }
    for (0..smith.valueRangeAtMost(u8, 0, 2)) |_| {
        if (out.written().len > 0) out.written()[smith.index(out.written().len)] = smith.value(u8);
    }

    var fixed: std.Io.Reader = .fixed(out.written());
    var step: [1]u8 = undefined;
    var limited: std.Io.Reader.Limited = .init(&fixed, .unlimited, &step);
    const pieces = pb.decodeLeaky(Outer, arena, &limited.interface, .{});
    var whole = pb.decodeFromSlice(Outer, gpa, out.written(), .{}) catch |err| {
        return std.testing.expectError(err, pieces);
    };
    defer whole.deinit();
    // What was read is written in one form, which reads the same.
    var first: std.Io.Writer.Allocating = .init(arena);
    try pb.encode(Outer, whole.value, .{}, &first.writer);
    var second: std.Io.Writer.Allocating = .init(arena);
    try pb.encode(Outer, try pieces, .{}, &second.writer);
    try std.testing.expectEqualStrings(first.written(), second.written());
    const again = try pb.decodeFromSliceLeaky(Outer, arena, first.written(), .{});
    second.clearRetainingCapacity();
    try pb.encode(Outer, again, .{}, &second.writer);
    try std.testing.expectEqualStrings(first.written(), second.written());
}

test "a message reads back from the wire, whole and in pieces" {
    try std.testing.fuzz({}, wireForm, .{});
}

test "a message reads back from JSON" {
    try std.testing.fuzz({}, jsonForm, .{});
}

test "any fields read the same whole and in pieces" {
    try std.testing.fuzz({}, anyBytes, .{});
}
