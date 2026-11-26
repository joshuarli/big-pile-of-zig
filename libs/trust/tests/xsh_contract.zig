//! Replay the recorded net_trust cases from tests/xsh-contract/trust.
//!
//! Both cases were recorded with scripts/xsh-oracle.sh against XSH 88c37ad
//! from tests/xsh/stdlib/net_trust.xsh. The Zig implementation must produce
//! the same accept/refuse observations for every bundle in the probes.

const std = @import("std");
const trust = @import("trust");
const testing = std.testing;
const Io = std.Io;

const CaseSpec = struct {
    origin: []const u8,
    effects: []const []const u8,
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

const cases = [_][]const u8{
    "validate-root-bundle-accepts-valid-pem",
    "validate-root-bundle-rejects-invalid-material",
    "validate-root-bundle-text-and-markers",
};

fn readZon(comptime T: type, alloc: std.mem.Allocator, io: Io, path: []const u8) !T {
    const source = try Io.Dir.cwd().readFileAllocOptions(io, path, alloc, .limited(1024 * 1024), .@"1", null);
    defer alloc.free(source);
    const terminated = try alloc.dupeSentinel(u8, source, 0);
    defer alloc.free(terminated);
    var diagnostics: std.zon.parse.Diagnostics = .{ .errors = &.{} };
    return std.zon.parse.fromSlice(T, .{
        .gpa = alloc,
        .arena = alloc,
        .source = terminated,
        .diagnostics = &diagnostics,
    });
}

fn decodeHex(alloc: std.mem.Allocator, hex: []const u8) ![]u8 {
    if (hex.len % 2 != 0) return error.OddHexLength;
    const bytes = try alloc.alloc(u8, hex.len / 2);
    errdefer alloc.free(bytes);
    _ = try std.fmt.hexToBytes(bytes, hex);
    return bytes;
}

fn state(alloc: std.mem.Allocator, pem: []const u8) []const u8 {
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    return if (trust.bundle.validate(arena.allocator(), pem)) |_| "accept" else |_| "refuse";
}

fn appendLine(alloc: std.mem.Allocator, out: *std.ArrayList(u8), label: []const u8, result: []const u8) !void {
    const line = try std.fmt.allocPrint(alloc, "{s} {s}\n", .{ label, result });
    defer alloc.free(line);
    try out.appendSlice(alloc, line);
}

fn replay(alloc: std.mem.Allocator, name: []const u8, pem: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(alloc);
    if (std.mem.eql(u8, name, cases[0])) {
        const bundles = [_][]const u8{
            pem,
            try std.mem.concat(alloc, u8, &.{
                "COMODO ECC Certification Authority\n==================================\n",
                pem,
                "Root bundle footer\n",
            }),
            try std.mem.concat(alloc, u8, &.{ pem, "\n# extra root\n", pem }),
        };
        defer {
            alloc.free(bundles[1]);
            alloc.free(bundles[2]);
        }
        for (bundles) |bundle| try appendLine(alloc, &out, "bundle", state(alloc, bundle));
        return out.toOwnedSlice(alloc);
    }
    if (std.mem.eql(u8, name, cases[1])) {
        const invalid = [_][]const u8{
            "",
            &.{ 0x30, 0x03, 0x02, 0x01, 0x00 },
            "-----BEGIN CERTIFICATE-----\nAAAA\n-----END CERTIFICATE-----\n",
            "-----BEGIN CERTIFICATE-----\ninvalid base64!\n-----END CERTIFICATE-----\n",
            "-----BEGIN CERTIFICATE-----\nAAAA\n",
            "-----BEGIN PRIVATE KEY-----\nAAAA\n-----END PRIVATE KEY-----\n",
        };
        for (invalid) |item| {
            try appendLine(alloc, &out, "single", state(alloc, item));
            if (item.len != 0) {
                const mixed = try std.mem.concat(alloc, u8, &.{ pem, item });
                defer alloc.free(mixed);
                try appendLine(alloc, &out, "mixed", state(alloc, mixed));
            }
        }
        return out.toOwnedSlice(alloc);
    }
    if (std.mem.eql(u8, name, cases[2])) {
        const titled = try std.mem.concat(alloc, u8, &.{
            "Bundle of CA Root Certificates\n\nCOMODO ECC Certification Authority\n==================================\n",
            pem,
            "\nAutoridad de Certificaci\xc3\xb3n ra\xc3\xadz\n==============================\n",
            pem,
            "\nFin del cat\xc3\xa1logo de certificados\n",
        });
        defer alloc.free(titled);
        const nested = try std.mem.concat(alloc, u8, &.{ "-----BEGIN CERTIFICATE-----\n", pem });
        defer alloc.free(nested);
        const samples = [_][]const u8{
            titled,
            nested,
            "-----BEGIN UNKNOWN-----\nAAAA\n-----END UNKNOWN-----\n",
            "----BEGIN CERTIFICATE----\n",
            "-----END CERTIFICATE-----\n",
        };
        for (samples) |sample| try appendLine(alloc, &out, "bundle", state(alloc, sample));
        return out.toOwnedSlice(alloc);
    }
    return error.UnknownCase;
}

test "recorded net_trust cases replay through strict bundle loading" {
    const alloc = testing.allocator;
    const io = testing.io;
    var replayed: usize = 0;
    for (cases) |name| {
        const base = try std.fs.path.join(alloc, &.{ "tests/xsh-contract/trust", name });
        defer alloc.free(base);
        const spec_path = try std.fs.path.join(alloc, &.{ base, "case.zon" });
        defer alloc.free(spec_path);
        const expected_path = try std.fs.path.join(alloc, &.{ base, "expected.zon" });
        defer alloc.free(expected_path);
        const pem_path = try std.fs.path.join(alloc, &.{ base, "inputs", "root-a.pem" });
        defer alloc.free(pem_path);
        var arena = std.heap.ArenaAllocator.init(alloc);
        defer arena.deinit();
        const zon_alloc = arena.allocator();
        const spec = try readZon(CaseSpec, zon_alloc, io, spec_path);
        const expected = try readZon(Expected, zon_alloc, io, expected_path);
        try testing.expect(spec.origin.len != 0);
        try testing.expectEqualStrings(spec.origin, expected.origin);
        try testing.expectEqual(@as(i32, 0), expected.status);
        try testing.expectEqual(@as(usize, 0), expected.stderr_hex.len);
        try testing.expectEqual(spec.effects.len, expected.effects.len);

        const pem = try Io.Dir.cwd().readFileAllocOptions(io, pem_path, alloc, .limited(64 * 1024), .@"1", null);
        defer alloc.free(pem);
        const got = try replay(alloc, name, pem);
        defer alloc.free(got);
        const want = try decodeHex(alloc, expected.stdout_hex);
        defer alloc.free(want);
        try testing.expectEqualStrings(want, got);
        std.debug.print("xsh-contract: case trust/{s} pass\n", .{name});
        replayed += 1;
    }
    try testing.expectEqual(cases.len, replayed);
}
