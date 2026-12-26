//! archive.extract for XSH at the compatibility target: crates/xsh-archive's
//! extract.rs over the archive_list reader. Entries are staged in a private
//! directory beside or inside the destination and published only after the
//! archive and its outer decoder have been read to their ends.
const std = @import("std");
const rootfs = @import("rootfs");
const builtin = @import("builtin");
const archive_list = @import("archive_list.zig");
const archive_codec = @import("archive_codec.zig");
const host_stat = @import("host_stat.zig");
const types = @import("types.zig");

const c = std.c;
const posix = std.posix;
const Allocator = std.mem.Allocator;

pub const links_name = "archive.Links";
pub const Links = enum { Refuse, Contained, Verbatim };
pub const special_name = "archive.Special";
pub const Special = enum { Refuse, Create };
pub const modes_name = "archive.Modes";
pub const Modes = enum { Plain, Exact };
pub const ownership_name = "archive.Ownership";
pub const Ownership = enum { Ignore, Apply };

const enum_module = std.math.maxInt(u32);

pub fn policyType(table: *types.Table, arena: Allocator, comptime Policy: type) error{OutOfMemory}!types.Type {
    return table.enumeration(arena, enum_module, policyName(Policy), comptime std.meta.fieldNames(Policy), null);
}

pub fn policyName(comptime Policy: type) []const u8 {
    return switch (Policy) {
        Links => links_name,
        Special => special_name,
        Modes => modes_name,
        Ownership => ownership_name,
        else => @compileError("not an extraction policy"),
    };
}

/// The policy enum a module-qualified annotation such as archive.Links names.
pub fn moduleType(table: *types.Table, arena: Allocator, name: []const u8) error{OutOfMemory}!?types.Type {
    inline for (.{ Links, Special, Modes, Ownership }) |Policy| {
        if (std.mem.eql(u8, name, policyName(Policy)["archive.".len..])) {
            const value = try policyType(table, arena, Policy);
            return value;
        }
    }
    return null;
}

pub const Request = struct {
    source: archive_list.Source,
    /// The destination as the host names it, or relative to beneath.
    dest: []const u8,
    /// The directory FsRoot.extract confines the destination beneath.
    beneath: ?posix.fd_t = null,
    format: archive_list.Format,
    compression: archive_list.Compression = .auto,
    members: []const []const u8 = &.{},
    strip_components: u64 = 0,
    collision: archive_codec.Collision = .Refuse,
    links: Links = .Contained,
    special: Special = .Refuse,
    modes: Modes = .Plain,
    ownership: Ownership = .Ignore,
    limits: archive_list.Limits = .{},
};

/// An ArchiveError. errno names the host error behind an Open or Io
/// failure, whose message already holds that error's text.
pub const Failure = struct {
    kind: archive_codec.ErrorKind,
    message: []const u8,
    errno: ?posix.E = null,
    entry: ?[]const u8 = null,
    offset: ?u64 = null,
};

/// Extracts the archive request names, or returns why it did not. The
/// failure's text is allocated in arena; nothing else outlives the call.
pub fn extract(gpa: Allocator, arena: Allocator, io: std.Io, request: Request) error{OutOfMemory}!?Failure {
    var run: Run = .{ .gpa = gpa, .arena = arena, .io = io, .request = request, .names = .init(gpa) };
    defer run.deinit();
    run.execute() catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Failed => return run.failure,
    };
    return null;
}

const Error = error{ OutOfMemory, Failed };

const no_fd: posix.fd_t = -1;

/// Directory nesting the publication walks follow; deeper trees fail.
const max_depth = 4096;

/// Linux resolves at most 40 symbolic links in one path and macOS 32.
const max_followed_links = 40;

const Target = enum { fresh, existing };

