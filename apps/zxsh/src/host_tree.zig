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
