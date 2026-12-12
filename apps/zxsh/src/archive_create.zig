//! `archive.create` as Rust XSH 2c92eebef writes it
//! (`crates/xsh-archive/src/create.rs`): the named entries under a source
//! root, walked without following symlinks and with directory children in
//! byte order, go into a TAR with the Rust `tar` crate's GNU headers or a newc
//! CPIO, written to a temporary file beside the destination and published by
//! rename. A destination inside the tree is left out of its own archive.
//! macOS and Linux only.
const std = @import("std");
const builtin = @import("builtin");
const archive = @import("archive");
const cpio = @import("cpio");
const rootfs = @import("rootfs");
const archive_codec = @import("archive_codec.zig");

const c = std.c;
const posix = std.posix;
const Allocator = std.mem.Allocator;

comptime {
    if (builtin.os.tag != .macos and builtin.os.tag != .linux) @compileError("archive.create supports macOS and Linux");
}

pub const Format = enum { tar, zip, cpio };
pub const Compression = enum { auto, plain, gzip, bzip2, xz, lzma, zstd };
pub const Collision = enum { refuse, replace };
pub const Codec = enum { gzip, bzip2, xz, lzma, zstd };

/// The `ArchiveError` variants.
pub const Kind = enum {
    open,
    io,
    truncated,
    unsupported,
    @"unsafe",
    collision,
    limit,
    canceled,
    options,

    pub fn name(kind: Kind) []const u8 {
        return switch (kind) {
            .open => "Open",
            .io => "Io",
            .truncated => "Truncated",
            .unsupported => "Unsupported",
            .@"unsafe" => "Unsafe",
            .collision => "Collision",
            .limit => "Limit",
            .canceled => "Canceled",
            .options => "Options",
        };
    }

    pub fn label(kind: Kind) []const u8 {
        return switch (kind) {
            inline else => |tag| "ArchiveError." ++ comptime tag.name(),
        };
    }
};

pub const Failure = struct { kind: Kind, message: []const u8 };

pub const Request = struct {
    /// Absolute host paths.
    dest: []const u8,
    root: []const u8,
    entries: []const []const u8,
    format: Format,
    compression: Compression = .auto,
    level: ?i64 = null,
    collision: Collision = .refuse,
    /// Polled between reads; a true result fails the operation as Canceled.
    canceled: *const fn () bool,
};

pub const Outcome = union(enum) {
    created,
    failed: Failure,
};

const max_entries = 4_194_304;
const max_output: u64 = 256 << 30;

var temp_counter: std.atomic.Value(u64) = .init(0);