const Run = struct {
    gpa: Allocator,
    arena: Allocator,
    io: std.Io,
    request: Request,
    failure: Failure = .{ .kind = .Io, .message = "" },
    listing: archive_list.Listing = undefined,
    listing_open: bool = false,
    names: std.heap.ArenaAllocator,
    filters: []const []const []const u8 = &.{},
    anchor: posix.fd_t = no_fd,
    relative: []const []const u8 = &.{},
    target: Target = .existing,
    holder: posix.fd_t = no_fd,
    leaf: [:0]const u8 = "",
    directory_mode: u32 = 0,
    created_anchor: posix.fd_t = no_fd,
    created: std.ArrayList([:0]const u8) = .empty,
    stage_name: ?[:0]const u8 = null,
    stage: posix.fd_t = no_fd,
    known_dirs: std.StringHashMapUnmanaged(void) = .empty,
    explicit_dirs: std.StringArrayHashMapUnmanaged(u32) = .empty,
    implicit_dirs: std.StringArrayHashMapUnmanaged(void) = .empty,
    seen: std.StringHashMapUnmanaged(void) = .empty,
    files: std.StringHashMapUnmanaged(void) = .empty,
    /// The staged symbolic links, each with its member's name.
    links: std.StringArrayHashMapUnmanaged([]const u8) = .empty,
    buffer: ?[]u8 = null,

    fn deinit(self: *Run) void {
        if (self.listing_open) self.listing.deinit();
        for ([_]posix.fd_t{ self.anchor, self.holder, self.created_anchor, self.stage }) |fd| {
            if (fd != no_fd) _ = c.close(fd);
        }
        if (self.buffer) |buffer| self.gpa.free(buffer);
        self.names.deinit();
        self.* = undefined;
    }

    fn state(self: *Run) Allocator {
        return self.names.allocator();
    }

    fn fail(self: *Run, kind: archive_codec.ErrorKind, entry: ?[]const u8, comptime format: []const u8, args: anytype) Error {
        self.failure = .{
            .kind = kind,
            .message = try std.fmt.allocPrint(self.arena, format, args),
            .entry = if (entry) |bytes| try self.arena.dupe(u8, bytes) else null,
        };
        return error.Failed;
    }

    fn failOs(self: *Run, kind: archive_codec.ErrorKind, code: posix.E, entry: ?[]const u8, context: ?[]const u8) Error {
        const text = try osMessage(self.arena, code);
        self.failure = .{
            .kind = kind,
            .message = if (context) |prefix| try std.fmt.allocPrint(self.arena, "{s}: {s}", .{ prefix, text }) else text,
            .errno = code,
            .entry = if (entry) |bytes| try self.arena.dupe(u8, bytes) else null,
        };
        return error.Failed;
    }

    /// The listing's failure, with entry naming the member being read.
    fn fromListing(self: *Run, err: archive_list.Error, entry: ?[]const u8) Error {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        const failure = self.listing.failure;
        const message = if (failure.errno) |code| try osMessage(self.arena, code) else try self.arena.dupe(u8, failure.message);
        const named = entry orelse failure.entry;
        self.failure = .{
            .kind = failure.kind,
            .message = message,
            .errno = failure.errno,
            .entry = if (named) |bytes| try self.arena.dupe(u8, bytes) else null,
            .offset = failure.offset,
        };
        return error.Failed;
    }

    fn execute(self: *Run) Error!void {
        const request = self.request;
        self.listing_open = true;
        self.listing.open(self.gpa, self.io, request.source, request.format, request.compression, &.{}, request.limits) catch |err| return self.fromListing(err, null);
        self.listing.bodies = true;
        const filters = try self.state().alloc([]const []const u8, request.members.len);
        for (request.members, filters) |member, *filter| filter.* = try self.normalize(member);
        self.filters = filters;
        if (request.beneath) |root| try self.anchorBeneath(root, request.dest) else try self.anchorFor(request.dest);
        errdefer self.abortOutOfMemory();
        self.stageAndPublish() catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            const primary = self.failure;
            if (try self.abort()) |cleanup| {
                self.failure = primary;
                self.failure.message = try std.fmt.allocPrint(self.arena, "{s}; cleanup failed: {s}", .{ primary.message, cleanup });
            } else self.failure = primary;
            return error.Failed;
        };
    }

    fn checkpoint(self: *Run) Error!void {
        if (self.request.limits.canceled.requested()) return self.fail(.Canceled, null, "operation canceled", .{});
    }

    fn stageAndPublish(self: *Run) Error!void {
        try self.checkpoint();
        try self.prepare();
        try self.openStage();
        self.buffer = try self.gpa.alloc(u8, 64 * 1024);
        while (self.listing.next() catch |err| return self.fromListing(err, null)) |meta| try self.apply(meta);
        try self.checkpoint();
        try self.checkLinks();
        try self.finishDirectories();
        try self.publish();
    }

    fn normalize(self: *Run, name: []const u8) Error![]const []const u8 {
        if (name.len != 0 and name[0] == '/') return self.fail(.Unsafe, name, "member name is absolute", .{});
        var parts: std.ArrayList([]const u8) = .empty;
        var it = std.mem.splitScalar(u8, name, '/');
        while (it.next()) |part| {
            if (part.len == 0 or std.mem.eql(u8, part, ".")) continue;
            if (std.mem.eql(u8, part, "..")) return self.fail(.Unsafe, name, "member name contains \x60..\x60", .{});
            if (std.mem.indexOfScalar(u8, part, 0) != null) return self.fail(.Unsafe, name, "member name contains a NUL byte", .{});
            try parts.append(self.state(), try self.state().dupe(u8, part));
        }
        return parts.items;
    }

    // Placement

    fn anchorFor(self: *Run, dest: []const u8) Error!void {
        const z = try self.state().dupeSentinel(u8, dest, 0);
        switch (lstat(c.AT.FDCWD, z)) {
            .stat => |stat| {
                const kind = stat.mode & posix.S.IFMT;
                if (kind == posix.S.IFDIR) return self.openAnchor(z);
                if (kind == posix.S.IFLNK) {
                    switch (host_stat.at(c.AT.FDCWD, z, true)) {
                        .stat => |followed| if (followed.mode & posix.S.IFMT == posix.S.IFDIR) return self.openAnchor(z),
                        .errno => |code| return self.failOs(.Open, code, null, null),
                    }
                }
                return self.fail(.Collision, null, "destination exists and is not a directory", .{});
            },
            .errno => |code| if (code != .NOENT) return self.failOs(.Open, code, null, null),
        }
        var missing: std.ArrayList([]const u8) = .empty;
        var existing: []const u8 = dest;
        while (existing.len != 0) {
            const existing_z = try self.state().dupeSentinel(u8, existing, 0);
            if (lstat(c.AT.FDCWD, existing_z) == .stat) break;
            const split = splitLast(existing) orelse break;
            try missing.append(self.state(), split.name);
            existing = split.parent;
        }
        if (missing.items.len == 0) return self.fail(.Options, null, "destination has no final name", .{});
        std.mem.reverse([]const u8, missing.items);
        self.relative = missing.items;
        try self.openAnchor(try self.state().dupeSentinel(u8, if (existing.len == 0) "." else existing, 0));
    }

    fn anchorBeneath(self: *Run, root: posix.fd_t, dest: []const u8) Error!void {
        if (dest.len != 0 and dest[0] == '/') return self.fail(.Options, null, "destination must be relative and contain no `..`", .{});
        var parts: std.ArrayList([]const u8) = .empty;
        var it = std.mem.splitScalar(u8, dest, '/');
        while (it.next()) |part| {
            if (part.len == 0 or std.mem.eql(u8, part, ".")) continue;
            if (std.mem.eql(u8, part, "..")) return self.fail(.Options, null, "destination must be relative and contain no `..`", .{});
            try parts.append(self.state(), part);
        }
        const fd = c.fcntl(root, c.F.DUPFD_CLOEXEC, @as(c_int, 3));
        if (fd < 0) return self.failOs(.Open, posix.errno(fd), null, null);
        self.anchor = fd;
        self.relative = parts.items;
    }

    fn openAnchor(self: *Run, path: [:0]const u8) Error!void {
        const fd = openRetry(c.AT.FDCWD, path, .{ .DIRECTORY = true, .CLOEXEC = true });
        if (fd < 0) return self.failOs(.Open, posix.errno(fd), null, null);
        self.anchor = fd;
    }

    fn prepare(self: *Run) Error!void {
        if (self.relative.len == 0) {
            self.target = .existing;
            self.holder = try self.openStrict(self.anchor, &.{}, .Open);
            return;
        }
        const parent = self.relative[0 .. self.relative.len - 1];
        switch (try self.metadata(self.anchor, self.relative)) {
            .stat => |stat| {
                if (stat.mode & posix.S.IFMT == posix.S.IFDIR) {
                    self.target = .existing;
                    self.holder = try self.openStrict(self.anchor, self.relative, .Open);
                    return;
                }
                return self.fail(.Collision, null, "destination exists and is not a directory", .{});
            },
            .errno => |code| if (code != .NOENT) return self.failOs(.Open, code, null, null),
        }
        try self.createParent(parent);
        self.target = .fresh;
        self.leaf = try self.state().dupeSentinel(u8, self.relative[self.relative.len - 1], 0);
        self.directory_mode = try self.probeDirectoryMode();
    }

    fn createParent(self: *Run, parent: []const []const u8) Error!void {
        var existing = parent.len;
        while (existing > 0) : (existing -= 1) {
            switch (try self.metadata(self.anchor, parent[0..existing])) {
                .stat => break,
                .errno => |code| if (code != .NOENT) return self.failOs(.Open, code, null, null),
            }
        }
        if (existing == parent.len) {
            self.holder = try self.openStrict(self.anchor, parent, .Open);
            return;
        }
        self.created_anchor = try self.openStrict(self.anchor, parent[0..existing], .Open);
        try self.created.ensureTotalCapacity(self.state(), parent.len - existing);
        for (existing..parent.len) |depth| {
            try self.checkpoint();
            const path = parent[existing .. depth + 1];
            const at = try self.locate(self.created_anchor, path, .Open);
            defer at.close();
            const name = try std.mem.joinZ(self.state(), "/", path);
            const code = posix.errno(c.mkdirat(at.dir, at.leaf, 0o777));
            if (code != .SUCCESS) return self.failOs(.Open, code, null, null);
            self.created.appendAssumeCapacity(name);
        }
        self.holder = try self.openStrict(self.created_anchor, parent[existing..], .Open);
    }

    fn rollback(self: *Run) Error!?[]const u8 {
        var failures: std.ArrayList(u8) = .empty;
        var index = self.created.items.len;
        while (index > 0) {
            index -= 1;
            const path = self.created.items[index];
            const code = removeDirAt(self.created_anchor, path);
            if (code != .SUCCESS) {
                if (failures.items.len != 0) try failures.appendSlice(self.arena, "; ");
                try failures.print(self.arena, "removing {s}: {s}", .{ path, try osMessage(self.arena, code) });
            }
        }
        self.created.clearRetainingCapacity();
        return if (failures.items.len == 0) null else failures.items;
    }

    fn probeDirectoryMode(self: *Run) Error!u32 {
        const name = try self.temporaryName("mode-");
        const made = posix.errno(c.mkdirat(self.holder, name, 0o777));
        if (made != .SUCCESS) return self.failOs(.Io, made, null, null);
        const stat = lstat(self.holder, name);
        const removed = posix.errno(c.unlinkat(self.holder, name, c.AT.REMOVEDIR));
        const mode = switch (stat) {
            .stat => |value| value.mode,
            .errno => |code| return self.failOs(.Io, code, null, null),
        };
        if (removed != .SUCCESS) return self.failOs(.Io, removed, null, null);
        return @as(u32, mode) & 0o2777;
    }

    /// A name for a directory that goes away again. An archive that could
    /// guess it could hold a link through it, and a later extraction could
    /// take the name.
    fn temporaryName(self: *Run, kind: []const u8) Error![:0]const u8 {
        var random: [8]u8 = undefined;
        self.io.randomSecure(&random) catch |err| switch (err) {
            error.EntropyUnavailable => return self.fail(.Io, null, "the system gave no random bytes for a temporary name", .{}),
            error.Canceled => return self.fail(.Canceled, null, "operation canceled", .{}),
        };
        return std.fmt.allocPrintSentinel(self.state(), ".xsh-archive-{s}{x}", .{ kind, &random }, 0);
    }

    fn openStage(self: *Run) Error!void {
        for (0..16) |_| {
            const name = try self.temporaryName("");
            const code = posix.errno(c.mkdirat(self.holder, name, 0o700));
            switch (code) {
                .SUCCESS => {
                    self.stage_name = name;
                    const fd = openRetry(self.holder, name, .{ .DIRECTORY = true, .NOFOLLOW = true, .CLOEXEC = true });
                    if (fd < 0) return self.failOs(.Io, posix.errno(fd), null, null);
                    self.stage = fd;
                    return;
                },
                .EXIST => {},
                else => return self.failOs(.Io, code, null, "creating the staging directory"),
            }
        }
        return self.fail(.Io, null, "could not create a unique staging directory", .{});
    }

    fn abortOutOfMemory(self: *Run) void {
        if (self.stage_name) |name| {
            const dir: std.Io.Dir = .{ .handle = self.holder };
            // ziglint-ignore: Z026 -- failed rollback can leave staging files, but must preserve OutOfMemory.
            dir.deleteTreeMinStackSize(self.io, name) catch {};
        }
        var index = self.created.items.len;
        while (index > 0) {
            index -= 1;
            _ = removeDirAt(self.created_anchor, self.created.items[index]);
        }
    }

    /// Removes the stage and any ancestors this extraction created; the
    /// text of what could not be removed, or null.
    fn abort(self: *Run) Error!?[]const u8 {
        var failures: std.ArrayList(u8) = .empty;
        if (self.stage_name) |name| {
            if (self.stage != no_fd) {
                _ = c.close(self.stage);
                self.stage = no_fd;
            }
            const code = try self.removeTree(self.holder, name, 0);
            self.stage_name = null;
            if (code != .SUCCESS) try failures.print(self.arena, "removing the staging directory: {s}", .{try osMessage(self.arena, code)});
        }
        if (self.created.items.len != 0) {
            if (self.holder != no_fd) {
                _ = c.close(self.holder);
                self.holder = no_fd;
            }
            if (try self.rollback()) |text| {
                if (failures.items.len != 0) try failures.appendSlice(self.arena, "; ");
                try failures.appendSlice(self.arena, text);
            }
        }
        return if (failures.items.len == 0) null else failures.items;
    }

    // Staging

    fn apply(self: *Run, meta: archive_list.Meta) Error!void {
        try self.checkpoint();
        const full = try self.normalize(meta.name);
        if (!self.selected(full)) return;
        if (full.len <= self.request.strip_components) return;
        const components = full[@intCast(self.request.strip_components)..];
        switch (meta.kind) {
            .Directory => try self.directory(meta, components),
            .File => try self.file(meta, components),
            .Symlink => try self.symlink(meta, components),
            .Hardlink => try self.hardlink(meta, components),
            .Fifo, .CharDevice, .BlockDevice => try self.special(meta, components),
            .Other => return self.fail(.Unsupported, meta.name, "member has an unsupported entry type", .{}),
        }
    }

    fn selected(self: *Run, components: []const []const u8) bool {
        if (self.filters.len == 0) return true;
        for (self.filters) |filter| {
            if (filter.len > components.len) continue;
            for (filter, components[0..filter.len]) |want, have| {
                if (!std.mem.eql(u8, want, have)) break;
            } else return true;
        }
        return false;
    }

    fn ensureParents(self: *Run, meta: archive_list.Meta, components: []const []const u8) Error!void {
        if (components.len < 2) return;
        for (1..components.len) |depth| {
            try self.checkpoint();
            const prefix = components[0..depth];
            const key = try joinPath(self.state(), prefix);
            if (self.known_dirs.contains(key)) continue;
            const at = try self.locate(self.stage, prefix, .Io);
            defer at.close();
            const code = posix.errno(c.mkdirat(at.dir, at.leaf, 0o700));
            switch (code) {
                .SUCCESS => try self.implicit_dirs.put(self.state(), key, {}),
                .EXIST => switch (lstat(at.dir, at.leaf)) {
                    .errno => |failed| return self.failOs(.Io, failed, meta.name, null),
                    .stat => |stat| switch (stat.mode & posix.S.IFMT) {
                        posix.S.IFDIR => {},
                        posix.S.IFLNK => return self.fail(.Unsafe, meta.name, "a parent of the member is a symbolic link", .{}),
                        else => return self.fail(.Collision, meta.name, "a parent of the member is not a directory", .{}),
                    },
                },
                else => return self.failOs(.Io, code, meta.name, null),
            }
            try self.known_dirs.put(self.state(), key, {});
        }
    }

    fn directory(self: *Run, meta: archive_list.Meta, components: []const []const u8) Error!void {
        if (components.len == 0) return;
        try self.ensureParents(meta, components);
        const key = try joinPath(self.state(), components);
        if (!self.known_dirs.contains(key)) {
            const at = try self.locate(self.stage, components, .Io);
            defer at.close();
            const code = posix.errno(c.mkdirat(at.dir, at.leaf, 0o700));
            switch (code) {
                .SUCCESS => {},
                .EXIST => {
                    const stat = switch (lstat(at.dir, at.leaf)) {
                        .stat => |value| value,
                        .errno => |failed| return self.failOs(.Io, failed, meta.name, null),
                    };
                    if (stat.mode & posix.S.IFMT != posix.S.IFDIR) {
                        if (self.request.collision != .Replace) return self.fail(.Collision, meta.name, "a directory member collides with a non-directory", .{});
                        const removed = posix.errno(c.unlinkat(at.dir, at.leaf, 0));
                        if (removed != .SUCCESS) return self.failOs(.Io, removed, meta.name, null);
                        _ = self.files.remove(key);
                        _ = self.links.orderedRemove(key);
                        const made = posix.errno(c.mkdirat(at.dir, at.leaf, 0o700));
                        if (made != .SUCCESS) return self.failOs(.Io, made, meta.name, null);
                    }
                },
                else => return self.failOs(.Io, code, meta.name, null),
            }
            try self.known_dirs.put(self.state(), key, {});
        }
        _ = self.implicit_dirs.orderedRemove(key);
        try self.explicit_dirs.put(self.state(), key, self.permissionBits(meta.mode orelse 0o755));
        try self.applyOwner(meta, components);
    }

    fn permissionBits(self: *Run, mode: u32) u32 {
        return switch (self.request.modes) {
            .Plain => mode & 0o777,
            .Exact => mode & 0o7777,
        };
    }

    fn applyOwner(self: *Run, meta: archive_list.Meta, components: []const []const u8) Error!void {
        if (self.request.ownership != .Apply) return;
        const uid = meta.uid orelse return;
        const gid = meta.gid orelse return;
        const at = try self.locate(self.stage, components, .Io);
        defer at.close();
        const code = posix.errno(c.fchownat(at.dir, at.leaf, uid, gid, c.AT.SYMLINK_NOFOLLOW));
        if (code != .SUCCESS) return self.failOs(.Io, code, meta.name, null);
    }

    fn prepareLeaf(self: *Run, meta: archive_list.Meta, components: []const []const u8) Error!bool {
        if (components.len == 0) return self.fail(.Unsafe, meta.name, "member names the extraction root", .{});
        try self.ensureParents(meta, components);
        const key = try joinPath(self.state(), components);
        const replacing = (try self.seen.fetchPut(self.state(), key, {})) != null;
        if (replacing and self.request.collision == .Refuse) return self.fail(.Collision, meta.name, "member name appears twice", .{});
        if (self.known_dirs.contains(key)) return self.fail(.Collision, meta.name, "a member collides with a directory of the same name", .{});
        if (replacing) {
            const at = try self.locate(self.stage, components, .Io);
            defer at.close();
            const code = posix.errno(c.unlinkat(at.dir, at.leaf, 0));
            switch (code) {
                .SUCCESS => {
                    _ = self.files.remove(key);
                    _ = self.links.orderedRemove(key);
                },
                .NOENT => {},
                else => return self.failOs(.Io, code, meta.name, null),
            }
        }
        return replacing;
    }

    fn file(self: *Run, meta: archive_list.Meta, components: []const []const u8) Error!void {
        if (meta.link_count) |count| if (count > 1 and meta.size == 0)
            return self.fail(.Unsupported, meta.name, "cpio hard-link sets store their data with the last link and are not supported", .{});
        _ = try self.prepareLeaf(meta, components);
        const at = try self.locate(self.stage, components, .Io);
        defer at.close();
        const fd = openRetry(at.dir, at.leaf, .{ .ACCMODE = .WRONLY, .CREAT = true, .EXCL = true, .NOFOLLOW = true, .CLOEXEC = true });
        if (fd < 0) return self.failOs(.Io, posix.errno(fd), meta.name, null);
        defer _ = c.close(fd);
        const buffer = self.buffer.?;
        if (self.listing.openSparse() catch |err| return self.fromListing(err, meta.name)) |extents| {
            for (extents) |extent| {
                try self.checkpoint();
                if (c.lseek(fd, @intCast(extent.start), c.SEEK.SET) < 0) return self.failOs(.Io, posix.errno(-1), meta.name, null);
                var left = extent.end - extent.start;
                while (left != 0) left -= (try self.copyBody(fd, buffer[0..@intCast(@min(left, buffer.len))], meta)) orelse
                    return self.fail(.Truncated, meta.name, "archive ended inside a sparse extent", .{});
            }
            // The file is new, so what no extent covers reads as zeros.
            const code = posix.errno(c.ftruncate(fd, @intCast(meta.size.?)));
            if (code != .SUCCESS) return self.failOs(.Io, code, meta.name, null);
        } else while (try self.copyBody(fd, buffer, meta)) |_| {}
        if (self.request.ownership == .Apply) if (meta.uid) |uid| if (meta.gid) |gid| {
            const code = posix.errno(c.fchown(fd, uid, gid));
            if (code != .SUCCESS) return self.failOs(.Io, code, meta.name, null);
        };
        const code = posix.errno(c.fchmod(fd, @intCast(self.permissionBits(meta.mode orelse 0o644))));
        if (code != .SUCCESS) return self.failOs(.Io, code, meta.name, null);
        try self.files.put(self.state(), try joinPath(self.state(), components), {});
    }

    /// Copies what one read of the member's body gives; null at its end.
    fn copyBody(self: *Run, fd: posix.fd_t, buffer: []u8, meta: archive_list.Meta) Error!?usize {
        const count = self.listing.readBody(buffer) catch |err| return self.fromListing(err, meta.name);
        if (count == 0) return null;
        var written: usize = 0;
        while (written < count) {
            try self.checkpoint();
            const step = c.write(fd, buffer[written..count].ptr, count - written);
            const code = posix.errno(step);
            if (code == .INTR) continue;
            if (code != .SUCCESS) return self.failOs(.Io, code, meta.name, null);
            written += @intCast(step);
        }
        return count;
    }

    fn symlink(self: *Run, meta: archive_list.Meta, components: []const []const u8) Error!void {
        const target = meta.link orelse "";
        if (target.len == 0) return self.fail(.Corrupt, meta.name, "symbolic link has no target", .{});
        switch (self.request.links) {
            .Refuse => return self.fail(.Unsafe, meta.name, "symbolic links are refused by the extraction policy", .{}),
            .Contained => try self.contained(meta.name, components, target),
            .Verbatim => {},
        }
        if (std.mem.indexOfScalar(u8, target, 0) != null) return self.fail(.Unsafe, meta.name, "link target contains a NUL byte", .{});
        _ = try self.prepareLeaf(meta, components);
        const at = try self.locate(self.stage, components, .Io);
        defer at.close();
        const code = posix.errno(c.symlinkat(try self.arena.dupeSentinel(u8, target, 0), at.dir, at.leaf));
        if (code != .SUCCESS) return self.failOs(.Io, code, meta.name, null);
        try self.applyOwner(meta, components);
        const key = try joinPath(self.state(), components);
        try self.files.put(self.state(), key, {});
        try self.links.put(self.state(), key, try self.state().dupe(u8, meta.name));
    }

    /// Follows each staged link through the other staged links and those the
    /// destination already has, before anything is published.
    fn checkLinks(self: *Run) Error!void {
        if (self.request.links != .Contained) return;
        for (self.links.keys(), self.links.values()) |link, entry| {
            try self.checkpoint();
            try self.checkLink(link, entry);
        }
    }

    /// Refuses a staged link that would turn a link of the destination outside.
    /// Each archive was right by itself: `t -> s/..` stays inside while there is
    /// no `s`, and no longer does once another archive brings `s -> .`.
    fn checkKeptLinks(self: *Run, relative: []const u8, depth: usize) Error!void {
        if (depth > max_depth) return;
        const found = self.children(self.holder, relative) catch |err| switch (err) {
            error.OutOfMemory => return err,
            // What cannot be listed was there before and is left as it is.
            error.Failed => return,
        };
        for (found) |child| {
            try self.checkpoint();
            if (depth == 0) if (self.stage_name) |stage| if (std.mem.eql(u8, stage, child.name)) continue;
            const path = try joinTwo(self.state(), relative, child.name);
            if (child.directory) {
                try self.checkKeptLinks(path, depth + 1);
            } else if (child.link and try self.leadsOutside(path, path, &.{ self.stage, self.holder }) and
                !try self.leadsOutside(path, path, &.{self.holder}))
                return self.fail(.Unsafe, null, "a link of the destination, {s}, would lead outside it through a link of the archive", .{path});
        }
    }

    fn checkLink(self: *Run, link: []const u8, entry: []const u8) Error!void {
        const both = [_]posix.fd_t{ self.stage, self.holder };
        if (try self.leadsOutside(link, entry, both[0..if (self.target == .existing) 2 else 1]))
            return self.fail(.Unsafe, entry, "symbolic link target escapes the extraction root through another link", .{});
    }

    /// Follows link, looking for each part in roots, the first that has it first.
    fn leadsOutside(self: *Run, link: []const u8, entry: []const u8, roots: []const posix.fd_t) Error!bool {
        var pending: std.ArrayList([]const u8) = .empty;
        try self.pushParts(&pending, link);
        var reached: std.ArrayList([]const u8) = .empty;
        var followed: usize = 0;
        while (pending.pop()) |part| {
            if (part.len == 0 or std.mem.eql(u8, part, ".")) continue;
            if (std.mem.eql(u8, part, "..")) {
                // After a name that is not there, or not a directory, this counts against the text, as in XSH.
                if (reached.pop() == null) return true;
                continue;
            }
            try reached.append(self.state(), part);
            const target = try self.linkAt(roots, try joinPath(self.state(), reached.items), entry) orelse continue;
            // Only a link that was in the destination can be absolute.
            if (target.len != 0 and target[0] == '/') return true;
            followed += 1;
            if (followed > max_followed_links) return false;
            _ = reached.pop();
            try self.pushParts(&pending, target);
        }
        return false;
    }

    /// Pushes a path's parts so that the first one is popped first.
    fn pushParts(self: *Run, pending: *std.ArrayList([]const u8), path: []const u8) Error!void {
        var it = std.mem.splitBackwardsScalar(u8, path, '/');
        while (it.next()) |part| try pending.append(self.state(), part);
    }

    /// The target of the link at path, if the first root that has the path holds a link there.
    fn linkAt(self: *Run, roots: []const posix.fd_t, path: []const u8, entry: []const u8) Error!?[]const u8 {
        for (roots) |root| {
            switch (try self.metadataPath(root, path)) {
                .stat => |stat| return if (stat.mode & posix.S.IFMT == posix.S.IFLNK) try self.readLink(root, path, entry) else null,
                .errno => |code| switch (code) {
                    // The destination can have a link where the stage has a directory.
                    .NOENT, .NOTDIR, .NAMETOOLONG, .LOOP => {},
                    else => return self.failOs(.Io, code, entry, null),
                },
            }
        }
        return null;
    }

    fn readLink(self: *Run, root: posix.fd_t, path: []const u8, entry: []const u8) Error![]const u8 {
        const at = try self.atPath(root, path);
        defer at.close();
        var buffer: [std.fs.max_path_bytes]u8 = undefined;
        const count = c.readlinkat(at.dir, at.leaf, &buffer, buffer.len);
        const code = posix.errno(count);
        if (code != .SUCCESS) return self.failOs(.Io, code, entry, null);
        return self.state().dupe(u8, buffer[0..@intCast(count)]);
    }

    fn contained(self: *Run, entry: []const u8, link: []const []const u8, target: []const u8) Error!void {
        if (target[0] == '/') return self.fail(.Unsafe, entry, "symbolic link target is absolute", .{});
        var depth = link.len -| 1;
        var it = std.mem.splitScalar(u8, target, '/');
        while (it.next()) |part| {
            if (part.len == 0 or std.mem.eql(u8, part, ".")) continue;
            if (std.mem.eql(u8, part, "..")) {
                if (depth == 0) return self.fail(.Unsafe, entry, "symbolic link target escapes the extraction root", .{});
                depth -= 1;
            } else depth += 1;
        }
    }

    fn hardlink(self: *Run, meta: archive_list.Meta, components: []const []const u8) Error!void {
        if (self.request.links == .Refuse) return self.fail(.Unsafe, meta.name, "hard links are refused by the extraction policy", .{});
        const target_name = meta.link orelse return self.fail(.Corrupt, meta.name, "hard link has no target", .{});
        const target_full = try self.normalize(target_name);
        if (target_full.len <= self.request.strip_components) return self.fail(.Unsafe, meta.name, "hard link target is stripped out of the extracted tree", .{});
        const target = target_full[@intCast(self.request.strip_components)..];
        if (!self.files.contains(try joinPath(self.state(), target))) return self.fail(.Unsafe, meta.name, "hard link target is not an earlier regular file of this extraction", .{});
        const from = try self.locate(self.stage, target, .Io);
        defer from.close();
        switch (lstat(from.dir, from.leaf)) {
            .errno => |code| return self.failOs(.Io, code, meta.name, null),
            .stat => |stat| if (stat.mode & posix.S.IFMT != posix.S.IFREG) return self.fail(.Unsafe, meta.name, "hard link target is not a regular file", .{}),
        }
        _ = try self.prepareLeaf(meta, components);
        const to = try self.locate(self.stage, components, .Io);
        defer to.close();
        const code = posix.errno(c.linkat(from.dir, from.leaf, to.dir, to.leaf, 0));
        if (code != .SUCCESS) return self.failOs(.Io, code, meta.name, null);
        try self.files.put(self.state(), try joinPath(self.state(), components), {});
    }

    fn special(self: *Run, meta: archive_list.Meta, components: []const []const u8) Error!void {
        if (self.request.special == .Refuse) return self.fail(.Unsafe, meta.name, "special files are refused by the extraction policy", .{});
        const device = meta.device orelse .{ 0, 0 };
        _ = try self.prepareLeaf(meta, components);
        const mode = self.permissionBits(meta.mode orelse 0o600);
        const at = try self.locate(self.stage, components, .Io);
        defer at.close();
        const made = switch (meta.kind) {
            .Fifo => mkfifoat(at.dir, at.leaf, @intCast(mode)),
            .CharDevice => mknodat(at.dir, at.leaf, @intCast(mode | posix.S.IFCHR), makeDevice(device[0], device[1])),
            else => mknodat(at.dir, at.leaf, @intCast(mode | posix.S.IFBLK), makeDevice(device[0], device[1])),
        };
        if (made != 0) return self.failOs(.Io, posix.errno(made), meta.name, null);
        const chmod = posix.errno(c.fchmodat(at.dir, at.leaf, @intCast(mode), 0));
        if (chmod != .SUCCESS) return self.failOs(.Io, chmod, meta.name, null);
        try self.applyOwner(meta, components);
        if (self.request.ownership == .Apply and mode & 0o6000 != 0) {
            const code = posix.errno(c.fchmodat(at.dir, at.leaf, @intCast(mode), 0));
            if (code != .SUCCESS) return self.failOs(.Io, code, meta.name, null);
        }
        try self.files.put(self.state(), try joinPath(self.state(), components), {});
    }

    fn finishDirectories(self: *Run) Error!void {
        const Mode = struct { path: []const u8, depth: usize, mode: u32 };
        var modes: std.ArrayList(Mode) = .empty;
        for (self.implicit_dirs.keys()) |path| try modes.append(self.state(), .{ .path = path, .depth = depthOf(path), .mode = 0o755 });
        for (self.explicit_dirs.keys(), self.explicit_dirs.values()) |path, mode| try modes.append(self.state(), .{ .path = path, .depth = depthOf(path), .mode = mode });
        std.mem.sort(Mode, modes.items, {}, struct {
            fn deeper(_: void, left: Mode, right: Mode) bool {
                if (left.depth != right.depth) return left.depth > right.depth;
                return componentOrder(right.path, left.path);
            }
        }.deeper);
        const inherited: u32 = switch (self.request.modes) {
            .Plain => switch (lstat(self.stage, ".")) {
                .stat => |stat| stat.mode & 0o2000,
                .errno => |code| return self.failOs(.Io, code, null, "reading the staging directory mode"),
            },
            .Exact => 0,
        };
        for (modes.items) |entry| {
            try self.checkpoint();
            if (self.target == .existing and try self.isDirectory(self.holder, entry.path)) continue;
            const code = try self.setMode(self.stage, entry.path, entry.mode | inherited);
            if (code != .SUCCESS) return self.failOs(.Io, code, null, "setting a directory mode");
        }
        if (self.target == .fresh) {
            const code = try self.setMode(self.holder, self.stage_name.?, self.directory_mode);
            if (code != .SUCCESS) return self.failOs(.Io, code, null, "setting the destination mode");
        }
    }

    fn isDirectory(self: *Run, base: posix.fd_t, path: []const u8) Error!bool {
        const at = self.atPath(base, path) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else false;
        defer at.close();
        return switch (lstat(at.dir, at.leaf)) {
            .stat => |stat| stat.mode & posix.S.IFMT == posix.S.IFDIR,
            .errno => false,
        };
    }

    fn setMode(self: *Run, base: posix.fd_t, path: []const u8, mode: u32) Error!posix.E {
        const at = self.atPath(base, path) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else self.failure.errno orelse .IO;
        defer at.close();
        const fd = openRetry(at.dir, at.leaf, .{ .NOFOLLOW = true, .NONBLOCK = true, .CLOEXEC = true });
        if (fd < 0) return posix.errno(fd);
        defer _ = c.close(fd);
        return posix.errno(c.fchmod(fd, @intCast(mode)));
    }

    // Publication

    fn publish(self: *Run) Error!void {
        try self.checkpoint();
        const stage_name = self.stage_name.?;
        switch (self.target) {
            .fresh => {
                const code = posix.errno(renameNoReplace(self.holder, stage_name, self.holder, self.leaf));
                switch (code) {
                    .SUCCESS => {
                        self.stage_name = null;
                        self.created.clearRetainingCapacity();
                    },
                    .EXIST => return self.fail(.Collision, null, "destination appeared during extraction", .{}),
                    else => return self.failOs(.Io, code, null, "publishing the extracted tree"),
                }
            },
            .existing => {
                if (self.request.collision == .Refuse) try self.checkConflicts("", 0);
                if (self.request.links == .Contained and self.links.count() != 0) try self.checkKeptLinks("", 0);
                var published: u64 = 0;
                self.merge("", &published, 0) catch |err| {
                    if (err == error.Failed and published > 0)
                        self.failure.message = try std.fmt.allocPrint(self.arena, "{d} entries were already published: {s}", .{ published, self.failure.message });
                    return err;
                };
                _ = c.close(self.stage);
                self.stage = no_fd;
                const code = try self.removeTree(self.holder, stage_name, 0);
                self.stage_name = null;
                if (code != .SUCCESS) return self.failOs(.Io, code, null, null);
            },
        }
    }

    const Child = struct { name: []const u8, directory: bool, link: bool };

    fn children(self: *Run, base: posix.fd_t, path: []const u8) Error![]Child {
        const flags: c.O = .{ .DIRECTORY = true, .NOFOLLOW = true, .CLOEXEC = true };
        const fd = if (path.len == 0) openRetry(base, ".", flags) else blk: {
            const at = try self.atPath(base, path);
            defer at.close();
            break :blk openRetry(at.dir, at.leaf, flags);
        };
        if (fd < 0) return self.failOs(.Io, posix.errno(fd), null, null);
        const dir = c.fdopendir(fd) orelse {
            const code = posix.errno(@as(c_int, -1));
            _ = c.close(fd);
            return self.failOs(.Io, code, null, null);
        };
        defer _ = c.closedir(dir);
        var list: std.ArrayList(Child) = .empty;
        while (c.readdir(dir)) |entry| {
            const name = std.mem.sliceTo(@as([*:0]const u8, @ptrCast(&entry.name)), 0);
            if (std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) continue;
            var child: Child = .{ .name = try self.state().dupe(u8, name), .directory = entry.type == c.DT.DIR, .link = entry.type == c.DT.LNK };
            if (entry.type == c.DT.UNKNOWN) switch (lstat(fd, try self.state().dupeSentinel(u8, name, 0))) {
                .stat => |stat| {
                    child.directory = stat.mode & posix.S.IFMT == posix.S.IFDIR;
                    child.link = stat.mode & posix.S.IFMT == posix.S.IFLNK;
                },
                .errno => |code| return self.failOs(.Io, code, null, null),
            };
            try list.append(self.state(), child);
        }
        return list.items;
    }

    fn checkConflicts(self: *Run, relative: []const u8, depth: usize) Error!void {
        if (depth > max_depth) return self.failOs(.Io, .NAMETOOLONG, relative, null);
        const stage_path = try joinTwo(self.state(), self.stage_name.?, relative);
        for (try self.children(self.holder, stage_path)) |child| {
            try self.checkpoint();
            const path = try joinTwo(self.state(), relative, child.name);
            switch (try self.metadataPath(self.holder, path)) {
                .errno => |code| if (code != .NOENT) return self.failOs(.Io, code, null, null),
                .stat => |stat| {
                    if (child.directory and stat.mode & posix.S.IFMT == posix.S.IFDIR) {
                        try self.checkConflicts(path, depth + 1);
                    } else return self.fail(.Collision, path, "destination already has {s}", .{path});
                },
            }
        }
    }

    fn merge(self: *Run, relative: []const u8, published: *u64, depth: usize) Error!void {
        if (depth > max_depth) return self.failOs(.Io, .NAMETOOLONG, relative, null);
        const stage_path = try joinTwo(self.state(), self.stage_name.?, relative);
        for (try self.children(self.holder, stage_path)) |child| {
            try self.checkpoint();
            const path = try joinTwo(self.state(), relative, child.name);
            const from = try joinTwo(self.state(), self.stage_name.?, path);
            switch (try self.metadataPath(self.holder, path)) {
                .errno => |code| {
                    if (code != .NOENT) return self.failOs(.Io, code, null, null);
                    try self.renameIn(from, path, false);
                    published.* += 1;
                },
                .stat => |stat| {
                    const existing_directory = stat.mode & posix.S.IFMT == posix.S.IFDIR;
                    if (child.directory and existing_directory) {
                        try self.merge(path, published, depth + 1);
                    } else if (child.directory and self.request.collision == .Replace) {
                        const at = try self.atPath(self.holder, path);
                        defer at.close();
                        const removed = posix.errno(c.unlinkat(at.dir, at.leaf, 0));
                        if (removed != .SUCCESS) return self.failOs(.Io, removed, path, null);
                        try self.renameIn(from, path, false);
                        published.* += 1;
                    } else {
                        if (self.request.collision == .Refuse or existing_directory) return self.fail(.Collision, path, "destination already has {s}", .{path});
                        try self.renameIn(from, path, true);
                        published.* += 1;
                    }
                },
            }
        }
    }

    fn renameIn(self: *Run, from: []const u8, to: []const u8, replace: bool) Error!void {
        const source = try self.atPath(self.holder, from);
        defer source.close();
        const dest = try self.atPath(self.holder, to);
        defer dest.close();
        const rc = if (replace) c.renameat(source.dir, source.leaf, dest.dir, dest.leaf) else renameNoReplace(source.dir, source.leaf, dest.dir, dest.leaf);
        const code = posix.errno(rc);
        if (code == .SUCCESS) return;
        if (code == .EXIST) return self.fail(.Collision, to, "{s} appeared in the destination during publication", .{to});
        return self.failOs(.Io, code, to, null);
    }

    /// Removes path below base and everything in it; the first host error.
    fn removeTree(self: *Run, base: posix.fd_t, path: []const u8, depth: usize) Error!posix.E {
        if (depth > max_depth) return .NAMETOOLONG;
        const at = self.atPath(base, path) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else self.failure.errno orelse .IO;
        defer at.close();
        switch (lstat(at.dir, at.leaf)) {
            .errno => |code| return if (code == .NOENT) .SUCCESS else code,
            .stat => |stat| if (stat.mode & posix.S.IFMT != posix.S.IFDIR) return posix.errno(c.unlinkat(at.dir, at.leaf, 0)),
        }
        _ = try self.setMode(base, path, 0o700);
        const entries = self.children(base, path) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else self.failure.errno orelse .IO;
        for (entries) |child| {
            const code = try self.removeTree(base, try joinTwo(self.state(), path, child.name), depth + 1);
            if (code != .SUCCESS) return code;
        }
        return posix.errno(c.unlinkat(at.dir, at.leaf, c.AT.REMOVEDIR));
    }

    fn removeDirAt(base: posix.fd_t, path: [:0]const u8) posix.E {
        const split = std.mem.lastIndexOfScalar(u8, path, '/') orelse return posix.errno(c.unlinkat(base, path, c.AT.REMOVEDIR));
        const parent = switch (rootfs.confine.openObservation(base, path[0..split], .directory_no_symlinks)) {
            .fd => |fd| fd,
            .errno => |code| return code,
            .invalid_path => return .INVAL,
        };
        defer _ = c.close(parent);
        return posix.errno(c.unlinkat(parent, path[split + 1 ..], c.AT.REMOVEDIR));
    }

    // Handle-relative lookups: every directory on the way is opened without
    // following a symbolic link.

    const At = struct {
        dir: posix.fd_t,
        owned: bool,
        leaf: [:0]const u8,

        fn close(found: At) void {
            if (found.owned) _ = c.close(found.dir);
        }
    };

    fn locate(self: *Run, base: posix.fd_t, components: []const []const u8, kind: archive_codec.ErrorKind) Error!At {
        std.debug.assert(components.len > 0);
        const leaf = try self.state().dupeSentinel(u8, components[components.len - 1], 0);
        const parent = if (components.len == 1) base else try self.openStrict(base, components[0 .. components.len - 1], kind);
        return .{ .dir = parent, .owned = components.len > 1, .leaf = leaf };
    }

    fn atPath(self: *Run, base: posix.fd_t, path: []const u8) Error!At {
        var parts: std.ArrayList([]const u8) = .empty;
        var it = std.mem.splitScalar(u8, path, '/');
        while (it.next()) |part| if (part.len != 0) try parts.append(self.state(), part);
        return self.locate(base, parts.items, .Io);
    }

    fn openStrict(self: *Run, base: posix.fd_t, components: []const []const u8, kind: archive_codec.ErrorKind) Error!posix.fd_t {
        const path = if (components.len == 0) "." else try joinPath(self.state(), components);
        return switch (rootfs.confine.openObservation(base, path, .directory_no_symlinks)) {
            .fd => |fd| fd,
            .errno => |code| self.failOs(kind, code, null, null),
            .invalid_path => self.failOs(kind, .INVAL, null, null),
        };
    }

    fn metadata(self: *Run, base: posix.fd_t, components: []const []const u8) Error!Stat {
        const found = self.locate(base, components, .Open) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Failed => return .{ .errno = self.failure.errno orelse .IO },
        };
        defer found.close();
        return lstat(found.dir, found.leaf);
    }

    fn metadataPath(self: *Run, base: posix.fd_t, path: []const u8) Error!Stat {
        const found = self.atPath(base, path) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Failed => return .{ .errno = self.failure.errno orelse .IO },
        };
        defer found.close();
        return lstat(found.dir, found.leaf);
    }
};

