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
    status: i32 = 0,
    stdout: []const u8,
    stderr: []const u8 = "",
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
    .{
        .name = "known-hosts-entry-admission",
        .origin = "docs/ssh.md::Trust",
        .stdout =
            "wildcard accepted\n" ++
            "negation accepted\n" ++
            "port accepted\n" ++
            "revoked accepted\n" ++
            "hashed trust-material\n" ++
            "authority trust-material\n" ++
            "malformed trust-material\n" ++
            "empty accepted\n",
    },
    .{
        .name = "known-hosts-trust-required",
        .origin = "tests/xsh/ssh-connect.xsh::test_ssh_connect_requires_exactly_one_trust_and_identity",
        .stdout =
            "negation-only accepted\n" ++
            "empty-pattern trust-material\n" ++
            "unknown-marker trust-material\n" ++
            "type-mismatch trust-material\n" ++
            "revoked-list accepted\n" ++
            "no-trust options\n" ++
            "both-trust options\n",
    },
    .{
        .name = "explicit-fingerprint-admission",
        .origin = "docs/ssh.md::Trust",
        .stdout =
            "pin accepted\n" ++
            "pin trust-material\n" ++
            "pin trust-material\n" ++
            "pin trust-material\n",
    },
    .{
        .name = "exec-certainty-wire",
        .origin = "tests/xsh/ssh-connect.xsh::ssh_certainty_displays_as_its_wire_string",
        .stdout = "not-submitted\ncertainty not-submitted\n",
    },
    .{
        .name = "exec-certainty-accessor",
        .origin = "tests/xsh/ssh-connect.xsh::ssh_certainty_field_and_accessor_agree",
        .stdout = "agree\npure-not-submitted\n",
    },
    .{
        .name = "session-opaque-handle",
        .origin = "tests/xsh/ssh-session.xsh::ssh_session_cannot_be_built_from_a_record",
        .stdout = "",
    },
    .{
        .name = "exec-command-string-not-argv",
        .origin = "tests/xsh/ssh-exec.xsh::ssh_exec_reports_status_and_output",
        .stdout = "",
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
        try testing.expectEqual(wanted.status, observed.status);
        try testing.expectEqualStrings(
            wanted.stdout,
            try decodeHex(alloc, observed.stdout_hex),
        );
        try testing.expectEqualStrings(
            wanted.stderr,
            try decodeHex(alloc, observed.stderr_hex),
        );
        std.debug.print("xsh-contract: case ssh/{s} pass\n", .{wanted.name});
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

fn readInput(alloc: std.mem.Allocator, case_name: []const u8, file_name: []const u8) ![]u8 {
    const path = try std.fmt.allocPrint(
        alloc,
        "tests/xsh-contract/ssh/{s}/inputs/{s}",
        .{ case_name, file_name },
    );
    defer alloc.free(path);
    return std.Io.Dir.cwd().readFileAlloc(testing.io, path, alloc, .limited(1024 * 1024));
}

test "Zig known_hosts admission agrees with the recorded XSH entry cases" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const strict = ssh.xsh_trust;
    const admitted = [_][]const u8{ "wildcard", "negation", "port", "revoked", "empty" };
    for (admitted) |name| {
        const text = try readInput(alloc, "known-hosts-entry-admission", name);
        _ = try strict.KnownHosts.parse(text);
    }
    const refused = [_]struct { name: []const u8, expected: anyerror }{
        .{ .name = "hashed", .expected = error.HashedHost },
        .{ .name = "authority", .expected = error.CertificateAuthority },
        .{ .name = "malformed", .expected = error.MalformedBase64 },
    };
    for (refused) |case| {
        const text = try readInput(alloc, "known-hosts-entry-admission", case.name);
        try testing.expectError(case.expected, strict.KnownHosts.parse(text));
    }

    const negation_only = try readInput(alloc, "known-hosts-trust-required", "negation-only");
    const no_entry = try strict.KnownHosts.parse(negation_only);
    const listed_key =
        "AAAAC3NzaC1lZDI1NTE5AAAAIFzu4/7O/AmZcTgP0RyO7KzAKzQZc8nlc21X4pmVDd2y";
    var decoded: [1024]u8 = undefined;
    const blob_len = std.base64.standard.Decoder.calcSizeForSlice(listed_key) catch
        return error.MalformedBase64;
    try std.base64.standard.Decoder.decode(decoded[0..blob_len], listed_key);
    try testing.expectEqual(
        strict.Decision.unknown,
        try no_entry.judge("bad.example", 22, decoded[0..blob_len]),
    );

    const revoked_list = try readInput(alloc, "known-hosts-trust-required", "revoked-list");
    const revoked = try strict.KnownHosts.parse(revoked_list);
    try testing.expectEqual(
        strict.Decision.revoked,
        try revoked.judge("example.com", 22, decoded[0..blob_len]),
    );
}

test "Zig fingerprint admission agrees with the recorded XSH pin cases" {
    const strict = ssh.xsh_trust;
    const valid = "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA";
    try testing.expectEqualStrings(
        "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
        try strict.parsePin(valid),
    );
    const invalid = [_][]const u8{
        "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=",
        "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
        "not-a-fingerprint",
    };
    for (invalid) |pin| {
        try testing.expectError(error.InvalidFingerprint, strict.parsePin(pin));
    }
}

test "Zig certainty spelling agrees with the recorded XSH wire strings" {
    const certainty = ssh.exec.Certainty;
    try testing.expectEqualStrings("not-submitted", certainty.not_submitted.wireName());
    try testing.expectEqualStrings("submitted", certainty.submitted.wireName());

    var session = ssh.exec.Session.init(testing.allocator, 1024, ssh.exec.default_cleanup_ticks);
    defer session.deinit();
    try testing.expectEqual(certainty.not_submitted, session.certainty());
    try testing.expect(session.begin(.{ .command = "true" }) == null);
    try testing.expectEqual(certainty.not_submitted, session.certainty());
    const refused = session.noteFailure(error.Options);
    try testing.expectEqual(certainty.not_submitted, refused.certainty);
}

test "Zig one-command-per-session agrees with the recorded opaque session cases" {
    var session = ssh.exec.Session.init(testing.allocator, 1024, ssh.exec.default_cleanup_ticks);
    defer session.deinit();
    try testing.expect(session.begin(.{ .command = "printf hello" }) == null);
    try testing.expectEqual(error.Busy, session.begin(.{ .command = "true" }).?.kind);
    try testing.expectEqual(@as(u64, 1), session.submissionCount());
    session.markFramed();
    session.noteTerminal(.{ .status = 0 });
    try testing.expect(session.usable());
}

test "Zig command admission agrees with the recorded exec call shape" {
    try testing.expect(ssh.exec.validateRequest(.{ .command = "printf 'hello'" }));
    try testing.expect(!ssh.exec.validateRequest(.{ .command = "printf a\x00b" }));
    var session = ssh.exec.Session.init(testing.allocator, 1024, ssh.exec.default_cleanup_ticks);
    defer session.deinit();
    try testing.expectEqual(error.Options, session.begin(.{ .command = "printf a\x00b" }).?.kind);
    try testing.expectEqual(@as(u64, 0), session.submissionCount());
}