/// Writes the archive. Messages are allocated in `arena`.
pub fn create(arena: Allocator, request: Request) Allocator.Error!Outcome {
    if (request.entries.len == 0) return failed(.options, "entries cannot be empty");
    if (request.format == .zip) return failed(.unsupported, "zip archives cannot be created");
    const roots = try arena.alloc([]const []const u8, request.entries.len);
    for (request.entries, roots) |entry, *parts| parts.* = switch (try normalize(arena, entry)) {
        .parts => |found| found,
        .refused => |message| return failed(.@"unsafe", message),
    };
    const dest = splitDestination(request.dest) orelse return failed(.options, "destination has no final name");
    const compression: ?archive_codec.Compression = if (resolveCodec(request.compression, dest.leaf)) |codec| switch (codec) {
        .gzip => .Gzip,
        .bzip2 => .Bzip2,
        .xz => .Xz,
        .lzma => .Lzma,
        .zstd => .Zstd,
    } else null;
    if (compression) |codec| {
        if (try archive_codec.Encoder.levelFailure(arena, codec, request.level)) |message| return failed(.options, message);
    } else if (request.level != null) return failed(.options, "a level needs a compression");

    var w: Walk = .{ .arena = arena, .canceled = request.canceled };
    const source = w.openDirectory(request.root) catch return w.outcome(.open);
    defer _ = c.close(source);
    const parent = w.openDirectory(dest.parent) catch return w.outcome(.open);
    defer _ = c.close(parent);
    const leaf = try arena.dupeSentinel(u8, dest.leaf, 0);

    var temp_name: [:0]const u8 = undefined;
    const temp = for (0..16) |_| {
        temp_name = try std.fmt.allocPrintSentinel(arena, ".xsh-archive-out-{d}-{d}", .{ c.getpid(), temp_counter.fetchAdd(1, .monotonic) }, 0);
        const flags: c.O = .{ .ACCMODE = .WRONLY, .CREAT = true, .EXCL = true, .NOFOLLOW = true, .CLOEXEC = true };
        const fd = c.openat(parent, temp_name, flags, @as(c_uint, 0o666));
        if (fd >= 0) break fd;
        const code = posix.errno(fd);
        if (code != .EXIST) return w.errnoOutcome(.open, code);
    } else return failed(.io, "could not create a unique temporary file");

    const identity = switch (observe(temp, null)) {
        .stat => |stat| stat,
        .errno => |code| {
            _ = c.close(temp);
            return discard(arena, parent, temp_name, try w.errnoFailure(.io, code));
        },
    };
    w.identity = .{ identity.device, identity.inode };
    w.source = source;
    var sink: Sink = .{ .fd = temp, .interface = .{ .vtable = &Sink.vtable, .buffer = try arena.alloc(u8, 64 * 1024) } };
    w.sink = &sink;
    var encoder: ?archive_codec.Encoder = if (compression) |codec| switch (try archive_codec.Encoder.open(arena, codec, request.level, &sink.interface)) {
        .ok => |opened| opened,
        .failed => |failure| {
            _ = c.close(temp);
            return discard(arena, parent, temp_name, .{ .kind = .io, .message = failure.message });
        },
    } else null;
    defer if (encoder) |*opened| opened.deinit();
    w.out = if (encoder) |*opened| opened.writer() else &sink.interface;
    const written = switch (request.format) {
        .tar => w.writeTar(roots),
        .cpio => w.writeCpio(roots),
        .zip => unreachable,
    };
    const finished = if (written) |_| (if (encoder) |*opened| opened.finish() catch w.writeFailure() else {}) else |err| err;
    _ = c.close(temp);
    finished catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Reported => return discard(arena, parent, temp_name, w.failure.?),
    };

    const code = posix.errno(switch (request.collision) {
        .replace => c.renameat(parent, temp_name, parent, leaf),
        .refuse => renameNoReplace(parent, temp_name, leaf),
    });
    if (code == .SUCCESS) return .created;
    const failure: Failure = if (code == .EXIST) .{ .kind = .collision, .message = "destination exists" } else try w.errnoFailure(.io, code);
    return discard(arena, parent, temp_name, failure);
}

fn failed(kind: Kind, message: []const u8) Outcome {
    return .{ .failed = .{ .kind = kind, .message = message } };
}

fn discard(arena: Allocator, parent: posix.fd_t, temp_name: [*:0]const u8, failure: Failure) Allocator.Error!Outcome {
    const code = posix.errno(c.unlinkat(parent, temp_name, 0));
    if (code == .SUCCESS or code == .NOENT) return .{ .failed = failure };
    const message = try std.fmt.allocPrint(arena, "{s}; cleanup failed: {s}", .{ failure.message, try osMessage(arena, code) });
    return .{ .failed = .{ .kind = failure.kind, .message = message } };
}

fn renameNoReplace(dir: posix.fd_t, from: [*:0]const u8, to: [*:0]const u8) c_int {
    if (builtin.os.tag == .linux) {
        const rc = std.os.linux.renameat2(dir, from, dir, to, .{ .NOREPLACE = true });
        if (std.os.linux.errno(rc) == .SUCCESS) return 0;
        c._errno().* = @intFromEnum(std.os.linux.errno(rc));
        return -1;
    }
    return c.renameatx_np(dir, from, dir, to, .{ .EXCL = true });
}

extern "c" fn strerror(c_int) [*:0]const u8;

fn osMessage(arena: Allocator, code: posix.E) Allocator.Error![]const u8 {
    const number = @intFromEnum(code);
    return std.fmt.allocPrint(arena, "{s} (os error {d})", .{ std.mem.span(strerror(@intCast(number))), number });
}