const Stat = host_stat.Observation;

fn lstat(dir: posix.fd_t, path: [*:0]const u8) Stat {
    return host_stat.at(dir, path, false);
}

fn openRetry(dir: posix.fd_t, path: [*:0]const u8, flags: c.O) c_int {
    while (true) {
        const fd = c.openat(dir, path, flags, @as(c.mode_t, 0o600));
        if (fd < 0 and posix.errno(fd) == .INTR) continue;
        return fd;
    }
}

const Split = struct { parent: []const u8, name: []const u8 };

/// The final normal component of a host path and the path before it, as
/// Rust's Path::file_name and Path::parent read them.
fn splitLast(path: []const u8) ?Split {
    var end = path.len;
    while (true) {
        while (end > 1 and path[end - 1] == '/') end -= 1;
        const start = if (std.mem.lastIndexOfScalar(u8, path[0..end], '/')) |slash| slash + 1 else 0;
        const name = path[start..end];
        if (name.len == 0 or std.mem.eql(u8, name, "..")) return null;
        var parent_end = start;
        while (parent_end > 1 and path[parent_end - 1] == '/') parent_end -= 1;
        if (std.mem.eql(u8, name, ".")) {
            if (start == 0) return null;
            end = parent_end;
            continue;
        }
        return .{ .parent = path[0..parent_end], .name = name };
    }
}

