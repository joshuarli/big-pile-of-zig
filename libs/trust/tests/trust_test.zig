//! Trust behavior tests: strict root loading, SPKI blocking, root selection
//! and the deterministic root-change admission rule.

const std = @import("std");
const trust = @import("trust");
const testing = std.testing;
const Io = std.Io;

const root_pem_path = "tests/xsh-contract/trust/validate-root-bundle-accepts-valid-pem/inputs/root-a.pem";
const root_a_spki = "5d48100876f8b3a852d84dfc058145240fc85e2493b964a9baa51f2e9df3c50f";

const Fixture = struct {
    alloc: std.mem.Allocator,
    tmp: std.testing.TmpDir,
    root: []u8,
    ca: []u8,
    policy: []u8,

    fn init(alloc: std.mem.Allocator) !Fixture {
        const tmp = testing.tmpDir(.{});
        const rel = try std.fs.path.join(alloc, &.{ ".zig-cache", "tmp", &tmp.sub_path });
        defer alloc.free(rel);
        const resolved = try Io.Dir.cwd().realPathFileAlloc(testing.io, rel, alloc);
        defer alloc.free(resolved.ptr[0 .. resolved.len + 1]);
        const abs = try alloc.dupe(u8, resolved);
        return .{
            .alloc = alloc,
            .tmp = tmp,
            .root = abs,
            .ca = try std.fs.path.join(alloc, &.{ abs, "ca.pem" }),
            .policy = try std.fs.path.join(alloc, &.{ abs, "policy" }),
        };
    }

    fn deinit(fixture: *Fixture) void {
        fixture.alloc.free(fixture.root);
        fixture.alloc.free(fixture.ca);
        fixture.alloc.free(fixture.policy);
        fixture.tmp.cleanup();
    }

    fn write(fixture: Fixture, path: []const u8, bytes: []const u8) !void {
        _ = fixture;
        try Io.Dir.cwd().writeFile(testing.io, .{ .sub_path = path, .data = bytes });
    }
};

fn rootPem(alloc: std.mem.Allocator) ![]u8 {
    return Io.Dir.cwd().readFileAllocOptions(
        testing.io,
        root_pem_path,
        alloc,
        .limited(64 * 1024),
        .@"1",
        null,
    );
}

fn hex32(alloc: std.mem.Allocator, digest: *const trust.spki.Digest) ![]u8 {
    const out = try alloc.alloc(u8, 64);
    const digits = "0123456789abcdef";
    for (digest, 0..) |byte, i| {
        out[i * 2] = digits[byte >> 4];
        out[i * 2 + 1] = digits[byte & 0xf];
    }
    return out;
}

fn policyText(alloc: std.mem.Allocator, generation: u64, blocked: []const []const u8) ![]u8 {
    var text: std.ArrayList(u8) = .empty;
    errdefer text.deinit(alloc);
    const header = try std.fmt.allocPrint(alloc, "laputa-trust-policy-v1\ngeneration {d}\n", .{generation});
    defer alloc.free(header);
    try text.appendSlice(alloc, header);
    for (blocked) |digest| {
        const line = try std.fmt.allocPrint(alloc, "blocked-spki-sha256 {s}\n", .{digest});
        defer alloc.free(line);
        try text.appendSlice(alloc, line);
    }
    return text.toOwnedSlice(alloc);
}

test "SPKI framing matches the OpenSSL-recorded root-a identity" {
    const pem = try rootPem(testing.allocator);
    defer testing.allocator.free(pem);
    const certificates = try trust.bundle.parse(testing.allocator, pem);
    defer trust.bundle.deinit(testing.allocator, certificates);
    try testing.expectEqual(@as(usize, 1), certificates.len);
    const recorded = try hex32(testing.allocator, &certificates[0].key);
    defer testing.allocator.free(recorded);
    try testing.expectEqualStrings(root_a_spki, recorded);

    var header: [6]u8 = undefined;
    try testing.expectEqualSlices(u8, &.{ 0x30, 0x00 }, try trust.spki.sequenceHeader(&header, 0));
    try testing.expectEqualSlices(u8, &.{ 0x30, 0x7f }, try trust.spki.sequenceHeader(&header, 127));
    try testing.expectEqualSlices(u8, &.{ 0x30, 0x81, 128 }, try trust.spki.sequenceHeader(&header, 128));
    try testing.expectEqualSlices(u8, &.{ 0x30, 0x81, 255 }, try trust.spki.sequenceHeader(&header, 255));
    try testing.expectEqualSlices(u8, &.{ 0x30, 0x82, 1, 0 }, try trust.spki.sequenceHeader(&header, 256));
    try testing.expectError(error.MalformedCertificate, trust.spki.digest(&.{ 0x30, 0x03, 0x02, 0x01, 0x00 }));
}

test "trust policy rejects noncanonical and duplicate records" {
    const valid = "laputa-trust-policy-v1\ngeneration 1\nblocked-spki-sha256 " ++ root_a_spki ++ "\n";
    const parsed = try trust.policy.parse(testing.allocator, valid);
    defer testing.allocator.free(parsed.blocked);
    try testing.expectEqual(@as(u64, 1), parsed.generation);
    try testing.expectEqual(@as(usize, 1), parsed.blocked.len);

    for ([_][]const u8{
        "",
        "laputa-trust-policy-v2\ngeneration 1\n",
        "laputa-trust-policy-v1\ngeneration 0\n",
        "laputa-trust-policy-v1\ngeneration 01\n",
        "laputa-trust-policy-v1\ngeneration 1",
        "laputa-trust-policy-v1\ngeneration 1\nunknown field\n",
        "laputa-trust-policy-v1\ngeneration 1\nblocked-spki-sha256 aa\n",
        "laputa-trust-policy-v1\ngeneration 1\n\n",
        "laputa-trust-policy-v1\ngeneration 1\r\n",
        "laputa-trust-policy-v1\ngeneration 1\nblocked-spki-sha256 " ++ root_a_spki ++ "\nblocked-spki-sha256 " ++ root_a_spki ++ "\n",
    }) |bad| {
        _ = trust.policy.parse(testing.allocator, bad) catch |err| {
            try testing.expect(err != error.OutOfMemory);
            continue;
        };
        return error.InvalidPolicyWasAccepted;
    }
}

