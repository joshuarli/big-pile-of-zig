//! Root and policy snapshots with admission gating.
//!
//! The first observation is the baseline. Every later admission re-reads the
//! policy and root files and compares them byte for byte; any change, removal,
//! malformed replacement or dangling policy symlink invalidates the guard
//! permanently. A transfer admitted before the change keeps its capability and
//! finishes without another admission check.

const std = @import("std");
const builtin = @import("builtin");
const bundle = @import("bundle.zig");
const policy = @import("policy.zig");
const spki = @import("spki.zig");

pub const Error = error{
    OutOfMemory,
    PolicyUnreadable,
    PolicyNotFound,
    PolicyTooLarge,
    DanglingPolicySymlink,
    RootUnreadable,
    RootsChanged,
    CustomBundleChanged,
    NoRoots,
    BlockedSpki,
    VerificationDisabledWithPolicy,
    CertificateMalformed,
} || bundle.Error || policy.Error || spki.Error;

pub const policy_limit: usize = 1024 * 1024;

/// Linux CA bundle fallbacks, in XSH's order. Portable paths use only the
/// explicit `SSL_CERT_FILE` and `SSL_CERT_DIR` settings.
pub const system_files = if (builtin.os.tag == .linux) [_][]const u8{
    "/etc/ssl/certs/ca-certificates.crt",
    "/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem",
    "/etc/pki/tls/certs/ca-bundle.crt",
    "/etc/ssl/ca-bundle.pem",
    "/etc/pki/tls/cacert.pem",
    "/etc/ssl/cert.pem",
    "/opt/etc/ssl/certs/ca-certificates.crt",
    "/etc/ssl/certs/cacert.pem",
} else [_][]const u8{};

pub const SystemRoots = struct {
    file: ?[]const u8 = null,
    directories: []const []const u8 = &.{},
};

pub const RootSource = union(enum) {
    disabled,
    custom: []const u8,
    system: SystemRoots,
};

pub const Environment = struct {
    cert_file: ?[]const u8 = null,
    cert_dir: ?[]const u8 = null,
};

pub const Options = struct {
    policy_file: []const u8 = "/etc/laputa/trust-policy",
    roots: RootSource = .disabled,
    /// A caller using its own webpki-compatible verifier supplies the PEM
    /// it loaded. Admissions must see the same bytes, including the first.
    verifier_pem: ?[]const u8 = null,
    /// Zig 0.17 has no global environment accessor; the host passes the
    /// values it received from the OS through this field.
    environment: ?Environment = null,
};

/// Copy XSH's SSL_CERT_FILE and SSL_CERT_DIR from a host `Environ`.
pub fn fromEnviron(alloc: std.mem.Allocator, environ: std.process.Environ) Error!Environment {
    const cert_file: ?[]const u8 = if (environ.getPosix("SSL_CERT_FILE")) |value|
        try alloc.dupe(u8, value)
    else
        null;
    errdefer if (cert_file) |file| alloc.free(file);
    return .{
        .cert_file = cert_file,
        .cert_dir = if (environ.getPosix("SSL_CERT_DIR")) |value|
            try alloc.dupe(u8, value)
        else
            null,
    };
}

pub const RootFile = struct {
    path: []const u8,
    bytes: []const u8,
};

pub const Snapshot = struct {
    policy: ?[]const u8,
    blocked: []const spki.Digest,
    roots: []const RootFile,

    pub fn eql(a: Snapshot, b: Snapshot) bool {
        if (a.policy == null or b.policy == null) {
            if (a.policy != null or b.policy != null) return false;
        } else if (!std.mem.eql(u8, a.policy.?, b.policy.?)) return false;
        if (a.blocked.len != b.blocked.len) return false;
        for (a.blocked, b.blocked) |left, right| {
            if (!std.mem.eql(u8, &left, &right)) return false;
        }
        if (a.roots.len != b.roots.len) return false;
        for (a.roots, b.roots) |left, right| {
            if (!std.mem.eql(u8, left.path, right.path)) return false;
            if (!std.mem.eql(u8, left.bytes, right.bytes)) return false;
        }
        return true;
    }
};

