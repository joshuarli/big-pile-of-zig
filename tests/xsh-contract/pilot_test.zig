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

fn shaHex(alloc: std.mem.Allocator, bytes: []const u8) ![]u8 {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    return hexLower(alloc, &digest);
}

fn expectLine(stdout: []const u8, line: []const u8) !void {
    var lines = std.mem.splitScalar(u8, stdout, '\n');
    while (lines.next()) |candidate| {
        if (std.mem.eql(u8, candidate, line)) return;
    }
    return error.MissingObservedLine;
}

fn assertCompressCase(alloc: std.mem.Allocator, case: contract.Case) !void {
    try testing.expectEqual(@as(i32, 0), case.observation.status);
    try testing.expectEqual(@as(usize, 0), case.observation.stderr.len);
    try testing.expectEqual(@as(usize, 0), case.observation.effects.len);
    const plain = try contract.readInput(alloc, testing.io, ".", case.lib, case.name, "plain.bin");
    const plain_hex = try shaHex(alloc, plain);
    const stdout = case.observation.stdout;

    if (std.mem.eql(u8, case.name, "gzip-levels")) {
        for (0..10) |level| {
            try expectLine(stdout, try std.fmt.allocPrint(alloc, "gzip {d} {s}", .{ level, plain_hex }));
        }
    } else if (std.mem.eql(u8, case.name, "zstd-levels")) {
        for ([_]i32{ -131072, -5, 0, 1, 3, 6, 9, 12, 19, 22 }) |level| {
            try expectLine(stdout, try std.fmt.allocPrint(alloc, "zstd {d} {s}", .{ level, plain_hex }));
        }
    } else if (std.mem.eql(u8, case.name, "gzip-name")) {
        try expectLine(stdout, "name plain.bin");
        try expectLine(stdout, try std.fmt.allocPrint(alloc, "decoded {s}", .{plain_hex}));
    } else if (std.mem.eql(u8, case.name, "concat")) {
        const first = try contract.readInput(alloc, testing.io, ".", case.lib, case.name, "first.txt");
        const second = try contract.readInput(alloc, testing.io, ".", case.lib, case.name, "second.txt");
        const joined = try alloc.alloc(u8, first.len + second.len);
        for (first, 0..) |byte, index| joined[index] = byte;
        for (second, 0..) |byte, index| joined[first.len + index] = byte;
        try expectLine(stdout, try std.fmt.allocPrint(alloc, "concat {s}", .{try shaHex(alloc, joined)}));
    } else {
        return error.UnknownCompressCase;
    }
}

const RegistryRow = struct {
    case_path: []const u8,
    origin: []const u8,
    module: []const u8,
    target: []const u8,
    capability: []const u8,
    mode: []const u8,
    profile: []const u8,
};

fn parseRegistry(alloc: std.mem.Allocator) ![]RegistryRow {
    const source = try std.Io.Dir.cwd().readFileAllocOptions(
        testing.io,
        "tests/xsh-contract/registry.tsv",
        alloc,
        .limited(4 * 1024 * 1024),
        .@"1",
        0,
    );
    var rows: std.ArrayList(RegistryRow) = .empty;
    errdefer rows.deinit(alloc);
    var lines = std.mem.splitScalar(u8, source, '\n');
    while (lines.next()) |line| {
        if (line.len == 0) continue;
        var fields = std.mem.splitScalar(u8, line, '\t');
        const row = RegistryRow{
            .case_path = fields.next() orelse return error.RegistryMissingCasePath,
            .origin = fields.next() orelse return error.RegistryMissingOrigin,
            .module = fields.next() orelse return error.RegistryMissingModule,
            .target = fields.next() orelse return error.RegistryMissingTarget,
            .capability = fields.next() orelse return error.RegistryMissingCapability,
            .mode = fields.next() orelse return error.RegistryMissingMode,
            .profile = fields.next() orelse return error.RegistryMissingProfile,
        };
        if (fields.next() != null) return error.RegistryExtraField;
        try rows.append(alloc, row);
    }
    return rows.toOwnedSlice(alloc);
}

fn findRow(rows: []const RegistryRow, case_path: []const u8) ?RegistryRow {
    for (rows) |row| {
        if (std.mem.eql(u8, row.case_path, case_path)) return row;
    }
    return null;
}

fn hasNestedCase(alloc: std.mem.Allocator, case_path: []const u8) !bool {
    const path = try std.fs.path.join(alloc, &.{ contract.cases_dir, case_path, "case.zon" });
    std.Io.Dir.cwd().access(testing.io, path, .{}) catch |err| switch (err) {
        error.FileNotFound => return false,
        else => return err,
    };
    return true;
}

test "qualification registry names every case origin and records aggregate coverage" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const rows = try parseRegistry(alloc);
    try testing.expectEqual(@as(usize, 156), rows.len);

    var expected_rows: usize = 0;
    var fixture_rows: usize = 0;
    var behavior_rows: usize = 0;
    var required_rows: usize = 0;
    for (rows) |row| {
        try testing.expect(row.origin.len != 0);
        try testing.expect(row.module.len != 0);
        try testing.expect(row.target.len != 0);
        try testing.expect(row.capability.len != 0);
        try testing.expect(
            std.mem.eql(u8, row.mode, "fixture") or std.mem.eql(u8, row.mode, "behavior"),
        );
        try testing.expect(
            std.mem.eql(u8, row.profile, "required") or std.mem.eql(u8, row.profile, "supplementary"),
        );
        if (std.mem.eql(u8, row.mode, "fixture")) fixture_rows += 1 else behavior_rows += 1;
        if (std.mem.eql(u8, row.profile, "required")) required_rows += 1;
        const nested = try hasNestedCase(alloc, row.case_path);
        try testing.expect(nested);
    }
    try testing.expectEqual(@as(usize, 11), fixture_rows);
    try testing.expectEqual(@as(usize, 145), behavior_rows);
    try testing.expectEqual(@as(usize, 145), required_rows);

    const cases = try contract.loadAll(alloc, testing.io, ".");
    try testing.expectEqual(@as(usize, 150), cases.len);
    for (cases) |case| {
        const case_path = try std.fmt.allocPrint(alloc, "{s}/{s}", .{ case.lib, case.name });
        const row = findRow(rows, case_path) orelse return error.CaseMissingFromRegistry;
        try testing.expectEqualStrings(case.spec.origin, row.origin);
        try testing.expectEqualStrings(case.expected.origin, row.origin);
        if (std.mem.eql(u8, row.profile, "required") and std.mem.eql(u8, row.mode, "behavior")) {
            try testing.expect(std.mem.indexOf(u8, case.expected.stdout_hex, "6e6f742d72756e3a") == null);
        }
        expected_rows += 1;
    }
    try testing.expectEqual(@as(usize, 150), expected_rows);
}

test "fixture validation: recorded digest observations agree with derived vectors" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const cases = try contract.loadAll(alloc, testing.io, ".");
    var digest_count: usize = 0;
    for (cases) |case| {
        if (std.mem.eql(u8, case.lib, "digest")) digest_count += 1;
    }
    try testing.expectEqual(@as(usize, 19), digest_count);

    var verified: usize = 0;
    var compress_verified: usize = 0;
    for (cases) |case| {
        if (std.mem.eql(u8, case.lib, "compress")) {
            try assertCompressCase(alloc, case);
            compress_verified += 1;
            continue;
        }
        if (!std.mem.eql(u8, case.lib, "digest")) continue;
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
    try testing.expectEqual(@as(usize, 4), compress_verified);
}