const Normalized = union(enum) { parts: []const []const u8, refused: []const u8 };

/// Rust XSH's member-name rule: no leading `/`, no `..`, no NUL; empty and
/// `.` components are dropped, so `.` names the whole root.
fn normalize(arena: Allocator, name: []const u8) Allocator.Error!Normalized {
    if (name.len != 0 and name[0] == '/') return .{ .refused = "member name is absolute" };
    var parts: std.ArrayList([]const u8) = .empty;
    var pieces = std.mem.splitScalar(u8, name, '/');
    while (pieces.next()) |part| {
        if (part.len == 0 or std.mem.eql(u8, part, ".")) continue;
        if (std.mem.eql(u8, part, "..")) return .{ .refused = "member name contains `..`" };
        if (std.mem.indexOfScalar(u8, part, 0) != null) return .{ .refused = "member name contains a NUL byte" };
        try parts.append(arena, part);
    }
    return .{ .parts = parts.items };
}

const Destination = struct { parent: []const u8, leaf: []const u8 };

/// Rust's `Path::file_name` and `Path::parent`: trailing separators and inner
/// `.` components are not names, and a final `..` has none.
fn splitDestination(path: []const u8) ?Destination {
    var end = path.len;
    while (true) {
        while (end > 0 and path[end - 1] == '/') end -= 1;
        if (end == 0) return null;
        const start = if (std.mem.lastIndexOfScalar(u8, path[0..end], '/')) |slash| slash + 1 else 0;
        const component = path[start..end];
        if (std.mem.eql(u8, component, ".")) {
            if (start == 0) return null;
            end = start;
            continue;
        }
        if (std.mem.eql(u8, component, "..")) return null;
        var parent = path[0..start];
        while (parent.len > 1 and parent[parent.len - 1] == '/') parent.len -= 1;
        return .{ .parent = if (parent.len == 0) "." else parent, .leaf = component };
    }
}

fn resolveCodec(compression: Compression, leaf: []const u8) ?Codec {
    return switch (compression) {
        .plain => null,
        .gzip => .gzip,
        .bzip2 => .bzip2,
        .xz => .xz,
        .lzma => .lzma,
        .zstd => .zstd,
        .auto => for ([_]struct { []const u8, Codec }{
            .{ ".gz", .gzip },   .{ ".tgz", .gzip },  .{ ".bz2", .bzip2 }, .{ ".tbz", .bzip2 },
            .{ ".tbz2", .bzip2 }, .{ ".xz", .xz },     .{ ".txz", .xz },     .{ ".lzma", .lzma },
            .{ ".tlz", .lzma },  .{ ".zst", .zstd },  .{ ".tzst", .zstd },
        }) |suffix| {
            if (std.mem.endsWith(u8, leaf, suffix[0])) break suffix[1];
        } else null,
    };
}

const FileKind = enum { file, directory, symlink, fifo, character_device, block_device, socket };

const Stat = struct {
    kind: FileKind,
    mode: u32,
    size: u64,
    uid: u32,
    gid: u32,
    mtime: i64,
    device: u64,
    inode: u64,
    special: cpio.Device,
};

const Observation = union(enum) { stat: Stat, errno: posix.E };

fn fileKind(mode: u32) FileKind {
    return switch (mode & posix.S.IFMT) {
        posix.S.IFDIR => .directory,
        posix.S.IFLNK => .symlink,
        posix.S.IFIFO => .fifo,
        posix.S.IFCHR => .character_device,
        posix.S.IFBLK => .block_device,
        posix.S.IFSOCK => .socket,
        else => .file,
    };
}

