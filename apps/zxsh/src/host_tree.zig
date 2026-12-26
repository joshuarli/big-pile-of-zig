//! Whole directory trees: a pruned search by name, a check of what is old
//! enough to delete, and a scan that keeps the totals of each subtree.
//!
//! Symbolic links below the root are never followed. A directory is opened
//! through its parent, and only a few stay open at once.

const std = @import("std");
const builtin = @import("builtin");

const c = std.c;
const posix = std.posix;
const fd_t = posix.fd_t;
const Allocator = std.mem.Allocator;

pub const Kind = enum { directory, file, symlink, other };

/// Asked now and then whether the work has to end.
pub const Stop = struct {
    context: *anyopaque,
    check: *const fn (*anyopaque) bool,

    pub fn wanted(self: Stop) bool {
        return self.check(self.context);
    }
};

pub const Facts = struct {
    kind: Kind,
    uid: u32,
    links: u64,
    size: u64,
    blocks: u64,
    device: u64,
    inode: u64,
    /// Zero where the host has none.
    mount: u64,
    modified: i128,
    changed: i128,

    fn sameFile(a: Facts, b: Facts) bool {
        return a.device == b.device and a.inode == b.inode;
    }
};

const Observed = union(enum) { facts: Facts, errno: posix.E };

fn kindOf(mode: u32) Kind {
    return switch (mode & posix.S.IFMT) {
        posix.S.IFDIR => .directory,
        posix.S.IFREG => .file,
        posix.S.IFLNK => .symlink,
        else => .other,
    };
}

/// What `name` in `parent` is, or the descriptor itself for an empty name.
fn observe(parent: fd_t, name: [:0]const u8) Observed {
    if (builtin.os.tag == .linux) {
        const linux = std.os.linux;
        var raw: linux.Statx = undefined;
        const flags: u32 = linux.AT.SYMLINK_NOFOLLOW | if (name.len == 0) @as(u32, linux.AT.EMPTY_PATH) else 0;
        while (true) {
            const code = linux.errno(linux.statx(parent, name, flags, .{
                .TYPE = true, .MODE = true, .NLINK = true, .UID = true, .MTIME = true, .CTIME = true, .INO = true, .SIZE = true, .BLOCKS = true, .MNT_ID = true,
            }, &raw));
            if (code == .INTR) continue;
            if (code != .SUCCESS) return .{ .errno = code };
            return .{ .facts = .{
                .kind = kindOf(raw.mode), .uid = raw.uid, .links = raw.nlink, .size = raw.size, .blocks = raw.blocks,
                .device = (@as(u64, raw.dev_major) << 32) | raw.dev_minor, .inode = raw.ino, .mount = raw.mnt_id,
                .modified = nanoseconds(raw.mtime.sec, raw.mtime.nsec), .changed = nanoseconds(raw.ctime.sec, raw.ctime.nsec),
            } };
        }
    }
    var raw: c.Stat = undefined;
    while (true) {
        const code = posix.errno(if (name.len == 0) c.fstat(parent, &raw) else c.fstatat(parent, name, &raw, c.AT.SYMLINK_NOFOLLOW));
        if (code == .INTR) continue;
        if (code != .SUCCESS) return .{ .errno = code };
        return .{ .facts = .{
            .kind = kindOf(raw.mode), .uid = raw.uid, .links = raw.nlink, .size = @intCast(@max(0, raw.size)), .blocks = @intCast(@max(0, raw.blocks)),
            .device = @as(u32, @bitCast(raw.dev)), .inode = raw.ino, .mount = 0,
            .modified = nanoseconds(raw.mtimespec.sec, raw.mtimespec.nsec), .changed = nanoseconds(raw.ctimespec.sec, raw.ctimespec.nsec),
        } };
    }
}

fn nanoseconds(seconds: anytype, rest: anytype) i128 {
    return @as(i128, seconds) * std.time.ns_per_s + rest;
}

const Descriptor = union(enum) { fd: fd_t, errno: posix.E };

fn openAt(parent: fd_t, name: [:0]const u8, follow: bool) Descriptor {
    while (true) {
        const fd = c.openat(parent, name, .{ .ACCMODE = .RDONLY, .DIRECTORY = true, .NOFOLLOW = !follow, .CLOEXEC = true });
        switch (posix.errno(fd)) {
            .SUCCESS => return .{ .fd = fd },
            .INTR => {},
            else => |code| return .{ .errno = code },
        }
    }
}

/// The names in one directory. It keeps its own descriptor at the first name.
const Listing = struct {
    stream: *c.DIR,

    const Entry = struct { name: [:0]const u8, kind: ?Kind };

    fn start(directory: fd_t) union(enum) { listing: Listing, errno: posix.E } {
        const own = switch (openAt(directory, ".", true)) {
            .fd => |fd| fd,
            .errno => |code| return .{ .errno = code },
        };
        const stream = c.fdopendir(own) orelse {
            const code = posix.errno(@as(c_int, -1));
            _ = c.close(own);
            return .{ .errno = code };
        };
        return .{ .listing = .{ .stream = stream } };
    }

    fn end(self: Listing) void {
        _ = c.closedir(self.stream);
    }

    /// Null after the last name, with the reason in `failure` when the
    /// directory could not be read to its end.
    fn next(self: Listing, failure: *?posix.E) ?Entry {
        while (true) {
            c._errno().* = 0;
            const entry = c.readdir(self.stream) orelse {
                const code: posix.E = @fromBackingInt(@intCast(c._errno().*));
                if (code != .SUCCESS) failure.* = code;
                return null;
            };
            const name = std.mem.sliceTo(@as([*:0]const u8, @ptrCast(&entry.name)), 0);
            if (std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) continue;
            return .{ .name = name, .kind = switch (entry.type) {
                c.DT.DIR => .directory,
                c.DT.REG => .file,
                c.DT.LNK => .symlink,
                c.DT.UNKNOWN => null,
                else => .other,
            } };
        }
    }
};

