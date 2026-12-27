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
    /// The symbolic links to stage. They are created after their check, so a
    /// killed extraction leaves none that leads out.
    links: std.StringArrayHashMapUnmanaged(archive_list.Meta) = .empty,
    /// Whether the links are created, so that the stage has them.
    links_staged: bool = false,
    /// What the merge has changed, so that it can put it back.
    done: std.ArrayList(Step) = .empty,
    can_exchange: bool = true,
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
        try self.stageLinks();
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
            if (self.links.contains(key)) return self.fail(.Unsafe, meta.name, "a parent of the member is a symbolic link", .{});
            const at = try self.locate(self.stage, prefix, .Io);
            defer at.close();
            const code = posix.errno(c.mkdirat(at.dir, at.leaf, 0o700));
            switch (code) {
                .SUCCESS => try self.implicit_dirs.put(self.state(), key, {}),
                .EXIST => switch (lstat(at.dir, at.leaf)) {
                    .errno => |failed| return self.failOs(.Io, failed, meta.name, null),
                    .stat => |stat| switch (stat.mode & posix.S.IFMT) {
                        posix.S.IFDIR => {},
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
            if (self.links.contains(key)) {
                if (self.request.collision != .Replace) return self.fail(.Collision, meta.name, "a directory member collides with a non-directory", .{});
                _ = self.links.swapRemove(key);
                _ = self.files.remove(key);
            }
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
            _ = self.files.remove(key);
            _ = self.links.swapRemove(key);
            const at = try self.locate(self.stage, components, .Io);
            defer at.close();
            const code = posix.errno(c.unlinkat(at.dir, at.leaf, 0));
            switch (code) {
                .SUCCESS, .NOENT => {},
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
        const key = try joinPath(self.state(), components);
        try self.files.put(self.state(), key, {});
        var link = meta;
        link.name = try self.state().dupe(u8, meta.name);
        link.link = try self.state().dupe(u8, target);
        try self.links.put(self.state(), key, link);
    }

    /// Checks where the links lead, and then creates them.
    fn stageLinks(self: *Run) Error!void {
        if (self.request.links == .Verbatim) return self.createLinks();
        const Order = struct {
            keys: []const []const u8,

            pub fn lessThan(order: @This(), left: usize, right: usize) bool {
                return componentOrder(order.keys[left], order.keys[right]);
            }
        };
        self.links.sort(Order{ .keys = self.links.keys() });
        try self.checkLinks();
        try self.createLinks();
        // On a file system that ignores letter case, a created link can answer
        // to another name too.
        try self.checkLinks();
    }

    fn createLinks(self: *Run) Error!void {
        for (self.links.keys(), self.links.values()) |path, meta| {
            try self.checkpoint();
            const at = try self.atPath(self.stage, path);
            defer at.close();
            const code = posix.errno(c.symlinkat(try self.state().dupeSentinel(u8, meta.link.?, 0), at.dir, at.leaf));
            if (code != .SUCCESS) return self.failOs(.Io, code, meta.name, null);
            var parts: std.ArrayList([]const u8) = .empty;
            var it = std.mem.splitScalar(u8, path, '/');
            while (it.next()) |part| try parts.append(self.state(), part);
            try self.applyOwner(meta, parts.items);
        }
        self.links_staged = true;
    }

    /// Follows each staged link through the other staged links and those the
    /// destination already has, before anything is published.
    fn checkLinks(self: *Run) Error!void {
        for (self.links.keys(), self.links.values()) |link, meta| {
            try self.checkpoint();
            if (try self.leadsOutside(.published, link, meta.name))
                return self.fail(.Unsafe, meta.name, "symbolic link target escapes the extraction root through another link", .{});
        }
    }

    /// Whether a link of the destination gives way to anything but the same
    /// link.
    fn replacesLink(self: *Run) Error!bool {
        var pending: std.ArrayList([]const u8) = .empty;
        try pending.append(self.state(), "");
        while (pending.pop()) |directory_path| {
            for (try self.children(self.holder, try joinTwo(self.state(), self.stage_name.?, directory_path))) |child| {
                try self.checkpoint();
                const path = try joinTwo(self.state(), directory_path, child.name);
                switch (try self.metadataPath(self.holder, path)) {
                    .errno => |code| if (code != .NOENT) return self.failOs(.Io, code, null, null),
                    .stat => |stat| switch (stat.mode & posix.S.IFMT) {
                        posix.S.IFLNK => {
                            if (child.kind != .link) return true;
                            const old = try self.readLink(self.holder, path, path);
                            if (!std.mem.eql(u8, old, try self.readLink(self.stage, path, path))) return true;
                        },
                        posix.S.IFDIR => if (child.kind == .directory) try pending.append(self.state(), path),
                        else => {},
                    },
                }
            }
        }
        return false;
    }

    /// Refuses when a link that stays in the destination would lead outside
    /// and does not now. Each archive can be right by itself: `t -> s/..`
    /// stays inside while there is no `s`, and no longer does once another
    /// archive brings `s -> .`.
    fn checkKeptLinks(self: *Run) Error!void {
        var pending: std.ArrayList([]const u8) = .empty;
        try pending.append(self.state(), "");
        while (pending.pop()) |directory_path| {
            const found = self.children(self.holder, directory_path) catch |err| switch (err) {
                error.OutOfMemory => return err,
                error.Failed => if (try self.closedByOthers(directory_path)) continue else return err,
            };
            for (found) |child| {
                try self.checkpoint();
                if (directory_path.len == 0 and std.mem.eql(u8, child.name, self.stage_name.?)) continue;
                const path = try joinTwo(self.state(), directory_path, child.name);
                switch (child.kind) {
                    .directory => try pending.append(self.state(), path),
                    .link => if (try self.leadsOutside(.published, path, path) and !try self.leadsOutside(.current, path, path))
                        return self.fail(.Unsafe, path, "symbolic link in the destination would escape it through a link of the archive", .{}),
                    .other => {},
                }
            }
        }
    }

    /// Whether a directory cannot be listed because another user closed it. No extraction of this user
    /// put links there. One of its own can be there with a mode like 0311, which must not hide them.
    fn closedByOthers(self: *Run, path: []const u8) Error!bool {
        const at = try self.atPath(self.holder, path);
        defer at.close();
        const fd = openRetry(at.dir, at.leaf, .{ .DIRECTORY = true, .NOFOLLOW = true, .CLOEXEC = true });
        if (fd >= 0) {
            _ = c.close(fd);
            return false;
        }
        if (posix.errno(fd) != .ACCES) return false;
        return switch (try self.metadataPath(self.holder, path)) {
            .stat => |stat| stat.uid != c.geteuid(),
            .errno => false,
        };
    }

    /// The destination as it is, or as it will be after the extraction.
    const Tree = enum { current, published };

    /// Whether a link of tree leads out of it. After a name that is not there,
    /// or not a directory, `..` counts against the text, as in XSH.
    fn leadsOutside(self: *Run, tree: Tree, link: []const u8, entry: []const u8) Error!bool {
        // What one link needs is given back before the next one.
        var arena: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena.deinit();
        const scratch = arena.allocator();
        var pending: std.ArrayList([]const u8) = .empty;
        try pushParts(scratch, &pending, link);
        var reached: std.ArrayList(u8) = .empty;
        // The end of the name in reached that is no directory. Nothing below it is looked up.
        var stopped: ?usize = null;
        var followed: usize = 0;
        while (pending.pop()) |part| {
            if (part.len == 0 or std.mem.eql(u8, part, ".")) continue;
            const parent = reached.items.len;
            if (std.mem.eql(u8, part, "..")) {
                if (parent == 0) return true;
                reached.shrinkRetainingCapacity(std.mem.lastIndexOfScalar(u8, reached.items, '/') orelse 0);
                if (stopped) |end| if (reached.items.len < end) {
                    stopped = null;
                };
                continue;
            }
            try self.checkpoint();
            if (parent != 0) try reached.append(scratch, '/');
            try reached.appendSlice(scratch, part);
            const target = if (stopped == null) switch (try self.node(scratch, tree, reached.items, entry)) {
                .directory => continue,
                .other => {
                    stopped = reached.items.len;
                    continue;
                },
                .link => |target| target,
            } else self.waitingLink(tree, reached.items) orelse continue;
            // Only a link that was in the destination can be absolute.
            if (target.len != 0 and target[0] == '/') return true;
            followed += 1;
            if (followed > max_followed_links) return false;
            reached.shrinkRetainingCapacity(parent);
            try pushParts(scratch, &pending, target);
        }
        return false;
    }

    /// Pushes a path's parts so that the first one is popped first.
    fn pushParts(gpa: Allocator, pending: *std.ArrayList([]const u8), path: []const u8) error{OutOfMemory}!void {
        var it = std.mem.splitBackwardsScalar(u8, path, '/');
        while (it.next()) |part| try pending.append(gpa, part);
    }

    /// The target of a link of the archive that is not staged yet.
    fn waitingLink(self: *Run, tree: Tree, path: []const u8) ?[]const u8 {
        if (tree != .published or self.links_staged) return null;
        return (self.links.get(path) orelse return null).link.?;
    }

    const Node = union(enum) { directory, link: []const u8, other };

    /// What path is in tree. A staged member comes before what the
    /// destination has. A link's target is gpa's or a staged link's own.
    fn node(self: *Run, gpa: Allocator, tree: Tree, path: []const u8, entry: []const u8) Error!Node {
        if (self.waitingLink(tree, path)) |target| return .{ .link = target };
        // The look-ups leave copies of the path in the state.
        const kept = self.names;
        self.names = .init(self.gpa);
        defer {
            self.names.deinit();
            self.names = kept;
        }
        const roots = [_]posix.fd_t{ self.stage, self.holder };
        const first: usize = if (tree == .published) 0 else 1;
        for (roots[first..if (self.target == .existing) 2 else 1]) |root| {
            switch (try self.metadataPath(root, path)) {
                .stat => |stat| return switch (stat.mode & posix.S.IFMT) {
                    posix.S.IFDIR => .directory,
                    posix.S.IFLNK => .{ .link = try gpa.dupe(u8, try self.readLink(root, path, entry)) },
                    else => .other,
                },
                .errno => |code| switch (code) {
                    // The destination can have a link where the stage has a directory.
                    .NOENT, .NOTDIR, .NAMETOOLONG, .LOOP => {},
                    else => return self.failOs(.Io, code, entry, null),
                },
            }
        }
        return .other;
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
        if (self.links.contains(try joinPath(self.state(), target))) return self.fail(.Unsafe, meta.name, "hard link target is not a regular file", .{});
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
                try self.checkConflicts("", 0);
                if (self.request.links != .Verbatim and
                    (self.links.count() != 0 or (self.request.collision == .Replace and try self.replacesLink()))) try self.checkKeptLinks();
                self.merge("", 0) catch |err| {
                    self.undo();
                    if (self.done.items.len != 0) try self.keepReplaced();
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

    const Child = struct { name: []const u8, kind: enum { directory, link, other } };

    fn children(self: *Run, base: posix.fd_t, path: []const u8) Error![]Child {
        const at: At = if (path.len == 0) .{ .dir = base, .owned = false, .leaf = "." } else try self.atPath(base, path);
        defer at.close();
        const fd = openRetry(at.dir, at.leaf, .{ .DIRECTORY = true, .NOFOLLOW = true, .CLOEXEC = true });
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
            const format: u32 = switch (entry.type) {
                c.DT.DIR => posix.S.IFDIR,
                c.DT.LNK => posix.S.IFLNK,
                c.DT.UNKNOWN => switch (lstat(fd, try self.state().dupeSentinel(u8, name, 0))) {
                    .stat => |stat| stat.mode & posix.S.IFMT,
                    .errno => |code| return self.failOs(.Io, code, null, null),
                },
                else => 0,
            };
            try list.append(self.state(), .{ .name = try self.state().dupe(u8, name), .kind = switch (format) {
                posix.S.IFDIR => .directory,
                posix.S.IFLNK => .link,
                else => .other,
            } });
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
                    const existing_directory = stat.mode & posix.S.IFMT == posix.S.IFDIR;
                    if (child.kind == .directory and existing_directory) {
                        try self.checkConflicts(path, depth + 1);
                    } else if (self.request.collision == .Refuse or existing_directory) return self.alreadyThere(path);
                },
            }
        }
    }

    fn alreadyThere(self: *Run, path: []const u8) Error {
        return self.fail(.Collision, path, "destination already has {s}", .{path});
    }

    /// One change of the destination, with what undoes it.
    const Step = struct {
        how: enum {
            /// Moved from the stage to path.
            added,
            /// Swapped with what had the name, which is in the stage now.
            exchanged,
            /// What had the name is in the stage now, and nothing has it.
            set_aside,
        },
        path: [:0]const u8,
        staged: [:0]const u8,
        /// The entry that path has since, unless the step only set one aside
        /// or it could not be read.
        entry: ?Identity = null,
    };

    /// Moves the stage into the destination. The links were checked for the
    /// whole result, and a part of it can hold one that leads outside, so the
    /// caller undoes a merge that stops.
    fn merge(self: *Run, relative: []const u8, depth: usize) Error!void {
        if (depth > max_depth) return self.failOs(.Io, .NAMETOOLONG, relative, null);
        const stage_path = try joinTwo(self.state(), self.stage_name.?, relative);
        for (try self.children(self.holder, stage_path)) |child| {
            try self.checkpoint();
            const path = try self.state().dupeSentinel(u8, try joinTwo(self.state(), relative, child.name), 0);
            const staged = try std.mem.joinZ(self.state(), "/", &.{ self.stage_name.?, path });
            switch (try self.metadataPath(self.holder, path)) {
                .errno => |code| {
                    if (code != .NOENT) return self.failOs(.Io, code, null, null);
                    try self.add(path, staged);
                },
                .stat => |stat| {
                    const existing_directory = stat.mode & posix.S.IFMT == posix.S.IFDIR;
                    if (child.kind == .directory and existing_directory) {
                        try self.merge(path, depth + 1);
                    } else if (self.request.collision == .Refuse or existing_directory) {
                        return self.alreadyThere(path);
                    } else try self.replace(path, staged);
                },
            }
        }
    }

    fn add(self: *Run, path: [:0]const u8, staged: [:0]const u8) Error!void {
        try self.done.ensureUnusedCapacity(self.state(), 1);
        const code = self.renameHeld(staged, path, .no_replace);
        if (code != .SUCCESS) return self.renameFailed(code, path);
        const entry = self.identity(path);
        self.done.appendAssumeCapacity(.{ .how = .added, .path = path, .staged = staged, .entry = entry.known() });
        if (entry == .errno) return self.failOs(.Io, entry.errno, null, null);
    }

    fn replace(self: *Run, path: [:0]const u8, staged: [:0]const u8) Error!void {
        try self.done.ensureUnusedCapacity(self.state(), 1);
        if (self.can_exchange) switch (self.renameHeld(staged, path, .exchange)) {
            .SUCCESS => {
                self.done.appendAssumeCapacity(.{ .how = .exchanged, .path = path, .staged = staged, .entry = self.identity(path).known() });
                return self.tookNoDirectory(staged, path);
            },
            .INVAL, .NOSYS, .OPNOTSUPP => self.can_exchange = false,
            else => |code| return if (code == not_supported) {
                self.can_exchange = false;
                return self.replace(path, staged);
            } else self.renameFailed(code, path),
        };
        const aside = try std.mem.joinZ(self.state(), "/", &.{ self.stage_name.?, try self.temporaryName("old-") });
        const code = self.renameHeld(path, aside, .no_replace);
        if (code != .SUCCESS) return self.renameFailed(code, path);
        self.done.appendAssumeCapacity(.{ .how = .set_aside, .path = path, .staged = aside });
        try self.tookNoDirectory(aside, path);
        return self.add(path, staged);
    }

    /// The stage is removed in the end. A directory that came in the meantime
    /// must not go with it.
    fn tookNoDirectory(self: *Run, taken: []const u8, path: []const u8) Error!void {
        switch (try self.metadataPath(self.holder, taken)) {
            .errno => |code| return self.failOs(.Io, code, null, null),
            .stat => |stat| if (stat.mode & posix.S.IFMT == posix.S.IFDIR) return self.alreadyThere(path),
        }
    }

    fn renameFailed(self: *Run, code: posix.E, path: []const u8) Error {
        if (code == .EXIST) return self.fail(.Collision, path, "{s} appeared in the destination during publication", .{path});
        return self.failOs(.Io, code, path, null);
    }

    fn identity(self: *Run, path: [:0]const u8) Identity.Observation {
        const at = switch (parentOf(self.holder, path)) {
            .at => |at| at,
            .errno => |code| return .{ .errno = code },
        };
        defer at.close();
        return Identity.of(at.dir, at.leaf);
    }

    /// Puts back what the merge changed. The steps that it can't undo stay in
    /// done. It allocates nothing, because the merge may have stopped for want
    /// of memory.
    fn undo(self: *Run) void {
        const steps = self.done.items;
        var left: usize = 0;
        var index = steps.len;
        while (index > 0) {
            index -= 1;
            if (self.undoStep(steps[index])) continue;
            left += 1;
            steps[steps.len - left] = steps[index];
        }
        std.mem.copyForwards(Step, steps, steps[steps.len - left ..]);
        self.done.shrinkRetainingCapacity(left);
    }

    fn undoStep(self: *Run, step: Step) bool {
        if (step.how != .set_aside) switch (self.identity(step.path)) {
            // Another program has put its own entry there.
            .entry => |found| if (!std.meta.eql(step.entry, found)) return false,
            // Another program has removed the new entry.
            .errno => |code| return code == .NOENT and (step.how == .added or self.renameHeld(step.staged, step.path, .no_replace) == .SUCCESS),
        };
        return .SUCCESS == switch (step.how) {
            .added => self.renameHeld(step.path, step.staged, .no_replace),
            .exchanged => self.renameHeld(step.path, step.staged, .exchange),
            .set_aside => self.renameHeld(step.staged, step.path, .no_replace),
        };
    }

    /// Says what undo left. When the stage has the only copy of an entry that
    /// was replaced, the stage stays, with nothing else in it.
    fn keepReplaced(self: *Run) Error!void {
        var failed: usize = 0;
        var kept: ?[:0]const u8 = null;
        for (self.done.items, 0..) |step, index| {
            if (index == 0 or !std.mem.eql(u8, step.path, self.done.items[index - 1].path)) failed += 1;
            // Without a name the stage is not removed.
            if (step.how != .added) if (self.stage_name) |name| {
                kept = name;
                self.stage_name = null;
            };
        }
        const cause = self.failure.message;
        const name = kept orelse {
            self.failure.message = try std.fmt.allocPrint(self.arena, "entries that could not be put back: {d}: {s}", .{ failed, cause });
            return;
        };
        const code = try self.keepOnlyReplaced(name);
        const warning = if (code == .SUCCESS) "" else try std.fmt.allocPrint(self.arena, ", with new entries whose links can lead out of it ({s})", .{try osMessage(self.arena, code)});
        self.failure.message = try std.fmt.allocPrint(self.arena, "entries that could not be put back: {d}; what they replaced is in {s} in the destination{s}: {s}", .{ failed, name, warning, cause });
    }

    /// Leaves only what was replaced in the stage, each at its old path. The
    /// new links are only known to be safe in the destination. The old ones
    /// lead no further out than before, since they are deeper down now, and
    /// what they go through is a directory as it was or is not there.
    fn keepOnlyReplaced(self: *Run, name: []const u8) Error!posix.E {
        const primary = self.failure;
        defer self.failure = primary;
        const pruned = try self.prune(name, name);
        if (pruned != .SUCCESS) return pruned;
        for (self.done.items) |step| {
            if (step.how != .set_aside) continue;
            const code = self.renameHeld(step.staged, try std.mem.joinZ(self.state(), "/", &.{ name, step.path }), .no_replace);
            if (code != .SUCCESS) return code;
        }
        return .SUCCESS;
    }

    fn prune(self: *Run, name: []const u8, path: []const u8) Error!posix.E {
        const mode = try self.setMode(self.holder, path, 0o700);
        if (mode != .SUCCESS) return mode;
        const entries = self.children(self.holder, path) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else self.failure.errno orelse .IO;
        for (entries) |child| {
            const staged = try joinTwo(self.state(), path, child.name);
            const relative = staged[name.len + 1 ..];
            const what: enum { above, replaced, new } = for (self.done.items) |step| {
                if (step.how == .added) continue;
                if (std.mem.eql(u8, step.staged, staged)) break .replaced;
                if (step.path.len > relative.len and step.path[relative.len] == '/' and std.mem.startsWith(u8, step.path, relative)) break .above;
            } else .new;
            const code: posix.E = switch (what) {
                .above => try self.prune(name, staged),
                .new => try self.removeTree(self.holder, staged, 0),
                .replaced => .SUCCESS,
            };
            if (code != .SUCCESS) return code;
        }
        return .SUCCESS;
    }

    /// Renames one path in the destination to another, with no link followed
    /// on the way to either.
    fn renameHeld(self: *Run, from: [:0]const u8, to: [:0]const u8, how: RenameHow) posix.E {
        const source = switch (parentOf(self.holder, from)) {
            .at => |at| at,
            .errno => |code| return code,
        };
        defer source.close();
        const dest = switch (parentOf(self.holder, to)) {
            .at => |at| at,
            .errno => |code| return code,
        };
        defer dest.close();
        return posix.errno(renameHow(source.dir, source.leaf, dest.dir, dest.leaf, how));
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
        const at = switch (parentOf(base, path)) {
            .at => |at| at,
            .errno => |code| return code,
        };
        defer at.close();
        return posix.errno(c.unlinkat(at.dir, at.leaf, c.AT.REMOVEDIR));
    }

    /// The opened parent of path and its last name, without an allocation.
    fn parentOf(base: posix.fd_t, path: [:0]const u8) union(enum) { at: At, errno: posix.E } {
        const split = std.mem.lastIndexOfScalar(u8, path, '/') orelse return .{ .at = .{ .dir = base, .owned = false, .leaf = path } };
        return switch (rootfs.confine.openObservation(base, path[0..split], .directory_no_symlinks)) {
            .fd => |fd| .{ .at = .{ .dir = fd, .owned = true, .leaf = path[split + 1 ..] } },
            .errno => |code| .{ .errno = code },
            .invalid_path => .{ .errno = .INVAL },
        };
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

/// Tells an entry from one that another program puts in its place, which can
/// get the same inode.
const Identity = struct {
    device: [2]u32,
    inode: u64,
    size: u64,
    links: u64,
    /// The last change. It is not known for a file with more links, since a
    /// rename of one of them changes it for all.
    changed: ?[2]i64,

    const Observation = union(enum) {
        entry: Identity,
        errno: posix.E,

        fn known(found: Observation) ?Identity {
            return if (found == .entry) found.entry else null;
        }
    };

    fn of(dir: posix.fd_t, path: [*:0]const u8) Observation {
        if (builtin.os.tag == .linux) {
            var stat: std.os.linux.Statx = undefined;
            const mask: std.os.linux.STATX = .{ .TYPE = true, .INO = true, .SIZE = true, .NLINK = true, .CTIME = true };
            const code = posix.errno(c.statx(dir, path, c.AT.SYMLINK_NOFOLLOW, mask, &stat));
            if (code != .SUCCESS) return .{ .errno = code };
            const alone = stat.nlink == 1 or stat.mode & posix.S.IFMT == posix.S.IFDIR;
            return .{ .entry = .{
                .device = .{ stat.dev_major, stat.dev_minor }, .inode = stat.ino, .size = stat.size, .links = stat.nlink,
                .changed = if (alone) .{ stat.ctime.sec, stat.ctime.nsec } else null,
            } };
        }
        var stat: c.Stat = undefined;
        const code = posix.errno(c.fstatat(dir, path, &stat, c.AT.SYMLINK_NOFOLLOW));
        if (code != .SUCCESS) return .{ .errno = code };
        const alone = stat.nlink == 1 or stat.mode & posix.S.IFMT == posix.S.IFDIR;
        return .{ .entry = .{
            .device = .{ @as(u32, @bitCast(stat.dev)), 0 }, .inode = stat.ino, .size = @intCast(stat.size), .links = stat.nlink,
            .changed = if (alone) .{ stat.ctimespec.sec, stat.ctimespec.nsec } else null,
        } };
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

const RenameHow = enum { no_replace, exchange };

/// What a rename answers when the file system can't swap two names.
const not_supported: posix.E = if (@hasField(posix.E, "NOTSUP")) .NOTSUP else .OPNOTSUPP;

fn renameNoReplace(from_dir: posix.fd_t, from: [*:0]const u8, to_dir: posix.fd_t, to: [*:0]const u8) c_int {
    return renameHow(from_dir, from, to_dir, to, .no_replace);
}

fn renameHow(from_dir: posix.fd_t, from: [*:0]const u8, to_dir: posix.fd_t, to: [*:0]const u8, how: RenameHow) c_int {
    if (builtin.os.tag == .linux) {
        const rc = std.os.linux.renameat2(from_dir, from, to_dir, to, switch (how) {
            .no_replace => .{ .NOREPLACE = true },
            .exchange => .{ .EXCHANGE = true },
        });
        if (std.os.linux.errno(rc) == .SUCCESS) return 0;
        c._errno().* = @intFromEnum(std.os.linux.errno(rc));
        return -1;
    }
    return c.renameatx_np(from_dir, from, to_dir, to, switch (how) {
        .no_replace => .{ .EXCL = true },
        .exchange => .{ .SWAP = true },
    });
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
        _ = try std.fmt.bufPrint(header[100..108], "{o:0>7}", .{@as(u32, if (member[1] == '5') 0o755 else 0o644)});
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

/// Every path below dest, sorted, with a directory's `/`, a link's target or
/// a file's text.
fn testTree(tmp: *std.testing.TmpDir, dest: []const u8) ![]u8 {
    const gpa = std.testing.allocator;
    const io = std.testing.io;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var dir = try tmp.dir.openDir(io, dest, .{ .iterate = true });
    defer dir.close(io);
    var walker = try dir.walk(gpa);
    defer walker.deinit();
    var lines: std.ArrayList([]const u8) = .empty;
    while (try walker.next(io)) |entry| {
        var target: [256]u8 = undefined;
        try lines.append(arena, switch (entry.kind) {
            .directory => try std.fmt.allocPrint(arena, "{s}/\n", .{entry.path}),
            .sym_link => try std.fmt.allocPrint(arena, "{s}->{s}\n", .{ entry.path, target[0..try dir.readLink(io, entry.path, &target)] }),
            else => try std.fmt.allocPrint(arena, "{s}={s}\n", .{ entry.path, try dir.readFileAlloc(io, entry.path, arena, .limited(1 << 16)) }),
        });
    }
    std.mem.sort([]const u8, lines.items, {}, struct {
        fn lessThan(_: void, left: []const u8, right: []const u8) bool {
            return std.mem.lessThan(u8, left, right);
        }
    }.lessThan);
    return std.mem.concat(gpa, u8, lines.items);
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

/// Counts the most memory in use at one time.
const Peak = struct {
    child: Allocator,
    now: usize = 0,
    most: usize = 0,

    fn allocator(self: *Peak) Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = Allocator.noResize, .remap = Allocator.noRemap, .free = free } };
    }

    fn alloc(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ra: usize) ?[*]u8 {
        const self: *Peak = @ptrCast(@alignCast(ctx));
        const memory = self.child.rawAlloc(len, alignment, ra) orelse return null;
        self.now += len;
        self.most = @max(self.most, self.now);
        return memory;
    }

    fn free(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ra: usize) void {
        const self: *Peak = @ptrCast(@alignCast(ctx));
        self.now -= memory.len;
        self.child.rawFree(memory, alignment, ra);
    }
};

test "archive extract takes little memory for many long links" {
    const testing = std.testing;
    const gpa = testing.allocator;
    // Names that are not there, and names that all are.
    const missing: [2000][2]u8 = @splat("n/".*);
    const present: [800][5]u8 = @splat("d/../".*);
    for ([_][]const u8{ std.mem.sliceAsBytes(&missing), std.mem.sliceAsBytes(&present) }) |target| {
        var tmp = testing.tmpDir(.{});
        defer tmp.cleanup();
        const long = try std.mem.concat(gpa, u8, &.{ target, "\x00" });
        defer gpa.free(long);
        var names: [100][8]u8 = undefined;
        var members: [201]Member = undefined;
        members[0] = .{ "d", '5', "", "" };
        for (&names, 0..) |*name, index| {
            members[1 + 2 * index] = .{ "././@LongLink", 'K', "", long };
            members[2 + 2 * index] = .{ try std.fmt.bufPrint(name, "l{d}", .{index}), '2', "", "" };
        }
        const tar = try testTar(gpa, @ptrCast(&members));
        defer gpa.free(tar);
        var peak: Peak = .{ .child = gpa };
        try testing.expectEqual(null, try testPublish(peak.allocator(), &tmp, tar, true, .{}));
        errdefer std.debug.print("{d} bytes\n", .{peak.most});
        try testing.expect(peak.most < 3 << 20);
        var found: [std.fs.max_path_bytes]u8 = undefined;
        try testing.expectEqualStrings(target, found[0..try tmp.dir.readLink(testing.io, "out/l99", &found)]);
    }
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

    // Nor by hiding that link in a directory that its owner cannot list. Root can.
    try testing.expectEqual(null, try testLinks(&tmp, "hidden", .Refuse, &.{.{ "d/t", '2', "../s/..", "" }}));
    try testing.expectEqual(@as(c_int, 0), c.fchmodat(tmp.dir.handle, "hidden/d", 0o311, 0));
    defer _ = c.fchmodat(tmp.dir.handle, "hidden/d", 0o755, 0);
    for ([_]archive_codec.Collision{ .Refuse, .Replace }) |collision| {
        try testing.expect(try testLinks(&tmp, "hidden", collision, &.{.{ "s", '2', ".", "" }}) != null);
        try testing.expectEqual(posix.E.NOENT, lstat(tmp.dir.handle, "hidden/s").errno);
    }
    try testing.expectEqual(null, try testLinks(&tmp, "hidden", .Refuse, &.{.{ "f", '0', "", "1" }}));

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

test "archive extract checks the links that stay when it replaces a link" {
    const testing = std.testing;
    const gpa = testing.allocator;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const through = [_]Member{ .{ "sub", '5', "", "" }, .{ "x", '2', "sub", "" }, .{ "t", '2', "x/..", "" } };
    const twice = [_]Member{ .{ "sub/deep", '5', "", "" }, .{ "x", '2', "sub/deep", "" }, .{ "y", '2', "x/..", "" }, .{ "t", '2', "y/..", "" } };
    const Case = struct { []const Member, Member, Links };
    for ([_]Case{
        .{ &through, .{ "x", '2', ".", "" }, .Contained },
        .{ &twice, .{ "x", '5', "", "" }, .Contained },
        .{ &twice, .{ "x", '5', "", "" }, .Refuse },
        .{ &twice, .{ "x/below", '0', "", "1" }, .Refuse },
        .{ &twice, .{ "x", '2', "sub", "" }, .Contained },
    }, 0..) |case, index| {
        errdefer std.debug.print("case {d}\n", .{index});
        try testing.expectEqual(null, try testLinks(&tmp, "kept", .Replace, case[0]));
        const before = try testTree(&tmp, "kept");
        defer gpa.free(before);
        const tar = try testTar(gpa, &.{ .{ "new", '0', "", "1" }, case[1] });
        defer gpa.free(tar);
        const failure = try testExtract(tar, "kept", .{ .source = undefined, .dest = undefined, .beneath = tmp.dir.handle, .format = .tar, .collision = .Replace, .links = case[2] });
        try testing.expectEqual(archive_codec.ErrorKind.Unsafe, failure.?.kind);
        const after = try testTree(&tmp, "kept");
        defer gpa.free(after);
        try testing.expectEqualStrings(before, after);
        try tmp.dir.deleteTree(testing.io, "kept");
    }

    // Nothing goes through a file, and a link that takes its place later is checked again.
    try testing.expectEqual(null, try testLinks(&tmp, "file", .Replace, &through));
    try testing.expectEqual(null, try testLinks(&tmp, "file", .Replace, &.{.{ "x", '0', "", "1" }}));
    try testing.expectEqual(archive_codec.ErrorKind.Unsafe, (try testLinks(&tmp, "file", .Replace, &.{.{ "x", '2', ".", "" }})).?);

    // A link that led outside before is not this archive's doing.
    try testing.expectEqual(null, try testLinks(&tmp, "out", .Replace, &.{ .{ "v1/data", '0', "", "1" }, .{ "current", '2', "v1", "" }, .{ "data", '2', "current/../current/data", "" } }));
    try tmp.dir.symLink(testing.io, "../outside", "out/away", .{});
    try tmp.dir.symLink(testing.io, "away/secret", "out/far", .{});
    try testing.expectEqual(null, try testLinks(&tmp, "out", .Replace, &.{ .{ "v2/data", '0', "", "22" }, .{ "current", '2', "v2", "" } }));
    try testing.expectEqual(@as(u64, 2), host_stat.at(tmp.dir.handle, "out/data", true).stat.size);
    // The kept link through the replaced one goes in the same archive.
    try testing.expectEqual(null, try testLinks(&tmp, "out", .Replace, &.{ .{ "current/data", '0', "", "333" }, .{ "data", '2', "current/data", "" } }));
    try testing.expectEqual(@as(u64, 3), host_stat.at(tmp.dir.handle, "out/data", true).stat.size);
}

test "archive extract creates no link before all of them are checked" {
    const testing = std.testing;
    const gpa = testing.allocator;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const Watch = struct {
        dir: std.Io.Dir,
        polls: usize = 0,
        links: usize = 0,

        fn poll(context: *anyopaque) bool {
            const self: *@This() = @ptrCast(@alignCast(context));
            self.polls += 1;
            var walker = self.dir.walk(testing.allocator) catch @panic("no walk");
            defer walker.deinit();
            while (walker.next(testing.io) catch @panic("no entry")) |entry| {
                if (entry.kind == .sym_link) self.links += 1;
            }
            return false;
        }
    };
    try tmp.dir.createDirPath(testing.io, "out");
    var out = try tmp.dir.openDir(testing.io, "out", .{ .iterate = true });
    defer out.close(testing.io);
    const tar = try testTar(gpa, &.{ .{ "a", '2', ".", "" }, .{ "b", '2', "a/..", "" }, .{ "data", '0', "", "1" }, .{ "more", '0', "", "1" } });
    defer gpa.free(tar);
    var watch: Watch = .{ .dir = out };
    const failure = try testExtract(tar, "out", .{ .source = undefined, .dest = undefined, .beneath = tmp.dir.handle, .format = .tar, .limits = .{ .canceled = .{ .scoped = .{ .context = &watch, .check = Watch.poll } } } });
    try testing.expectEqual(archive_codec.ErrorKind.Unsafe, failure.?.kind);
    try testing.expect(watch.polls > 4);
    try testing.expectEqual(@as(usize, 0), watch.links);

    // Members can't use a link that is not created yet.
    const below = [_]Member{ .{ "sub", '5', "", "" }, .{ "a", '2', "sub", "" }, .{ "a/data", '0', "", "1" } };
    const hard = [_]Member{ .{ "data", '0', "", "1" }, .{ "a", '2', "data", "" }, .{ "b", '1', "a", "" } };
    for ([_]archive_codec.Collision{ .Refuse, .Replace }) |collision| {
        try testing.expectEqual(archive_codec.ErrorKind.Unsafe, (try testLinks(&tmp, "no", collision, &below)).?);
        try testing.expectEqual(archive_codec.ErrorKind.Unsafe, (try testLinks(&tmp, "no", collision, &hard)).?);
    }
    try testing.expectEqual(archive_codec.ErrorKind.Collision, (try testLinks(&tmp, "no", .Refuse, &.{ .{ "a", '2', "sub", "" }, .{ "a", '5', "", "" } })).?);
    try testing.expectEqual(posix.E.NOENT, lstat(tmp.dir.handle, "no").errno);
    try testing.expectEqual(null, try testLinks(&tmp, "turns", .Replace, &.{
        .{ "a", '2', "x", "" }, .{ "a", '5', "", "" },  .{ "a/data", '0', "", "1" }, .{ "b", '2', "x", "" },
        .{ "b", '0', "", "2" }, .{ "c", '0', "", "3" }, .{ "c", '2', "b", "" },
    }));
    const turns = try testTree(&tmp, "turns");
    defer gpa.free(turns);
    try testing.expectEqualStrings("a/\na/data=1\nb=2\nc->b\n", turns);
}

/// What an existing destination has, and an archive that replaces files and
/// links in it and adds to it.
const publish_first = [_]Member{
    .{ "sub", '5', "", "" },         .{ "x", '2', "sub", "" },        .{ "t", '2', "x/..", "" },         .{ "u", '2', "x/..", "" },
    .{ "data", '0', "", "1" },       .{ "both/file", '0', "", "1" },  .{ "both/kept", '0', "", "1" },    .{ "was-link", '2', "both", "" },
};
const publish_second = [_]Member{
    .{ "t", '2', "sub", "" },        .{ "x", '2', ".", "" },          .{ "u", '2', "sub", "" },          .{ "data", '0', "", "2" },
    .{ "both/file", '0', "", "2" },  .{ "both/new/deep", '0', "", "2" }, .{ "was-link/file", '0', "", "2" }, .{ "new", '0', "", "2" },
    .{ "both/hard", '1', "data", "" }, .{ "hard", '1', "data", "" },
};
const publish_after = "both/\nboth/file=2\nboth/hard=2\nboth/kept=1\nboth/new/\nboth/new/deep=2\ndata=2\nhard=2\nnew=2\nsub/\nt->sub\nu->sub\nwas-link/\nwas-link/file=2\nx->.\n";

/// Runs an extraction into out on a file system that can or can't swap names.
fn testPublish(heap: Allocator, tmp: *std.testing.TmpDir, tar: []const u8, can_exchange: bool, limits: archive_list.Limits) !?archive_codec.ErrorKind {
    var arena = std.heap.ArenaAllocator.init(heap);
    defer arena.deinit();
    var run: Run = .{
        .gpa = heap, .arena = arena.allocator(), .io = std.testing.io, .names = .init(heap), .can_exchange = can_exchange,
        .request = .{ .source = .{ .bytes = tar }, .format = .tar, .dest = "out", .beneath = tmp.dir.handle, .collision = .Replace, .limits = limits },
    };
    defer run.deinit();
    run.execute() catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.Failed => run.failure.kind,
    };
    return null;
}

test "archive extraction that stops while it publishes leaves no part of it" {
    const testing = std.testing;
    const gpa = testing.allocator;
    const Stop = struct {
        tmp: *testing.TmpDir,
        before: []const u8,
        at: usize,
        polls: usize = 0,
        partly: bool = false,

        fn poll(context: *anyopaque) bool {
            const self: *@This() = @ptrCast(@alignCast(context));
            defer self.polls += 1;
            if (self.polls != self.at) return false;
            const now = testTree(self.tmp, "out") catch @panic("no tree");
            defer testing.allocator.free(now);
            // The stage's own names come first, because they start with a dot.
            self.partly = !std.mem.endsWith(u8, now, self.before);
            return true;
        }
    };
    const second = try testTar(gpa, @ptrCast(&publish_second));
    defer gpa.free(second);
    for ([_]bool{ true, false }) |can_exchange| {
        var midway: usize = 0;
        for (0..1000) |at| {
            errdefer std.debug.print("exchange {}, stop {d}\n", .{ can_exchange, at });
            var tmp = testing.tmpDir(.{});
            defer tmp.cleanup();
            try testing.expectEqual(null, try testLinks(&tmp, "out", .Replace, &publish_first));
            const before = try testTree(&tmp, "out");
            defer gpa.free(before);
            var stop: Stop = .{ .tmp = &tmp, .before = before, .at = at };
            const kind = try testPublish(gpa, &tmp, second, can_exchange, .{ .canceled = .{ .scoped = .{ .context = &stop, .check = Stop.poll } } });
            const after = try testTree(&tmp, "out");
            defer gpa.free(after);
            if (kind) |found| {
                try testing.expectEqual(archive_codec.ErrorKind.Canceled, found);
                try testing.expectEqualStrings(before, after);
                midway += @intFromBool(stop.partly);
                continue;
            }
            try testing.expectEqualStrings(publish_after, after);
            break;
        } else return error.NeverFinished;
        // The first of its changes comes after one check, or after two when it
        // is in a directory.
        try testing.expect(midway >= publish_second.len - 1);
    }
}

test "archive extraction that runs out of memory while it publishes puts everything back" {
    const testing = std.testing;
    const gpa = testing.allocator;
    const second = try testTar(gpa, @ptrCast(&publish_second));
    defer gpa.free(second);
    for ([_]bool{ true, false }) |can_exchange| for (0..10_000) |at| {
        errdefer std.debug.print("exchange {}, allocation {d}\n", .{ can_exchange, at });
        var tmp = testing.tmpDir(.{});
        defer tmp.cleanup();
        try testing.expectEqual(null, try testLinks(&tmp, "out", .Replace, &publish_first));
        const before = try testTree(&tmp, "out");
        defer gpa.free(before);
        var failing = testing.FailingAllocator.init(gpa, .{ .fail_index = at });
        const result = testPublish(failing.allocator(), &tmp, second, can_exchange, .{});
        const after = try testTree(&tmp, "out");
        defer gpa.free(after);
        if (result) |kind| {
            try testing.expectEqual(null, kind);
            try testing.expectEqualStrings(publish_after, after);
            break;
        } else |err| {
            try testing.expectEqual(error.OutOfMemory, err);
            // Memory can also run out while the replaced entries are removed.
            if (!std.mem.eql(u8, publish_after, after)) try testing.expectEqualStrings(before, after);
        }
    } else return error.NeverFinished;
}

test "archive extract finds a file over a directory before it publishes anything" {
    const testing = std.testing;
    const gpa = testing.allocator;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try testing.expectEqual(null, try testLinks(&tmp, "out", .Replace, &publish_first));
    const before = try testTree(&tmp, "out");
    defer gpa.free(before);
    const Watch = struct {
        dir: posix.fd_t,
        inode: @FieldType(host_stat.Stat, "inode"),
        changed: bool = false,

        fn poll(context: *anyopaque) bool {
            const self: *@This() = @ptrCast(@alignCast(context));
            if (lstat(self.dir, "out/data").stat.inode != self.inode) self.changed = true;
            return false;
        }
    };
    var watch: Watch = .{ .dir = tmp.dir.handle, .inode = lstat(tmp.dir.handle, "out/data").stat.inode };
    const tar = try testTar(gpa, &.{ .{ "data", '0', "", "2" }, .{ "sub", '0', "", "2" }, .{ "both/file", '0', "", "2" } });
    defer gpa.free(tar);
    for ([_]Links{ .Contained, .Verbatim }) |links| {
        const failure = try testExtract(tar, "out", .{ .source = undefined, .dest = undefined, .beneath = tmp.dir.handle, .format = .tar, .collision = .Replace, .links = links, .limits = .{ .canceled = .{ .scoped = .{ .context = &watch, .check = Watch.poll } } } });
        try testing.expectEqual(archive_codec.ErrorKind.Collision, failure.?.kind);
        const after = try testTree(&tmp, "out");
        defer gpa.free(after);
        try testing.expectEqualStrings(before, after);
        try testing.expect(!watch.changed);
    }
}

test "archive extract keeps a directory that comes to a name while it replaces it" {
    const testing = std.testing;
    const gpa = testing.allocator;
    for ([_]bool{ true, false }) |can_exchange| {
        var tmp = testing.tmpDir(.{});
        defer tmp.cleanup();
        try tmp.dir.createDirPath(testing.io, "out/name/precious");
        try tmp.dir.createDirPath(testing.io, "out/stage");
        try tmp.dir.writeFile(testing.io, .{ .sub_path = "out/stage/name", .data = "new" });
        const before = try testTree(&tmp, "out");
        defer gpa.free(before);
        var arena = std.heap.ArenaAllocator.init(gpa);
        defer arena.deinit();
        var run: Run = .{
            .gpa = gpa, .arena = arena.allocator(), .io = testing.io, .names = .init(gpa), .can_exchange = can_exchange, .stage_name = "stage",
            .request = .{ .source = .{ .bytes = "" }, .format = .tar, .dest = "out" },
        };
        defer run.deinit();
        run.holder = openRetry(tmp.dir.handle, "out", .{ .DIRECTORY = true, .CLOEXEC = true });
        try testing.expectError(error.Failed, run.replace("name", "stage/name"));
        try testing.expectEqual(archive_codec.ErrorKind.Collision, run.failure.kind);
        try testing.expectEqual(@as(usize, 1), run.done.items.len);
        run.undo();
        try testing.expectEqual(@as(usize, 0), run.done.items.len);
        const after = try testTree(&tmp, "out");
        defer gpa.free(after);
        try testing.expectEqualStrings(before, after);
    }
}

test "archive extraction keeps the old files when another program is in the way" {
    const testing = std.testing;
    const gpa = testing.allocator;
    const names = [_][:0]const u8{ "out/d/f0", "out/d/f1", "out/d/f2", "out/d/f3" };
    // Another program removes the published files just before the stop, and
    // may put its own there.
    const Other = struct {
        tmp: *testing.TmpDir,
        at: usize,
        leaves: ?[]const u8,
        polls: usize = 0,
        taken: usize = 0,

        fn poll(context: *anyopaque) bool {
            const self: *@This() = @ptrCast(@alignCast(context));
            defer self.polls += 1;
            if (self.polls != self.at) return false;
            for (names) |name| {
                if (lstat(self.tmp.dir.handle, name).stat.size != "new".len + 1) continue;
                self.tmp.dir.deleteFile(testing.io, name) catch @panic("not removed");
                if (self.leaves) |data| self.tmp.dir.writeFile(testing.io, .{ .sub_path = name, .data = data }) catch @panic("not written");
                self.taken += 1;
            }
            return true;
        }
    };
    const old = [_]Member{ .{ "d/f0", '0', "", "old" }, .{ "d/f1", '0', "", "old" }, .{ "d/f2", '0', "", "old" }, .{ "d/f3", '0', "", "old" } };
    const before = "d/\nd/f0=old\nd/f1=old\nd/f2=old\nd/f3=old\n";
    const tar = try testTar(gpa, &.{
        .{ "d/f0", '0', "", "new0" }, .{ "d/f1", '0', "", "new1" }, .{ "d/f2", '0', "", "new2" }, .{ "d/f3", '0', "", "new3" }, .{ "d/link", '2', "f0", "" },
    });
    defer gpa.free(tar);
    for ([_]bool{ true, false }) |can_exchange| for ([_]?[]const u8{ null, "their" }) |leaves| {
        var most: usize = 0;
        for (0..1000) |at| {
            errdefer std.debug.print("exchange {}, leaves {?s}, stop {d}\n", .{ can_exchange, leaves, at });
            var tmp = testing.tmpDir(.{});
            defer tmp.cleanup();
            try testing.expectEqual(null, try testLinks(&tmp, "out", .Replace, &old));
            var other: Other = .{ .tmp = &tmp, .at = at, .leaves = leaves };
            var arena = std.heap.ArenaAllocator.init(gpa);
            defer arena.deinit();
            var run: Run = .{
                .gpa = gpa, .arena = arena.allocator(), .io = testing.io, .names = .init(gpa), .can_exchange = can_exchange,
                .request = .{
                    .source = .{ .bytes = tar }, .format = .tar, .dest = "out", .beneath = tmp.dir.handle, .collision = .Replace,
                    .limits = .{ .canceled = .{ .scoped = .{ .context = &other, .check = Other.poll } } },
                },
            };
            defer run.deinit();
            const result = run.execute();
            if (result) |_| break else |err| try testing.expectEqual(error.Failed, err);
            most = @max(most, other.taken);
            const after = try testTree(&tmp, "out");
            defer gpa.free(after);
            if (leaves == null or other.taken == 0) {
                try testing.expectEqualStrings(before, after);
                try testing.expectEqualStrings("operation canceled", run.failure.message);
                continue;
            }
            // Its files stay, and only the old ones are left in the stage.
            const start = std.mem.indexOf(u8, run.failure.message, ".xsh-archive-").?;
            const stage = run.failure.message[start..][0..".xsh-archive-0123456789abcdef".len];
            const text = try std.fmt.allocPrint(arena.allocator(), "entries that could not be put back: {d}; what they replaced is in {s} in the destination: operation canceled", .{ other.taken, stage });
            try testing.expectEqualStrings(text, run.failure.message);
            var expected: std.ArrayList(u8) = .empty;
            try expected.print(arena.allocator(), "{s}/\n{s}/d/\n", .{ stage, stage });
            for (names) |name| {
                if (lstat(tmp.dir.handle, name).stat.size == leaves.?.len) try expected.print(arena.allocator(), "{s}/{s}=old\n", .{ stage, name["out/".len..] });
            }
            try expected.appendSlice(arena.allocator(), "d/\n");
            for (names) |name| try expected.print(arena.allocator(), "{s}={s}\n", .{ name["out/".len..], if (lstat(tmp.dir.handle, name).stat.size == leaves.?.len) leaves.? else "old" });
            try testing.expectEqualStrings(expected.items, after);
        } else return error.NeverFinished;
        try testing.expect(most > 2);
    };
}

test "archive extraction leaves no new link beside the old entries that it keeps" {
    const testing = std.testing;
    const gpa = testing.allocator;
    const io = testing.io;
    const links = [_][2][]const u8{ .{ "d/x", "sub" }, .{ "d/t", "x/.." }, .{ "d/u", "../d/x/.." }, .{ "t", "d/t/.." } };
    for ([_]bool{ true, false }) |can_exchange| {
        var tmp = testing.tmpDir(.{});
        defer tmp.cleanup();
        try tmp.dir.createDirPath(io, "out/d/sub");
        try tmp.dir.createDirPath(io, "out/stage/d");
        var out = try tmp.dir.openDir(io, "out", .{});
        defer out.close(io);
        var stage = try tmp.dir.openDir(io, "out/stage", .{});
        defer stage.close(io);
        for (links) |link| {
            try out.symLink(io, link[1], link[0], .{});
            try stage.symLink(io, "new", link[0], .{});
        }
        try out.writeFile(io, .{ .sub_path = "d/file", .data = "old" });
        try stage.writeFile(io, .{ .sub_path = "d/file", .data = "new" });
        try stage.writeFile(io, .{ .sub_path = "d/added", .data = "new" });
        var arena = std.heap.ArenaAllocator.init(gpa);
        defer arena.deinit();
        var run: Run = .{
            .gpa = gpa, .arena = arena.allocator(), .io = io, .names = .init(gpa), .can_exchange = can_exchange, .stage_name = "stage",
            .request = .{ .source = .{ .bytes = "" }, .format = .tar, .dest = "out", .collision = .Replace },
        };
        defer run.deinit();
        run.holder = openRetry(tmp.dir.handle, "out", .{ .DIRECTORY = true, .CLOEXEC = true });
        try run.merge("", 0);
        // Another program moves the directory away and makes a new one.
        try tmp.dir.rename("out/d", tmp.dir, "out/moved", io);
        for ([_][]const u8{ "out/d/x", "out/d/t", "out/d/u", "out/d/file" }) |path| try tmp.dir.createDirPath(io, path);
        run.undo();
        run.failure.message = "stopped";
        try run.keepReplaced();
        try testing.expectEqualStrings("entries that could not be put back: 4; what they replaced is in stage in the destination: stopped", run.failure.message);
        try testing.expectEqual(null, run.stage_name);
        const after = try testTree(&tmp, "out");
        defer gpa.free(after);
        try testing.expectEqualStrings(
            \\d/
            \\d/file/
            \\d/t/
            \\d/u/
            \\d/x/
            \\moved/
            \\moved/added=new
            \\moved/file=new
            \\moved/sub/
            \\moved/t->new
            \\moved/u->new
            \\moved/x->new
            \\stage/
            \\stage/d/
            \\stage/d/file=old
            \\stage/d/t->x/..
            \\stage/d/u->../d/x/..
            \\stage/d/x->sub
            \\t->d/t/..
            \\
        , after);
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
