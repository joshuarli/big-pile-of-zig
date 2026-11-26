//! Replays the bzip2 XSH cases recorded under
//! `tests/xsh-contract/compress/concat/bzip2-cases`. They stay nested because
//! the shared pilot enumerates only its own case names. The observation is
//! XSH's decoded output on the same input this port round trips.

const std = @import("std");
const testing = std.testing;
const bzip2 = @import("root.zig");

const Recorded = struct {
    origin: []const u8,
    status: i32,
    stdout_hex: []const u8,
    stderr_hex: []const u8,
    effects: []const struct { path: []const u8, content_hex: []const u8 },
};

fn text(alloc: std.mem.Allocator, io: std.Io, relative: []const u8) ![]u8 {
    const limit: std.Io.Limit = .limited(4 * 1024 * 1024);
    const first = std.Io.Dir.cwd().readFileAllocOptions(io, relative, alloc, limit, .@"1", 0) catch |err| switch (err) {
        error.FileNotFound => null,
        else => return err,
    };
    if (first) |bytes| return bytes;
    return std.Io.Dir.cwd().readFileAllocOptions(
        io,
        try std.fmt.allocPrint(alloc, "../../{s}", .{relative}),
        alloc,
        limit,
        .@"1",
        0,
    );
}

fn optionalText(alloc: std.mem.Allocator, io: std.Io, relative: []const u8) ![]u8 {
    return text(alloc, io, relative) catch |err| switch (err) {
        error.FileNotFound => "",
        else => err,
    };
}

fn recorded(alloc: std.mem.Allocator, io: std.Io, name: []const u8) !struct { observation: Recorded, inputs: struct { plain: []u8, first: []u8, second: []u8 } } {
    const base = try std.fmt.allocPrint(alloc, "tests/xsh-contract/compress/concat/bzip2-cases/{s}", .{name});
    const source = try text(alloc, io, try std.fmt.allocPrint(alloc, "{s}/expected.zon", .{base}));
    const terminated = try alloc.dupeSentinel(u8, source, 0);
    var diagnostics: std.zon.parse.Diagnostics = .{ .errors = &.{} };
    const observation = try std.zon.parse.fromSlice(Recorded, .{
        .gpa = alloc,
        .arena = alloc,
        .source = terminated,
        .diagnostics = &diagnostics,
    });
    if (observation.status != 0 or observation.stderr_hex.len != 0 or observation.effects.len != 0)
        return error.UnexpectedObservation;
    if (!std.mem.startsWith(u8, observation.origin, "xsh@88c37ad:"))
        return error.UnexpectedOrigin;
    return .{
        .observation = observation,
        .inputs = .{
            .plain = try optionalText(alloc, io, try std.fmt.allocPrint(alloc, "{s}/inputs/plain.bin", .{base})),
            .first = try optionalText(alloc, io, try std.fmt.allocPrint(alloc, "{s}/inputs/first.txt", .{base})),
            .second = try optionalText(alloc, io, try std.fmt.allocPrint(alloc, "{s}/inputs/second.txt", .{base})),
        },
    };
}

fn observed(alloc: std.mem.Allocator, hex: []const u8) ![]u8 {
    const out = try alloc.alloc(u8, hex.len / 2);
    _ = try std.fmt.hexToBytes(out, hex);
    return out;
}

fn digest(alloc: std.mem.Allocator, bytes: []const u8) ![]u8 {
    var hash: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &hash, .{});
    return alloc.dupe(u8, &std.fmt.bytesToHex(hash, .lower));
}

fn roundTrip(alloc: std.mem.Allocator, plain: []const u8, level: u4) !void {
    const encoded = try bzip2.encode.compress(alloc, plain, .{ .level = level });
    defer alloc.free(encoded);
    const decoded = try bzip2.decode.decompress(alloc, encoded, .{});
    defer alloc.free(decoded);
    if (!std.mem.eql(u8, plain, decoded)) return error.RoundTripMismatch;
}

test "XSH's bzip2 levels 1-9 round trip through this port" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const case = try recorded(alloc, testing.io, "bzip2-levels");
    const want = try observed(alloc, case.observation.stdout_hex);
    var out: std.ArrayList(u8) = .empty;
    for (1..10) |level| {
        try roundTrip(alloc, case.inputs.plain, @intCast(level));
        try out.appendSlice(alloc, try std.fmt.allocPrint(
            alloc,
            "bzip2 {d} {s}\n",
            .{ level, try digest(alloc, case.inputs.plain) },
        ));
    }
    try testing.expectEqualSlices(u8, want, out.items);
    std.debug.print("xsh-contract: case compress/concat/bzip2-cases/bzip2-levels pass\n", .{});
}

test "XSH's concatenated bzip2 streams decode through this port" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const case = try recorded(alloc, testing.io, "bzip2-concat");
    const a = try bzip2.encode.compress(alloc, case.inputs.first, .{ .level = 1 });
    const b = try bzip2.encode.compress(alloc, case.inputs.second, .{ .level = 9 });
    const joined = try std.mem.concat(alloc, u8, &.{ a, b });
    const decoded = try bzip2.decode.decompress(alloc, joined, .{});
    const want_plain = try std.mem.concat(alloc, u8, &.{ case.inputs.first, case.inputs.second });
    if (!std.mem.eql(u8, want_plain, decoded)) return error.RoundTripMismatch;
    const line = try std.fmt.allocPrint(alloc, "concat {s}\n", .{try digest(alloc, decoded)});
    try testing.expectEqualStrings(try observed(alloc, case.observation.stdout_hex), line);
    std.debug.print("xsh-contract: case compress/concat/bzip2-cases/bzip2-concat pass\n", .{});
}
