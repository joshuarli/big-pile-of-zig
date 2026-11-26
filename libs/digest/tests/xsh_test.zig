//! Replay the recorded XSH cases: the 19 hash cases committed by BPOZ-28
//! under tests/xsh-contract/digest, and the crypt cases recorded for this
//! ticket under libs/digest/tests/xsh/digest-crypto. The file format is the
//! one `tests/xsh-contract/contract.zig` defines.

const std = @import("std");
const digest = @import("digest");
const testing = std.testing;

const CaseSpec = struct {
    origin: []const u8,
    effects: []const []const u8,
    password: ?[]const u8 = null,
    hash: ?[]const u8 = null,
};

const RecordedEffect = struct {
    path: []const u8,
    content_hex: []const u8,
};

const Expected = struct {
    origin: []const u8,
    status: i32,
    stdout_hex: []const u8,
    stderr_hex: []const u8,
    effects: []const RecordedEffect,
};

const Case = struct {
    name: []const u8,
    spec: CaseSpec,
    expected: Expected,
    stdout: []const u8,
};

fn readZon(comptime T: type, alloc: std.mem.Allocator, io: std.Io, path: []const u8) !T {
    const source = try std.Io.Dir.cwd().readFileAllocOptions(
        io,
        path,
        alloc,
        .limited(4 * 1024 * 1024),
        .@"1",
        0,
    );
    const terminated = try alloc.dupeSentinel(u8, source, 0);
    var diagnostics: std.zon.parse.Diagnostics = .{ .errors = &.{} };
    return std.zon.parse.fromSlice(T, .{
        .gpa = alloc,
        .arena = alloc,
        .source = terminated,
        .diagnostics = &diagnostics,
        .ignore_unknown_fields = true,
    });
}

fn decodeHex(alloc: std.mem.Allocator, hex: []const u8) ![]u8 {
    if (hex.len % 2 != 0) return error.OddHexLength;
    const bytes = try alloc.alloc(u8, hex.len / 2);
    errdefer alloc.free(bytes);
    _ = try std.fmt.hexToBytes(bytes, hex);
    return bytes;
}

fn loadCase(alloc: std.mem.Allocator, io: std.Io, base: []const u8, name: []const u8) !Case {
    const spec_path = try std.fs.path.join(alloc, &.{ base, name, "case.zon" });
    const expected_path = try std.fs.path.join(alloc, &.{ base, name, "expected.zon" });
    const spec = try readZon(CaseSpec, alloc, io, spec_path);
    const expected = try readZon(Expected, alloc, io, expected_path);
    if (spec.origin.len == 0 or !std.mem.eql(u8, spec.origin, expected.origin)) return error.OriginMismatch;
    if (spec.effects.len != expected.effects.len) return error.EffectCountMismatch;
    for (spec.effects, expected.effects) |listed, recorded| {
        if (!std.mem.eql(u8, listed, recorded.path)) return error.EffectPathMismatch;
    }
    return .{
        .name = name,
        .spec = spec,
        .expected = expected,
        .stdout = try decodeHex(alloc, expected.stdout_hex),
    };
}

fn loadCases(alloc: std.mem.Allocator, io: std.Io, base: []const u8) ![]Case {
    var dir = try std.Io.Dir.cwd().openDir(io, base, .{ .iterate = true });
    defer dir.close(io);
    var names: std.ArrayList([]const u8) = .empty;
    var entries = dir.iterate();
    while (try entries.next(io)) |entry| {
        if (entry.kind != .directory) continue;
        try names.append(alloc, try alloc.dupe(u8, entry.name));
    }
    std.mem.sort([]const u8, names.items, {}, struct {
        fn lessThan(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.order(u8, a, b) == .lt;
        }
    }.lessThan);
    var cases: std.ArrayList(Case) = .empty;
    for (names.items) |name| try cases.append(alloc, try loadCase(alloc, io, base, name));
    return cases.toOwnedSlice(alloc);
}

fn readInput(alloc: std.mem.Allocator, io: std.Io, base: []const u8, name: []const u8) ![]u8 {
    const file = if (std.mem.eql(u8, name, "sha256-empty")) "empty.bin" else "abc.bin";
    const path = try std.fs.path.join(alloc, &.{ base, name, "inputs", file });
    return std.Io.Dir.cwd().readFileAllocOptions(io, path, alloc, .limited(1024 * 1024), .@"1", 0);
}