fn joinPath(arena: Allocator, components: []const []const u8) error{OutOfMemory}![]const u8 {
    return std.mem.join(arena, "/", components);
}

fn joinTwo(arena: Allocator, base: []const u8, name: []const u8) error{OutOfMemory}![]const u8 {
    if (base.len == 0) return arena.dupe(u8, name);
    if (name.len == 0) return arena.dupe(u8, base);
    return std.fmt.allocPrint(arena, "{s}/{s}", .{ base, name });
}

fn depthOf(path: []const u8) usize {
    return std.mem.count(u8, path, "/") + 1;
}

/// Whether left sorts before right compared component by component.
fn componentOrder(left: []const u8, right: []const u8) bool {
    var l = std.mem.splitScalar(u8, left, '/');
    var r = std.mem.splitScalar(u8, right, '/');
    while (true) {
        const a = l.next() orelse return r.peek() != null;
        const b = r.next() orelse return false;
        switch (std.mem.order(u8, a, b)) {
            .lt => return true,
            .gt => return false,
            .eq => {},
        }
    }
}

fn renameNoReplace(from_dir: posix.fd_t, from: [*:0]const u8, to_dir: posix.fd_t, to: [*:0]const u8) c_int {
    if (builtin.os.tag == .linux) {
        const rc = std.os.linux.renameat2(from_dir, from, to_dir, to, .{ .NOREPLACE = true });
        if (std.os.linux.errno(rc) == .SUCCESS) return 0;
        c._errno().* = @intFromEnum(std.os.linux.errno(rc));
        return -1;
    }
    return c.renameatx_np(from_dir, from, to_dir, to, .{ .EXCL = true });
}

