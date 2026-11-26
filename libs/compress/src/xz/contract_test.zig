//! Replays the XSH cases recorded for this codec. The cases live beside
//! the other contract cases under `tests/xsh-contract/compress/concat/
//! xz-cases`; the shared pilot enumerates only its own case names, so
//! these remain nested and are loaded here. Both observations come from
//! the same input: XSH's recorded stdout and this codec's round trip.

const std = @import("std");
const testing = std.testing;
const xz = @import("root.zig");
const lzma = @import("../lzma/root.zig");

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

fn recorded(alloc: std.mem.Allocator, io: std.Io, name: []const u8) !struct { plain: []u8, observation: Recorded } {
    const base = try std.fmt.allocPrint(alloc, "tests/xsh-contract/compress/concat/xz-cases/{s}", .{name});
    const plain = try text(alloc, io, try std.fmt.allocPrint(alloc, "{s}/inputs/plain.bin", .{base}));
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
    return .{ .plain = plain, .observation = observation };
}

fn hexLower(alloc: std.mem.Allocator, bytes: []const u8) ![]u8 {
    const out = try alloc.alloc(u8, bytes.len * 2);
    const digits = "0123456789abcdef";
    for (bytes, 0..) |byte, i| {
        out[i * 2] = digits[byte >> 4];
        out[i * 2 + 1] = digits[byte & 0xf];
    }
    return out;
}

fn digest(alloc: std.mem.Allocator, bytes: []const u8) ![]u8 {
    var hash: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &hash, .{});
    return hexLower(alloc, &hash);
}

fn roundTrip(alloc: std.mem.Allocator, plain: []const u8, codec: enum { xz, lzma }, level: u4) ![]u8 {
    if (codec == .xz) {
        const options: xz.Compressor.Options = .{ .lzma = .preset(level, false), .max_input = .fromRaw(plain.len) };
        const encoded = try alloc.alloc(u8, xz.Compressor.bound(options, plain.len));
        var c = try xz.Compressor.init(alloc, options);
        defer c.deinit();
        const len = try c.compress(plain, encoded);
        const decoded = try alloc.alloc(u8, plain.len + 1);
        var d: xz.Decompressor = .init;
        const got = try d.decompress(encoded[0..len], decoded, .{});
        if (!std.mem.eql(u8, plain, decoded[0..got.out_len])) return error.RoundTripMismatch;
    } else {
        const options = lzma.Compressor.Options.preset(level, false);
        const encoded = try alloc.alloc(u8, lzma.Compressor.bound(.{ .alone = .{} }, plain.len));
        var c = try lzma.Compressor.init(alloc, options, .fromRaw(plain.len));
        defer c.deinit();
        const len = try c.compress(plain, encoded, .{ .alone = .{} });
        const decoded = try alloc.alloc(u8, plain.len + 1);
        var d: lzma.Decompressor = .init;
        const got = try d.decompressAlone(encoded[0..len], decoded, .{});
        if (!std.mem.eql(u8, plain, decoded[0..got.out_len])) return error.RoundTripMismatch;
    }
    return digest(alloc, plain);
}

fn compare(alloc: std.mem.Allocator, io: std.Io, name: []const u8, lines: []const u8) !void {
    const case = try recorded(alloc, io, name);
    const observed = try alloc.alloc(u8, case.observation.stdout_hex.len / 2);
    _ = try std.fmt.hexToBytes(observed, case.observation.stdout_hex);
    try testing.expectEqualStrings(lines, observed);
}

test "XSH's xz levels 0-9 round trip through this port" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const case = try recorded(alloc, testing.io, "xz-levels");
    var out: std.ArrayList(u8) = .empty;
    for (0..10) |level| {
        const hex = try roundTrip(alloc, case.plain, .xz, @intCast(level));
        try out.appendSlice(alloc, try std.fmt.allocPrint(alloc, "xz {d} {s}\n", .{ level, hex }));
    }
    const observed = try alloc.alloc(u8, case.observation.stdout_hex.len / 2);
    _ = try std.fmt.hexToBytes(observed, case.observation.stdout_hex);
    try testing.expectEqualStrings(out.items, observed);
    std.debug.print("xsh-contract: case compress/concat/xz-cases/xz-levels pass\n", .{});
}

test "XSH's lzma levels 0-9 round trip through this port" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const case = try recorded(alloc, testing.io, "lzma-levels");
    var out: std.ArrayList(u8) = .empty;
    for (0..10) |level| {
        const hex = try roundTrip(alloc, case.plain, .lzma, @intCast(level));
        try out.appendSlice(alloc, try std.fmt.allocPrint(alloc, "lzma {d} {s}\n", .{ level, hex }));
    }
    const observed = try alloc.alloc(u8, case.observation.stdout_hex.len / 2);
    _ = try std.fmt.hexToBytes(observed, case.observation.stdout_hex);
    try testing.expectEqualStrings(out.items, observed);
    std.debug.print("xsh-contract: case compress/concat/xz-cases/lzma-levels pass\n", .{});
}

test "XSH's xz and lzma candidate detection round trips through this port" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const case = try recorded(alloc, testing.io, "xz-auto");
    const xzhash = try roundTrip(alloc, case.plain, .xz, 6);
    const lzma_hash = try roundTrip(alloc, case.plain, .lzma, 6);
    const lines = try std.fmt.allocPrint(alloc,
        "candidate plain.xz {s}\ncandidate plain.lzma {s}\nauto {s}\n",
        .{ xzhash, lzma_hash, xzhash },
    );
    try compare(alloc, testing.io, "xz-auto", lines);
    std.debug.print("xsh-contract: case compress/concat/xz-cases/xz-auto pass\n", .{});
}
