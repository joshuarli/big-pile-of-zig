//! Descriptor-qualified pruning for a privately owned directory. This is
//! an internal capability, not a path-pattern or ambient-marker exclusion.
//! A caller must establish ownership in its own invocation protocol first.
const std = @import("std");
const builtin = @import("builtin");
const rootfs = @import("rootfs");

const Identity = struct {
    device: u64,
    inode: u64,

    fn same(self: Identity, other: Identity) bool {
        return self.device == other.device and self.inode == other.inode;
    }
};

const Metadata = struct {
    identity: Identity,
    mode: u32,
    uid: u32,
};

fn descriptorMetadata(fd: std.posix.fd_t) ?Metadata {
    if (builtin.os.tag == .linux) {
        const requested: std.os.linux.STATX = .{ .TYPE = true, .MODE = true, .UID = true, .INO = true };
        var st: std.os.linux.Statx = undefined;
        if (std.posix.errno(std.c.statx(fd, "", 0x1000, requested, &st)) != .SUCCESS) return null;
        if (!st.mask.TYPE or !st.mask.MODE or !st.mask.UID or !st.mask.INO or st.ino == 0) return null;
        return .{
            .identity = .{ .device = (@as(u64, st.dev_major) << 32) | st.dev_minor, .inode = st.ino },
            .mode = st.mode,
            .uid = st.uid,
        };
    }
    const st = switch (rootfs.observeDescriptor(fd)) {
        .stat => |value| value,
        .errno => return null,
    };
    if (st.inode == 0) return null;
    return .{ .identity = .{ .device = st.device, .inode = st.inode }, .mode = st.mode, .uid = st.uid };
}

fn privateIdentity(fd: std.posix.fd_t) ?Identity {
    const st = descriptorMetadata(fd) orelse return null;
    if (st.mode & 0o177777 != 0o040700 or st.uid != std.c.geteuid()) return null;
    return st.identity;
}

fn strictDescendant(path: []const u8) bool {
    if (path.len == 0 or path[0] == '/' or std.mem.indexOfScalar(u8, path, 0) != null) return false;
    var parts = std.mem.splitScalar(u8, path, '/');
    while (parts.next()) |part| {
        if (part.len == 0 or std.mem.eql(u8, part, ".") or std.mem.eql(u8, part, "..")) return false;
    }
    return true;
}

/// The owner retains its descriptor until every walk ends. The directory
/// must be an exclusive private scope created by the runner, authenticated
/// through its private invocation context. This type does NOT authenticate
/// caller-provided descriptors; no public CLI/config may construct one.
pub const OwnedDirectory = struct {
    relative_path: []const u8,
    held: std.posix.fd_t,
    identity: Identity,

    /// Bind an already authenticated owner descriptor to one strict
    /// descendant of this particular walk root. Never bind the root itself.
    pub fn fromValidatedOwner(root: rootfs.Root, relative_path: []const u8, held: std.posix.fd_t) !OwnedDirectory {
        if (!strictDescendant(relative_path)) return error.UnownedDirectory;
        const identity = privateIdentity(held) orelse return error.UnownedDirectory;
        const scope: OwnedDirectory = .{ .relative_path = relative_path, .held = held, .identity = identity };
        if (!scope.matches(root, relative_path)) return error.UnownedDirectory;
        return scope;
    }

    /// Check the actual descent leaf with a confined no-symlink lookup.
    /// A path replacement, stale/reused handle, missing metadata, or
    /// permission change is not pruning authority. Return to normal walk
    /// handling, including its ordinary disappearance and access errors.
    pub fn matches(self: OwnedDirectory, root: rootfs.Root, path: []const u8) bool {
        if (!std.mem.eql(u8, path, self.relative_path)) return false;
        const held = privateIdentity(self.held) orelse return false;
        if (!self.identity.same(held)) return false;
        const fd = rootfs.confine.open(root.fd, path, .dir, 0, true) catch return false;
        defer _ = std.c.close(fd);
        const found = privateIdentity(fd) orelse return false;
        return self.identity.same(found);
    }
};