test "a blocked SPKI is refused on the chain and removes the configured anchor" {
    const alloc = testing.allocator;
    const pem = try rootPem(alloc);
    defer alloc.free(pem);
    const certificates = try trust.bundle.parse(alloc, pem);
    defer trust.bundle.deinit(alloc, certificates);
    const der = certificates[0].der;

    var fixture = try Fixture.init(alloc);
    defer fixture.deinit();
    try fixture.write(fixture.ca, pem);
    const blocked = try policyText(alloc, 1, &.{root_a_spki});
    defer alloc.free(blocked);
    try fixture.write(fixture.policy, blocked);

    var guard = try trust.Guard.init(alloc, testing.io, .{
        .policy_file = fixture.policy,
        .roots = .{ .custom = fixture.ca },
    });
    defer guard.deinit();
    const admission = try guard.admit();
    try testing.expectError(error.BlockedSpki, admission.checkChain(der, &.{}, true));
    try testing.expectError(error.BlockedSpki, admission.checkChain(der, &.{der}, true));
    try testing.expectError(error.VerificationDisabledWithPolicy, admission.checkChain(der, &.{}, false));

    // A blocked anchor is not loaded as a root; the guard refuses to supply
    // an empty trust store.
    try testing.expectError(error.NoRoots, guard.roots(alloc));

    const open = try policyText(alloc, 2, &.{});
    defer alloc.free(open);
    var open_fixture = try Fixture.init(alloc);
    defer open_fixture.deinit();
    try open_fixture.write(open_fixture.ca, pem);
    try open_fixture.write(open_fixture.policy, open);
    var open_guard = try trust.Guard.init(alloc, testing.io, .{
        .policy_file = open_fixture.policy,
        .roots = .{ .custom = open_fixture.ca },
    });
    defer open_guard.deinit();
    const open_admission = try open_guard.admit();
    try open_admission.checkChain(der, &.{der}, true);
    const roots = try open_guard.roots(alloc);
    defer {
        for (roots) |root| alloc.free(root);
        alloc.free(roots);
    }
    try testing.expectEqual(@as(usize, 1), roots.len);
}

test "a root-file change rejects the next admission while an admitted transfer finishes" {
    const alloc = testing.allocator;
    const pem = try rootPem(alloc);
    defer alloc.free(pem);
    const certificates = try trust.bundle.parse(alloc, pem);
    defer trust.bundle.deinit(alloc, certificates);
    const der = certificates[0].der;

    var fixture = try Fixture.init(alloc);
    defer fixture.deinit();
    try fixture.write(fixture.ca, pem);
    const initial_policy = try policyText(alloc, 1, &.{});
    defer alloc.free(initial_policy);
    try fixture.write(fixture.policy, initial_policy);

    var guard = try trust.Guard.init(alloc, testing.io, .{
        .policy_file = fixture.policy,
        .roots = .{ .custom = fixture.ca },
    });
    defer guard.deinit();

    // One operation is admitted and completes its handshake before the root
    // file changes. A second operation is still waiting to be admitted.
    const admitted = try guard.admit();
    try admitted.checkChain(der, &.{}, true);
    try admitted.finishHandshake();

    const changed = try std.mem.concat(alloc, u8, &.{ pem, "\n" });
    defer alloc.free(changed);
    try fixture.write(fixture.ca, changed);
    try testing.expectError(error.RootsChanged, guard.admit());
    try testing.expectError(error.RootsChanged, guard.check());

    // The transfer admitted earlier owns its capability and completes.
    admitted.complete();

    // Restoring the old bytes cannot revive the invalidated client.
    try fixture.write(fixture.ca, pem);
    try testing.expectError(error.RootsChanged, guard.check());

    // A client created after the change loads the current roots and admits.
    var refreshed = try trust.Guard.init(alloc, testing.io, .{
        .policy_file = fixture.policy,
        .roots = .{ .custom = fixture.ca },
    });
    defer refreshed.deinit();
    const refreshed_admission = try refreshed.admit();
    try refreshed_admission.checkChain(der, &.{}, true);
}

test "a policy change invalidates the next admission but not an admitted transfer" {
    const alloc = testing.allocator;
    const pem = try rootPem(alloc);
    defer alloc.free(pem);

    var fixture = try Fixture.init(alloc);
    defer fixture.deinit();
    try fixture.write(fixture.ca, pem);
    const first = try policyText(alloc, 1, &.{});
    defer alloc.free(first);
    try fixture.write(fixture.policy, first);

    var guard = try trust.Guard.init(alloc, testing.io, .{
        .policy_file = fixture.policy,
        .roots = .{ .custom = fixture.ca },
    });
    defer guard.deinit();
    const admitted = try guard.admit();

    const second = try policyText(alloc, 2, &.{});
    defer alloc.free(second);
    try fixture.write(fixture.policy, second);
    try testing.expectError(error.RootsChanged, guard.admit());
    admitted.complete();
}