fn makeDevice(major: u32, minor: u32) c.dev_t {
    if (builtin.os.tag == .linux) {
        const wide: u64 = (@as(u64, major & 0xfffff000) << 32) | (@as(u64, major & 0xfff) << 8) | (@as(u64, minor & 0xffffff00) << 12) | (minor & 0xff);
        return @bitCast(wide);
    }
    return @bitCast((major << 24) | (minor & 0xffffff));
}

extern "c" fn mkfifoat(dir: posix.fd_t, path: [*:0]const u8, mode: c.mode_t) c_int;
extern "c" fn mknodat(dir: posix.fd_t, path: [*:0]const u8, mode: c.mode_t, device: c.dev_t) c_int;
extern "c" fn strerror(c_int) [*:0]const u8;

fn osMessage(arena: Allocator, code: posix.E) error{OutOfMemory}![]const u8 {
    const number = @intFromEnum(code);
    return std.fmt.allocPrint(arena, "{s} (os error {d})", .{ std.mem.span(strerror(@intCast(number))), number });
}

fn testTar(gpa: Allocator, members: []const struct { []const u8, u8, []const u8, []const u8 }) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    for (members) |member| {
        var header: [512]u8 = @splat(0);
        @memcpy(header[0..member[0].len], member[0]);
        _ = try std.fmt.bufPrint(header[100..108], "{o:0>7}", .{0o644});
        _ = try std.fmt.bufPrint(header[108..116], "{o:0>7}", .{0});
        _ = try std.fmt.bufPrint(header[116..124], "{o:0>7}", .{0});
        _ = try std.fmt.bufPrint(header[124..136], "{o:0>11}", .{member[3].len});
        _ = try std.fmt.bufPrint(header[136..148], "{o:0>11}", .{0});
        header[156] = member[1];
        @memcpy(header[157..][0..member[2].len], member[2]);
        @memcpy(header[257..263], "ustar\x00");
        @memcpy(header[263..265], "00");
        @memset(header[148..156], ' ');
        var sum: u32 = 0;
        for (header) |byte| sum += byte;
        _ = try std.fmt.bufPrint(header[148..156], "{o:0>7}\x00", .{sum});
        try out.appendSlice(gpa, &header);
        try out.appendSlice(gpa, member[3]);
        try out.appendNTimes(gpa, 0, (512 - member[3].len % 512) % 512);
    }
    try out.appendNTimes(gpa, 0, 1024);
    return out.toOwnedSlice(gpa);
}