/// The descriptor itself, or `name` in it without following a final symlink.
fn observe(fd: posix.fd_t, name: ?[*:0]const u8) Observation {
    if (builtin.os.tag == .linux) {
        const linux = std.os.linux;
        var st: linux.Statx = undefined;
        const mask: linux.STATX = .{ .TYPE = true, .MODE = true, .UID = true, .GID = true, .MTIME = true, .INO = true, .SIZE = true };
        const empty_path: u32 = 0x1000;
        const code = posix.errno(c.statx(fd, name orelse "", if (name == null) empty_path else c.AT.SYMLINK_NOFOLLOW, mask, &st));
        if (code != .SUCCESS) return .{ .errno = code };
        return .{ .stat = .{
            .kind = fileKind(st.mode),
            .mode = st.mode,
            .size = st.size,
            .uid = st.uid,
            .gid = st.gid,
            .mtime = st.mtime.sec,
            .device = (@as(u64, st.dev_major) << 32) | st.dev_minor,
            .inode = st.ino,
            .special = .{ .major = st.rdev_major, .minor = st.rdev_minor },
        } };
    }
    var st: c.Stat = undefined;
    const rc = if (name) |leaf| c.fstatat(fd, leaf, &st, c.AT.SYMLINK_NOFOLLOW) else c.fstat(fd, &st);
    const code = posix.errno(rc);
    if (code != .SUCCESS) return .{ .errno = code };
    const rdev: u32 = @bitCast(st.rdev);
    return .{ .stat = .{
        .kind = fileKind(st.mode),
        .mode = st.mode,
        .size = @intCast(st.size),
        .uid = st.uid,
        .gid = st.gid,
        .mtime = st.mtimespec.sec,
        .device = @as(u32, @bitCast(st.dev)),
        .inode = st.ino,
        .special = .{ .major = (rdev >> 24) & 0xff, .minor = rdev & 0xffffff },
    } };
}

/// A buffered writer on the temporary file that keeps the errno of a failed write.
const Sink = struct {
    fd: posix.fd_t,
    errno: posix.E = .SUCCESS,
    interface: std.Io.Writer,

    const vtable: std.Io.Writer.VTable = .{ .drain = drain };

    fn writeAll(sink: *Sink, bytes: []const u8) std.Io.Writer.Error!void {
        var rest = bytes;
        while (rest.len != 0) {
            const rc = c.write(sink.fd, rest.ptr, rest.len);
            const code = posix.errno(rc);
            if (code == .INTR) continue;
            if (code != .SUCCESS) {
                sink.errno = code;
                return error.WriteFailed;
            }
            rest = rest[@intCast(rc)..];
        }
    }

    fn drain(w: *std.Io.Writer, data: []const []const u8, splat: usize) std.Io.Writer.Error!usize {
        const sink: *Sink = @fieldParentPtr("interface", w);
        try sink.writeAll(w.buffered());
        w.end = 0;
        var n: usize = 0;
        for (data[0 .. data.len - 1]) |bytes| {
            try sink.writeAll(bytes);
            n += bytes.len;
        }
        for (0..splat) |_| try sink.writeAll(data[data.len - 1]);
        return n + data[data.len - 1].len * splat;
    }
};

const Error = Allocator.Error || error{Reported};