test "root selection honors the explicit file and sorts certificate directories" {
    const alloc = testing.allocator;
    var fixture = try Fixture.init(alloc);
    defer fixture.deinit();
    const pem = try rootPem(alloc);
    defer alloc.free(pem);
    try fixture.write(fixture.ca, pem);
    const dir = try std.fs.path.join(alloc, &.{ fixture.root, "certs" });
    defer alloc.free(dir);
    try Io.Dir.cwd().createDirPath(testing.io, dir);
    const b_path = try std.fs.path.join(alloc, &.{ dir, "b.pem" });
    defer alloc.free(b_path);
    const a_path = try std.fs.path.join(alloc, &.{ dir, "a.pem" });
    defer alloc.free(a_path);
    try fixture.write(b_path, pem);
    try fixture.write(a_path, pem);

    const selected = try trust.selectRootFiles(testing.io, alloc, .{
        .cert_file = fixture.ca,
        .cert_dir = dir,
    });
    defer {
        for (selected) |path| alloc.free(path);
        alloc.free(selected);
    }
    try testing.expectEqual(@as(usize, 3), selected.len);
    try testing.expectEqualStrings(fixture.ca, selected[0]);
    const first = try std.fs.path.join(alloc, &.{ dir, "a.pem" });
    defer alloc.free(first);
    const second = try std.fs.path.join(alloc, &.{ dir, "b.pem" });
    defer alloc.free(second);
    try testing.expectEqualStrings(first, selected[1]);
    try testing.expectEqualStrings(second, selected[2]);
    if (@import("builtin").os.tag == .linux) {
        try testing.expectEqualStrings(
            "/etc/ssl/certs/ca-certificates.crt",
            trust.system_files[0],
        );
    }
}

test "a dangling policy link and a malformed root bundle fail before admission" {
    const alloc = testing.allocator;
    const pem = try rootPem(alloc);
    defer alloc.free(pem);

    var fixture = try Fixture.init(alloc);
    defer fixture.deinit();
    try Io.Dir.cwd().symLink(testing.io, "missing-policy", fixture.policy, .{});
    var linked = try trust.Guard.init(alloc, testing.io, .{ .policy_file = fixture.policy });
    defer linked.deinit();
    try testing.expectError(error.DanglingPolicySymlink, linked.check());

    var malformed = try Fixture.init(alloc);
    defer malformed.deinit();
    try malformed.write(malformed.ca, "invalid PEM");
    var guard = try trust.Guard.init(alloc, testing.io, .{
        .policy_file = malformed.policy,
        .roots = .{ .system = .{ .file = malformed.ca } },
    });
    defer guard.deinit();
    try testing.expectError(error.EmptyBundle, guard.check());
}

const RejectionCase = struct { name: []const u8, pem: []const u8, message: ?[]const u8 };

fn expectRejection(case: RejectionCase) !void {
    var message: std.Io.Writer.Allocating = .init(testing.allocator);
    defer message.deinit();
    if (try trust.bundle.check(testing.allocator, case.pem)) |rejection| try rejection.format(&message.writer);
    const actual: ?[]const u8 = if (message.written().len == 0) null else message.written();
    if (case.message) |expected| {
        testing.expectEqualStrings(expected, actual orelse "accepted") catch |err| {
            std.debug.print("case {s}\n", .{case.name});
            return err;
        };
    } else if (actual) |text| {
        std.debug.print("case {s} was rejected: {s}\n", .{ case.name, text });
        return error.TestUnexpectedResult;
    }
}