fn testExtract(tar: []const u8, dest: []const u8, request: Request) !?Failure {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var full = request;
    full.source = .{ .bytes = tar };
    full.dest = dest;
    const failure = try extract(std.testing.allocator, arena_state.allocator(), std.testing.io, full) orelse return null;
    return .{ .kind = failure.kind, .message = "", .entry = null };
}

test "archive extraction cancels before publication and rolls back each allocation failure" {
    const testing = std.testing;
    const gpa = testing.allocator;
    const tar = try testTar(gpa, &.{.{ "pkg/item", '0', "", "value" }});
    defer gpa.free(tar);
    const Case = struct {
        count: usize = 0,
        stop: ?usize = null,

        fn poll(context: *anyopaque) bool {
            const self: *@This() = @ptrCast(@alignCast(context));
            self.count += 1;
            return self.stop == self.count;
        }

        fn exercise(heap: Allocator, data: []const u8, stop: ?usize) !usize {
            var tmp = testing.tmpDir(.{});
            defer tmp.cleanup();
            var arena = std.heap.ArenaAllocator.init(heap);
            defer arena.deinit();
            var probe: @This() = .{ .stop = stop };
            const failure = extract(heap, arena.allocator(), testing.io, .{
                .source = .{ .bytes = data }, .format = .tar, .dest = "parent/new/out", .beneath = tmp.dir.handle,
                .limits = .{ .canceled = .{ .scoped = .{ .context = &probe, .check = poll } } },
            }) catch |err| {
                try testing.expectEqual(posix.E.NOENT, lstat(tmp.dir.handle, "parent").errno);
                return err;
            };
            if (stop != null) {
                try testing.expectEqual(archive_codec.ErrorKind.Canceled, failure.?.kind);
                try testing.expectEqual(posix.E.NOENT, lstat(tmp.dir.handle, "parent").errno);
            } else {
                try testing.expect(failure == null);
                try testing.expect(lstat(tmp.dir.handle, "parent/new/out/pkg/item") == .stat);
            }
            return probe.count;
        }

        fn allocation(heap: Allocator, data: []const u8) !void {
            _ = try exercise(heap, data, null);
        }
    };
    const last = try Case.exercise(gpa, tar, null);
    try testing.expect(last > 2);
    _ = try Case.exercise(gpa, tar, last);
    try testing.checkAllAllocationFailures(gpa, Case.allocation, .{tar});
}