/// The supervisor constructs a fresh private scope exactly once, before
/// spawning test workers. There is deliberately no ambient-path admission
/// constructor for this owner. The future private worker/child handoff must
/// carry its retained descriptor and invocation identity, never a prefix
/// check or self-asserting marker.
pub const PrivateScope = struct {
    name: []u8,
    held: std.posix.fd_t,
    identity: Identity,

    /// The parent is the runner's configured, canonical temporary base. A
    /// writable shared parent must have sticky protection; otherwise the
    /// caller cannot establish a stable namespace and must refuse this
    /// capability rather than skip arbitrary source paths.
    pub fn create(allocator: std.mem.Allocator, io: std.Io, parent: rootfs.Root) !PrivateScope {
        const parent_stat = descriptorMetadata(parent.fd) orelse return error.UnownedDirectory;
        if (parent_stat.mode & 0o170000 != 0o040000) return error.UnownedDirectory;
        if (parent_stat.mode & 0o022 != 0 and
            (parent_stat.mode & 0o1000 == 0 or (parent_stat.uid != 0 and parent_stat.uid != std.c.geteuid())))
            return error.UnownedDirectory;
        for (0..16) |_| {
            var nonce: [16]u8 = undefined;
            try io.randomSecure(&nonce);
            const hex = std.fmt.bytesToHex(nonce, .lower);
            const name = try std.fmt.allocPrint(allocator, "xsh-run-{s}", .{hex});
            errdefer allocator.free(name);
            parent.mkdir(io, name, false, 0o700) catch |failure| switch (failure) {
                error.PathAlreadyExists => {
                    allocator.free(name);
                    continue;
                },
                else => return failure,
            };
            // Do not remove a pathname on failed identity admission: an
            // unexpected replacement is no longer ours to delete.
            const fd = try rootfs.confine.open(parent.fd, name, .dir, 0, true);
            errdefer _ = std.c.close(fd);
            const dir: std.Io.Dir = .{ .handle = fd };
            try dir.setPermissions(io, .fromMode(0o700));
            const capability = try OwnedDirectory.fromValidatedOwner(parent, name, fd);
            return .{ .name = name, .held = fd, .identity = capability.identity };
        }
        return error.ScopeNameExhausted;
    }

    /// The caller owns the canonical path, keeps this scope through all
    /// worker/descendant joins, and retains it for explicit --keep-temp.
    /// Closing never recursively removes or unlinks a mutable pathname.
    pub fn close(self: PrivateScope, allocator: std.mem.Allocator) void {
        _ = std.c.close(self.held);
        allocator.free(self.name);
    }

    pub fn bind(self: PrivateScope, root: rootfs.Root, relative_path: []const u8) !OwnedDirectory {
        if (!std.mem.eql(u8, std.Io.Dir.path.basename(relative_path), self.name)) return error.UnownedDirectory;
        const capability = try OwnedDirectory.fromValidatedOwner(root, relative_path, self.held);
        if (!self.identity.same(capability.identity)) return error.UnownedDirectory;
        return capability;
    }
};

test "each invocation creates a distinct private descriptor-owned scope" {
    const testing = std.testing;
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const io = testing.io;
    const abs = try tmp.dir.realPathFileAlloc(io, ".", testing.allocator);
    defer testing.allocator.free(abs);
    const root = try rootfs.Root.open(abs);
    defer root.close();
    const first = try PrivateScope.create(testing.allocator, io, root);
    defer first.close(testing.allocator);
    const second = try PrivateScope.create(testing.allocator, io, root);
    defer second.close(testing.allocator);
    try testing.expect(!std.mem.eql(u8, first.name, second.name));
    const first_walk = try first.bind(root, first.name);
    const second_walk = try second.bind(root, second.name);
    try testing.expect(first_walk.matches(root, first.name));
    try testing.expect(second_walk.matches(root, second.name));
    try testing.expect(!first_walk.matches(root, second.name));
    try testing.expectError(error.UnownedDirectory, first.bind(root, second.name));

    try tmp.dir.createDir(io, "unsafe-base", .fromMode(0o777));
    const unsafe_dir = try tmp.dir.openDir(io, "unsafe-base", .{ .iterate = true, .follow_symlinks = false });
    defer unsafe_dir.close(io);
    try unsafe_dir.setPermissions(io, .fromMode(0o777));
    const unsafe_root: rootfs.Root = .{ .fd = unsafe_dir.handle };
    try testing.expectError(error.UnownedDirectory, PrivateScope.create(testing.allocator, io, unsafe_root));
}