fn readFile(io: std.Io, alloc: std.mem.Allocator, path: []const u8, limit: usize) Error![]u8 {
    return std.Io.Dir.cwd().readFileAllocOptions(
        io,
        path,
        alloc,
        .limited(limit),
        .@"1",
        0,
    ) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.FileNotFound => error.PolicyNotFound,
        error.StreamTooLong => error.PolicyTooLarge,
        else => error.PolicyUnreadable,
    };
}

fn readRootFile(io: std.Io, alloc: std.mem.Allocator, path: []const u8) Error![]u8 {
    return std.Io.Dir.cwd().readFileAllocOptions(
        io,
        path,
        alloc,
        .limited(64 * 1024 * 1024),
        .@"1",
        0,
    ) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => error.RootUnreadable,
    };
}

/// Act on the link itself, never its target. Missing paths are selectable;
/// any other OS error is a failure, not a silent skip.
fn existsNoFollow(io: std.Io, path: []const u8, unexpected: Error) Error!bool {
    _ = std.Io.Dir.cwd().statFile(io, path, .{ .follow_symlinks = false }) catch |err| switch (err) {
        error.FileNotFound => return false,
        else => return unexpected,
    };
    return true;
}

/// The ordered set of system root files XSH selects on this host. Exposed so
/// the selection rules can be exercised without writing to `/etc`. Returned
/// paths belong to `alloc`.
pub fn selectRootFiles(
    io: std.Io,
    alloc: std.mem.Allocator,
    env: Environment,
) Error![]const []const u8 {
    var selected: std.ArrayList([]const u8) = .empty;
    errdefer {
        for (selected.items) |path| alloc.free(path);
        selected.deinit(alloc);
    }
    try selected.ensureUnusedCapacity(alloc, 1);

    if (env.cert_file) |file| {
        selected.appendAssumeCapacity(try alloc.dupe(u8, file));
    } else {
        for (system_files) |path| {
            if (try existsNoFollow(io, path, error.RootUnreadable)) {
                selected.appendAssumeCapacity(try alloc.dupe(u8, path));
                break;
            }
        }
    }

    if (env.cert_dir) |value| {
        var parts = std.mem.splitScalar(u8, value, ':');
        while (parts.next()) |part| {
            const dir_path: []const u8 = if (part.len == 0) "." else part;
            var dir = std.Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true }) catch
                return error.RootUnreadable;
            defer dir.close(io);
            const first = selected.items.len;
            var entries = dir.iterate();
            while (entries.next(io) catch return error.RootUnreadable) |entry| {
                const info = dir.statFile(io, entry.name, .{}) catch
                    return error.RootUnreadable;
                if (info.kind != .file) continue;
                try selected.ensureUnusedCapacity(alloc, 1);
                selected.appendAssumeCapacity(try std.Io.Dir.path.join(alloc, &.{ dir_path, entry.name }));
            }
            std.mem.sort([]const u8, selected.items[first..], {}, lessPath);
        }
    }
    return selected.toOwnedSlice(alloc);
}

fn lessPath(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.lessThan(u8, a, b);
}