/// A directory below the root, by the way there.
const Directory = struct {
    parent: ?*const Directory,
    name: [:0]const u8,
    /// Its place in a `Tree`.
    node: u32 = 0,

    fn pathTo(self: *const Directory, arena: Allocator, name: []const u8) Allocator.Error![]const u8 {
        var names: std.ArrayList([]const u8) = .empty;
        if (name.len != 0) try names.append(arena, name);
        var next: ?*const Directory = self;
        while (next) |directory| : (next = directory.parent) if (directory.parent != null) try names.append(arena, directory.name);
        std.mem.reverse([]const u8, names.items);
        return std.mem.join(arena, "/", names.items);
    }
};

/// The deepest directories on the way to the one visited last. The others are
/// opened again when something below them is needed.
const Open = struct {
    top: fd_t,
    kept: [most]struct { directory: *const Directory, fd: fd_t } = undefined,
    count: usize = 0,

    const most = 8;

    fn close(self: *Open, from: usize) void {
        for (self.kept[from..self.count]) |entry| _ = c.close(entry.fd);
        self.count = from;
    }

    fn keep(self: *Open, directory: *const Directory, fd: fd_t) void {
        if (self.count == most) {
            _ = c.close(self.kept[0].fd);
            std.mem.copyForwards(@TypeOf(self.kept[0]), self.kept[0 .. most - 1], self.kept[1..most]);
            self.count -= 1;
        }
        self.kept[self.count] = .{ .directory = directory, .fd = fd };
        self.count += 1;
    }

    fn deepest(self: *const Open) fd_t {
        return if (self.count == 0) self.top else self.kept[self.count - 1].fd;
    }

    fn child(self: *Open, arena: Allocator, parent: *const Directory, name: [:0]const u8) Allocator.Error!Descriptor {
        var closed: std.ArrayList(*const Directory) = .empty;
        defer closed.deinit(arena);
        var nearest = parent;
        while (nearest.parent) |above| : (nearest = above) {
            const found = for (self.kept[0..self.count], 0..) |entry, index| {
                if (entry.directory == nearest) break index;
            } else null;
            if (found) |index| {
                self.close(index + 1);
                break;
            }
            try closed.append(arena, nearest);
        } else self.close(0);
        while (closed.pop()) |directory| switch (openAt(self.deepest(), directory.name, false)) {
            .fd => |fd| self.keep(directory, fd),
            .errno => |code| return .{ .errno = code },
        };
        return openAt(self.deepest(), name, false);
    }
};

pub const Verdict = enum { report, enter, skip };

pub const Row = struct { path: []const u8, kind: Kind, errno: ?posix.E = null };

pub const Search = struct {
    rows: std.ArrayList(Row) = .empty,
    /// Entries that were listed and gone before they could be read.
    vanished: usize = 0,

    fn before(_: void, a: Row, b: Row) bool {
        return std.mem.order(u8, a.path, b.path) == .lt;
    }
};

pub const Outcome = union(enum) { done, errno: posix.E, stopped };

/// Reads the names below `root`, which it closes, and enters what `judge`
/// wants to see. An entry that is reported or that cannot be read becomes a row.
fn walk(arena: Allocator, root: fd_t, same_device: bool, stop: Stop, judge: anytype, search: *Search) Allocator.Error!Outcome {
    defer _ = c.close(root);
    const device = switch (observe(root, "")) {
        .facts => |facts| facts.device,
        .errno => |code| return .{ .errno = code },
    };
    const Task = struct { parent: *const Directory, name: [:0]const u8 };
    var tasks: std.ArrayList(Task) = .empty;
    var open: Open = .{ .top = root };
    defer open.close(0);
    const top: Directory = .{ .parent = null, .name = "" };
    var directory: *const Directory = &top;
    var fd = root;
    while (true) {
        const waiting = tasks.items.len;
        if (switch (Listing.start(fd)) {
            .errno => |code| @as(?posix.E, code),
            .listing => |listing| read: {
                defer listing.end();
                var failure: ?posix.E = null;
                while (listing.next(&failure)) |entry| {
                    const kind = entry.kind orelse switch (observe(fd, entry.name)) {
                        .facts => |facts| facts.kind,
                        .errno => |code| {
                            if (code == .NOENT) search.vanished += 1 else try search.rows.append(arena, .{ .path = try directory.pathTo(arena, entry.name), .kind = .directory, .errno = code });
                            continue;
                        },
                    };
                    switch (judge.verdict(fd, entry.name, kind, directory.parent == null)) {
                        .report => try search.rows.append(arena, .{ .path = try directory.pathTo(arena, entry.name), .kind = kind }),
                        .enter => if (kind == .directory) try tasks.append(arena, .{ .parent = directory, .name = try arena.dupeSentinel(u8, entry.name, 0) }),
                        .skip => {},
                    }
                }
                break :read failure;
            },
        }) |code| {
            if (directory.parent == null) return .{ .errno = code };
            try search.rows.append(arena, .{ .path = try directory.pathTo(arena, ""), .kind = .directory, .errno = code });
        }
        if (fd != root) if (tasks.items.len != waiting) open.keep(directory, fd) else {
            _ = c.close(fd);
        };
        fd = while (tasks.pop()) |task| {
            if (stop.wanted()) return .stopped;
            const below = switch (try open.child(arena, task.parent, task.name)) {
                .fd => |below| below,
                .errno => |code| {
                    if (code == .NOENT) search.vanished += 1 else try search.rows.append(arena, .{ .path = try task.parent.pathTo(arena, task.name), .kind = .directory, .errno = code });
                    continue;
                },
            };
            if (same_device) switch (observe(below, "")) {
                .facts => |facts| if (facts.device != device) {
                    _ = c.close(below);
                    continue;
                },
                .errno => |code| {
                    _ = c.close(below);
                    try search.rows.append(arena, .{ .path = try task.parent.pathTo(arena, task.name), .kind = .directory, .errno = code });
                    continue;
                },
            };
            const entered = try arena.create(Directory);
            entered.* = .{ .parent = task.parent, .name = task.name };
            directory = entered;
            break below;
        } else break;
    }
    return if (stop.wanted()) .stopped else .done;
}