const Walk = struct {
    arena: Allocator,
    canceled: *const fn () bool,
    source: posix.fd_t = -1,
    identity: [2]u64 = .{ 0, 0 },
    sink: *Sink = undefined,
    out: *std.Io.Writer = undefined,
    failure: ?Failure = null,
    entries: u64 = 0,
    output: u64 = 0,
    errno: posix.E = .SUCCESS,
    tar: archive.tar.Writer = undefined,
    cpio: cpio.Writer = undefined,

    fn report(w: *Walk, kind: Kind, message: []const u8) error{Reported} {
        w.failure = .{ .kind = kind, .message = message };
        return error.Reported;
    }

    fn reportErrno(w: *Walk, kind: Kind, code: posix.E) Error {
        w.failure = try w.errnoFailure(kind, code);
        return error.Reported;
    }

    fn errnoFailure(w: *Walk, kind: Kind, code: posix.E) Allocator.Error!Failure {
        return .{ .kind = kind, .message = try osMessage(w.arena, code) };
    }

    fn errnoOutcome(w: *Walk, kind: Kind, code: posix.E) Allocator.Error!Outcome {
        return .{ .failed = try w.errnoFailure(kind, code) };
    }

    fn outcome(w: *Walk, kind: Kind) Allocator.Error!Outcome {
        return w.errnoOutcome(kind, w.errno);
    }

    fn openDirectory(w: *Walk, path: []const u8) (Allocator.Error || error{Os})!posix.fd_t {
        const path_z = try w.arena.dupeSentinel(u8, path, 0);
        const fd = c.open(path_z, .{ .DIRECTORY = true, .CLOEXEC = true });
        if (fd >= 0) return fd;
        w.errno = posix.errno(fd);
        return error.Os;
    }

    fn writeFailure(w: *Walk) Error {
        return w.reportErrno(.io, if (w.sink.errno == .SUCCESS) .IO else w.sink.errno);
    }

    /// The directory holding the last component, opened beneath the root,
    /// and that component.
    const Place = struct {
        dir: posix.fd_t,
        owned: bool,
        leaf: [:0]const u8,

        fn close(at: Place) void {
            if (at.owned) _ = c.close(at.dir);
        }
    };

    fn place(w: *Walk, parts: []const []const u8) Error!Place {
        const leaf = try w.arena.dupeSentinel(u8, parts[parts.len - 1], 0);
        if (parts.len == 1) return .{ .dir = w.source, .owned = false, .leaf = leaf };
        const parent = try std.mem.join(w.arena, "/", parts[0 .. parts.len - 1]);
        return switch (rootfs.confine.openObservation(w.source, parent, .directory_no_symlinks)) {
            .fd => |fd| .{ .dir = fd, .owned = true, .leaf = leaf },
            .errno => |code| w.reportErrno(.io, code),
            .invalid_path => w.reportErrno(.io, .INVAL),
        };
    }

    fn children(w: *Walk, parts: []const []const u8) Error![]const []const u8 {
        const listing = if (parts.len == 0) blk: {
            const fd = c.openat(w.source, ".", .{ .DIRECTORY = true, .CLOEXEC = true });
            if (fd < 0) return w.reportErrno(.io, posix.errno(fd));
            break :blk fd;
        } else blk: {
            const at = try w.place(parts);
            defer at.close();
            const fd = c.openat(at.dir, at.leaf, .{ .DIRECTORY = true, .NOFOLLOW = true, .CLOEXEC = true });
            if (fd < 0) return w.reportErrno(.io, posix.errno(fd));
            break :blk fd;
        };
        const stream = c.fdopendir(listing) orelse {
            const code = posix.errno(@as(c_int, -1));
            _ = c.close(listing);
            return w.reportErrno(.io, code);
        };
        defer _ = c.closedir(stream);
        var names: std.ArrayList([]const u8) = .empty;
        while (true) {
            c._errno().* = 0;
            const entry = c.readdir(stream) orelse {
                const code: posix.E = @enumFromInt(c._errno().*);
                if (code != .SUCCESS) return w.reportErrno(.io, code);
                break;
            };
            const name = std.mem.span(@as([*:0]const u8, @ptrCast(&entry.name)));
            if (std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) continue;
            try names.append(w.arena, try w.arena.dupe(u8, name));
        }
        std.mem.sort([]const u8, names.items, {}, struct {
            fn less(_: void, a: []const u8, b: []const u8) bool {
                return std.mem.order(u8, a, b) == .lt;
            }
        }.less);
        return names.items;
    }

    const Visit = *const fn (w: *Walk, parts: []const []const u8, name: []const u8, stat: Stat) Error!void;

    fn walk(w: *Walk, roots: []const []const []const u8, visit: Visit) Error!void {
        for (roots) |root| {
            if (root.len != 0) {
                try w.walkEntry(root, visit);
                continue;
            }
            for (try w.children(&.{})) |child| try w.walkEntry(try w.arena.dupe([]const u8, &.{child}), visit);
        }
    }

    fn walkEntry(w: *Walk, parts: []const []const u8, visit: Visit) Error!void {
        const name = try std.mem.join(w.arena, "/", parts);
        const at = try w.place(parts);
        const observed = observe(at.dir, at.leaf);
        at.close();
        var stat = switch (observed) {
            .stat => |found| found,
            .errno => |code| return w.reportErrno(.io, code),
        };
        if (stat.kind == .symlink) stat.mode = (stat.mode & ~@as(u32, 0o7777)) | 0o777;
        if (stat.device == w.identity[0] and stat.inode == w.identity[1]) return;
        w.entries += 1;
        if (w.entries > max_entries) return w.report(.limit, try std.fmt.allocPrint(w.arena, "archive has more than {d} entries", .{max_entries}));
        try visit(w, parts, name, stat);
        if (stat.kind != .directory) return;
        for (try w.children(parts)) |child| {
            const next = try std.mem.concat(w.arena, []const u8, &.{ parts, &.{child} });
            try w.walkEntry(next, visit);
        }
    }

    fn readLink(w: *Walk, parts: []const []const u8) Error![]const u8 {
        const at = try w.place(parts);
        defer at.close();
        var size: usize = 1024;
        while (true) : (size *= 2) {
            const buffer = try w.arena.alloc(u8, size);
            const rc = c.readlinkat(at.dir, at.leaf, buffer.ptr, buffer.len);
            const code = posix.errno(rc);
            if (code != .SUCCESS) return w.reportErrno(.io, code);
            const len: usize = @intCast(rc);
            if (len < buffer.len) return buffer[0..len];
        }
    }

    /// Opens a regular file to archive, refusing a symlink in any component.
    fn openSource(w: *Walk, name: []const u8) Error!posix.fd_t {
        const fd = switch (rootfs.confine.openObservation(w.source, name, .read_no_symlinks)) {
            .fd => |fd| fd,
            .errno => |code| return w.reportErrno(.io, code),
            .invalid_path => return w.reportErrno(.io, .INVAL),
        };
        switch (observe(fd, null)) {
            .stat => |opened| if (opened.kind == .file) return fd,
            .errno => |code| {
                _ = c.close(fd);
                return w.reportErrno(.io, code);
            },
        }
        _ = c.close(fd);
        return w.report(.@"unsafe", "a source file was replaced by a non-regular file while it was being archived");
    }

    /// Copies exactly `size` bytes of the file to `out`.
    fn copyBody(w: *Walk, fd: posix.fd_t, size: u64, out: *std.Io.Writer) Error!void {
        var buffer: [64 * 1024]u8 = undefined;
        var remaining = size;
        while (remaining != 0) {
            if (w.canceled()) return w.report(.canceled, "operation canceled");
            const want: usize = @intCast(@min(remaining, buffer.len));
            const rc = c.read(fd, &buffer, want);
            const code = posix.errno(rc);
            if (code == .INTR) continue;
            if (code != .SUCCESS) return w.reportErrno(.io, code);
            if (rc == 0) return w.report(.truncated, "a file shrank while it was being archived");
            const count: usize = @intCast(rc);
            remaining -= count;
            w.output += count;
            if (w.output > max_output) return w.report(.limit, try std.fmt.allocPrint(w.arena, "decoded output exceeds {d} bytes", .{max_output}));
            out.writeAll(buffer[0..count]) catch return w.writeFailure();
        }
    }

    fn writeTar(w: *Walk, roots: []const []const []const u8) Error!void {
        w.tar = .init(w.out, try w.arena.alloc(u8, 16 * 1024), .{ .format = .gnu, .checksum = .nul, .blocking_factor = 1, .blank_devices = true });
        try w.walk(roots, tarEntry);
        w.tar.finish() catch return w.writeFailure();
    }

    fn tarEntry(w: *Walk, parts: []const []const u8, name: []const u8, stat: Stat) Error!void {
        const kind: archive.Entry.Kind = switch (stat.kind) {
            .file => .file,
            .directory => .directory,
            .symlink => .symlink,
            .fifo => .fifo,
            .character_device => .character_device,
            .block_device => .block_device,
            .socket => return w.report(.unsupported, "a socket cannot be archived"),
        };
        var header: archive.tar.Writer.Header = .{ .entry = .{
            .kind = kind,
            .name = name,
            .size = if (kind == .file) stat.size else 0,
            .mode = stat.mode & 0o7777,
            .uid = 0,
            .gid = 0,
            .device = if (kind == .character_device or kind == .block_device) .{ .major = stat.special.major, .minor = stat.special.minor } else .{},
        } };
        if (name.len > 100) header.ustar_name = (try gnuPath(w.arena, utf8Prefix(name[0..100]), .truncated_name)).bytes;
        const body = if (kind == .file) try w.openSource(name) else -1;
        defer if (body >= 0) {
            _ = c.close(body);
        };
        if (kind == .symlink) {
            const target = try w.readLink(parts);
            const fitted = try gnuPath(w.arena, target, .link);
            if (fitted.complete) {
                header.entry.link = fitted.bytes;
            } else {
                header.entry.link = target;
                header.ustar_link = fitted.bytes;
            }
        }
        w.tar.begin(header) catch |err| return switch (err) {
            error.WriteFailed => w.writeFailure(),
            error.EntryOpen, error.Unrepresentable => w.report(.io, "the entry cannot be written in a GNU tar header"),
        };
        if (body >= 0) try w.copyBody(body, stat.size, w.tar.contents());
        w.tar.end() catch return w.writeFailure();
    }

    fn writeCpio(w: *Walk, roots: []const []const []const u8) Error!void {
        w.cpio = .{ .out = w.out };
        try w.walk(roots, cpioEntry);
        w.cpio.finish() catch return w.writeFailure();
        w.out.flush() catch return w.writeFailure();
    }

    fn cpioEntry(w: *Walk, parts: []const []const u8, name: []const u8, stat: Stat) Error!void {
        const kind: cpio.Kind = switch (stat.kind) {
            .file => .file,
            .directory => .directory,
            .symlink => .symlink,
            .fifo => .fifo,
            .character_device => .character_device,
            .block_device => .block_device,
            .socket => return w.report(.unsupported, "a socket cannot be archived"),
        };
        const link = if (kind == .symlink) try w.readLink(parts) else "";
        const body_size: u64 = switch (kind) {
            .file => stat.size,
            .symlink => link.len,
            else => 0,
        };
        const size = std.math.cast(u32, body_size) orelse return w.report(.limit, "a cpio entry cannot exceed 4 GiB");
        if (name.len + 1 > std.math.maxInt(u32)) return w.report(.limit, "a cpio name is too long");
        w.cpio.begin(.{
            .name = name,
            .kind = kind,
            .mode = stat.mode & 0o7777,
            .uid = stat.uid,
            .gid = stat.gid,
            .nlink = 1,
            .mtime = std.math.cast(u32, @max(stat.mtime, 0)) orelse std.math.maxInt(u32),
            .rdev = stat.special,
        }, size) catch return w.writeFailure();
        if (kind == .file) {
            const body = try w.openSource(name);
            defer _ = c.close(body);
            try w.copyBody(body, stat.size, w.out);
        } else {
            w.out.writeAll(link) catch return w.writeFailure();
        }
        w.cpio.end(size) catch return w.writeFailure();
    }
};