test "parallel archive input rejects a FIFO without waiting for a writer" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectEqual(@as(c_int, 0), mkfifoat(tmp.dir.handle, "pipe", 0o600));
    const pipe = try std.fmt.allocPrintSentinel(arena.allocator(), ".zig-cache/tmp/{s}/pipe", .{tmp.sub_path}, 0);
    const failure = try extract(std.testing.allocator, arena.allocator(), std.testing.io, .{
        .source = .{ .path = pipe }, .format = .tar, .dest = "out", .beneath = tmp.dir.handle,
        .limits = .{ .regular_file_only = true },
    });
    try std.testing.expectEqual(archive_codec.ErrorKind.Unsupported, failure.?.kind);
    try std.testing.expectEqual(posix.E.NOENT, lstat(tmp.dir.handle, "out").errno);
}

test "archive extract preserves the inherited set-group-ID bit" {
    if (builtin.os.tag != .linux) return;
    const gpa = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const base = try std.fmt.allocPrintSentinel(gpa, ".zig-cache/tmp/{s}", .{tmp.sub_path}, 0);
    defer gpa.free(base);
    try std.testing.expectEqual(@as(c_int, 0), c.fchmodat(c.AT.FDCWD, base, @intCast(0o2755), 0));
    const tar = try testTar(gpa, &.{
        .{ "pkg/a.txt", '0', "", "alpha\n" },
    });
    defer gpa.free(tar);
    const out = try std.fmt.allocPrint(gpa, "{s}/new/out", .{base});
    defer gpa.free(out);
    try std.testing.expectEqual(@as(?Failure, null), try testExtract(tar, out, .{ .source = undefined, .dest = undefined, .format = .tar }));
    const out_z = try std.fmt.allocPrintSentinel(gpa, "{s}", .{out}, 0);
    defer gpa.free(out_z);
    try std.testing.expect(lstat(c.AT.FDCWD, out_z).stat.mode & 0o2000 != 0);
    const member_dir = try std.fmt.allocPrintSentinel(gpa, "{s}/pkg", .{out}, 0);
    defer gpa.free(member_dir);
    try std.testing.expect(lstat(c.AT.FDCWD, member_dir).stat.mode & 0o2000 != 0);
}