// Messages recorded from Rust XSH 2c92eebef net.validate_root_bundle
// (apps/zxsh/parity/cases/bpoz239/root-bundle-structure.xsh).
test "check reports XSH's message for each malformed bundle" {
    const cases = [_]RejectionCase{
        .{ .name = "crlf", .pem = "-----BEGIN CERTIFICATE-----\r\nMIIBiTCCAS+gAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\r\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\r\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\r\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\r\n9IOJ48a47y/CETqeHPm1jqaFo2MwYTAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\r\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/\r\nBAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSAAwRQIgdKlanzXx\r\nwTyOI1EX6qrW7L/SbQFbLo/bjxfrkMjLUS8CIQD4LQ8LDeEzq1LSK49qc8Uy/n0a\r\nxAPXzKgnnPJo3S06Qg==\r\n-----END CERTIFICATE-----\r\n", .message = null },
        .{ .name = "crlf_text", .pem = "Title\r\n-----BEGIN CERTIFICATE-----\r\nMIIBiTCCAS+gAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\r\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\r\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\r\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\r\n9IOJ48a47y/CETqeHPm1jqaFo2MwYTAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\r\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/\r\nBAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSAAwRQIgdKlanzXx\r\nwTyOI1EX6qrW7L/SbQFbLo/bjxfrkMjLUS8CIQD4LQ8LDeEzq1LSK49qc8Uy/n0a\r\nxAPXzKgnnPJo3S06Qg==\r\n-----END CERTIFICATE-----\r\n\r\n# tail\r\n", .message = null },
        .{ .name = "unicode_text", .pem = "Autoridad de Certificaci\xc3\xb3n\n-----BEGIN CERTIFICATE-----\nMIIBiTCCAS+gAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\n9IOJ48a47y/CETqeHPm1jqaFo2MwYTAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/\nBAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSAAwRQIgdKlanzXx\nwTyOI1EX6qrW7L/SbQFbLo/bjxfrkMjLUS8CIQD4LQ8LDeEzq1LSK49qc8Uy/n0a\nxAPXzKgnnPJo3S06Qg==\n-----END CERTIFICATE-----\n", .message = null },
        .{ .name = "begin_trailing_tab", .pem = "-----BEGIN CERTIFICATE-----\t\nMIIBiTCCAS+gAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\n9IOJ48a47y/CETqeHPm1jqaFo2MwYTAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/\nBAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSAAwRQIgdKlanzXx\nwTyOI1EX6qrW7L/SbQFbLo/bjxfrkMjLUS8CIQD4LQ8LDeEzq1LSK49qc8Uy/n0a\nxAPXzKgnnPJo3S06Qg==\n-----END CERTIFICATE-----\n", .message = "invalid certificate PEM: IllegalSectionStart { line: [45, 45, 45, 45, 45, 66, 69, 71, 73, 78, 32, 67, 69, 82, 84, 73, 70, 73, 67, 65, 84, 69, 45, 45, 45, 45, 45, 9] }" },
        .{ .name = "begin_trailing_space", .pem = "-----BEGIN CERTIFICATE-----  \nMIIBiTCCAS+gAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\n9IOJ48a47y/CETqeHPm1jqaFo2MwYTAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/\nBAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSAAwRQIgdKlanzXx\nwTyOI1EX6qrW7L/SbQFbLo/bjxfrkMjLUS8CIQD4LQ8LDeEzq1LSK49qc8Uy/n0a\nxAPXzKgnnPJo3S06Qg==\n-----END CERTIFICATE-----\n", .message = null },
        .{ .name = "end_leading_space", .pem = "-----BEGIN CERTIFICATE-----\nMIIBiTCCAS+gAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\n9IOJ48a47y/CETqeHPm1jqaFo2MwYTAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/\nBAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSAAwRQIgdKlanzXx\nwTyOI1EX6qrW7L/SbQFbLo/bjxfrkMjLUS8CIQD4LQ8LDeEzq1LSK49qc8Uy/n0a\nxAPXzKgnnPJo3S06Qg==\n  -----END CERTIFICATE-----\n", .message = "invalid certificate PEM: MissingSectionEnd { end_marker: [67, 69, 82, 84, 73, 70, 73, 67, 65, 84, 69] }" },
        .{ .name = "end_trailing_space", .pem = "-----BEGIN CERTIFICATE-----\nMIIBiTCCAS+gAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\n9IOJ48a47y/CETqeHPm1jqaFo2MwYTAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/\nBAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSAAwRQIgdKlanzXx\nwTyOI1EX6qrW7L/SbQFbLo/bjxfrkMjLUS8CIQD4LQ8LDeEzq1LSK49qc8Uy/n0a\nxAPXzKgnnPJo3S06Qg==\n-----END CERTIFICATE-----   \n", .message = null },
        .{ .name = "body_cr_end", .pem = "-----BEGIN CERTIFICATE-----\nMIIBiTCCAS+gAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\n9IOJ48a47y/CETqeHPm1jqaFo2MwYTAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/\nBAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSAAwRQIgdKlanzXx\nwTyOI1EX6qrW7L/SbQFbLo/bjxfrkMjLUS8CIQD4LQ8LDeEzq1LSK49qc8Uy/n0a\nxAPXzKgnnPJo3S06Qg==\r-----END CERTIFICATE-----\n-----END CERTIFICATE-----\n", .message = "unexpected data after certificate PEM section" },
        .{ .name = "body_cr_unknown", .pem = "-----BEGIN CERTIFICATE-----\nX\r-----BEGIN FOO-----\rYY\r-----END FOO-----\n-----END CERTIFICATE-----\n", .message = "missing certificate PEM section" },
        .{ .name = "body_cr_ech", .pem = "-----BEGIN CERTIFICATE-----\nX\r-----BEGIN ECHCONFIG-----\rAAA\r-----END ECHCONFIG-----\n-----END CERTIFICATE-----\n", .message = "missing certificate PEM section" },
        .{ .name = "body_cr_private", .pem = "-----BEGIN CERTIFICATE-----\nX\r-----BEGIN PRIVATE KEY-----\rAAA\r-----END PRIVATE KEY-----\n-----END CERTIFICATE-----\n", .message = "unexpected data after certificate PEM section" },
        .{ .name = "body_cr_switch", .pem = "-----BEGIN CERTIFICATE-----\nAAAA\r-----BEGIN PRIVATE KEY-----\n-----END CERTIFICATE-----\n", .message = "invalid certificate PEM: MissingSectionEnd { end_marker: [80, 82, 73, 86, 65, 84, 69, 32, 75, 69, 89] }" },
        .{ .name = "premature_padding", .pem = "-----BEGIN CERTIFICATE-----\nAA==AAAA\n-----END CERTIFICATE-----\n", .message = "invalid certificate PEM: Base64Decode(\"PrematurePadding\")" },
        .{ .name = "trailing_padding", .pem = "-----BEGIN CERTIFICATE-----\nAAAAA\n-----END CERTIFICATE-----\n", .message = "invalid certificate PEM: Base64Decode(\"InvalidTrailingPadding\")" },
        .{ .name = "pad_one", .pem = "-----BEGIN CERTIFICATE-----\nAAA=\n-----END CERTIFICATE-----\n", .message = "invalid certificate DER: invalid peer certificate: BadEncoding" },
        .{ .name = "pad_three", .pem = "-----BEGIN CERTIFICATE-----\nA===\n-----END CERTIFICATE-----\n", .message = "invalid certificate PEM: Base64Decode(\"InvalidTrailingPadding\")" },
        .{ .name = "eight_then_pad", .pem = "-----BEGIN CERTIFICATE-----\nAAAAAAAA=\n-----END CERTIFICATE-----\n", .message = "invalid certificate PEM: Base64Decode(\"InvalidTrailingPadding\")" },
        .{ .name = "empty_body", .pem = "-----BEGIN CERTIFICATE-----\n-----END CERTIFICATE-----\n", .message = "invalid certificate DER: invalid peer certificate: BadEncoding" },
        .{ .name = "whitespace_body", .pem = "-----BEGIN CERTIFICATE-----\n \t\x0b\x0c\n-----END CERTIFICATE-----\n", .message = "invalid certificate DER: invalid peer certificate: BadEncoding" },
        .{ .name = "vertical_tab_text", .pem = "note\x0bmore\n-----BEGIN CERTIFICATE-----\nMIIBiTCCAS+gAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\n9IOJ48a47y/CETqeHPm1jqaFo2MwYTAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/\nBAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSAAwRQIgdKlanzXx\nwTyOI1EX6qrW7L/SbQFbLo/bjxfrkMjLUS8CIQD4LQ8LDeEzq1LSK49qc8Uy/n0a\nxAPXzKgnnPJo3S06Qg==\n-----END CERTIFICATE-----\n", .message = "root bundle explanatory text contains control characters" },
        .{ .name = "c1_text", .pem = "note\xc2\x85\n-----BEGIN CERTIFICATE-----\nMIIBiTCCAS+gAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\n9IOJ48a47y/CETqeHPm1jqaFo2MwYTAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/\nBAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSAAwRQIgdKlanzXx\nwTyOI1EX6qrW7L/SbQFbLo/bjxfrkMjLUS8CIQD4LQ8LDeEzq1LSK49qc8Uy/n0a\nxAPXzKgnnPJo3S06Qg==\n-----END CERTIFICATE-----\n", .message = "root bundle explanatory text contains control characters" },
        .{ .name = "del_text", .pem = "note\x7f\n-----BEGIN CERTIFICATE-----\nMIIBiTCCAS+gAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\n9IOJ48a47y/CETqeHPm1jqaFo2MwYTAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/\nBAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSAAwRQIgdKlanzXx\nwTyOI1EX6qrW7L/SbQFbLo/bjxfrkMjLUS8CIQD4LQ8LDeEzq1LSK49qc8Uy/n0a\nxAPXzKgnnPJo3S06Qg==\n-----END CERTIFICATE-----\n", .message = "root bundle explanatory text contains control characters" },
        .{ .name = "tab_text", .pem = "a\tb\n-----BEGIN CERTIFICATE-----\nMIIBiTCCAS+gAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\n9IOJ48a47y/CETqeHPm1jqaFo2MwYTAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/\nBAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSAAwRQIgdKlanzXx\nwTyOI1EX6qrW7L/SbQFbLo/bjxfrkMjLUS8CIQD4LQ8LDeEzq1LSK49qc8Uy/n0a\nxAPXzKgnnPJo3S06Qg==\n-----END CERTIFICATE-----\n", .message = null },
        .{ .name = "dash_end_text", .pem = "a-b END \n-----BEGIN CERTIFICATE-----\nMIIBiTCCAS+gAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\n9IOJ48a47y/CETqeHPm1jqaFo2MwYTAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/\nBAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSAAwRQIgdKlanzXx\nwTyOI1EX6qrW7L/SbQFbLo/bjxfrkMjLUS8CIQD4LQ8LDeEzq1LSK49qc8Uy/n0a\nxAPXzKgnnPJo3S06Qg==\n-----END CERTIFICATE-----\n", .message = null },
        .{ .name = "end_word_text", .pem = "END of list\n-----BEGIN CERTIFICATE-----\nMIIBiTCCAS+gAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\n9IOJ48a47y/CETqeHPm1jqaFo2MwYTAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/\nBAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSAAwRQIgdKlanzXx\nwTyOI1EX6qrW7L/SbQFbLo/bjxfrkMjLUS8CIQD4LQ8LDeEzq1LSK49qc8Uy/n0a\nxAPXzKgnnPJo3S06Qg==\n-----END CERTIFICATE-----\n", .message = "unexpected or malformed PEM marker outside certificate section" },
        .{ .name = "begin_word_text", .pem = "x BEGIN y-z\n-----BEGIN CERTIFICATE-----\nMIIBiTCCAS+gAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\n9IOJ48a47y/CETqeHPm1jqaFo2MwYTAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/\nBAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSAAwRQIgdKlanzXx\nwTyOI1EX6qrW7L/SbQFbLo/bjxfrkMjLUS8CIQD4LQ8LDeEzq1LSK49qc8Uy/n0a\nxAPXzKgnnPJo3S06Qg==\n-----END CERTIFICATE-----\n", .message = "unexpected or malformed PEM marker outside certificate section" },
        .{ .name = "five_dashes_text", .pem = "x -----\n-----BEGIN CERTIFICATE-----\nMIIBiTCCAS+gAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\n9IOJ48a47y/CETqeHPm1jqaFo2MwYTAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/\nBAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSAAwRQIgdKlanzXx\nwTyOI1EX6qrW7L/SbQFbLo/bjxfrkMjLUS8CIQD4LQ8LDeEzq1LSK49qc8Uy/n0a\nxAPXzKgnnPJo3S06Qg==\n-----END CERTIFICATE-----\n", .message = "unexpected or malformed PEM marker outside certificate section" },
        .{ .name = "nul_text", .pem = "a\x00b\n-----BEGIN CERTIFICATE-----\nMIIBiTCCAS+gAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\n9IOJ48a47y/CETqeHPm1jqaFo2MwYTAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/\nBAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSAAwRQIgdKlanzXx\nwTyOI1EX6qrW7L/SbQFbLo/bjxfrkMjLUS8CIQD4LQ8LDeEzq1LSK49qc8Uy/n0a\nxAPXzKgnnPJo3S06Qg==\n-----END CERTIFICATE-----\n", .message = "root bundle explanatory text contains control characters" },
        .{ .name = "valid_then_bad", .pem = "-----BEGIN CERTIFICATE-----\nMIIBiTCCAS+gAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\n9IOJ48a47y/CETqeHPm1jqaFo2MwYTAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/\nBAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSAAwRQIgdKlanzXx\nwTyOI1EX6qrW7L/SbQFbLo/bjxfrkMjLUS8CIQD4LQ8LDeEzq1LSK49qc8Uy/n0a\nxAPXzKgnnPJo3S06Qg==\n-----END CERTIFICATE-----\n-----BEGIN CERTIFICATE-----\n-----END CERTIFICATE-----\n", .message = "invalid certificate DER: invalid peer certificate: BadEncoding" },
        .{ .name = "valid_then_text_bad", .pem = "-----BEGIN CERTIFICATE-----\nMIIBiTCCAS+gAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\n9IOJ48a47y/CETqeHPm1jqaFo2MwYTAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/\nBAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSAAwRQIgdKlanzXx\nwTyOI1EX6qrW7L/SbQFbLo/bjxfrkMjLUS8CIQD4LQ8LDeEzq1LSK49qc8Uy/n0a\nxAPXzKgnnPJo3S06Qg==\n-----END CERTIFICATE-----\n\xff\n", .message = "root bundle explanatory text must be UTF-8" },
        .{ .name = "nested_begin", .pem = "-----BEGIN CERTIFICATE-----\n-----BEGIN CERTIFICATE-----\nMIIBiTCCAS+gAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\n9IOJ48a47y/CETqeHPm1jqaFo2MwYTAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/\nBAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSAAwRQIgdKlanzXx\nwTyOI1EX6qrW7L/SbQFbLo/bjxfrkMjLUS8CIQD4LQ8LDeEzq1LSK49qc8Uy/n0a\nxAPXzKgnnPJo3S06Qg==\n-----END CERTIFICATE-----\n", .message = "unexpected PEM marker inside certificate section" },
        .{ .name = "only_text", .pem = "hello\nworld\n", .message = "root bundle contains no certificates" },
        .{ .name = "spaces_only", .pem = "   \n\t\n", .message = "root bundle contains no certificates" },
        .{ .name = "no_newline_end", .pem = "-----BEGIN CERTIFICATE-----\nMIIBiTCCAS+gAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\n9IOJ48a47y/CETqeHPm1jqaFo2MwYTAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/\nBAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSAAwRQIgdKlanzXx\nwTyOI1EX6qrW7L/SbQFbLo/bjxfrkMjLUS8CIQD4LQ8LDeEzq1LSK49qc8Uy/n0a\nxAPXzKgnnPJo3S06Qg==\n-----END CERTIFICATE-----", .message = null },
        .{ .name = "body_marker_inside", .pem = "-----BEGIN CERTIFICATE-----\nMIIBiTCCAS+gAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\n9IOJ48a47y/CETqeHPm1jqaFo2MwYTAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/\nBAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSAAwRQIgdKlanzXx\nwTyOI1EX6qrW7L/SbQFbLo/bjxfrkMjLUS8CIQD4LQ8LDeEzq1LSK49qc8Uy/n0a\nxAPXzKgnnPJo3S06Qg==\n  -----BEGIN X-----\n-----END CERTIFICATE-----\n", .message = "unexpected PEM marker inside certificate section" },
        .{ .name = "cr_only_lines", .pem = "-----BEGIN CERTIFICATE-----\rMIIBiTCCAS+gAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\rETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\rNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\rAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\r9IOJ48a47y/CETqeHPm1jqaFo2MwYTAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\rZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/\rBAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSAAwRQIgdKlanzXx\rwTyOI1EX6qrW7L/SbQFbLo/bjxfrkMjLUS8CIQD4LQ8LDeEzq1LSK49qc8Uy/n0a\rxAPXzKgnnPJo3S06Qg==\r-----END CERTIFICATE-----\r", .message = "unexpected or malformed PEM marker outside certificate section" },
    };
    for (cases) |case| try expectRejection(case);
}