const PathRole = enum { link, truncated_name };

const Fitted = struct { bytes: []const u8, complete: bool };

/// What the Rust `tar` crate leaves in a 100-byte header field for a path: its
/// components (`Path::components`) joined by `/`, as many whole ones as fit,
/// and a trailing `/` when the path has one. A name keeps `.` only when it
/// is the whole path; a link keeps a leading one.
fn gnuPath(arena: Allocator, path: []const u8, role: PathRole) Allocator.Error!Fitted {
    const field = 100;
    var components: std.ArrayList([]const u8) = .empty;
    if (path.len != 0 and path[0] == '/') {
        try components.append(arena, "/");
    } else if (std.mem.eql(u8, path, ".") or std.mem.startsWith(u8, path, "./")) {
        try components.append(arena, ".");
    }
    var pieces = std.mem.splitScalar(u8, path, '/');
    while (pieces.next()) |piece| {
        if (piece.len != 0 and !std.mem.eql(u8, piece, ".")) try components.append(arena, piece);
    }
    var out: std.ArrayList(u8) = .empty;
    var needs_slash = false;
    var emitted = false;
    for (components.items) |piece| {
        if (role == .truncated_name and std.mem.eql(u8, piece, ".") and components.items.len != 1) continue;
        if (needs_slash) {
            if (out.items.len + 1 > field) return .{ .bytes = out.items, .complete = false };
            try out.append(arena, '/');
        }
        if (piece.len > field - out.items.len) return .{ .bytes = out.items, .complete = false };
        try out.appendSlice(arena, piece);
        needs_slash = !std.mem.eql(u8, piece, "/");
        emitted = true;
    }
    if (!emitted) return .{ .bytes = out.items, .complete = false };
    if (path[path.len - 1] == '/') {
        if (out.items.len + 1 > field) return .{ .bytes = out.items, .complete = false };
        try out.append(arena, '/');
    }
    return .{ .bytes = out.items, .complete = true };
}