/// Finds entries below `root` by name, in the byte order of their paths.
pub fn discover(arena: Allocator, root: [:0]const u8, same_device: bool, stop: Stop, judge: anytype, search: *Search) Allocator.Error!Outcome {
    const fd = switch (openAt(c.AT.FDCWD, root, true)) {
        .fd => |fd| fd,
        .errno => |code| return .{ .errno = code },
    };
    const outcome = try walk(arena, fd, same_device, stop, judge, search);
    std.mem.sort(Row, search.rows.items, {}, Search.before);
    return outcome;
}

/// What each entry of a stale tree meets, the root too.
pub const Requirements = struct {
    owner: u32,
    /// Both the modification and the change come before it.
    before: i64,

    fn allow(self: Requirements, facts: Facts, device: u64) bool {
        return facts.device == device and facts.uid == self.owner and facts.modified < self.before and facts.changed < self.before and facts.kind != .other;
    }
};

/// Whether everything below `root` meets `requirements` and has no name that
/// `names` matches. An entry that vanishes meanwhile fails.
pub fn isStale(arena: Allocator, root: [:0]const u8, requirements: Requirements, stop: Stop, names: anytype) Allocator.Error!union(enum) { stale: bool, errno: posix.E, stopped } {
    const fd = switch (openAt(c.AT.FDCWD, root, false)) {
        .fd => |fd| fd,
        .errno => |code| return .{ .errno = code },
    };
    const top = switch (observe(fd, "")) {
        .facts => |facts| facts,
        .errno => |code| {
            _ = c.close(fd);
            return .{ .errno = code };
        },
    };
    if (!requirements.allow(top, top.device)) {
        _ = c.close(fd);
        return .{ .stale = false };
    }
    const Judge = struct {
        requirements: Requirements,
        device: u64,
        names: @TypeOf(names),
        stop: Stop,
        failed: bool = false,
        unread: ?posix.E = null,

        fn verdict(self: *@This(), directory: fd_t, name: [:0]const u8, kind: Kind, _: bool) Verdict {
            if (self.failed) return .skip;
            if (!self.names.matches(name)) switch (observe(directory, name)) {
                .facts => |facts| if (facts.kind == kind and self.requirements.allow(facts, self.device)) return .enter,
                .errno => |code| if (code != .NOENT) {
                    self.unread = self.unread orelse code;
                    return .skip;
                },
            };
            self.failed = true;
            return .skip;
        }

        fn wanted(context: *anyopaque) bool {
            const self: *@This() = @ptrCast(@alignCast(context));
            return self.failed or self.stop.wanted();
        }
    };
    var judge: Judge = .{ .requirements = requirements, .device = top.device, .names = names, .stop = stop };
    var search: Search = .{};
    const outcome = try walk(arena, fd, true, .{ .context = &judge, .check = Judge.wanted }, &judge, &search);
    if (judge.failed) return .{ .stale = false };
    switch (outcome) {
        .stopped => return .stopped,
        .errno => |code| return .{ .errno = code },
        .done => {},
    }
    if (search.vanished != 0) return .{ .stale = false };
    if (judge.unread) |code| return .{ .errno = code };
    return if (search.rows.items.len != 0) .{ .errno = search.rows.items[0].errno.? } else .{ .stale = true };
}

/// Exact paths below the root of a scan that it leaves out.
pub const Exclusions = struct {
    children: std.StringArrayHashMapUnmanaged(*Exclusions) = .empty,
    excluded: bool = false,

    /// Null when `path` is added, or else why it cannot be.
    pub fn add(self: *Exclusions, arena: Allocator, path: []const u8) Allocator.Error!?[]const u8 {
        if (std.mem.startsWith(u8, path, "/")) return "exclude paths must be relative to the scan root";
        var node = self;
        var parts = std.mem.tokenizeScalar(u8, path, '/');
        while (parts.next()) |part| {
            if (std.mem.eql(u8, part, ".")) continue;
            if (std.mem.eql(u8, part, "..")) return "exclude paths cannot traverse above the scan root";
            const entry = try node.children.getOrPut(arena, part);
            if (!entry.found_existing) {
                entry.value_ptr.* = try arena.create(Exclusions);
                entry.value_ptr.*.* = .{};
            }
            node = entry.value_ptr.*;
        }
        if (node == self) return "exclude paths must name an entry below the scan root";
        node.excluded = true;
        return null;
    }
};