// Trust-anchor verdicts recorded from Rust XSH 2c92eebef
// (apps/zxsh/parity/cases/bpoz239/root-bundle-der.xsh).
test "check classifies certificate DER as rustls RootCertStore::add does" {
    const cases = [_]RejectionCase{
        .{ .name = "same", .pem = "-----BEGIN CERTIFICATE-----\nMIIBiTCCAS+gAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\n9IOJ48a47y/CETqeHPm1jqaFo2MwYTAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/\nBAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSAAwRQIgdKlanzXx\nwTyOI1EX6qrW7L/SbQFbLo/bjxfrkMjLUS8CIQD4LQ8LDeEzq1LSK49qc8Uy/n0a\nxAPXzKgnnPJo3S06Qg==\n-----END CERTIFICATE-----\n", .message = null },
        .{ .name = "sig_mismatch", .pem = "-----BEGIN CERTIFICATE-----\nMIIBiTCCAS+gAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\n9IOJ48a47y/CETqeHPm1jqaFo2MwYTAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/\nBAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwMDSAAwRQIgdKlanzXx\nwTyOI1EX6qrW7L/SbQFbLo/bjxfrkMjLUS8CIQD4LQ8LDeEzq1LSK49qc8Uy/n0a\nxAPXzKgnnPJo3S06Qg==\n-----END CERTIFICATE-----\n", .message = "invalid certificate DER: invalid peer certificate: Other(OtherError(SignatureAlgorithmMismatch))" },
        .{ .name = "dup_ext", .pem = "-----BEGIN CERTIFICATE-----\nMIIBmjCCAUCgAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\n9IOJ48a47y/CETqeHPm1jqaFo3QwcjAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/\nBAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwDwYDVR0TAQH/BAUwAwEB/zAKBggqhkjO\nPQQDAgNIADBFAiB0qVqfNfHBPI4jURfqqtbsv9JtAVsuj9uPF+uQyMtRLwIhAPgt\nDwsN4TOrUtIrj2pzxTL+fRrEA9fMqCec8mjdLTpC\n-----END CERTIFICATE-----\n", .message = "invalid certificate DER: invalid peer certificate: Other(OtherError(ExtensionValueInvalid))" },
        .{ .name = "no_ca", .pem = "-----BEGIN CERTIFICATE-----\nMIIBeDCCAR6gAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\n9IOJ48a47y/CETqeHPm1jqaFo1IwUDAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDgYDVR0PAQH/\nBAQDAgEGMAoGCCqGSM49BAMCA0gAMEUCIHSpWp818cE8jiNRF+qq1uy/0m0BWy6P\n248X65DIy1EvAiEA+C0PCw3hM6tS0iuPanPFMv59GsQD18yoJ5zyaN0tOkI=\n-----END CERTIFICATE-----\n", .message = null },
        .{ .name = "v1", .pem = "-----BEGIN CERTIFICATE-----\nMIIBHjCBxQIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIwETEPMA0G\nA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0NDIyWjAR\nMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAARcP2Uy\nLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH9IOJ48a4\n7y/CETqeHPm1jqaFMAoGCCqGSM49BAMCA0gAMEUCIHSpWp818cE8jiNRF+qq1uy/\n0m0BWy6P248X65DIy1EvAiEA+C0PCw3hM6tS0iuPanPFMv59GsQD18yoJ5zyaN0t\nOkI=\n-----END CERTIFICATE-----\n", .message = null },
        .{ .name = "trailing", .pem = "-----BEGIN CERTIFICATE-----\nMIIBiTCCAS+gAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\n9IOJ48a47y/CETqeHPm1jqaFo2MwYTAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/\nBAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSAAwRQIgdKlanzXx\nwTyOI1EX6qrW7L/SbQFbLo/bjxfrkMjLUS8CIQD4LQ8LDeEzq1LSK49qc8Uy/n0a\nxAPXzKgnnPJo3S06QgA=\n-----END CERTIFICATE-----\n", .message = "invalid certificate DER: invalid peer certificate: BadEncoding" },
        .{ .name = "unknown_critical", .pem = "-----BEGIN CERTIFICATE-----\nMIIBlzCCAT2gAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\n9IOJ48a47y/CETqeHPm1jqaFo3EwbzAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/\nBAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwDAYDKgMEAQH/BAIBAjAKBggqhkjOPQQD\nAgNIADBFAiB0qVqfNfHBPI4jURfqqtbsv9JtAVsuj9uPF+uQyMtRLwIhAPgtDwsN\n4TOrUtIrj2pzxTL+fRrEA9fMqCec8mjdLTpC\n-----END CERTIFICATE-----\n", .message = null },
        .{ .name = "bc_not_seq", .pem = "-----BEGIN CERTIFICATE-----\nMIIBhDCCASqgAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\n9IOJ48a47y/CETqeHPm1jqaFo14wXDAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwCgYDVR0TBAMC\nAQAwDgYDVR0PAQH/BAQDAgEGMAoGCCqGSM49BAMCA0gAMEUCIHSpWp818cE8jiNR\nF+qq1uy/0m0BWy6P248X65DIy1EvAiEA+C0PCw3hM6tS0iuPanPFMv59GsQD18yo\nJ5zyaN0tOkI=\n-----END CERTIFICATE-----\n", .message = "invalid certificate DER: invalid peer certificate: BadEncoding" },
        .{ .name = "v2", .pem = "-----BEGIN CERTIFICATE-----\nMIIBiTCCAS+gAwIBAQIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\n9IOJ48a47y/CETqeHPm1jqaFo2MwYTAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/\nBAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSAAwRQIgdKlanzXx\nwTyOI1EX6qrW7L/SbQFbLo/bjxfrkMjLUS8CIQD4LQ8LDeEzq1LSK49qc8Uy/n0a\nxAPXzKgnnPJo3S06Qg==\n-----END CERTIFICATE-----\n", .message = "invalid certificate DER: invalid peer certificate: BadEncoding" },
        .{ .name = "nonminimal", .pem = "-----BEGIN CERTIFICATE-----\nMIIBijCCATCgAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\ngRExDzANBgNVBAMMBnJvb3QtYTAgFw0yNjEwMjExNjQ0MjJaGA8yMTI2MDkyNzE2\nNDQyMlowETEPMA0GA1UEAwwGcm9vdC1hMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcD\nQgAEXD9lMi3YJHeX2MXjSU7IODcz4rP2LiPWjqUkHYd/V4NAAbfX7mpDCP8mkTM4\nx/SDiePGuO8vwhE6nhz5tY6mhaNjMGEwHQYDVR0OBBYEFMGRdi1xxvRwmtHx56pW\nRmUL7e+wMB8GA1UdIwQYMBaAFMGRdi1xxvRwmtHx56pWRmUL7e+wMA8GA1UdEwEB\n/wQFMAMBAf8wDgYDVR0PAQH/BAQDAgEGMAoGCCqGSM49BAMCA0gAMEUCIHSpWp81\n8cE8jiNRF+qq1uy/0m0BWy6P248X65DIy1EvAiEA+C0PCw3hM6tS0iuPanPFMv59\nGsQD18yoJ5zyaN0tOkI=\n-----END CERTIFICATE-----\n", .message = "invalid certificate DER: invalid peer certificate: BadEncoding" },
        .{ .name = "empty_exts", .pem = "-----BEGIN CERTIFICATE-----\nMIIBJzCBzqADAgECAhRjN1c5ppLLj6oyoGEJvVGVLH66yTAKBggqhkjOPQQDAjAR\nMQ8wDQYDVQQDDAZyb290LWEwIBcNMjYxMDIxMTY0NDIyWhgPMjEyNjA5MjcxNjQ0\nMjJaMBExDzANBgNVBAMMBnJvb3QtYTBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IA\nBFw/ZTIt2CR3l9jF40lOyDg3M+Kz9i4j1o6lJB2Hf1eDQAG31+5qQwj/JpEzOMf0\ng4njxrjvL8IROp4c+bWOpoWjAjAAMAoGCCqGSM49BAMCA0gAMEUCIHSpWp818cE8\njiNRF+qq1uy/0m0BWy6P248X65DIy1EvAiEA+C0PCw3hM6tS0iuPanPFMv59GsQD\n18yoJ5zyaN0tOkI=\n-----END CERTIFICATE-----\n", .message = null },
        .{ .name = "bad_critical", .pem = "-----BEGIN CERTIFICATE-----\nMIIBlzCCAT2gAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\n9IOJ48a47y/CETqeHPm1jqaFo3EwbzAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/\nBAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwDAYDKgMEAQEBBAIBAjAKBggqhkjOPQQD\nAgNIADBFAiB0qVqfNfHBPI4jURfqqtbsv9JtAVsuj9uPF+uQyMtRLwIhAPgtDwsN\n4TOrUtIrj2pzxTL+fRrEA9fMqCec8mjdLTpC\n-----END CERTIFICATE-----\n", .message = "invalid certificate DER: invalid peer certificate: BadEncoding" },
        .{ .name = "negative_version", .pem = "-----BEGIN CERTIFICATE-----\nMIIBiTCCAS+gAwIBggIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\n9IOJ48a47y/CETqeHPm1jqaFo2MwYTAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/\nBAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSAAwRQIgdKlanzXx\nwTyOI1EX6qrW7L/SbQFbLo/bjxfrkMjLUS8CIQD4LQ8LDeEzq1LSK49qc8Uy/n0a\nxAPXzKgnnPJo3S06Qg==\n-----END CERTIFICATE-----\n", .message = "invalid certificate DER: invalid peer certificate: BadEncoding" },
        .{ .name = "empty_ext_list_dup_ku", .pem = "-----BEGIN CERTIFICATE-----\nMIIBmTCCAT+gAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\n9IOJ48a47y/CETqeHPm1jqaFo3MwcTAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG\nZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/\nBAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwDgYDVR0PAQH/BAQDAgEGMAoGCCqGSM49\nBAMCA0gAMEUCIHSpWp818cE8jiNRF+qq1uy/0m0BWy6P248X65DIy1EvAiEA+C0P\nCw3hM6tS0iuPanPFMv59GsQD18yoJ5zyaN0tOkI=\n-----END CERTIFICATE-----\n", .message = "invalid certificate DER: invalid peer certificate: Other(OtherError(ExtensionValueInvalid))" },
        .{ .name = "dup_ski", .pem = "-----BEGIN CERTIFICATE-----\nMIIBqjCCAVCgAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw\nETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0\nNDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC\nAARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH\n9IOJ48a47y/CETqeHPm1jqaFo4GDMIGAMB0GA1UdDgQWBBTBkXYtccb0cJrR8eeq\nVkZlC+3vsDAfBgNVHSMEGDAWgBTBkXYtccb0cJrR8eeqVkZlC+3vsDAPBgNVHRMB\nAf8EBTADAQH/MA4GA1UdDwEB/wQEAwIBBjAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHn\nqlZGZQvt77AwCgYIKoZIzj0EAwIDSAAwRQIgdKlanzXxwTyOI1EX6qrW7L/SbQFb\nLo/bjxfrkMjLUS8CIQD4LQ8LDeEzq1LSK49qc8Uy/n0axAPXzKgnnPJo3S06Qg==\n-----END CERTIFICATE-----\n", .message = null },
    };
    for (cases) |case| try expectRejection(case);
}

