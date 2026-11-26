//! macOS SecTrust parity and abandonment-surviving job tests.
//!
//! The chain fixtures are a local private hierarchy created for this lane:
//! no native anchor accepts it, so a successful evaluation proves that the
//! scoped anchors are actually in force. The SPKI and admission cases mirror
//! the policy ordering in XSH 88c37ad's crates/xsh-net/src/trust.rs.

const std = @import("std");
const trust = @import("trust");
const testing = std.testing;
const Io = std.Io;
const builtin = @import("builtin");

const fixture_dir = "libs/trust/tests/fixtures/secltrust";
const validation_time: i64 = 1811808000; // 2027-06-01T00:00:00Z, inside every fixture's validity

fn readFixture(alloc: std.mem.Allocator, name: []const u8) ![]u8 {
    const path = try std.fs.path.join(alloc, &.{ fixture_dir, name });
    defer alloc.free(path);
    return Io.Dir.cwd().readFileAllocOptions(testing.io, path, alloc, .limited(64 * 1024), .@"1", null);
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

const Scratch = struct {
    alloc: std.mem.Allocator,
    tmp: std.testing.TmpDir,
    path: []u8,
    policy_path: []u8,

    fn init(alloc: std.mem.Allocator) !Scratch {
        const tmp = testing.tmpDir(.{});
        const rel = try std.fs.path.join(alloc, &.{ ".zig-cache", "tmp", &tmp.sub_path });
        defer alloc.free(rel);
        const resolved = try Io.Dir.cwd().realPathFileAlloc(testing.io, rel, alloc);
        defer alloc.free(resolved.ptr[0 .. resolved.len + 1]);
        const path = try alloc.dupe(u8, resolved);
        errdefer alloc.free(path);
        return .{
            .alloc = alloc,
            .tmp = tmp,
            .path = path,
            .policy_path = try std.fs.path.join(alloc, &.{ path, "policy" }),
        };
    }

    fn deinit(scratch: *Scratch) void {
        scratch.alloc.free(scratch.policy_path);
        scratch.alloc.free(scratch.path);
        scratch.tmp.cleanup();
    }

    fn write(scratch: Scratch, name: []const u8, bytes: []const u8) !void {
        const path = try std.fs.path.join(scratch.alloc, &.{ scratch.path, name });
        defer scratch.alloc.free(path);
        try Io.Dir.cwd().writeFile(testing.io, .{ .sub_path = path, .data = bytes });
    }
};

const Queue = struct {
    held: ?trust.job.Job = null,
    executor: trust.job.Executor = .{ .submit = submit },

    fn submit(executor: *trust.job.Executor, job: trust.job.Job) trust.job.SubmitError!void {
        const queue: *Queue = @fieldParentPtr("executor", executor);
        if (queue.held != null) return error.ServiceBusy;
        queue.held = job;
    }

    fn drain(queue: *Queue) void {
        const job = queue.held.?;
        queue.held = null;
        job.run();
        job.deinit();
    }
};

fn nativeInput(alloc: std.mem.Allocator) !trust.job.Input {
    const chain = try alloc.alloc([]const u8, 2);
    chain[0] = try readFixture(alloc, "leaf.der");
    chain[1] = try readFixture(alloc, "issuer.der");
    const anchors = try alloc.alloc([]const u8, 1);
    anchors[0] = try readFixture(alloc, "root.der");
    return .{
        .chain = chain,
        .hostname = "localhost",
        .anchors = anchors,
        .validation_time = validation_time,
    };
}

fn freeInput(alloc: std.mem.Allocator, input: trust.job.Input) void {
    for (input.chain) |der| alloc.free(der);
    for (input.anchors) |der| alloc.free(der);
    alloc.free(input.chain);
    alloc.free(input.anchors);
}

test "SecTrust binding reports its backend explicitly on every host" {
    const native = builtin.os.tag == .macos;
    try testing.expectEqual(native, trust.secltrust.supportsNativeTrust());
    try testing.expectEqual(
        if (native) trust.macos.Backend.secltrust else trust.macos.Backend.portable,
        trust.macos.backend(),
    );
    var scratch = try Scratch.init(testing.allocator);
    defer scratch.deinit();
    var refused: trust.secltrust.Security = undefined;
    try testing.expectError(error.SystemTrustUnavailable, trust.secltrust.open("/System/Library/Frameworks/Missing.framework/Missing", &refused));
}

test "SecTrust scoped anchors select the chain and the SSL policy checks the name" {
    if (!trust.secltrust.supportsNativeTrust()) return error.SkipZigTest;
    const alloc = testing.allocator;
    const leaf = try readFixture(alloc, "leaf.der");
    defer alloc.free(leaf);
    const issuer = try readFixture(alloc, "issuer.der");
    defer alloc.free(issuer);
    const root = try readFixture(alloc, "root.der");
    defer alloc.free(root);
    const chain = [_][]const u8{ leaf, issuer };
    const anchors = [_][]const u8{root};

    var selected = try trust.secltrust.evaluate(alloc, .{
        .chain = &chain,
        .hostname = "localhost",
        .anchors = &anchors,
        .validation_time = validation_time,
    });
    defer selected.deinit();
    try testing.expectEqual(@as(usize, 3), selected.chain.len);
    try testing.expectEqualSlices(u8, root, selected.chain[selected.chain.len - 1]);

    try testing.expectError(error.NativePolicyFailure, trust.secltrust.evaluate(alloc, .{
        .chain = &chain,
        .hostname = "wrong.invalid",
        .anchors = &anchors,
        .validation_time = validation_time,
    }));
    var scoped = try trust.secltrust.evaluate(alloc, .{
        .chain = &chain,
        .hostname = "localhost",
        .anchors = &.{issuer},
        .validation_time = validation_time,
    });
    defer scoped.deinit();
    try testing.expectEqual(@as(usize, 2), scoped.chain.len);
    try testing.expectEqualSlices(u8, issuer, scoped.chain[scoped.chain.len - 1]);
    // This private hierarchy is not a native anchor: omitting scoped anchors
    // must fail rather than silently accepting the peer's self-declared root.
    try testing.expectError(error.NativePolicyFailure, trust.secltrust.evaluate(alloc, .{
        .chain = &chain,
        .hostname = "localhost",
        .validation_time = validation_time,
    }));
    try testing.expectError(error.InvalidValidationTime, trust.secltrust.evaluate(alloc, .{
        .chain = &chain,
        .anchors = &anchors,
        .validation_time = 253402300800,
    }));
    const first = trust.secltrust.load();
    try testing.expectEqual(first, try trust.secltrust.load());
}

test "native verification applies SPKI only to peer certificates and keeps admission order" {
    if (!trust.secltrust.supportsNativeTrust()) return error.SkipZigTest;
    const alloc = testing.allocator;
    const leaf = try readFixture(alloc, "leaf.der");
    defer alloc.free(leaf);
    const issuer = try readFixture(alloc, "issuer.der");
    defer alloc.free(issuer);
    const root = try readFixture(alloc, "root.der");
    defer alloc.free(root);
    const intermediates = [_][]const u8{issuer};
    const root_key = try trust.spki.digest(root);
    const root_hex = try hex32(alloc, &root_key);
    defer alloc.free(root_hex);

    var scratch = try Scratch.init(alloc);
    defer scratch.deinit();
    const open_policy = try policyText(alloc, 1, &.{});
    defer alloc.free(open_policy);
    try scratch.write("policy", open_policy);

    var guard = try trust.Guard.init(alloc, testing.io, .{
        .policy_file = scratch.policy_path,
        .roots = .disabled,
    });
    defer guard.deinit();
    try testing.expect(!guard.hasConfiguredRoots());

    // The blocked digest belongs to an anchor the peer did not send. It must
    // not become a BlockedSpki refusal: no native anchor is inferred here.
    try testing.expectError(error.NativePolicyFailure, trust.macos.verify(
        alloc,
        &guard,
        leaf,
        &intermediates,
        .{ .hostname = "localhost", .validation_time = validation_time },
    ));

    const blocked_root = try policyText(alloc, 2, &.{root_hex});
    defer alloc.free(blocked_root);
    try scratch.write("policy", blocked_root);
    // The policy change invalidates the guard before a new admission.
    try testing.expectError(error.RootsChanged, trust.macos.verify(
        alloc,
        &guard,
        leaf,
        &intermediates,
        .{ .hostname = "localhost", .validation_time = validation_time },
    ));

    const leaf_key = try trust.spki.digest(leaf);
    const leaf_hex = try hex32(alloc, &leaf_key);
    defer alloc.free(leaf_hex);
    const blocked_leaf = try policyText(alloc, 3, &.{leaf_hex});
    defer alloc.free(blocked_leaf);
    var blocked_guard = try trust.Guard.init(alloc, testing.io, .{
        .policy_file = scratch.policy_path,
        .roots = .disabled,
    });
    defer blocked_guard.deinit();
    try scratch.write("policy", blocked_leaf);
    try testing.expectError(error.BlockedSpki, trust.macos.verify(
        alloc,
        &blocked_guard,
        leaf,
        &intermediates,
        .{ .hostname = "localhost", .validation_time = validation_time },
    ));
    try testing.expectError(error.VerificationDisabledWithPolicy, trust.macos.verify(
        alloc,
        &blocked_guard,
        leaf,
        &intermediates,
        .{
            .hostname = "localhost",
            .validation_time = validation_time,
            .verification_enabled = false,
        },
    ));

    // Without a policy, XSH's disabled verifier accepts any chain. This
    // library still asks SecTrust, so the private hierarchy stays refused.
    const absent = try std.fmt.allocPrint(alloc, "{s}/absent-policy", .{scratch.path});
    defer alloc.free(absent);
    var development = try trust.Guard.init(alloc, testing.io, .{
        .policy_file = absent,
        .roots = .disabled,
    });
    defer development.deinit();
    try testing.expectError(error.NativePolicyFailure, trust.macos.verify(
        alloc,
        &development,
        leaf,
        &intermediates,
        .{
            .hostname = "localhost",
            .validation_time = validation_time,
            .verification_enabled = false,
        },
    ));
}

test "configured roots take the explicit portable path" {
    const alloc = testing.allocator;
    const pem = try readFixture(alloc, "root.pem");
    defer alloc.free(pem);
    const der = try readFixture(alloc, "root.der");
    defer alloc.free(der);
    const leaf = try readFixture(alloc, "leaf.der");
    defer alloc.free(leaf);

    var scratch = try Scratch.init(alloc);
    defer scratch.deinit();
    const ca_path = try std.fmt.allocPrint(alloc, "{s}/ca.pem", .{scratch.path});
    defer alloc.free(ca_path);
    try Io.Dir.cwd().writeFile(testing.io, .{ .sub_path = ca_path, .data = pem });
    var guard = try trust.Guard.init(alloc, testing.io, .{
        .policy_file = scratch.policy_path,
        .roots = .{ .custom = ca_path },
    });
    defer guard.deinit();
    try testing.expect(guard.hasConfiguredRoots());
    if (trust.secltrust.supportsNativeTrust()) {
        try testing.expectError(error.ConfiguredRootsUsePortablePath, trust.macos.verify(
            alloc,
            &guard,
            leaf,
            &.{},
            .{ .hostname = "localhost", .validation_time = validation_time },
        ));
    } else {
        try testing.expectError(error.SystemTrustUnavailable, trust.macos.verify(
            alloc,
            &guard,
            leaf,
            &.{},
            .{ .hostname = "localhost", .validation_time = validation_time },
        ));
    }
    const roots = try trust.macos.portableRoots(alloc, &guard);
    defer {
        for (roots) |root| alloc.free(root);
        alloc.free(roots);
    }
    try testing.expectEqual(@as(usize, 1), roots.len);
    try testing.expectEqualSlices(u8, der, roots[0]);
}

test "an abandoned native job is reaped without touching its released result" {
    const alloc = testing.allocator;
    const input = try nativeInput(alloc);
    defer freeInput(alloc, input);
    var budget: trust.job.Budget = .{};
    var queue: Queue = .{};
    const job = try trust.macos.submit(alloc, &budget, &queue.executor, input);
    try testing.expectError(error.ServicePending, job.take(input));
    job.abandon();
    try testing.expectError(error.ServiceAbandoned, job.take(input));
    job.deinit();
    queue.drain();
    const counts = budget.counts();
    try testing.expectEqual(@as(usize, 0), counts.jobs);
    try testing.expectEqual(@as(usize, 0), counts.bytes);
}

test "a completed native job hands its chain to the caller exactly once" {
    const alloc = testing.allocator;
    const input = try nativeInput(alloc);
    defer freeInput(alloc, input);
    var budget: trust.job.Budget = .{};
    const job = try trust.job.Job.init(alloc, input, .{ .budget = &budget });
    var result: ?trust.secltrust.Result = null;
    if (trust.secltrust.supportsNativeTrust()) {
        result = try job.take(input);
    } else {
        try testing.expectError(error.SystemTrustUnavailable, job.take(input));
    }
    defer if (result) |*path| path.deinit();
    try testing.expectError(error.ServiceAcknowledged, job.take(input));
    job.abandon();
    job.deinit();
    try testing.expectEqual(@as(usize, 0), budget.counts().jobs);
}

test "job admission refuses overload, queue pressure and mismatched requests" {
    const alloc = testing.allocator;
    const input = try nativeInput(alloc);
    defer freeInput(alloc, input);
    var budget: trust.job.Budget = .{ .max_jobs = 1 };
    var queue: Queue = .{};
    const job = try trust.job.Job.init(alloc, input, .{ .budget = &budget, .executor = &queue.executor });
    try testing.expectError(error.ServiceLimit, trust.job.Job.init(
        alloc,
        input,
        .{ .budget = &budget, .executor = &queue.executor },
    ));
    job.abandon();
    job.deinit();
    queue.drain();
    try testing.expectEqual(@as(usize, 0), budget.counts().jobs);

    var changed: trust.job.Input = input;
    changed.hostname = "wrong.invalid";
    var open_budget: trust.job.Budget = .{};
    const completed = try trust.job.Job.init(alloc, input, .{ .budget = &open_budget });
    if (trust.secltrust.supportsNativeTrust()) {
        try testing.expectError(error.WrongVerificationRequest, completed.take(changed));
    } else {
        try testing.expectError(error.SystemTrustUnavailable, completed.take(changed));
    }
    completed.deinit();
    try testing.expectEqual(@as(usize, 0), open_budget.counts().jobs);
}

test "job creation survives allocation failure without losing its charge" {
    const alloc = testing.allocator;
    const input = try nativeInput(alloc);
    defer freeInput(alloc, input);
    try testing.checkAllAllocationFailures(alloc, struct {
        fn run(gpa: std.mem.Allocator, value: trust.job.Input) !void {
            var budget: trust.job.Budget = .{};
            var queue: Queue = .{};
            const job = try trust.job.Job.init(gpa, value, .{ .budget = &budget, .executor = &queue.executor });
            job.abandon();
            job.deinit();
            queue.drain();
            try testing.expectEqual(@as(usize, 0), budget.counts().jobs);
            try testing.expectEqual(@as(usize, 0), budget.counts().bytes);
        }
    }.run, .{input});
}