pub const State = enum { complete, incomplete, mount, alias, stale, removed };

pub const no_node = std.math.maxInt(u32);

pub const Node = struct {
    inode: u64 = 0,
    device: u64 = 0,
    /// Seconds since the Unix epoch.
    modified: ?i64 = null,
    /// For a directory, the sum of everything below it.
    apparent: u64 = 0,
    allocated: u64 = 0,
    parent: u32 = no_node,
    first_child: u32 = no_node,
    last_child: u32 = no_node,
    next: u32 = no_node,
    descendants: u32 = 0,
    links: u32 = 0,
    name: u32 = 0,
    name_len: u32 = 0,
    kind: Kind = .other,
    state: State = .complete,
};

const strerror = @extern(*const fn (c_int) callconv(.c) [*:0]const u8, .{ .name = "strerror" });

fn explain(arena: Allocator, code: posix.E) Allocator.Error![]const u8 {
    const number = @backingInt(code);
    return std.fmt.allocPrint(arena, "{s} (os error {d})", .{ strerror(@intCast(number)), number });
}

/// The entries of a scanned directory. The root is 0, and the number of an
/// entry is larger than that of its directory. Nothing changes a tree that a
/// script can see: a removal works on a copy.
pub const Tree = struct {
    refs: std.atomic.Value(u32) = .init(1),
    memory: std.heap.ArenaAllocator,
    location: [:0]const u8,
    nodes: std.ArrayList(Node) = .empty,
    names: std.ArrayList(u8) = .empty,
    /// The first reason why an entry could not be read.
    errors: std.AutoHashMapUnmanaged(u32, []const u8) = .empty,

    fn create(location: []const u8) Allocator.Error!*Tree {
        var memory: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        errdefer memory.deinit();
        const tree = try memory.allocator().create(Tree);
        tree.* = .{ .memory = undefined, .location = try memory.allocator().dupeSentinel(u8, location, 0) };
        tree.memory = memory;
        return tree;
    }

    pub fn share(self: *Tree) void {
        _ = self.refs.fetchAdd(1, .monotonic);
    }

    pub fn release(self: *Tree) void {
        if (self.refs.fetchSub(1, .acq_rel) != 1) return;
        var memory = self.memory;
        memory.deinit();
    }

    fn copy(self: *const Tree) Allocator.Error!*Tree {
        const other = try create(self.location);
        errdefer other.release();
        const arena = other.memory.allocator();
        try other.nodes.appendSlice(arena, self.nodes.items);
        try other.names.appendSlice(arena, self.names.items);
        var errors = self.errors.iterator();
        while (errors.next()) |entry| try other.errors.put(arena, entry.key_ptr.*, try arena.dupe(u8, entry.value_ptr.*));
        return other;
    }

    pub fn name(self: *const Tree, id: u32) []const u8 {
        const node = &self.nodes.items[id];
        return self.names.items[node.name..][0..node.name_len];
    }

    fn append(self: *Tree, parent: u32, text: []const u8, node: Node) Allocator.Error!u32 {
        const arena = self.memory.allocator();
        const id: u32 = @intCast(self.nodes.items.len);
        const start = self.names.items.len;
        if (id == no_node or start + text.len > std.math.maxInt(u32)) return error.OutOfMemory;
        try self.names.appendSlice(arena, text);
        var added = node;
        added.name = @intCast(start);
        added.name_len = @intCast(text.len);
        added.parent = parent;
        try self.nodes.append(arena, added);
        if (parent != no_node) {
            const above = &self.nodes.items[parent];
            if (above.last_child == no_node) above.first_child = id else self.nodes.items[above.last_child].next = id;
            above.last_child = id;
        }
        return id;
    }

    fn fail(self: *Tree, id: u32, message: []const u8) Allocator.Error!void {
        self.nodes.items[id].state = .incomplete;
        const arena = self.memory.allocator();
        const entry = try self.errors.getOrPut(arena, id);
        if (!entry.found_existing) entry.value_ptr.* = try arena.dupe(u8, message);
    }

    /// Adds every entry to the directories above it, once all are known. What
    /// was left out makes them incomplete.
    fn total(self: *Tree) void {
        var id = self.nodes.items.len;
        while (id > 1) {
            id -= 1;
            const node = self.nodes.items[id];
            const above = &self.nodes.items[node.parent];
            above.descendants +|= node.descendants +| 1;
            if (node.kind == .directory or node.state == .complete) {
                above.apparent +|= node.apparent;
                above.allocated +|= node.allocated;
            }
            if (node.state != .complete) above.state = .incomplete;
        }
    }

    pub fn children(self: *const Tree, id: u32) Children {
        return .{ .tree = self, .next_id = self.nodes.items[id].first_child };
    }

    pub const Children = struct {
        tree: *const Tree,
        next_id: u32,

        pub fn next(self: *Children) ?u32 {
            while (self.next_id != no_node) {
                const id = self.next_id;
                const node = &self.tree.nodes.items[id];
                self.next_id = node.next;
                if (node.state != .removed) return id;
            }
            return null;
        }
    };

    fn path(self: *const Tree, arena: Allocator, id: u32) Allocator.Error![]const u8 {
        var parts: std.ArrayList([]const u8) = .empty;
        var next = id;
        while (next != 0) : (next = self.nodes.items[next].parent) try parts.append(arena, self.name(next));
        try parts.append(arena, if (std.mem.eql(u8, self.location, "/")) "" else self.location);
        std.mem.reverse([]const u8, parts.items);
        return std.mem.join(arena, "/", parts.items);
    }
};