test "check releases its scratch on allocation failure" {
    const pem = try rootPem(testing.allocator);
    defer testing.allocator.free(pem);
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn run(alloc: std.mem.Allocator, bundle: []const u8) !void {
            _ = try trust.bundle.check(alloc, bundle);
        }
    }.run, .{pem});
}

test "parse releases the certificates before a bad section" {
    const pem = try rootPem(testing.allocator);
    defer testing.allocator.free(pem);
    const bad = try std.mem.concat(testing.allocator, u8, &.{ pem, pem, "-----BEGIN CERTIFICATE-----\n" });
    defer testing.allocator.free(bad);
    try testing.expectError(error.MissingEnd, trust.bundle.parse(testing.allocator, bad));
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn run(alloc: std.mem.Allocator, bundle: []const u8) !void {
            trust.bundle.deinit(alloc, try trust.bundle.parse(alloc, bundle));
        }
    }.run, .{bad[0 .. pem.len * 2]});
}

fn freePaths(alloc: std.mem.Allocator, paths: []const []const u8) void {
    for (paths) |path| alloc.free(path);
    alloc.free(paths);
}

test "root selection and admission free what they took when memory runs out" {
    const alloc = testing.allocator;
    const pem = try rootPem(alloc);
    defer alloc.free(pem);
    var fixture = try Fixture.init(alloc);
    defer fixture.deinit();
    const two = try std.mem.concat(alloc, u8, &.{ pem, pem });
    defer alloc.free(two);
    try fixture.write(fixture.ca, two);
    const dir = try std.fs.path.join(alloc, &.{ fixture.root, "certs" });
    defer alloc.free(dir);
    try Io.Dir.cwd().createDirPath(testing.io, dir);
    for ([_][]const u8{ "a.pem", "b.pem" }) |name| {
        const path = try std.fs.path.join(alloc, &.{ dir, name });
        defer alloc.free(path);
        try fixture.write(path, pem);
    }

    try testing.checkAllAllocationFailures(alloc, struct {
        fn run(gpa: std.mem.Allocator, file: []const u8, certs: []const u8) !void {
            freePaths(gpa, try trust.selectRootFiles(testing.io, gpa, .{ .cert_file = file, .cert_dir = certs }));
        }
    }.run, .{ fixture.ca, dir });
    try testing.checkAllAllocationFailures(alloc, struct {
        fn run(gpa: std.mem.Allocator, file: []const u8, policy: []const u8) !void {
            var guard = try trust.Guard.init(gpa, testing.io, .{ .policy_file = policy, .roots = .{ .custom = file } });
            defer guard.deinit();
            freePaths(gpa, try guard.roots(gpa));
        }
    }.run, .{ fixture.ca, fixture.policy });
}