fn algorithmNamed(name: []const u8) ?digest.hash.Algorithm {
    const pairs = [_]struct { name: []const u8, algorithm: digest.hash.Algorithm }{
        .{ .name = "md5", .algorithm = .md5 },
        .{ .name = "sha1", .algorithm = .sha1 },
        .{ .name = "sha224", .algorithm = .sha224 },
        .{ .name = "sha256", .algorithm = .sha256 },
        .{ .name = "sha256-empty", .algorithm = .sha256 },
        .{ .name = "sha384", .algorithm = .sha384 },
        .{ .name = "sha512", .algorithm = .sha512 },
        .{ .name = "sha3-256", .algorithm = .sha3_256 },
        .{ .name = "shake128", .algorithm = .shake128 },
        .{ .name = "shake256", .algorithm = .shake256 },
        .{ .name = "blake2b", .algorithm = .blake2b },
        .{ .name = "blake3", .algorithm = .blake3 },
        .{ .name = "sm3", .algorithm = .sm3 },
    };
    for (pairs) |pair| if (std.mem.eql(u8, pair.name, name)) return pair.algorithm;
    return null;
}

fn checksumNamed(name: []const u8) ?digest.checksum.Kind {
    if (std.mem.eql(u8, name, "crc")) return .crc;
    if (std.mem.eql(u8, name, "crc32") or std.mem.eql(u8, name, "crc32b")) return .crc32;
    if (std.mem.eql(u8, name, "crc32c")) return .crc32c;
    if (std.mem.eql(u8, name, "bsd")) return .bsd;
    if (std.mem.eql(u8, name, "sysv")) return .sysv;
    return null;
}

fn assertShape(case: Case) !void {
    try testing.expect(case.spec.origin.len != 0);
    try testing.expectEqual(@as(i32, 0), case.expected.status);
    try testing.expectEqual(@as(usize, 0), case.expected.stderr_hex.len);
    try testing.expectEqual(@as(usize, 1), case.expected.effects.len);
    const stdout = case.stdout;
    try testing.expect(stdout.len > case.name.len + 2);
    try testing.expectEqualSlices(u8, case.name, stdout[0..case.name.len]);
    try testing.expectEqual(@as(u8, ' '), stdout[case.name.len]);
    try testing.expectEqual(@as(u8, '\n'), stdout[stdout.len - 1]);
    const effect = try decodeHex(testing.allocator, case.expected.effects[0].content_hex);
    defer testing.allocator.free(effect);
    try testing.expectEqualSlices(u8, stdout, effect);
}

fn observedValue(case: Case) []const u8 {
    return case.stdout[case.name.len + 1 .. case.stdout.len - 1];
}

fn checkHashCase(alloc: std.mem.Allocator, io: std.Io, base: []const u8, case: Case) !void {
    const input = try readInput(alloc, io, base, case.name);
    var actual: []const u8 = undefined;
    if (algorithmNamed(case.name)) |algorithm| {
        const out_len: usize = algorithm.fixedLength() orelse switch (algorithm) {
            .shake128 => 32,
            .shake256 => 64,
            else => unreachable,
        };
        const bytes = try digest.hash.hashAlloc(alloc, algorithm, input, out_len);
        actual = try digest.hash.hexLower(alloc, bytes);
    } else if (checksumNamed(case.name)) |kind| {
        actual = try std.fmt.allocPrint(alloc, "{d}", .{digest.checksum.compute(kind, input)});
    } else {
        return error.UnknownCase;
    }
    try testing.expectEqualStrings(actual, observedValue(case));
}

fn checkCryptCase(case: Case) !void {
    const password = case.spec.password orelse return error.MissingPassword;
    const hash = case.spec.hash orelse return error.MissingHash;
    const ctx: digest.crypt.Context = .{ .io = testing.io, .gpa = testing.allocator };
    const want = if (digest.crypt.verifyXsh(ctx, password, hash)) "true" else "false";
    try testing.expectEqualStrings(want, observedValue(case));
}

test "BPOZ-28 hash cases and BPOZ-45 crypt cases" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const hash_base = "tests/xsh-contract/digest";
    const hash_cases = try loadCases(alloc, testing.io, hash_base);
    try testing.expectEqual(@as(usize, 19), hash_cases.len);
    for (hash_cases) |case| {
        try assertShape(case);
        try checkHashCase(alloc, testing.io, hash_base, case);
        std.debug.print("xsh-contract: case digest/{s} pass\n", .{case.name});
    }

    const crypt_base = "libs/digest/tests/xsh/digest-crypto";
    const crypt_cases = try loadCases(alloc, testing.io, crypt_base);
    try testing.expectEqual(@as(usize, 4), crypt_cases.len);
    for (crypt_cases) |case| {
        try assertShape(case);
        try checkCryptCase(case);
    }
}