const changed_before_scan = "directory identity or mount changed before scanning";

/// Reads everything below `root`. A read that fails below it is kept with its
/// entry, and the scan goes on.
pub fn scan(arena: Allocator, root: [:0]const u8, exclusions: *const Exclusions, stop: Stop) Allocator.Error!union(enum) { tree: *Tree, errno: posix.E, stopped } {
    const root_fd = switch (openAt(c.AT.FDCWD, root, true)) {
        .fd => |fd| fd,
        .errno => |code| return .{ .errno = code },
    };
    defer _ = c.close(root_fd);
    const top = switch (observe(root_fd, "")) {
        .facts => |facts| facts,
        .errno => |code| return .{ .errno = code },
    };
    const tree = try Tree.create(root);
    var kept = false;
    defer if (!kept) tree.release();
    _ = try tree.append(no_node, root, described(top));
    const File = struct { device: u64, inode: u64 };
    var seen: std.AutoHashMapUnmanaged(File, void) = .empty;
    try seen.put(arena, .{ .device = top.device, .inode = top.inode }, {});
    const Task = struct { directory: *const Directory, exclusions: ?*const Exclusions, fd: ?fd_t };
    // A directory stays open from the look at it to its scan, as far as there
    // is room for that.
    const most_waiting = 64;
    var waiting: usize = 0;
    var tasks: std.ArrayList(Task) = .empty;
    defer for (tasks.items) |task| if (task.fd) |fd| {
        _ = c.close(fd);
    };
    var open: Open = .{ .top = root_fd };
    defer open.close(0);
    const start: Directory = .{ .parent = null, .name = "" };
    var task: Task = .{ .directory = &start, .exclusions = exclusions, .fd = root_fd };
    while (true) {
        const id = task.directory.node;
        const fd = task.fd.?;
        const before = tasks.items.len;
        switch (Listing.start(fd)) {
            .errno => |code| try tree.fail(id, try explain(arena, code)),
            .listing => |listing| {
                defer listing.end();
                var failure: ?posix.E = null;
                while (listing.next(&failure)) |entry| {
                    const below = if (task.exclusions) |known| known.children.get(entry.name) else null;
                    if (below) |found| if (found.excluded) {
                        tree.nodes.items[id].state = .incomplete;
                        continue;
                    };
                    var node: Node = .{};
                    var problem: ?[]const u8 = null;
                    var child_fd: ?fd_t = null;
                    const facts: ?Facts = if (entry.kind == .directory) null else switch (observe(fd, entry.name)) {
                        .facts => |facts| facts,
                        .errno => |code| none: {
                            problem = try explain(arena, code);
                            break :none null;
                        },
                    };
                    if (facts) |known| node = described(known);
                    if (problem == null and (entry.kind == .directory or facts.?.kind == .directory)) {
                        node.kind = .directory;
                        switch (openAt(fd, entry.name, false)) {
                            .errno => |code| {
                                problem = try explain(arena, code);
                                switch (observe(fd, entry.name)) {
                                    .facts => |known| if (known.kind == .directory) {
                                        node = described(known);
                                    },
                                    .errno => {},
                                }
                            },
                            .fd => |opened| {
                                child_fd = opened;
                                switch (observe(opened, "")) {
                                    .errno => |code| problem = try explain(arena, code),
                                    .facts => |known| {
                                        node = described(known);
                                        if (facts) |first| if (!first.sameFile(known)) {
                                            problem = "directory identity changed during scan";
                                        };
                                        if (problem == null) {
                                            if (known.device != top.device or known.mount != top.mount) {
                                                node.state = .mount;
                                            } else if ((try seen.getOrPut(arena, .{ .device = known.device, .inode = known.inode })).found_existing) {
                                                node.state = .alias;
                                            }
                                        }
                                    },
                                }
                            },
                        }
                    }
                    const child = try tree.append(id, entry.name, node);
                    if (problem) |message| try tree.fail(child, message);
                    const opened = child_fd orelse continue;
                    const enter = problem == null and node.state == .complete;
                    const holds = enter and waiting < most_waiting;
                    if (holds) waiting += 1 else _ = c.close(opened);
                    if (!enter) continue;
                    const directory = try arena.create(Directory);
                    directory.* = .{ .parent = task.directory, .name = try arena.dupeSentinel(u8, entry.name, 0), .node = child };
                    try tasks.append(arena, .{ .directory = directory, .exclusions = below, .fd = if (holds) opened else null });
                }
                if (failure) |code| try tree.fail(id, try explain(arena, code));
            },
        }
        if (fd != root_fd) if (tasks.items.len != before) open.keep(task.directory, fd) else {
            _ = c.close(fd);
        };
        task = while (tasks.pop()) |next| {
            if (next.fd != null) waiting -= 1;
            if (stop.wanted()) {
                if (next.fd) |held| _ = c.close(held);
                return .stopped;
            }
            if (next.fd != null) {
                // `open` has to follow the way there, for what is below.
                break next;
            }
            const node = next.directory.node;
            const opened = switch (try open.child(arena, next.directory.parent.?, next.directory.name)) {
                .fd => |opened| opened,
                .errno => |code| {
                    try tree.fail(node, try explain(arena, code));
                    continue;
                },
            };
            const same = switch (observe(opened, "")) {
                .facts => |facts| facts.inode == tree.nodes.items[node].inode and facts.device == top.device and facts.mount == top.mount,
                .errno => false,
            };
            if (same) break .{ .directory = next.directory, .exclusions = next.exclusions, .fd = opened };
            _ = c.close(opened);
            try tree.fail(node, changed_before_scan);
        } else break;
    }
    if (stop.wanted()) return .stopped;
    tree.total();
    kept = true;
    return .{ .tree = tree };
}