test "archive extract publishes a tree with its hard link and refuses an escape" {
    const gpa = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const base = try std.fmt.allocPrint(gpa, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    defer gpa.free(base);
    const tar = try testTar(gpa, &.{
        .{ "pkg/a.txt", '0', "", "alpha\n" },
        .{ "pkg/b.txt", '1', "pkg/a.txt", "" },
        .{ "pkg/link", '2', "a.txt", "" },
    });
    defer gpa.free(tar);
    const out = try std.fmt.allocPrint(gpa, "{s}/new/out", .{base});
    defer gpa.free(out);
    try std.testing.expectEqual(@as(?Failure, null), try testExtract(tar, out, .{ .source = undefined, .dest = undefined, .format = .tar, .strip_components = 1 }));
    const copy = try std.fmt.allocPrintSentinel(gpa, "{s}/b.txt", .{out}, 0);
    defer gpa.free(copy);
    const original = try std.fmt.allocPrintSentinel(gpa, "{s}/a.txt", .{out}, 0);
    defer gpa.free(original);
    const copy_stat = lstat(c.AT.FDCWD, copy).stat;
    try std.testing.expectEqual(lstat(c.AT.FDCWD, original).stat.inode, copy_stat.inode);
    try std.testing.expectEqual(archive_codec.ErrorKind.Collision, (try testExtract(tar, out, .{ .source = undefined, .dest = undefined, .format = .tar, .strip_components = 1 })).?.kind);

    const escape = try testTar(gpa, &.{ .{ "ok.txt", '0', "", "fine\n" }, .{ "up", '2', "../outside", "" } });
    defer gpa.free(escape);
    const refused = try std.fmt.allocPrint(gpa, "{s}/missing/refused", .{base});
    defer gpa.free(refused);
    try std.testing.expectEqual(archive_codec.ErrorKind.Unsafe, (try testExtract(escape, refused, .{ .source = undefined, .dest = undefined, .format = .tar })).?.kind);
    const parent = try std.fmt.allocPrintSentinel(gpa, "{s}/missing", .{base}, 0);
    defer gpa.free(parent);
    try std.testing.expectEqual(posix.E.NOENT, lstat(c.AT.FDCWD, parent).errno);
}

const Member = struct { []const u8, u8, []const u8, []const u8 };

/// Extracts members into dest below tmp, and returns the failure's kind.
fn testLinks(tmp: *std.testing.TmpDir, dest: []const u8, collision: archive_codec.Collision, members: []const Member) !?archive_codec.ErrorKind {
    const gpa = std.testing.allocator;
    const tar = try testTar(gpa, @ptrCast(members));
    defer gpa.free(tar);
    const failure = try testExtract(tar, dest, .{ .source = undefined, .dest = undefined, .beneath = tmp.dir.handle, .format = .tar, .collision = collision });
    return if (failure) |found| found.kind else null;
}

test "archive extract resolves a link target through the other links" {
    const testing = std.testing;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const refused = [_][]const Member{
        &.{ .{ "s", '2', ".", "" }, .{ "t", '2', "s/..", "" } },
        &.{ .{ "t", '2', "s/../outside", "" }, .{ "s", '2', ".", "" } },
        &.{ .{ "d/up", '2', "..", "" }, .{ "t", '2', "d/up/..", "" } },
        &.{ .{ "d/up", '2', "../d/../d/t/..", "" }, .{ "d/t", '2', "..", "" } },
    };
    for (refused) |members| {
        try testing.expectEqual(archive_codec.ErrorKind.Unsafe, (try testLinks(&tmp, "out", .Refuse, members)).?);
        try testing.expectEqual(posix.E.NOENT, lstat(tmp.dir.handle, "out").errno);
    }
    try testing.expectEqual(archive_codec.ErrorKind.Unsafe, (try testLinks(&tmp, "out", .Replace, &.{ .{ "s", '0', "", "1" }, .{ "t", '2', "s/..", "" }, .{ "s", '2', ".", "" } })).?);
    try testing.expectEqual(null, try testLinks(&tmp, "withdrawn", .Replace, &.{ .{ "s", '2', ".", "" }, .{ "t", '2', "s/..", "" }, .{ "s", '5', "", "" } }));
    try testing.expectEqual(null, try testLinks(&tmp, "ordinary", .Refuse, &.{
        .{ "d/up", '2', "..", "" },
        .{ "d/file", '2', "up/d/data", "" },
        .{ "d/data", '0', "", "1" },
        .{ "dangling", '2', "no/such/entry", "" },
        .{ "loop-a", '2', "loop-b", "" },
        .{ "loop-b", '2', "loop-a", "" },
        // A name that is not there or no directory counts against the text.
        .{ "missing", '2', "none/../d/data", "" },
        .{ "through-file", '2', "d/data/../data", "" },
    }));
    try testing.expectEqual(@as(u64, 1), host_stat.at(tmp.dir.handle, "ordinary/d/file", true).stat.size);
}

test "archive extract resolves a link target through links already in the destination" {
    const testing = std.testing;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(testing.io, "outside");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "outside/secret", .data = "outside" });
    const cases = [_][3][]const u8{
        .{ "s", ".", "s/../outside/secret" },
        .{ "s", "../outside", "s/secret" },
        .{ "s", "/etc", "s/passwd" },
        .{ "d/up", "..", "d/up/../outside/secret" },
        .{ "d/out", "../../outside", "d/out/secret" },
    };
    for (cases) |case| for ([_]archive_codec.Collision{ .Refuse, .Replace }) |collision| {
        errdefer std.debug.print("{s} -> {s}, {s}\n", .{ case[0], case[1], case[2] });
        try tmp.dir.createDirPath(testing.io, "out/d");
        var out = try tmp.dir.openDir(testing.io, "out", .{});
        defer out.close(testing.io);
        try out.symLink(testing.io, case[1], case[0], .{});
        try testing.expectEqual(archive_codec.ErrorKind.Unsafe, (try testLinks(&tmp, "out", collision, &.{ .{ "t", '2', case[2], "" }, .{ "new", '0', "", "1" } })).?);
        try testing.expectEqual(posix.E.NOENT, lstat(tmp.dir.handle, "out/t").errno);
        try testing.expectEqual(posix.E.NOENT, lstat(tmp.dir.handle, "out/new").errno);
        try tmp.dir.deleteTree(testing.io, "out");
    };

    // Links that stay inside still work, also through a link that was there.
    try testing.expectEqual(null, try testLinks(&tmp, "kept", .Refuse, &.{ .{ "lib/v1/data", '0', "", "1" }, .{ "lib/now", '2', "v1", "" }, .{ "lib/v1/up", '2', "..", "" } }));
    try testing.expectEqual(null, try testLinks(&tmp, "kept", .Refuse, &.{
        .{ "a", '2', "lib/now/data", "" },
        .{ "b", '2', "lib/now/../v1/data", "" },
        .{ "bin/c", '2', "../lib/now/up/now/data", "" },
        .{ "d", '2', "lib/v1/../../lib/v1/data", "" },
        .{ "e", '2', "not/there/yet", "" },
    }));
    for ([_][*:0]const u8{ "kept/a", "kept/b", "kept/bin/c", "kept/d" }) |path| try testing.expectEqual(@as(u64, 1), host_stat.at(tmp.dir.handle, path, true).stat.size);

    // Another archive cannot turn a link outside by adding the name it goes through.
    try testing.expectEqual(null, try testLinks(&tmp, "later", .Refuse, &.{ .{ "t", '2', "s/..", "" }, .{ "d/u", '2', "v/../../w", "" } }));
    for ([_][2][]const u8{ .{ "s", "." }, .{ "d/v", "../." } }) |added| {
        try testing.expectEqual(archive_codec.ErrorKind.Unsafe, (try testLinks(&tmp, "later", .Refuse, &.{.{ added[0], '2', added[1], "" }})).?);
        try testing.expectEqual(posix.E.NOENT, lstat(tmp.dir.handle, if (added[0].len == 1) "later/s" else "later/d/v").errno);
    }
    try testing.expectEqual(null, try testLinks(&tmp, "later", .Refuse, &.{.{ "s", '2', "d", "" }}));

    // A staged directory takes the place of a link, so nothing goes through it.
    try tmp.dir.createDirPath(testing.io, "own");
    try tmp.dir.symLink(testing.io, "../outside", "own/s", .{});
    try testing.expectEqual(null, try testLinks(&tmp, "own", .Replace, &.{ .{ "s/data", '0', "", "1" }, .{ "t", '2', "s/data", "" }, .{ "u", '2', "s/none", "" } }));
    try testing.expectEqual(@as(u64, 1), host_stat.at(tmp.dir.handle, "own/t", true).stat.size);
    try testing.expectEqual(posix.E.NOENT, lstat(tmp.dir.handle, "outside/data").errno);
}

test "archive extract stages under a name that no archive can hold a link through" {
    const testing = std.testing;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    for (0..8) |number| {
        var storage: [5][96]u8 = undefined;
        const name = try std.fmt.bufPrint(&storage[0], ".xsh-archive-{d}-{d}", .{ c.getpid(), number });
        const climb = try std.fmt.bufPrint(&storage[1], "{s}/../data", .{name});
        const inside = try std.fmt.bufPrint(&storage[2], "{s}/below", .{name});
        const dest = try std.fmt.bufPrint(&storage[3], "{d}", .{number});
        try tmp.dir.createDirPath(testing.io, dest);

        // A member of that name is an ordinary directory, and it stays.
        try testing.expectEqual(null, try testLinks(&tmp, dest, .Refuse, &.{ .{ inside, '0', "", "1" }, .{ "t", '2', climb, "" } }));
        try testing.expectEqual(null, try testLinks(&tmp, dest, .Refuse, &.{ .{ "data", '0', "", "22" }, .{ "u", '2', climb, "" } }));
        var out = try tmp.dir.openDir(testing.io, dest, .{});
        defer out.close(testing.io);
        const kept = try std.fmt.bufPrintSentinel(&storage[4], "{s}", .{inside}, 0);
        for ([_][*:0]const u8{ kept, "t", "u" }, [_]u64{ 1, 2, 2 }) |path, size| try testing.expectEqual(size, host_stat.at(out.handle, path, true).stat.size);
        try testing.expectEqual(archive_codec.ErrorKind.Collision, (try testLinks(&tmp, dest, .Refuse, &.{.{ name, '2', ".", "" }})).?);
    }
}

test "archive extract reads host paths as Rust's Path does" {
    try std.testing.expectEqualStrings("b", splitLast("a/b/").?.name);
    try std.testing.expectEqualStrings("a", splitLast("a/b").?.parent);
    try std.testing.expectEqualStrings("", splitLast("b").?.parent);
    try std.testing.expectEqualStrings("a", splitLast("a/.").?.name);
    try std.testing.expectEqual(@as(?Split, null), splitLast("a/.."));
    try std.testing.expect(componentOrder("a/b", "a/c"));
    try std.testing.expect(componentOrder("a", "a/b"));
    try std.testing.expect(!componentOrder("a-b", "a/b"));
}

test "an old GNU sparse member extracts its holes as zeros and stays inside the limits" {
    const testing = std.testing;
    const gpa = testing.allocator;
    const tar = try testTar(gpa, &.{ .{ "disk.img", 'S', "", &@as([512]u8, @splat('x')) }, .{ "after.txt", '0', "", "tail" } });
    defer gpa.free(tar);
    const header = tar[0..512];
    header[257..265].* = "ustar  \x00".*;
    _ = try std.fmt.bufPrint(header[386..410], "{o:0>11}\x00{o:0>11}\x00", .{ 1024, 512 });
    _ = try std.fmt.bufPrint(header[483..495], "{o:0>11}\x00", .{4096});
    @memset(header[148..156], ' ');
    var sum: u32 = 0;
    for (header) |byte| sum += byte;
    _ = try std.fmt.bufPrint(header[148..156], "{o:0>7}\x00", .{sum});

    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const dest = try std.fmt.allocPrint(gpa, ".zig-cache/tmp/{s}/out", .{tmp.sub_path});
    defer gpa.free(dest);
    const holes = 4096 - 512;
    const refused = try testExtract(tar, dest, .{ .source = undefined, .format = .tar, .dest = undefined, .limits = .{ .total_output = tar.len + holes - 1 } });
    try testing.expectEqual(archive_codec.ErrorKind.Limit, refused.?.kind);
    try testing.expectEqual(null, try testExtract(tar, dest, .{ .source = undefined, .format = .tar, .dest = undefined, .limits = .{ .total_output = tar.len + holes, .entry_output = 4096 } }));
    const image = try tmp.dir.readFileAlloc(testing.io, "out/disk.img", gpa, .unlimited);
    defer gpa.free(image);
    try testing.expectEqualSlices(u8, &(@as([1024]u8, @splat(0)) ++ @as([512]u8, @splat('x')) ++ @as([2560]u8, @splat(0))), image);
}