test "only the private held inode is a pruning capability" {
    const testing = std.testing;
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const io = testing.io;
    const mode = std.Io.File.Permissions.fromMode(0o700);
    try tmp.dir.createDirPath(io, "tmp");
    try tmp.dir.createDir(io, "tmp/owned", mode);
    try tmp.dir.createDir(io, "tmp/owned-lookalike", mode);
    const abs = try tmp.dir.realPathFileAlloc(io, ".", testing.allocator);
    defer testing.allocator.free(abs);
    const root = try rootfs.Root.open(abs);
    defer root.close();
    const held = try rootfs.confine.open(root.fd, "tmp/owned", .dir, 0, true);
    defer _ = std.c.close(held);
    const lookalike = try rootfs.confine.open(root.fd, "tmp/owned-lookalike", .dir, 0, true);
    defer _ = std.c.close(lookalike);

    const scope = try OwnedDirectory.fromValidatedOwner(root, "tmp/owned", held);
    try testing.expect(scope.matches(root, "tmp/owned"));
    try testing.expect(!scope.matches(root, "tmp/owned-lookalike"));
    try testing.expectError(error.UnownedDirectory, OwnedDirectory.fromValidatedOwner(root, "tmp/owned", lookalike));
    try testing.expectError(error.UnownedDirectory, OwnedDirectory.fromValidatedOwner(root, "", held));
    try testing.expectError(error.UnownedDirectory, OwnedDirectory.fromValidatedOwner(root, "./tmp/owned", held));
    try testing.expectError(error.UnownedDirectory, OwnedDirectory.fromValidatedOwner(root, "tmp/../tmp/owned", held));

    // The original inode remains held, even after the pathname changes.
    try root.rename(io, "tmp/owned", "tmp/retired", false);
    try testing.expect(!scope.matches(root, "tmp/owned"));
    try tmp.dir.createDir(io, "tmp/owned", mode);
    try testing.expect(!scope.matches(root, "tmp/owned"));
    try testing.expectError(error.UnownedDirectory, OwnedDirectory.fromValidatedOwner(root, "tmp/owned", held));
    try root.removeDir(io, "tmp/owned");
    // Even a symlink to the genuine held directory is not an exact scope.
    try tmp.dir.symLink(io, "retired", "tmp/owned", .{});
    try testing.expect(!scope.matches(root, "tmp/owned"));
    try testing.expectError(error.UnownedDirectory, OwnedDirectory.fromValidatedOwner(root, "tmp/owned", held));
}

test "nonprivate descriptor is not an owned directory" {
    const testing = std.testing;
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try tmp.dir.createDir(testing.io, "public", .fromMode(0o755));
    const dir = try tmp.dir.openDir(testing.io, "public", .{ .iterate = true, .follow_symlinks = false });
    defer dir.close(testing.io);
    try dir.setPermissions(testing.io, .fromMode(0o755));
    const abs = try tmp.dir.realPathFileAlloc(testing.io, ".", testing.allocator);
    defer testing.allocator.free(abs);
    const root = try rootfs.Root.open(abs);
    defer root.close();
    try testing.expectError(error.UnownedDirectory, OwnedDirectory.fromValidatedOwner(root, "public", dir.handle));
}