fn described(facts: Facts) Node {
    const directory = facts.kind == .directory;
    const seconds = @divFloor(facts.modified, std.time.ns_per_s);
    return .{
        .inode = facts.inode, .device = facts.device, .modified = std.math.cast(i64, seconds),
        .apparent = if (directory) 0 else facts.size, .allocated = if (directory) 0 else facts.blocks *| 512,
        .links = std.math.cast(u32, facts.links) orelse std.math.maxInt(u32), .kind = facts.kind,
    };
}

/// What the removal of some entries of a tree would do.
pub const Plan = struct {
    roots: std.ArrayList(u32) = .empty,
    actions: []Action,
    /// Entries to remove, directories included.
    entries: usize = 0,
    apparent: u64 = 0,
    allocated: u64 = 0,
    /// What stays. A directory stands for everything below it when all of that stays.
    skipped: std.ArrayList(u32) = .empty,

    const Action = enum {
        keep,
        /// Keep the directory, which holds something to remove.
        enter,
        remove,
        failed,
        removed,
    };

    /// Only an entry that was read in full goes, and a directory only with all
    /// of its entries. The root, a repeated entry, and one below another chosen
    /// entry add nothing.
    pub fn of(arena: Allocator, tree: *const Tree, chosen: []const u32) Allocator.Error!Plan {
        const nodes = tree.nodes.items;
        var plan: Plan = .{ .actions = try arena.alloc(Action, nodes.len) };
        @memset(plan.actions, .keep);
        const wanted = try arena.alloc(bool, nodes.len);
        @memset(wanted, false);
        for (chosen) |id| wanted[id] = id != 0;
        const planned = try arena.alloc(bool, nodes.len);
        @memset(planned, false);
        for (chosen) |id| {
            if (!wanted[id]) continue;
            var above = nodes[id].parent;
            while (above != no_node and !wanted[above]) above = nodes[above].parent;
            if (above != no_node) continue;
            if (planned[id]) continue;
            planned[id] = true;
            try plan.add(arena, tree, id);
            if (plan.actions[id] != .keep) try plan.roots.append(arena, id);
        }
        for (nodes, 0..) |node, id| {
            if (plan.actions[id] != .remove or (node.parent != no_node and plan.actions[node.parent] == .remove)) continue;
            plan.apparent +|= node.apparent;
            plan.allocated +|= node.allocated;
        }
        return plan;
    }

    fn add(plan: *Plan, arena: Allocator, tree: *const Tree, root: u32) Allocator.Error!void {
        const Level = struct { id: u32, children: Tree.Children, whole: bool = true, skipped: usize };
        var levels: std.ArrayList(Level) = .empty;
        var next: ?u32 = root;
        while (true) {
            if (next) |id| {
                const node = tree.nodes.items[id];
                const enters = node.kind == .directory and (node.state == .complete or node.state == .incomplete);
                try levels.append(arena, .{
                    .id = id, .skipped = plan.skipped.items.len,
                    .children = if (enters) tree.children(id) else .{ .tree = tree, .next_id = no_node },
                });
            }
            if (levels.items.len == 0) return;
            const top = &levels.items[levels.items.len - 1];
            next = top.children.next();
            if (next != null) continue;
            const level = levels.pop().?;
            const action: Action = if (tree.nodes.items[level.id].state == .complete and level.whole) goes: {
                plan.entries += 1;
                break :goes .remove;
            } else if (plan.actions[level.id] == .enter) .enter else stays: {
                plan.skipped.shrinkRetainingCapacity(level.skipped);
                try plan.skipped.append(arena, level.id);
                break :stays .keep;
            };
            plan.actions[level.id] = action;
            if (levels.items.len != 0) {
                const above = &levels.items[levels.items.len - 1];
                if (action != .remove) above.whole = false;
                if (action != .keep) plan.actions[above.id] = .enter;
            }
        }
    }
};

const replaced = "directory was replaced after the scan";

