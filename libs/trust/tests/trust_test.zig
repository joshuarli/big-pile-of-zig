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