pub const Guard = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    options: Options,
    custom_expected: ?[]const u8,
    baseline_arena: std.heap.ArenaAllocator,
    scratch: std.heap.ArenaAllocator,
    baseline: ?Snapshot = null,
    failure: ?Error = null,

    /// Option paths and environment values are borrowed; they must outlive
    /// the guard. Custom root bytes are copied at construction.
    pub fn init(allocator: std.mem.Allocator, io: std.Io, options: Options) Error!Guard {
        var guard = Guard{
            .allocator = allocator,
            .io = io,
            .options = options,
            .custom_expected = null,
            .baseline_arena = std.heap.ArenaAllocator.init(allocator),
            .scratch = std.heap.ArenaAllocator.init(allocator),
        };
        errdefer guard.deinit();
        if (options.verifier_pem) |pem| {
            if (options.roots == .custom) guard.custom_expected = pem;
            return guard;
        }
        switch (options.roots) {
            .custom => |path| guard.custom_expected = try readRootFile(
                io,
                guard.baseline_arena.allocator(),
                path,
            ),
            else => {},
        }
        return guard;
    }

    pub fn deinit(guard: *Guard) void {
        guard.scratch.deinit();
        guard.baseline_arena.deinit();
        guard.* = undefined;
    }

    fn capture(guard: *Guard, alloc: std.mem.Allocator) Error!Snapshot {
        var policy_bytes: ?[]const u8 = null;
        const stored = readFile(guard.io, alloc, guard.options.policy_file, policy_limit + 1) catch |err| switch (err) {
            error.PolicyNotFound => blk: {
                const linked = try existsNoFollow(
                    guard.io,
                    guard.options.policy_file,
                    error.PolicyUnreadable,
                );
                if (!linked) break :blk null;
                return error.DanglingPolicySymlink;
            },
            else => return err,
        };
        if (stored) |bytes| {
            if (bytes.len > policy_limit) return error.PolicyTooLarge;
            policy_bytes = bytes;
        }
        const parsed_policy = if (policy_bytes) |bytes| try policy.parse(alloc, bytes) else null;
        const blocked: []const spki.Digest = if (parsed_policy) |parsed| parsed.blocked else &.{};

        var root_files: std.ArrayList(RootFile) = .empty;
        switch (guard.options.roots) {
            .disabled => {},
            .custom => |path| {
                const bytes = try readRootFile(guard.io, alloc, path);
                if (!std.mem.eql(u8, bytes, guard.custom_expected.?))
                    return if (guard.options.verifier_pem != null) error.CustomBundleChanged else error.RootsChanged;
                try root_files.append(alloc, .{ .path = path, .bytes = bytes });
            },
            .system => |config| {
                const env = guard.options.environment orelse Environment{};
                const effective = Environment{
                    .cert_file = config.file orelse env.cert_file,
                    .cert_dir = if (config.directories.len == 0)
                        env.cert_dir
                    else
                        try joinDirectories(alloc, config.directories),
                };
                const chosen = try selectRootFiles(guard.io, alloc, effective);
                for (chosen) |path| {
                    try root_files.append(alloc, .{
                        .path = path,
                        .bytes = try readRootFile(guard.io, alloc, path),
                    });
                }
            },
        }
        return .{
            .policy = policy_bytes,
            .blocked = blocked,
            .roots = try root_files.toOwnedSlice(alloc),
        };
    }

    fn current(guard: *Guard) Error!Snapshot {
        if (guard.failure) |failed| return failed;
        if (guard.baseline == null) {
            const initial = guard.capture(guard.baseline_arena.allocator()) catch |err| {
                guard.failure = err;
                return err;
            };
            guard.scratch.deinit();
            guard.scratch = std.heap.ArenaAllocator.init(guard.allocator);
            if (guard.options.verifier_pem) |pem| {
                var remaining = pem;
                for (initial.roots) |file| {
                    if (!std.mem.startsWith(u8, remaining, file.bytes)) {
                        guard.failure = error.RootsChanged;
                        return error.RootsChanged;
                    }
                    remaining = remaining[file.bytes.len..];
                    const rejection = bundle.check(guard.scratch.allocator(), file.bytes) catch |err| {
                        guard.failure = err;
                        return err;
                    };
                    if (rejection != null) {
                        guard.failure = error.InvalidCertificate;
                        return error.InvalidCertificate;
                    }
                }
                if (remaining.len != 0 or initial.roots.len == 0) {
                    guard.failure = error.RootsChanged;
                    return error.RootsChanged;
                }
                guard.baseline = initial;
                return initial;
            }
            for (initial.roots) |file| {
                bundle.validate(guard.scratch.allocator(), file.bytes) catch |err| {
                    guard.failure = err;
                    return err;
                };
            }
            guard.baseline = initial;
            return initial;
        }
        guard.scratch.deinit();
        guard.scratch = std.heap.ArenaAllocator.init(guard.allocator);
        const observed = guard.capture(guard.scratch.allocator()) catch |err| {
            guard.failure = err;
            return err;
        };
        if (!Snapshot.eql(observed, guard.baseline.?)) {
            guard.failure = error.RootsChanged;
            return error.RootsChanged;
        }
        return guard.baseline.?;
    }

    /// Whether this guard supplies anchors instead of relying on the host's
    /// native trust store. XSH selects the platform verifier only when no CA
    /// file is configured.
    pub fn hasConfiguredRoots(guard: *const Guard) bool {
        return switch (guard.options.roots) {
            .disabled => false,
            .custom => true,
            .system => |config| config.file != null or config.directories.len != 0 or
                (guard.options.environment != null and
                    (guard.options.environment.?.cert_file != null or
                        guard.options.environment.?.cert_dir != null)),
        };
    }

    /// Confirm the current roots and policy match the baseline.
    pub fn check(guard: *Guard) Error!void {
        _ = try guard.current();
    }

    /// DER roots after the SPKI block policy is applied. Returned slices
    /// belong to `alloc` and can be handed to the TLS verifier.
    pub fn roots(guard: *Guard, alloc: std.mem.Allocator) Error![][]const u8 {
        const snapshot = try guard.current();
        var accepted: std.ArrayList([]const u8) = .empty;
        errdefer {
            for (accepted.items) |der| alloc.free(der);
            accepted.deinit(alloc);
        }
        for (snapshot.roots) |file| {
            const certificates = bundle.parse(alloc, file.bytes) catch |err| {
                guard.failure = err;
                return err;
            };
            defer bundle.deinit(alloc, certificates);
            for (certificates) |certificate| {
                if (isBlocked(snapshot.blocked, &certificate.key)) continue;
                try accepted.ensureUnusedCapacity(alloc, 1);
                accepted.appendAssumeCapacity(try alloc.dupe(u8, certificate.der));
            }
        }
        if (accepted.items.len == 0) {
            guard.failure = error.NoRoots;
            return error.NoRoots;
        }
        return accepted.toOwnedSlice(alloc);
    }

    /// Grant one admission after checking the current trust state.
    pub fn admit(guard: *Guard) Error!Admission {
        try guard.check();
        return .{ .guard = guard };
    }

    pub fn blockedSpki(guard: *Guard, digest: *const spki.Digest) Error!bool {
        const snapshot = try guard.current();
        return isBlocked(snapshot.blocked, digest);
    }
};

