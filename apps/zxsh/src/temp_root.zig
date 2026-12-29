//! Removal of an `fs.tempdir()` root through the descriptor it was opened
//! as, the rule of Rust XSH's `TempRoot::remove_directory`: the name is
//! unlinked only while it still refers to that directory, so a tree later
//! placed at the old path is never removed and a moved root is left in place.
const std = @import("std");
const builtin = @import("builtin");
const rootfs = @import("rootfs");

const c = std.c;
const posix = std.posix;
const Allocator = std.mem.Allocator;

pub const Removal = union(enum) {
    removed,
    /// The path no longer names the root, which still exists elsewhere.
    replaced,
    /// A directory inside the root was swapped while it was being emptied.
    changed,
    failed: posix.E,
};

/// Empties and unlinks the temporary root open as `root` and created at
/// `path`. A root that was already unlinked counts as removed. `root`
/// stays open and owned by the caller.
pub fn remove(gpa: Allocator, root: posix.fd_t, path: []const u8) Allocator.Error!Removal {
    var failure: Failure = .{};
    return failure.removeDirectory(gpa, root, path) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.Os => .{ .failed = failure.errno },
        error.Changed => .changed,
    };
}

/// Empties and unlinks the directory `name` under `parent_fd`, which must
/// still be the directory open as `root`. A root later moved with its
/// parent is still found, because the lookup goes through the descriptor.
pub fn removeNamed(gpa: Allocator, parent_fd: posix.fd_t, name: [*:0]const u8, root: posix.fd_t) Allocator.Error!Removal {
    var failure: Failure = .{};
    return failure.removeNamedRoot(gpa, parent_fd, name, root) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.Os => .{ .failed = failure.errno },
        error.Changed => .changed,
    };
}

/// Retry removal of a private native test directory after ordinary tree
/// removal failed. Grant access only through no-follow directory handles.
pub fn removeTestRoot(gpa: Allocator, path: []const u8) !void {
    const parent_path = try posix.toPosixPath(std.Io.Dir.path.dirname(path) orelse ".");
    const name = try posix.toPosixPath(std.Io.Dir.path.basename(path));
    var failure: Failure = .{};
    const parent = try failure.open(c.AT.FDCWD, &parent_path);
    defer _ = c.close(parent);
    const root = failure.openGranting(parent, &name) catch |err| {
        if (err == error.Os and failure.errno == .NOENT) return;
        return err;
    };
    defer _ = c.close(root.fd);
    if (try failure.removeNamedRoot(gpa, parent, &name, root.fd) != .removed) return error.Changed;
}

const Error = Allocator.Error || error{ Os, Changed };

const tree_flags: c.O = .{ .ACCMODE = .RDONLY, .DIRECTORY = true, .NOFOLLOW = true, .CLOEXEC = true };
const owner_access: u32 = 0o700;

const Identity = struct {
    device: u64,
    inode: u64,
    mode: u32,
    links: u64,

    fn same(self: Identity, other: Identity) bool {
        return self.device == other.device and self.inode == other.inode;
    }

    fn directory(self: Identity) bool {
        return self.mode & posix.S.IFMT == posix.S.IFDIR;
    }
};

const Observation = union(enum) { identity: Identity, errno: posix.E };

fn observeAt(dirfd: posix.fd_t, name: [*:0]const u8, follow: bool) Observation {
    const flags: u32 = if (follow) 0 else c.AT.SYMLINK_NOFOLLOW;
    if (builtin.os.tag == .linux) {
        var st: std.os.linux.Statx = undefined;
        const mask: std.os.linux.STATX = .{ .TYPE = true, .MODE = true, .NLINK = true, .INO = true };
        const code = posix.errno(c.statx(dirfd, name, flags, mask, &st));
        if (code != .SUCCESS) return .{ .errno = code };
        return .{ .identity = .{ .device = (@as(u64, st.dev_major) << 32) | st.dev_minor, .inode = st.ino, .mode = st.mode, .links = st.nlink } };
    }
    var st: c.Stat = undefined;
    const code = posix.errno(c.fstatat(dirfd, name, &st, flags));
    if (code != .SUCCESS) return .{ .errno = code };
    return .{ .identity = .{ .device = @as(u64, @as(u32, @bitCast(st.dev))), .inode = st.ino, .mode = st.mode, .links = st.nlink } };
}