/// The longest prefix that is valid UTF-8, as Rust's `str::from_utf8` keeps it.
fn utf8Prefix(bytes: []const u8) []const u8 {
    var end = bytes.len;
    while (!std.unicode.utf8ValidateSlice(bytes[0..end])) end -= 1;
    return bytes[0..end];
}

test "gnuPath keeps what the tar crate keeps of a path" {
    var state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    try std.testing.expectEqualStrings("./missing/x/y/", (try gnuPath(arena, "./missing//x/./y/", .link)).bytes);
    try std.testing.expectEqualStrings("/abs/../x", (try gnuPath(arena, "/abs/../x", .link)).bytes);
    try std.testing.expectEqualStrings("aaa", (try gnuPath(arena, "aaa/.", .truncated_name)).bytes);
    const long = repeat('t', 50) ++ "/" ++ repeat('u', 70);
    const partial = try gnuPath(arena, long, .link);
    try std.testing.expect(!partial.complete);
    try std.testing.expectEqualStrings(repeat('t', 50) ++ "/", partial.bytes);
    try std.testing.expect((try gnuPath(arena, &repeat('x', 100), .link)).complete);
    try std.testing.expect(!(try gnuPath(arena, repeat('x', 100) ++ "/", .link)).complete);
}

fn repeat(comptime byte: u8, comptime count: usize) [count]u8 {
    return @splat(byte);
}