fn isBlocked(blocked: []const spki.Digest, digest: *const spki.Digest) bool {
    for (blocked) |entry| {
        if (std.mem.eql(u8, &entry, digest)) return true;
    }
    return false;
}

fn joinDirectories(alloc: std.mem.Allocator, directories: []const []const u8) Error![]const u8 {
    return std.mem.join(alloc, ":", directories) catch error.OutOfMemory;
}

pub const Admission = struct {
    guard: *Guard,

    /// Apply the admitted policy to one certificate chain before verification.
    pub fn checkChain(
        admission: Admission,
        leaf: []const u8,
        intermediates: []const []const u8,
        verification_enabled: bool,
    ) Error!void {
        const snapshot = try admission.guard.current();
        if (!verification_enabled and snapshot.policy != null)
            return error.VerificationDisabledWithPolicy;
        if (snapshot.blocked.len == 0) return;
        const leaf_key = spki.digest(leaf) catch return error.CertificateMalformed;
        if (isBlocked(snapshot.blocked, &leaf_key)) return error.BlockedSpki;
        for (intermediates) |certificate| {
            const key = spki.digest(certificate) catch return error.CertificateMalformed;
            if (isBlocked(snapshot.blocked, &key)) return error.BlockedSpki;
        }
    }

    /// Check roots again after the handshake, as XSH's policy verifier does.
    pub fn finishHandshake(admission: Admission) Error!void {
        try admission.guard.check();
    }

    /// An admitted transfer completes without taking another admission.
    pub fn complete(admission: Admission) void {
        _ = admission;
    }
};
