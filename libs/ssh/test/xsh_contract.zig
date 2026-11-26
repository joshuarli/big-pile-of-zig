//! Replay the recorded SSH contract cases against the shipped library.
//!
//! Cases live at tests/xsh-contract/ssh and were recorded by
//! scripts/xsh-oracle.sh at XSH 88c37ad. Each case names its origin and this
//! test checks the recorded status, output and that the Zig admission rules
//! reach the same decision.
const std = @import("std");
const ssh = @import("ssh");

const testing = std.testing;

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
    origin: []const u8,
    stdout: []const u8,
};

const cases = [_]Case{
    .{
        .name = "identity-options-are-explicit",
        .origin = "tests/xsh/ssh-connect.xsh::test_ssh_connect_requires_exactly_one_trust_and_identity",
        .stdout = "both-identities\nagent-without-identity\nno-identity\nkey-and-agent\n",
    },
    .{
        .name = "identity-path-admission",
        .origin = "src/modules/ssh.rs::config_from_options::identity_paths_are_explicit",
        .stdout = "key-path-required\nagent-path-required\n",
    },
    .{
        .name = "agent-identity-fingerprint",
        .origin = "src/modules/ssh.rs::config_from_options::agent_identity_requires_a_sha256_fingerprint",
        .stdout = "invalid fingerprint: fingerprint must start with SHA256:\n",
    },
};

fn readExpected(alloc: std.mem.Allocator, name: []const u8) !Expected {
    const path = try std.fmt.allocPrint(
        alloc,
        "tests/xsh-contract/ssh/{s}/expected.zon",
        .{name},
    );
    defer alloc.free(path);
    const source = try std.Io.Dir.cwd().readFileAllocOptions(
        testing.io,
        path,
        alloc,
        .limited(1024 * 1024),
        .@"1",
        0,
    );
    defer alloc.free(source);
    const terminated = try alloc.dupeSentinel(u8, source, 0);
    defer alloc.free(terminated);
    var diagnostics: std.zon.parse.Diagnostics = .{ .errors = &.{} };
    const parsed = try std.zon.parse.fromSlice(Expected, .{
        .gpa = alloc,
        .arena = alloc,
        .source = terminated,
        .diagnostics = &diagnostics,
    });
    return parsed;
}

fn decodeHex(alloc: std.mem.Allocator, hex: []const u8) ![]u8 {
    if (hex.len % 2 != 0) return error.OddHexLength;
    const out = try alloc.alloc(u8, hex.len / 2);
    _ = try std.fmt.hexToBytes(out, hex);
    return out;
}

test "recorded ssh cases load with their origin, status and output" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    for (cases) |wanted| {
        const observed = try readExpected(alloc, wanted.name);
        try testing.expectEqualStrings(wanted.origin, observed.origin);
        try testing.expectEqual(@as(i32, 0), observed.status);
        try testing.expectEqualStrings(
            wanted.stdout,
            try decodeHex(alloc, observed.stdout_hex),
        );
        try testing.expectEqual(@as(usize, 0), (try decodeHex(alloc, observed.stderr_hex)).len);
    }
}

test "Zig identity admission agrees with the recorded options cases" {
    const fp = "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA";
    try ssh.userauth.validateIdentity("key", null, null);
    try ssh.userauth.validateIdentity(null, "socket", fp);
    try testing.expectError(error.InvalidIdentity, ssh.userauth.validateIdentity("key", "socket", fp));
    try testing.expectError(error.MissingFingerprint, ssh.userauth.validateIdentity("key", "socket", null));
    try testing.expectError(error.MissingFingerprint, ssh.userauth.validateIdentity(null, "socket", null));
    try testing.expectError(error.InvalidIdentity, ssh.userauth.validateIdentity(null, null, null));
    try testing.expect(!ssh.userauth.validIdentityFingerprint("not-a-fingerprint"));
    try testing.expect(ssh.userauth.validIdentityFingerprint(fp));
}