test "the destination's parent and final name follow Rust's Path" {
    const plain = splitDestination("/x/y.tar").?;
    try std.testing.expectEqualStrings("/x", plain.parent);
    try std.testing.expectEqualStrings("y.tar", plain.leaf);
    try std.testing.expectEqualStrings("/", splitDestination("/y.tar").?.parent);
    try std.testing.expectEqualStrings("y.tar", splitDestination("/x/y.tar/.").?.leaf);
    try std.testing.expectEqualStrings("y.tar", splitDestination("/x//y.tar//").?.leaf);
    try std.testing.expectEqual(@as(?Destination, null), splitDestination("/x/.."));
    try std.testing.expectEqual(@as(?Destination, null), splitDestination("/"));
}

test "Auto compression follows the destination's suffix" {
    try std.testing.expectEqual(@as(?Codec, .gzip), resolveCodec(.auto, "a.tar.gz"));
    try std.testing.expectEqual(@as(?Codec, .bzip2), resolveCodec(.auto, "a.tbz2"));
    try std.testing.expectEqual(@as(?Codec, null), resolveCodec(.auto, "a.tar"));
    try std.testing.expectEqual(@as(?Codec, null), resolveCodec(.plain, "a.tar.gz"));
    try std.testing.expectEqual(@as(?Codec, .zstd), resolveCodec(.zstd, "a.tar"));
}

test "member names are normalized or refused" {
    var state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer state.deinit();
    const parts = (try normalize(state.allocator(), "./a//b/.")).parts;
    try std.testing.expectEqual(@as(usize, 2), parts.len);
    try std.testing.expectEqualStrings("b", parts[1]);
    try std.testing.expectEqual(@as(usize, 0), (try normalize(state.allocator(), ".")).parts.len);
    try std.testing.expectEqualStrings("member name is absolute", (try normalize(state.allocator(), "/a")).refused);
    try std.testing.expectEqualStrings("member name contains `..`", (try normalize(state.allocator(), "a/../b")).refused);
}