/// Carries out a plan, and keeps in its own copy of the tree what is left.
pub const Removal = struct {
    arena: Allocator,
    tree: *Tree,
    plan: Plan,
    stop: Stop,
    removed: usize = 0,
    failed: usize = 0,
    /// The first failure, with the path it was for.
    failure: ?[]const u8 = null,
    failures: std.ArrayList(u32) = .empty,

    const Result = union(enum) { fd: fd_t, message: []const u8 };
    const Level = struct { id: u32, fd: ?fd_t, directories: std.ArrayList(u32) };
    /// Directories that stay open on the way down. The others are opened again
    /// through `..`.
    const most_open = 16;

    /// The new tree is the caller's. Null when the removal was stopped, after
    /// which no tree matches the filesystem.
    pub fn run(arena: Allocator, tree: *const Tree, plan: Plan, stop: Stop) Allocator.Error!?Removal {
        var self: Removal = .{ .arena = arena, .tree = try tree.copy(), .plan = plan, .stop = stop };
        var kept = false;
        defer if (!kept) self.tree.release();
        for (plan.roots.items) |root| if (!try self.removeBelow(root)) return null;
        var pending: std.ArrayList(u32) = .empty;
        try pending.appendSlice(arena, plan.roots.items);
        while (pending.pop()) |id| switch (plan.actions[id]) {
            .removed => try self.bury(id),
            .keep => {},
            .enter, .remove, .failed => {
                var children = self.tree.children(id);
                while (children.next()) |child| try pending.append(arena, child);
            },
        };
        for (self.failures.items) |id| {
            var next = id;
            while (next != no_node) : (next = self.tree.nodes.items[next].parent) {
                const node = &self.tree.nodes.items[next];
                if (node.state != .removed) node.state = .stale;
            }
        }
        kept = true;
        return self;
    }

    /// Takes a removed entry and everything below it out of the tree.
    fn bury(self: *Removal, root: u32) Allocator.Error!void {
        const nodes = self.tree.nodes.items;
        const gone = nodes[root];
        var above = gone.parent;
        while (above != no_node) : (above = nodes[above].parent) {
            nodes[above].apparent -|= gone.apparent;
            nodes[above].allocated -|= gone.allocated;
            nodes[above].descendants -|= gone.descendants +| 1;
        }
        var pending: std.ArrayList(u32) = .empty;
        try pending.append(self.arena, root);
        while (pending.pop()) |id| {
            var children = self.tree.children(id);
            while (children.next()) |child| try pending.append(self.arena, child);
            nodes[id].state = .removed;
        }
    }

    fn removeBelow(self: *Removal, root: u32) Allocator.Error!bool {
        const nodes = self.tree.nodes.items;
        const above = nodes[root].parent;
        const fd = switch (try self.openFromRoot(above)) {
            .fd => |fd| fd,
            .message => |message| {
                try self.failAll(root, message);
                return true;
            },
        };
        if (nodes[root].kind != .directory) {
            defer _ = c.close(fd);
            try self.unlink(fd, root);
            return true;
        }
        var levels: std.ArrayList(Level) = .empty;
        defer for (levels.items) |level| if (level.fd) |open| {
            _ = c.close(open);
        };
        try levels.append(self.arena, .{ .id = above, .fd = fd, .directories = .empty });
        try levels.items[0].directories.append(self.arena, root);
        while (levels.items.len != 0) {
            const level = &levels.items[levels.items.len - 1];
            if (level.directories.pop()) |id| {
                switch (try self.openScanned(level.fd.?, try self.arena.dupeSentinel(u8, self.tree.name(id), 0), id)) {
                    .fd => |below| {
                        try levels.append(self.arena, .{ .id = id, .fd = below, .directories = .empty });
                        if (self.stop.wanted()) return false;
                        if (!try self.unlinkFiles(&levels.items[levels.items.len - 1])) return false;
                        if (levels.items.len > most_open) {
                            const hidden = &levels.items[levels.items.len - most_open - 1];
                            if (hidden.fd) |open| _ = c.close(open);
                            hidden.fd = null;
                        }
                    },
                    .message => |message| try self.failAll(id, message),
                }
                continue;
            }
            const done = levels.pop().?;
            defer _ = c.close(done.fd.?);
            if (levels.items.len == 0) break;
            const parent = &levels.items[levels.items.len - 1];
            if (parent.fd == null) switch (try self.openScanned(done.fd.?, "..", parent.id)) {
                .fd => |reopened| parent.fd = reopened,
                .message => |message| {
                    try self.failPlanned(done.id, message);
                    while (levels.pop()) |level_above| {
                        if (level_above.fd) |open| _ = c.close(open);
                        for (level_above.directories.items) |id| try self.failAll(id, message);
                        if (levels.items.len != 0) try self.failPlanned(level_above.id, message);
                    }
                    break;
                },
            };
            if (self.plan.actions[done.id] == .remove) try self.unlink(parent.fd.?, done.id);
        }
        return true;
    }

    /// Removes the planned files directly inside a directory, in the order of
    /// their inodes, and notes the directories to go into.
    fn unlinkFiles(self: *Removal, level: *Level) Allocator.Error!bool {
        const nodes = self.tree.nodes.items;
        var files: std.ArrayList(u32) = .empty;
        var children = self.tree.children(level.id);
        while (children.next()) |child| switch (self.plan.actions[child]) {
            .remove, .enter => if (nodes[child].kind == .directory) try level.directories.append(self.arena, child) else if (self.plan.actions[child] == .remove) try files.append(self.arena, child),
            else => {},
        };
        std.mem.sort(u32, files.items, nodes, struct {
            fn before(all: []const Node, a: u32, b: u32) bool {
                return if (all[a].inode != all[b].inode) all[a].inode < all[b].inode else a < b;
            }
        }.before);
        for (files.items, 0..) |file, index| {
            if (index % 256 == 0 and self.stop.wanted()) return false;
            try self.unlink(level.fd.?, file);
        }
        return true;
    }

    fn unlink(self: *Removal, directory: fd_t, id: u32) Allocator.Error!void {
        const name = try self.arena.dupeSentinel(u8, self.tree.name(id), 0);
        const flags: c_uint = if (self.tree.nodes.items[id].kind == .directory) c.AT.REMOVEDIR else 0;
        while (true) switch (posix.errno(c.unlinkat(directory, name, flags))) {
            .SUCCESS => {
                self.plan.actions[id] = .removed;
                self.removed += 1;
                return;
            },
            .INTR => {},
            else => |code| return self.failPlanned(id, try explain(self.arena, code)),
        };
    }

    fn failAll(self: *Removal, root: u32, message: []const u8) Allocator.Error!void {
        var pending: std.ArrayList(u32) = .empty;
        try pending.append(self.arena, root);
        while (pending.pop()) |id| {
            var children = self.tree.children(id);
            while (children.next()) |child| try pending.append(self.arena, child);
            try self.failPlanned(id, message);
        }
    }

    fn failPlanned(self: *Removal, id: u32, message: []const u8) Allocator.Error!void {
        if (self.plan.actions[id] != .remove) return;
        self.plan.actions[id] = .failed;
        try self.failures.append(self.arena, id);
        self.failed += 1;
        if (self.failure == null) self.failure = try std.fmt.allocPrint(self.arena, "{s}: {s}", .{ try self.tree.path(self.arena, id), message });
    }

    fn openFromRoot(self: *Removal, id: u32) Allocator.Error!Result {
        var chain: std.ArrayList(u32) = .empty;
        var next = id;
        while (next != 0) : (next = self.tree.nodes.items[next].parent) try chain.append(self.arena, next);
        var fd = switch (try self.checked(openAt(c.AT.FDCWD, self.tree.location, true), 0)) {
            .fd => |fd| fd,
            .message => |message| return .{ .message = message },
        };
        while (chain.pop()) |below| {
            defer _ = c.close(fd);
            fd = switch (try self.openScanned(fd, try self.arena.dupeSentinel(u8, self.tree.name(below), 0), below)) {
                .fd => |opened| opened,
                .message => |message| return .{ .message = message },
            };
        }
        return .{ .fd = fd };
    }

    fn openScanned(self: *Removal, from: fd_t, name: [:0]const u8, id: u32) Allocator.Error!Result {
        return self.checked(openAt(from, name, false), id);
    }

    /// The directory must still be the one that was scanned.
    fn checked(self: *Removal, opened: Descriptor, id: u32) Allocator.Error!Result {
        const fd = switch (opened) {
            .fd => |fd| fd,
            .errno => |code| return .{ .message = try explain(self.arena, code) },
        };
        const node = self.tree.nodes.items[id];
        const message = switch (observe(fd, "")) {
            .facts => |facts| if (facts.device == node.device and facts.inode == node.inode) return .{ .fd = fd } else replaced,
            .errno => |code| try explain(self.arena, code),
        };
        _ = c.close(fd);
        return .{ .message = message };
    }
};

