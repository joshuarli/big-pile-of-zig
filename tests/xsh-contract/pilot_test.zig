const std = @import("std");
const contract = @import("contract.zig");

const crypto = std.crypto.hash;
const testing = std.testing;

fn hexLower(alloc: std.mem.Allocator, bytes: []const u8) ![]u8 {
    const out = try alloc.alloc(u8, bytes.len * 2);
    const digits = "0123456789abcdef";
    for (bytes, 0..) |byte, i| {
        out[i * 2] = digits[byte >> 4];
        out[i * 2 + 1] = digits[byte & 0xf];
    }
    return out;
}

fn fixedDigest(comptime H: type, input: []const u8, alloc: std.mem.Allocator) ![]u8 {
    var out: [H.digest_length]u8 = undefined;
    H.hash(input, &out, .{});
    return hexLower(alloc, &out);
}

fn shakeDigest(
    comptime H: type,
    input: []const u8,
    length: usize,
    alloc: std.mem.Allocator,
) ![]u8 {
    const out = try alloc.alloc(u8, length);
    H.hash(input, out, .{});
    return hexLower(alloc, out);
}

fn observedValue(case: contract.Case) []const u8 {
    const stdout = case.observation.stdout;
    const prefix = case.name.len + 1;
    return stdout[prefix .. stdout.len - 1];
}

fn assertCaseShape(case: contract.Case) !void {
    try testing.expect(case.spec.origin.len != 0);
    try testing.expectEqualStrings(case.spec.origin, case.expected.origin);
    try testing.expectEqual(@as(i32, 0), case.observation.status);
    try testing.expectEqual(@as(usize, 0), case.observation.stderr.len);
    try testing.expectEqual(@as(usize, 1), case.observation.effects.len);
    try testing.expectEqualStrings("effects/digest.txt", case.observation.effects[0].path);
    try testing.expectEqualSlices(u8, case.observation.stdout, case.observation.effects[0].content);

    const stdout = case.observation.stdout;
    try testing.expect(stdout.len > case.name.len + 2);
    try testing.expectEqualSlices(u8, case.name, stdout[0..case.name.len]);
    try testing.expectEqual(@as(u8, ' '), stdout[case.name.len]);
    try testing.expectEqual(@as(u8, '\n'), stdout[stdout.len - 1]);
}

test "pilot XSH digest cases load with origin, status, output and effects" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const all_cases = try contract.loadAll(alloc, testing.io, ".");
    var digest_cases: std.ArrayList(contract.Case) = .empty;
    for (all_cases) |case| {
        if (std.mem.eql(u8, case.lib, "digest")) try digest_cases.append(alloc, case);
    }
    const cases = digest_cases.items;
    try testing.expectEqual(@as(usize, 19), cases.len);

    var verified: usize = 0;
    for (cases) |case| {
        try assertCaseShape(case);
        const input = try contract.readInput(
            alloc,
            testing.io,
            ".",
            case.lib,
            case.name,
            if (std.mem.eql(u8, case.name, "sha256-empty")) "empty.bin" else "abc.bin",
        );
        const actual = observedValue(case);
        var want: []const u8 = undefined;

        if (std.mem.eql(u8, case.name, "md5")) {
            want = try fixedDigest(crypto.Md5, input, alloc);
        } else if (std.mem.eql(u8, case.name, "sha1")) {
            want = try fixedDigest(crypto.Sha1, input, alloc);
        } else if (std.mem.eql(u8, case.name, "sha224")) {
            want = try fixedDigest(crypto.sha2.Sha224, input, alloc);
        } else if (std.mem.eql(u8, case.name, "sha256") or
            std.mem.eql(u8, case.name, "sha256-empty"))
        {
            want = try fixedDigest(crypto.sha2.Sha256, input, alloc);
        } else if (std.mem.eql(u8, case.name, "sha384")) {
            want = try fixedDigest(crypto.sha2.Sha384, input, alloc);
        } else if (std.mem.eql(u8, case.name, "sha512")) {
            want = try fixedDigest(crypto.sha2.Sha512, input, alloc);
        } else if (std.mem.eql(u8, case.name, "sha3-256")) {
            want = try fixedDigest(crypto.sha3.Sha3_256, input, alloc);
        } else if (std.mem.eql(u8, case.name, "shake128")) {
            want = try shakeDigest(crypto.sha3.Shake128, input, 32, alloc);
        } else if (std.mem.eql(u8, case.name, "shake256")) {
            want = try shakeDigest(crypto.sha3.Shake256, input, 64, alloc);
        } else if (std.mem.eql(u8, case.name, "blake2b")) {
            want = try fixedDigest(crypto.blake2.Blake2b512, input, alloc);
        } else if (std.mem.eql(u8, case.name, "blake3")) {
            want = try fixedDigest(crypto.Blake3, input, alloc);
        } else if (std.mem.eql(u8, case.name, "sm3")) {
            want = "66c7f0f462eeedd9d1f2d46bdc10e4e24167c4875cf2f7a2297da02b8f4ba8e0";
        } else if (std.mem.eql(u8, case.name, "crc32") or
            std.mem.eql(u8, case.name, "crc32b"))
        {
            want = "891568578";
        } else if (std.mem.eql(u8, case.name, "crc32c")) {
            want = "910901175";
        } else if (std.mem.eql(u8, case.name, "crc")) {
            want = "1219131554";
        } else if (std.mem.eql(u8, case.name, "bsd")) {
            want = "16556";
        } else if (std.mem.eql(u8, case.name, "sysv")) {
            want = "294";
        } else {
            return error.UnknownPilotCase;
        }

        try testing.expectEqualStrings(want, actual);
        verified += 1;
    }
    try testing.expectEqual(@as(usize, 19), verified);
}