const Level = struct {
    name: [:0]u8,
    identity: Identity,
    subdirectories: std.ArrayList([:0]u8) = .empty,

    fn deinit(self: *Level, gpa: Allocator) void {
        for (self.subdirectories.items) |name| gpa.free(name);
        self.subdirectories.deinit(gpa);
        gpa.free(self.name);
        self.* = undefined;
    }
};

const Failure = struct {
    errno: posix.E = .SUCCESS,

    fn set(self: *Failure, errno: posix.E) error{Os} {
        self.errno = errno;
        return error.Os;
    }

    fn check(self: *Failure, rc: c_int) error{Os}!void {
        if (rc == -1) return self.set(posix.errno(rc));
    }

    fn describe(self: *Failure, fd: posix.fd_t) error{Os}!Identity {
        return switch (rootfs.observeDescriptor(fd)) {
            .stat => |stat| .{ .device = stat.device, .inode = stat.inode, .mode = stat.mode, .links = stat.links },
            .errno => |errno| self.set(errno),
        };
    }

    fn open(self: *Failure, dirfd: posix.fd_t, name: [*:0]const u8) error{Os}!posix.fd_t {
        const fd = c.openat(dirfd, name, tree_flags);
        if (fd == -1) return self.set(posix.errno(fd));
        return fd;
    }

    fn removeNamedRoot(self: *Failure, gpa: Allocator, parent_fd: posix.fd_t, name: [*:0]const u8, root: posix.fd_t) Error!Removal {
        const owned = try self.describe(root);
        switch (observeAt(parent_fd, name, false)) {
            .identity => |named| if (!named.same(owned)) return .replaced,
            .errno => |errno| {
                if (errno == .NOENT) return .removed;
                return self.set(errno);
            },
        }
        try self.emptyTree(gpa, try self.open(root, "."));
        try self.check(c.unlinkat(parent_fd, name, c.AT.REMOVEDIR));
        return .removed;
    }

    fn removeDirectory(self: *Failure, gpa: Allocator, root: posix.fd_t, path: []const u8) Error!Removal {
        const parent_path = posix.toPosixPath(std.Io.Dir.path.dirname(path) orelse ".") catch return self.set(.NAMETOOLONG);
        const name = posix.toPosixPath(std.Io.Dir.path.basename(path)) catch return self.set(.NAMETOOLONG);
        const parent = try self.namedParent(root, &parent_path, &name) orelse
            return if (try self.unlinked(root)) .removed else .replaced;
        defer _ = c.close(parent);
        try self.emptyTree(gpa, try self.open(root, "."));
        try self.check(c.unlinkat(parent, &name, c.AT.REMOVEDIR));
        return .removed;
    }

    fn namedParent(self: *Failure, root: posix.fd_t, parent_path: [*:0]const u8, name: [*:0]const u8) error{Os}!?posix.fd_t {
        const parent = c.openat(c.AT.FDCWD, parent_path, tree_flags);
        if (parent == -1) return switch (posix.errno(parent)) {
            .NOENT, .NOTDIR => null,
            else => |errno| self.set(errno),
        };
        errdefer _ = c.close(parent);
        const owned = try self.describe(root);
        switch (observeAt(parent, name, false)) {
            .identity => |named| if (named.same(owned)) return parent,
            .errno => |errno| if (errno != .NOENT) return self.set(errno),
        }
        _ = c.close(parent);
        return null;
    }

    fn unlinked(self: *Failure, root: posix.fd_t) error{Os}!bool {
        if (builtin.os.tag == .linux) return (try self.describe(root)).links == 0;
        if (!builtin.os.tag.isDarwin()) return false;
        var path: [std.Io.Dir.max_path_bytes + 1]u8 = @splat(0);
        try self.check(c.fcntl(root, c.F.GETPATH, &path));
        path[path.len - 1] = 0;
        return switch (observeAt(c.AT.FDCWD, @ptrCast(&path), true)) {
            .identity => false,
            .errno => |errno| if (errno == .NOENT) true else self.set(errno),
        };
    }

    fn emptyTree(self: *Failure, gpa: Allocator, root: posix.fd_t) Error!void {
        var current = root;
        defer _ = c.close(current);
        var levels: std.ArrayList(Level) = .empty;
        defer {
            for (levels.items) |*level| level.deinit(gpa);
            levels.deinit(gpa);
        }

        const identity = try self.describe(current);
        try levels.ensureUnusedCapacity(gpa, 1);
        levels.appendAssumeCapacity(.{ .name = try gpa.dupeSentinel(u8, "", 0), .identity = identity });
        try self.emptyFiles(gpa, current, &levels.items[0].subdirectories);
        while (levels.items.len > 0) {
            const top = &levels.items[levels.items.len - 1];
            if (top.subdirectories.pop()) |name| {
                var level: Level = .{ .name = name, .identity = undefined };
                errdefer level.deinit(gpa);
                const child = try self.openGranting(current, name);
                _ = c.close(current);
                current = child.fd;
                level.identity = child.identity;
                try self.emptyFiles(gpa, current, &level.subdirectories);
                try levels.append(gpa, level);
                continue;
            }
            var emptied = levels.pop().?;
            defer emptied.deinit(gpa);
            if (levels.items.len == 0) return;
            const parent = try self.open(current, "..");
            _ = c.close(current);
            current = parent;
            if (!(try self.describe(current)).same(levels.items[levels.items.len - 1].identity)) return error.Changed;
            try self.check(c.unlinkat(current, emptied.name, c.AT.REMOVEDIR));
        }
    }

    fn emptyFiles(self: *Failure, gpa: Allocator, directory: posix.fd_t, subdirectories: *std.ArrayList([:0]u8)) Error!void {
        const listing = try self.open(directory, ".");
        const stream = c.fdopendir(listing) orelse {
            const errno = posix.errno(@as(c_int, -1));
            _ = c.close(listing);
            return self.set(errno);
        };
        defer _ = c.closedir(stream);
        while (true) {
            c._errno().* = 0;
            const entry = c.readdir(stream) orelse {
                const errno: posix.E = @enumFromInt(c._errno().*);
                if (errno != .SUCCESS) return self.set(errno);
                return;
            };
            const name: [*:0]const u8 = @ptrCast(&entry.name);
            const bytes = std.mem.span(name);
            if (std.mem.eql(u8, bytes, ".") or std.mem.eql(u8, bytes, "..")) continue;
            const code = posix.errno(c.unlinkat(directory, name, 0));
            switch (code) {
                .SUCCESS => {},
                .ISDIR => {},
                .PERM => switch (observeAt(directory, name, false)) {
                    .identity => |found| if (!found.directory()) return self.set(.PERM),
                    .errno => |errno| return self.set(errno),
                },
                else => return self.set(code),
            }
            if (code == .SUCCESS) continue;
            const owned = try gpa.dupeSentinel(u8, bytes, 0);
            errdefer gpa.free(owned);
            try subdirectories.append(gpa, owned);
        }
    }

    const Opened = struct { fd: posix.fd_t, identity: Identity };

    fn openGranting(self: *Failure, parent: posix.fd_t, name: [*:0]const u8) Error!Opened {
        const fd = c.openat(parent, name, tree_flags);
        if (fd != -1) {
            errdefer _ = c.close(fd);
            const identity = try self.describe(fd);
            if (identity.mode & owner_access != owner_access) try self.check(c.fchmod(fd, @intCast(identity.mode & 0o7777 | owner_access)));
            return .{ .fd = fd, .identity = identity };
        }
        const code = posix.errno(fd);
        if (code != .ACCES) return self.set(code);
        const granted = try self.grantAccess(parent, name);
        const reopened = try self.open(parent, name);
        errdefer _ = c.close(reopened);
        const identity = try self.describe(reopened);
        if (!identity.same(granted)) return error.Changed;
        return .{ .fd = reopened, .identity = identity };
    }

    fn grantAccess(self: *Failure, parent: posix.fd_t, name: [*:0]const u8) error{Os}!Identity {
        if (builtin.os.tag == .linux) {
            const pinned = c.openat(parent, name, .{ .PATH = true, .DIRECTORY = true, .NOFOLLOW = true, .CLOEXEC = true });
            if (pinned == -1) return self.set(posix.errno(pinned));
            defer _ = c.close(pinned);
            const identity = try self.describe(pinned);
            var buffer: [32]u8 = undefined;
            const proc_path = std.mem.printSentinel(&buffer, "/proc/self/fd/{d}", .{pinned}, 0) catch return self.set(.NAMETOOLONG);
            try self.check(c.chmod(proc_path, @intCast(identity.mode & 0o7777 | owner_access)));
            return identity;
        }
        const identity = switch (observeAt(parent, name, false)) {
            .identity => |found| found,
            .errno => |errno| return self.set(errno),
        };
        if (!identity.directory()) return self.set(.ACCES);
        try self.check(c.fchmodat(parent, name, @intCast(identity.mode & 0o7777 | owner_access), c.AT.SYMLINK_NOFOLLOW));
        return identity;
    }
};