test "a directory that cannot be read frees the paths selected before it" {
    try testing.expectError(error.RootUnreadable, trust.selectRootFiles(testing.io, testing.allocator, .{
        .cert_file = "ca.pem",
        .cert_dir = "/nonexistent/trust-certs",
    }));
}

test "the host environment's copies are freed when memory runs out" {
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn run(gpa: std.mem.Allocator) !void {
            const environment = try trust.fromEnviron(gpa, .{ .block = .{ .slice = &.{ "SSL_CERT_FILE=/ca.pem", "SSL_CERT_DIR=/certs" } } });
            gpa.free(environment.cert_file.?);
            gpa.free(environment.cert_dir.?);
        }
    }.run, .{});
}

test "a job the executor refuses is freed once" {
    var executor: trust.job.Executor = .{ .submit = struct {
        fn refuse(_: *trust.job.Executor, _: trust.job.Job) trust.job.SubmitError!void {
            return error.ServiceBusy;
        }
    }.refuse };
    var budget: trust.job.Budget = .{};
    try testing.expectError(error.ServiceBusy, trust.job.Job.init(testing.allocator, .{
        .chain = &.{"leaf"},
        .validation_time = 0,
    }, .{ .budget = &budget, .executor = &executor }));
    try testing.expectEqual(@as(usize, 0), budget.counts().jobs);
}