test "a deep and wide tree is found, scanned and removed with few open directories" {
    const testing = std.testing;
    const io = testing.io;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", arena);
    // More levels than stay open on the way down, and more directories side by
    // side than wait open for their scan.
    const levels = 40;
    const width = 90;
    var dir = try tmp.dir.createDirPathOpen(io, "deep", .{});
    for (0..levels) |_| {
        try dir.writeFile(io, .{ .sub_path = "leaf", .data = "12" });
        const below = try dir.createDirPathOpen(io, "d", .{});
        dir.close(io);
        dir = below;
    }
    dir.close(io);
    for (0..width) |index| {
        var name: [16]u8 = undefined;
        const path = try std.fmt.bufPrint(&name, "wide/{d}/x", .{index});
        try tmp.dir.createDirPath(io, path);
    }
    const Never = struct {
        fn check(_: *anyopaque) bool {
            return false;
        }
    };
    var nothing: u8 = 0;
    const stop: Stop = .{ .context = &nothing, .check = Never.check };

    const Leaves = struct {
        fn verdict(_: @This(), _: fd_t, name: [:0]const u8, _: Kind, _: bool) Verdict {
            return if (std.mem.eql(u8, name, "leaf")) .report else .enter;
        }
    };
    var search: Search = .{};
    try testing.expect(try discover(arena, root, true, stop, Leaves{}, &search) == .done);
    try testing.expectEqual(levels, search.rows.items.len);
    try testing.expectEqual(0, search.vanished);
    for (search.rows.items) |row| try testing.expectEqual(null, row.errno);

    const tree = (try scan(arena, root, &.{}, stop)).tree;
    defer tree.release();
    const top = tree.nodes.items[0];
    try testing.expectEqual(State.complete, top.state);
    try testing.expectEqual(1 + 2 * levels + 1 + 2 * width, top.descendants);
    try testing.expectEqual(2 * levels, top.apparent);

    var chosen: [2]u32 = undefined;
    var children = tree.children(0);
    for (&chosen) |*id| id.* = children.next().?;
    const plan: Plan = try .of(arena, tree, &.{ chosen[0], chosen[1], chosen[0] });
    try testing.expectEqual(top.descendants, plan.entries);
    const removal = (try Removal.run(arena, tree, plan, stop)).?;
    defer removal.tree.release();
    try testing.expectEqual(null, removal.failure);
    try testing.expectEqual(top.descendants, removal.removed);
    try testing.expectEqual(0, removal.tree.nodes.items[0].descendants);
    try testing.expectEqual(top.descendants, tree.nodes.items[0].descendants);
    try testing.expectError(error.FileNotFound, tmp.dir.access(io, "deep", .{}));
}
