//! Tree transfer with hardlinks, sparse data, staging and journaled recovery.
//!
//! This module sits on the confined root and the descriptor-based metadata
//! primitives. It mirrors the observable contract of XSH
//! `88c37ad:crates/xsh-root/src/transfer.rs` and its `tests/fs_transfer`
//! suites: a bounded worker budget, mount-identity checks, a collision policy
//! decided before mutation, private staging, and a journal that can restore a
//! displaced destination after an interruption.
//!
//! Differences from the Rust engine are recorded in the package README. In
//! particular `std.Io.Dir` has no exchange operation, so the atomic swap uses
//! `renameat2(RENAME_EXCHANGE)` on Linux and `renameatx_np(RENAME_SWAP)` on
//! macOS, with a journaled two-rename fallback where neither exists. Fault
//! injection is applied at the adjacent `Io` sync and record-write sites.
const std = @import("std");
const builtin = @import("builtin");
const Root = @import("Rooted.zig").Root;
const confine = @import("confine.zig");
const metadata = @import("metadata.zig");
const preservation = @import("preservation.zig");
const sparse = @import("sparse.zig");
const sysstat = @import("sysstat.zig");
const Io = std.Io;

pub const max_jobs: usize = 32;
pub const reserved_descriptors: usize = 32;
pub const min_descriptors: usize = 16;
pub const max_descriptors: usize = 256;
pub const worker_descriptors: usize = 6;
pub const buffer_bytes: usize = 64 * 1024;
pub const quarantine_prefix = ".fdu-quarantine-v2-";
pub const max_entries: usize = 250_000;

pub const MountIdentity = sysstat.MountIdentity;
pub const RawStat = sysstat.Raw;

pub fn mountId(fd: std.posix.fd_t) !MountIdentity {
    return sysstat.mountId(fd);
}

/// The worker count admitted by the descriptor budget. An explicit request
/// above the budget is refused before any mutation, as in XSH.
pub fn workerCount(options: EngineOptions) !usize {
    const budget = options.descriptors orelse max_descriptors;
    if (budget < min_descriptors or budget > max_descriptors) return error.SystemResources;
    const usable = if (budget > reserved_descriptors) budget - reserved_descriptors else 0;
    const limit = @min(max_jobs, usable / worker_descriptors);
    if (options.jobs) |jobs| {
        if (jobs == 0 or jobs > max_jobs or jobs > limit) return error.InvalidInput;
        return jobs;
    }
    if (limit == 0) return error.SystemResources;
    return limit;
}

pub const EngineOptions = struct {
    cross_file_systems: bool = false,
    jobs: ?usize = null,
    durable: bool = false,
    /// Overrides the process descriptor budget for budget tests.
    descriptors: ?usize = null,
};

pub const CancelReason = enum { output, user };

/// A cooperative cancellation flag. A user request wins over an output
/// failure, matching XSH's two-slot cancellation state.
pub const Cancellation = struct {
    state: std.atomic.Value(u8) = .init(0),

    pub fn cancel(self: *Cancellation) void {
        self.state.store(2, .release);
    }

    pub fn cancelForOutput(self: *Cancellation) void {
        _ = self.state.cmpxchgStrong(0, 1, .acq_rel, .acquire);
    }

    pub fn reason(self: *const Cancellation) ?CancelReason {
        return switch (self.state.load(.acquire)) {
            0 => null,
            1 => .output,
            else => .user,
        };
    }

    pub fn isCancelled(self: *const Cancellation) bool {
        return self.reason() != null;
    }

    pub fn check(self: *const Cancellation) !void {
        if (self.isCancelled()) return error.Canceled;
    }
};

pub const Timestamp = struct {
    sec: i64 = 0,
    nsec: u32 = 0,
};

pub const EntryIdentity = struct {
    device: u64,
    inode: u64,
    kind: Io.File.Kind,
};

pub const Observation = struct {
    identity: EntryIdentity,
    mode: u32,
    uid: u32,
    gid: u32,
    links: u64,
    size: u64,
    atime: Timestamp,
    mtime: Timestamp,
    ctime: Timestamp,

    pub fn sameVersion(self: Observation, actual: Observation) bool {
        var expected = self;
        expected.atime = actual.atime;
        return std.meta.eql(expected, actual);
    }

    pub fn sameIdentity(self: Observation, actual: Observation) bool {
        return std.meta.eql(self.identity, actual.identity);
    }
};

fn timestamp(ns: i128) Timestamp {
    return .{
        .sec = @intCast(@divFloor(ns, 1_000_000_000)),
        .nsec = @intCast(@mod(ns, 1_000_000_000)),
    };
}

fn observation(raw: sysstat.Raw, kind: Io.File.Kind) Observation {
    return .{
        .identity = .{ .device = raw.device, .inode = raw.inode, .kind = kind },
        .mode = raw.mode,
        .uid = raw.uid,
        .gid = raw.gid,
        .links = raw.links,
        .size = raw.size,
        .atime = timestamp(raw.atime_ns),
        .mtime = timestamp(raw.mtime_ns),
        .ctime = timestamp(raw.ctime_ns),
    };
}

pub fn observeFd(io: Io, fd: std.posix.fd_t) !Observation {
    const raw = try sysstat.fromFd(fd);
    const info = try file(fd).stat(io);
    return observation(raw, info.kind);
}

/// Observes one confined entry without following its final symlink.
pub fn observeEntry(root: Root, io: Io, path: []const u8) !Observation {
    const scoped = try root.parent(io, path, true);
    defer scoped.close(io);
    const raw = try sysstat.fromName(scoped.dir.handle, scoped.name);
    const info = try scoped.dir.statFile(io, scoped.name, .{ .follow_symlinks = false });
    return observation(raw, info.kind);
}

pub fn observeName(dir: std.Io.Dir, name: []const u8) !Observation {
    const raw = try sysstat.fromName(dir.handle, name);
    const kind: Io.File.Kind = switch (raw.mode & 0o170000) {
        0o040000 => .directory,
        0o100000 => .file,
        0o120000 => .sym_link,
        0o010000 => .named_pipe,
        0o020000 => .character_device,
        0o060000 => .block_device,
        0o140000 => .unix_domain_socket,
        else => .unknown,
    };
    return observation(raw, kind);
}

pub const CopyMethod = enum { clone, native, buffered };

pub const CopyStats = struct {
    method: CopyMethod = .buffered,
    logical_bytes: u64 = 0,
    /// Data bytes written, by either path; `kernel_bytes` of them were
    /// copied by the kernel.
    streamed_bytes: u64 = 0,
    kernel_bytes: u64 = 0,
    hole_bytes: u64 = 0,
};

/// One kernel copy of at most `len` bytes from `source` at `source_offset`
/// to `dest` at `dest_offset`. It must not use or move either file position.
pub const KernelCopy = *const fn (source: std.posix.fd_t, source_offset: u64, dest: std.posix.fd_t, dest_offset: u64, len: usize) KernelCopyResult;

pub const KernelCopyError = error{ InputOutput, NoSpaceLeft, DiskQuota, FileTooBig, FileBusy, SystemResources, Unexpected };

pub const KernelCopyResult = union(enum) {
    /// Bytes copied. Zero before the requested end ends kernel copying for
    /// this transfer; the buffered path then decides whether the source is
    /// short.
    copied: usize,
    /// The kernel refuses this descriptor pair or filesystem. The transfer
    /// continues buffered from the same offset; other transfers still try
    /// the kernel. The buffered path repeats the same positional writes, so
    /// a refusal that hides a real error is reported by that path.
    unsupported,
    failed: KernelCopyError,
};

pub const CopyOptions = struct {
    /// `null` copies every data extent through the caller's scratch buffer.
    kernel_copy: ?KernelCopy = default_kernel_copy,
};

/// Linux copies data extents with `copy_file_range`; other targets have no
/// offset-preserving descriptor copy and use the buffered path.
pub const default_kernel_copy: ?KernelCopy = if (builtin.os.tag == .linux) copyFileRange else null;

/// The largest single kernel copy. Cancellation is checked between calls; a
/// call in progress is not interrupted.
pub const kernel_copy_chunk: usize = 8 * 1024 * 1024;

/// Set once `copy_file_range` reports ENOSYS: the running kernel lacks it,
/// for every transfer.
var copy_file_range_absent: std.atomic.Value(bool) = .init(false);

pub fn copyFileRange(source: std.posix.fd_t, source_offset: u64, dest: std.posix.fd_t, dest_offset: u64, len: usize) KernelCopyResult {
    if (builtin.os.tag != .linux) return .unsupported;
    if (copy_file_range_absent.load(.monotonic)) return .unsupported;
    const linux = std.os.linux;
    var in_offset: i64 = std.math.cast(i64, source_offset) orelse return .unsupported;
    var out_offset: i64 = std.math.cast(i64, dest_offset) orelse return .unsupported;
    while (true) {
        const rc = linux.copy_file_range(source, &in_offset, dest, &out_offset, len, 0);
        const errno = linux.errno(rc);
        if (errno == .SUCCESS) return .{ .copied = rc };
        if (errno == .INTR) continue;
        if (errno == .NOSYS) copy_file_range_absent.store(true, .monotonic);
        return classifyCopyFileRange(errno);
    }
}

/// Maps a `copy_file_range` errno. A refusal tied to the descriptors, the
/// filesystem pair or a sandbox's syscall filter falls back; an error the
/// data path itself reports fails the transfer.
pub fn classifyCopyFileRange(errno: std.posix.E) KernelCopyResult {
    return switch (errno) {
        .XDEV, .INVAL, .OPNOTSUPP, .BADF, .PERM, .NOSYS => .unsupported,
        .IO => .{ .failed = error.InputOutput },
        .NOSPC => .{ .failed = error.NoSpaceLeft },
        .DQUOT => .{ .failed = error.DiskQuota },
        .FBIG, .OVERFLOW => .{ .failed = error.FileTooBig },
        .TXTBSY => .{ .failed = error.FileBusy },
        .NOMEM => .{ .failed = error.SystemResources },
        else => .{ .failed = error.Unexpected },
    };
}


pub const Progress = struct {
    discovered_files: u64 = 0,
    completed_files: u64 = 0,
    skipped_files: u64 = 0,
    failed_files: u64 = 0,
    logical_bytes: u64 = 0,
    streamed_bytes: u64 = 0,
    hole_bytes: u64 = 0,
    cloned_files: u64 = 0,
    synced_files: u64 = 0,
    synced_directories: u64 = 0,

    pub fn record(self: *Progress, stats: CopyStats) void {
        self.logical_bytes +%= stats.logical_bytes;
        self.streamed_bytes +%= stats.streamed_bytes;
        self.hole_bytes +%= stats.hole_bytes;
        if (stats.method == .clone) self.cloned_files += 1;
    }
};

fn file(fd: std.posix.fd_t) Io.File {
    return .{ .handle = fd, .flags = .{ .nonblocking = false } };
}

fn holesOf(allocator: std.mem.Allocator, io: Io, fd: std.posix.fd_t, size: u64) ![]const metadata.Hole {
    _ = io;
    return sparse.capture(allocator, fd, size);
}

/// Copies exactly `length` logical bytes with the default `CopyOptions`.
pub fn copyData(
    allocator: std.mem.Allocator,
    io: Io,
    source: std.posix.fd_t,
    dest: std.posix.fd_t,
    length: u64,
    scratch: []u8,
    cancellation: *const Cancellation,
) !CopyStats {
    return copyDataWith(allocator, io, source, dest, length, scratch, cancellation, .{});
}

/// Copies exactly `length` logical bytes between two already-open
/// descriptors at explicit offsets; neither file position moves. Holes found
/// through SEEK_HOLE are left unwritten and counted. Each data extent is
/// copied by `options.kernel_copy` while it makes progress, then through
/// `scratch` from the offset it reached. A source shorter than `length`
/// fails with `error.Unexpected`, and cancellation is polled before every
/// read, write or kernel copy. On failure the destination holds the bytes
/// written so far.
pub fn copyDataWith(
    allocator: std.mem.Allocator,
    io: Io,
    source: std.posix.fd_t,
    dest: std.posix.fd_t,
    length: u64,
    scratch: []u8,
    cancellation: *const Cancellation,
    options: CopyOptions,
) !CopyStats {
    if (scratch.len == 0) return error.BadBuffer;
    try cancellation.check();
    const info = try file(source).stat(io);
    if (length > info.size) return error.Unexpected;
    const holes = try holesOf(allocator, io, source, length);
    defer allocator.free(@constCast(holes));
    const src_file = file(source);
    const dst_file = file(dest);
    var stats: CopyStats = .{ .logical_bytes = length, .method = .native };
    var kernel = options.kernel_copy;
    var cursor: u64 = 0;
    for (holes) |hole| {
        try cancellation.check();
        if (hole.offset > cursor) try copyRange(io, src_file, dst_file, cursor, hole.offset, scratch, cancellation, &stats, &kernel);
        const end = @min(hole.offset + hole.length, length);
        stats.hole_bytes += end - hole.offset;
        cursor = end;
    }
    if (cursor < length) try copyRange(io, src_file, dst_file, cursor, length, scratch, cancellation, &stats, &kernel);
    if ((try dst_file.stat(io)).size < length) try dst_file.setLength(io, length);
    return stats;
}

fn copyRange(
    io: Io,
    source: Io.File,
    dest: Io.File,
    start: u64,
    end: u64,
    scratch: []u8,
    cancellation: *const Cancellation,
    stats: *CopyStats,
    kernel: *?KernelCopy,
) !void {
    var offset = start;
    while (offset < end) {
        try cancellation.check();
        if (kernel.*) |copy| {
            const len: usize = @intCast(@min(end - offset, kernel_copy_chunk));
            switch (copy(source.handle, offset, dest.handle, offset, len)) {
                .copied => |count| {
                    if (count == 0 or count > len) {
                        kernel.* = null;
                        continue;
                    }
                    stats.streamed_bytes += count;
                    stats.kernel_bytes += count;
                    offset += count;
                },
                .unsupported => kernel.* = null,
                .failed => |err| return err,
            }
            continue;
        }
        const want: usize = @intCast(@min(end - offset, scratch.len));
        const got = try source.readPositional(io, &.{scratch[0..want]}, offset);
        if (got == 0) return error.Unexpected;
        try cancellation.check();
        var written: usize = 0;
        while (written < got) written += try dest.writePositional(io, &.{scratch[written..got]}, offset + written);
        stats.streamed_bytes += got;
        offset += got;
    }
}

pub const Operation = enum { copy, move };
pub const Collision = enum { err, skip, replace };
pub const PolicyOptions = struct {
    collision: Collision = .err,
    merge: bool = false,
    dry_run: bool = false,
};
pub const Action = enum { transfer, replace, merge, skip, same_entry };
pub const Target = union(enum) {
    absent,
    same_entry,
    existing: Observation,
};

pub fn decide(source: Observation, target: Target, options: PolicyOptions) !Action {
    switch (target) {
        .absent => return .transfer,
        .same_entry => return .same_entry,
        .existing => |destination| {
            if (options.merge and source.identity.kind == .directory and
                destination.identity.kind == .directory and
                !std.meta.eql(source.identity, destination.identity)) return .merge;
            if (options.collision == .skip) return .skip;
            if (std.meta.eql(source.identity, destination.identity)) return error.PathAlreadyExists;
            if (options.collision == .replace and
                ((source.identity.kind == .file and destination.identity.kind == .file) or
                (source.identity.kind == .sym_link and destination.identity.kind == .sym_link))) return .replace;
            return error.PathAlreadyExists;
        },
    }
}

pub const PlannedOperand = struct {
    source: []const u8,
    destination: []const u8,
    source_observation: Observation,
    destination_observation: ?Observation,
    action: Action,
};

pub const Plan = struct {
    operands: []const PlannedOperand,

    pub fn deinit(self: Plan, allocator: std.mem.Allocator) void {
        for (self.operands) |operand| {
            allocator.free(operand.source);
            allocator.free(operand.destination);
        }
        allocator.free(self.operands);
    }
};

pub const Into = struct {
    directory: []const u8,
    first: []const u8,
    rest: []const []const u8 = &.{},
};

fn isComponent(name: []const u8) bool {
    if (name.len == 0 or std.mem.indexOfScalar(u8, name, 0) != null) return false;
    return !std.mem.eql(u8, name, ".") and !std.mem.eql(u8, name, "..") and
        std.mem.indexOfScalar(u8, name, '/') == null;
}

fn basenameOf(path: []const u8) ?[]const u8 {
    if (path.len == 0 or std.mem.indexOfScalar(u8, path, 0) != null) return null;
    var end = path.len;
    while (end > 0 and path[end - 1] == '/') end -= 1;
    if (end == 0) return null;
    var start: usize = 0;
    if (std.mem.lastIndexOfScalar(u8, path[0..end], '/')) |slash| start = slash + 1;
    const name = path[start..end];
    if (!isComponent(name)) return null;
    return name;
}

fn observeMaybe(root: Root, io: Io, path: []const u8) ?Observation {
    return observeEntry(root, io, path) catch null;
}

const Paths = struct {
    source: []const u8,
    dest: []const u8,

    fn free(self: Paths, allocator: std.mem.Allocator) void {
        allocator.free(self.source);
        allocator.free(self.dest);
    }
};

fn ownPaths(allocator: std.mem.Allocator, source: []const u8, dest: []const u8) !Paths {
    const owned = try allocator.dupe(u8, source);
    errdefer allocator.free(owned);
    return .{ .source = owned, .dest = try allocator.dupe(u8, dest) };
}

fn appendPlan(
    allocator: std.mem.Allocator,
    root: Root,
    io: Io,
    list: *std.ArrayListUnmanaged(PlannedOperand),
    source: []const u8,
    destination: []const u8,
    options: PolicyOptions,
) !void {
    const source_obs = try observeEntry(root, io, source);
    const destination_obs = observeMaybe(root, io, destination);
    var target: Target = .absent;
    if (destination_obs) |observed| {
        if (std.meta.eql(observed.identity, source_obs.identity) and std.mem.eql(u8, source, destination)) {
            target = .same_entry;
        } else target = .{ .existing = observed };
    }
    const action = try decide(source_obs, target, options);
    try list.ensureUnusedCapacity(allocator, 1);
    const paths = try ownPaths(allocator, source, destination);
    list.appendAssumeCapacity(.{
        .source = paths.source,
        .destination = paths.dest,
        .source_observation = source_obs,
        .destination_observation = destination_obs,
        .action = action,
    });
}

/// Maps operand spellings onto final names and decides every action before
/// any namespace mutation. Duplicate outputs and a destination inside its own
/// source tree are rejected.
pub fn planExact(
    allocator: std.mem.Allocator,
    root: Root,
    io: Io,
    source: []const u8,
    destination: []const u8,
    options: PolicyOptions,
) !Plan {
    try validatePath(source);
    try validatePath(destination);
    if (isInside(source, destination)) return error.InvalidInput;
    var list: std.ArrayListUnmanaged(PlannedOperand) = .empty;
    errdefer {
        for (list.items) |operand| {
            allocator.free(operand.source);
            allocator.free(operand.destination);
        }
        list.deinit(allocator);
    }
    try appendPlan(allocator, root, io, &list, source, destination, options);
    return .{ .operands = try list.toOwnedSlice(allocator) };
}

pub fn planInto(
    allocator: std.mem.Allocator,
    root: Root,
    io: Io,
    into: Into,
    options: PolicyOptions,
) !Plan {
    try validatePath(into.directory);
    if (!root.isDir(io, into.directory)) return error.NotDir;
    var sources: std.ArrayListUnmanaged([]const u8) = .empty;
    defer sources.deinit(allocator);
    try sources.append(allocator, into.first);
    for (into.rest) |name| try sources.append(allocator, name);

    var list: std.ArrayListUnmanaged(PlannedOperand) = .empty;
    errdefer {
        for (list.items) |operand| {
            allocator.free(operand.source);
            allocator.free(operand.destination);
        }
        list.deinit(allocator);
    }
    for (sources.items) |source| {
        try validatePath(source);
        const name = basenameOf(source) orelse return error.InvalidInput;
        const destination = try std.fs.path.join(allocator, &.{ into.directory, name });
        defer allocator.free(destination);
        for (list.items) |prior| if (std.mem.eql(u8, prior.destination, destination)) return error.PathAlreadyExists;
        if (isInside(source, destination)) return error.InvalidInput;
        try appendPlan(allocator, root, io, &list, source, destination, options);
    }
    return .{ .operands = try list.toOwnedSlice(allocator) };
}

fn validatePath(path: []const u8) !void {
    if (path.len == 0 or std.mem.indexOfScalar(u8, path, 0) != null or std.fs.path.isAbsolute(path)) return error.BadPathName;
    var parts = std.mem.splitScalar(u8, path, '/');
    while (parts.next()) |part| if (std.mem.eql(u8, part, "..")) return error.BadPathName;
}

fn isInside(source: []const u8, destination: []const u8) bool {
    if (std.mem.eql(u8, source, destination)) return true;
    return std.mem.startsWith(u8, destination, source) and
        destination.len > source.len and destination[source.len] == '/';
}

const Task = struct {
    source: []const u8,
    destination: []const u8,
    identity: EntryIdentity,
    mode: u32,
    hardlink_to: ?[]const u8 = null,
};

const Walk = struct {
    allocator: std.mem.Allocator,
    io: Io,
    root: Root,
    options: EngineOptions,
    cancellation: *const Cancellation,
    progress: *Progress,
    tasks: std.ArrayListUnmanaged(Task) = .empty,
    links: std.AutoHashMapUnmanaged(EntryIdentity, []const u8) = .empty,
    dirs: std.ArrayListUnmanaged(Paths) = .empty,
    mount: MountIdentity,
    failure: std.atomic.Value(u8) = .init(0),
    failure_error: anyerror = error.TransferFailed,

    fn deinit(self: *Walk) void {
        for (self.tasks.items) |task| {
            self.allocator.free(task.source);
            self.allocator.free(task.destination);
            if (task.hardlink_to) |first| self.allocator.free(first);
        }
        self.tasks.deinit(self.allocator);
        for (self.dirs.items) |item| item.free(self.allocator);
        self.dirs.deinit(self.allocator);
        var it = self.links.iterator();
        while (it.next()) |entry| self.allocator.free(entry.value_ptr.*);
        self.links.deinit(self.allocator);
        self.* = undefined;
    }

    fn fail(self: *Walk, err: anyerror) void {
        if (self.failure.cmpxchgStrong(0, 1, .acq_rel, .acquire) == null) self.failure_error = err;
    }

    fn walk(self: *Walk, source_root: []const u8, dest_root: []const u8) !void {
        var stack: std.ArrayListUnmanaged(Paths) = .empty;
        defer {
            for (stack.items) |item| item.free(self.allocator);
            stack.deinit(self.allocator);
        }
        try stack.ensureUnusedCapacity(self.allocator, 1);
        stack.appendAssumeCapacity(try ownPaths(self.allocator, source_root, dest_root));
        while (stack.pop()) |item| {
            defer item.free(self.allocator);
            try self.cancellation.check();
            const src_fd = confine.open(self.root.fd, item.source, .dir, 0, true) catch |err| switch (err) {
                error.FileNotFound => return error.FileNotFound,
                else => return err,
            };
            defer _ = std.posix.system.close(src_fd);
            if (!self.options.cross_file_systems) {
                const entry_mount = try mountId(src_fd);
                if (entry_mount.device != self.mount.device or entry_mount.mount_id != self.mount.mount_id)
                    return error.CrossDeviceMount;
            }
            var dir: Io.Dir = .{ .handle = src_fd };
            var iterator = dir.iterate();
            while (try iterator.next(self.io)) |entry| {
                try self.cancellation.check();
                const source = try std.fs.path.join(self.allocator, &.{ item.source, entry.name });
                errdefer self.allocator.free(source);
                const destination = try std.fs.path.join(self.allocator, &.{ item.dest, entry.name });
                errdefer self.allocator.free(destination);
                if (self.tasks.items.len + self.dirs.items.len >= max_entries) return error.TooManyEntries;
                const observed = try observeName(dir, entry.name);
                self.progress.discovered_files += 1;
                switch (observed.identity.kind) {
                    .directory => {
                        const scoped = try self.root.parent(self.io, destination, true);
                        defer scoped.close(self.io);
                        try scoped.dir.createDir(self.io, scoped.name, .fromMode(@intCast(observed.mode & 0o7777)));
                        try self.dirs.ensureUnusedCapacity(self.allocator, 1);
                        self.dirs.appendAssumeCapacity(try ownPaths(self.allocator, source, destination));
                        try stack.append(self.allocator, .{
                            .source = source,
                            .dest = destination,
                        });
                        continue;
                    },
                    .sym_link => {
                        var link_buf: [4096]u8 = undefined;
                        const target = try self.root.readLink(self.io, source, &link_buf);
                        const owned_target = try self.allocator.dupe(u8, target);
                        defer self.allocator.free(owned_target);
                        const scoped = try self.root.parent(self.io, destination, true);
                        defer scoped.close(self.io);
                        try scoped.dir.symLink(self.io, owned_target, scoped.name, .{});
                        self.progress.completed_files += 1;
                        self.allocator.free(source);
                        self.allocator.free(destination);
                    },
                    .file => {
                        var hardlink_to: ?[]const u8 = null;
                        errdefer if (hardlink_to) |first| self.allocator.free(first);
                        if (observed.links > 1) {
                            if (self.links.get(observed.identity)) |first| {
                                hardlink_to = try self.allocator.dupe(u8, first);
                            } else {
                                try self.links.ensureUnusedCapacity(self.allocator, 1);
                                self.links.putAssumeCapacity(observed.identity, try self.allocator.dupe(u8, destination));
                            }
                        }
                        try self.tasks.append(self.allocator, .{
                            .source = source,
                            .destination = destination,
                            .identity = observed.identity,
                            .mode = observed.mode,
                            .hardlink_to = hardlink_to,
                        });
                    },
                    else => return error.Unsupported,
                }
            }
        }
    }

    fn finalizeDirs(self: *Walk) !void {
        for (self.dirs.items) |item| {
            try self.cancellation.check();
            const source = try confine.open(self.root.fd, item.source, .dir, 0, true);
            defer _ = std.posix.system.close(source);
            const dest_fd = try confine.open(self.root.fd, item.dest, .dir, 0, true);
            defer _ = std.posix.system.close(dest_fd);
            const captured = try preservation.capture(self.allocator, self.io, source);
            defer preservation.deinit(self.allocator, captured);
            try preservation.apply(self.allocator, self.io, dest_fd, captured, .copy, .{});
            self.progress.completed_files += 1;
            if (self.options.durable) {
                try file(dest_fd).sync(self.io);
                self.progress.synced_directories += 1;
            }
        }
    }

    fn copyOne(self: *Walk, task: Task, progress: *Progress) void {
        const scoped = self.root.parent(self.io, task.destination, true) catch |err| {
            self.fail(err);
            return;
        };
        defer scoped.close(self.io);
        if (task.hardlink_to) |first_dest| {
            const source_scoped = self.root.parent(self.io, first_dest, true) catch |err| {
                self.fail(err);
                return;
            };
            defer source_scoped.close(self.io);
            source_scoped.dir.hardLink(source_scoped.name, scoped.dir, scoped.name, self.io, .{}) catch |err| {
                self.fail(err);
                return;
            };
            progress.completed_files += 1;
            return;
        }
        var source = self.root.openFile(task.source) catch |err| {
            self.fail(err);
            return;
        };
        defer source.close(self.io);
        var dest = scoped.dir.createFile(self.io, scoped.name, .{
            .exclusive = true,
            .truncate = true,
            .permissions = .fromMode(@intCast(task.mode & 0o7777)),
        }) catch |err| {
            self.fail(err);
            return;
        };
        defer dest.close(self.io);
        const size = source.stat(self.io) catch |err| {
            self.fail(err);
            return;
        };
        const captured = preservation.capture(self.allocator, self.io, source.handle) catch |err| {
            self.fail(err);
            return;
        };
        defer preservation.deinit(self.allocator, captured);
        var scratch: [buffer_bytes]u8 = undefined;
        const stats = copyData(self.allocator, self.io, source.handle, dest.handle, size.size, &scratch, self.cancellation) catch |err| {
            self.fail(err);
            return;
        };
        progress.record(stats);
        preservation.apply(self.allocator, self.io, dest.handle, captured, .copy, .{}) catch |err| {
            self.fail(err);
            return;
        };
        if (self.options.durable) {
            dest.sync(self.io) catch |err| {
                self.fail(err);
                return;
            };
            progress.synced_files += 1;
        }
        progress.completed_files += 1;
    }

    fn runTasks(self: *Walk, workers: usize) !void {
        if (self.tasks.items.len == 0) return;
        var files: std.ArrayListUnmanaged(Task) = .empty;
        var links: std.ArrayListUnmanaged(Task) = .empty;
        defer files.deinit(self.allocator);
        defer links.deinit(self.allocator);
        for (self.tasks.items) |task| {
            if (task.hardlink_to == null) {
                try files.append(self.allocator, task);
            } else {
                try links.append(self.allocator, task);
            }
        }
        try self.runChunk(files.items, workers);
        try self.runChunk(links.items, 1);
        if (self.failure.load(.acquire) != 0) return self.failure_error;
    }

    fn runChunk(self: *Walk, tasks: []const Task, workers: usize) !void {
        if (tasks.len == 0) return;
        const count = @min(workers, tasks.len);
        if (count == 1) {
            for (tasks) |task| {
                try self.cancellation.check();
                self.copyOne(task, self.progress);
                if (self.failure.load(.acquire) != 0) return self.failure_error;
            }
            return;
        }
        const per = (tasks.len + count - 1) / count;
        const locals = try self.allocator.alloc(Progress, count);
        defer self.allocator.free(locals);
        @memset(locals, .{});
        var group: Io.Group = .init;
        defer group.cancel(self.io);
        var start: usize = 0;
        var chunk: usize = 0;
        while (start < tasks.len) : ({ start += per; chunk += 1; }) {
            const end = @min(start + per, tasks.len);
            group.async(self.io, runChunkTask, .{ self, tasks[start..end], &locals[chunk] });
        }
        try group.await(self.io);
        for (locals) |local| {
            self.progress.discovered_files += local.discovered_files;
            self.progress.completed_files += local.completed_files;
            self.progress.skipped_files += local.skipped_files;
            self.progress.failed_files += local.failed_files;
            self.progress.logical_bytes += local.logical_bytes;
            self.progress.streamed_bytes += local.streamed_bytes;
            self.progress.hole_bytes += local.hole_bytes;
            self.progress.cloned_files += local.cloned_files;
            self.progress.synced_files += local.synced_files;
            self.progress.synced_directories += local.synced_directories;
        }
        if (self.failure.load(.acquire) != 0) return self.failure_error;
    }
};

fn runChunkTask(walk: *Walk, tasks: []const Task, progress: *Progress) void {
    for (tasks) |task| {
        if (walk.cancellation.isCancelled()) {
            walk.fail(error.Canceled);
            return;
        }
        walk.copyOne(task, progress);
        if (walk.failure.load(.acquire) != 0) return;
    }
}

/// Checks the whole source tree for unsupported objects and nested mounts
/// before a destination name is created.
fn precheck(allocator: std.mem.Allocator, io: Io, root: Root, source: []const u8, options: EngineOptions, cancellation: *const Cancellation, mount: MountIdentity) !void {
    var stack: std.ArrayListUnmanaged([]const u8) = .empty;
    defer {
        for (stack.items) |path| allocator.free(path);
        stack.deinit(allocator);
    }
    try stack.ensureUnusedCapacity(allocator, 1);
    stack.appendAssumeCapacity(try allocator.dupe(u8, source));
    while (stack.items.len != 0) {
        if (stack.items.len >= max_entries) return error.TooManyEntries;
        const path = stack.pop().?;
        defer allocator.free(path);
        try cancellation.check();
        const fd = try confine.open(root.fd, path, .dir, 0, true);
        defer _ = std.posix.system.close(fd);
        if (!options.cross_file_systems) {
            const entry_mount = try mountId(fd);
            if (entry_mount.device != mount.device or entry_mount.mount_id != mount.mount_id) return error.CrossDeviceMount;
        }
        var dir: Io.Dir = .{ .handle = fd };
        var iterator = dir.iterate();
        while (try iterator.next(io)) |entry| {
            const observed = try observeName(dir, entry.name);
            switch (observed.identity.kind) {
                .directory => {
                    const child = try std.fs.path.join(allocator, &.{ path, entry.name });
                    errdefer allocator.free(child);
                    try stack.append(allocator, child);
                },
                .file, .sym_link => {},
                else => return error.Unsupported,
            }
        }
    }
}

pub const TransferRequest = struct {
    root: Root,
    io: Io,
    allocator: std.mem.Allocator,
    source: []const u8,
    destination: []const u8,
    options: EngineOptions = .{},
    cancellation: *const Cancellation,
    progress: *Progress,
};

/// Transfers one entry and its tree directly into an absent destination.
/// Repeated `(device, inode)` pairs become hardlinks in the destination.
pub fn transferTree(request: TransferRequest) !void {
    const workers = try workerCount(request.options);
    const root_mount = try mountId(request.root.fd);
    try validatePath(request.source);
    try validatePath(request.destination);
    if (isInside(request.source, request.destination)) return error.InvalidInput;
    const observed = try observeEntry(request.root, request.io, request.source);
    if (observed.identity.kind != .file and observed.identity.kind != .directory and observed.identity.kind != .sym_link)
        return error.Unsupported;
    if (observeMaybe(request.root, request.io, request.destination) != null) return error.PathAlreadyExists;
    if (observed.identity.kind == .directory)
        try precheck(request.allocator, request.io, request.root, request.source, request.options, request.cancellation, root_mount);

    if (observed.identity.kind != .directory) {
        if (observeMaybe(request.root, request.io, request.destination) != null) return error.PathAlreadyExists;
        if (observed.identity.kind == .sym_link) {
            var link_buf: [4096]u8 = undefined;
            const target = try request.root.readLink(request.io, request.source, &link_buf);
            try request.root.symLink(request.io, target, request.destination);
        } else {
            var source = try request.root.openFile(request.source);
            defer source.close(request.io);
            var dest = try request.root.createFile(request.destination, true, @intCast(observed.mode & 0o7777));
            defer dest.close(request.io);
            const size = source.stat(request.io) catch return error.MetadataUnavailable;
            const captured = try preservation.capture(request.allocator, request.io, source.handle);
            defer preservation.deinit(request.allocator, captured);
            var scratch: [buffer_bytes]u8 = undefined;
            const stats = try copyData(request.allocator, request.io, source.handle, dest.handle, size.size, &scratch, request.cancellation);
            request.progress.record(stats);
            try preservation.apply(request.allocator, request.io, dest.handle, captured, .copy, .{});
            if (request.options.durable) {
                try dest.sync(request.io);
                request.progress.synced_files += 1;
            }
        }
        request.progress.discovered_files += 1;
        request.progress.completed_files += 1;
        return;
    }

    var walk: Walk = .{
        .allocator = request.allocator,
        .io = request.io,
        .root = request.root,
        .options = request.options,
        .cancellation = request.cancellation,
        .progress = request.progress,
        .mount = root_mount,
    };
    defer walk.deinit();
    if (observed.identity.kind == .directory) {
        try request.root.mkdir(request.io, request.destination, false, @intCast(observed.mode & 0o7777));
        request.progress.discovered_files += 1;
        try walk.dirs.ensureUnusedCapacity(request.allocator, 1);
        walk.dirs.appendAssumeCapacity(try ownPaths(request.allocator, request.source, request.destination));
    }
    try walk.walk(request.source, request.destination);
    try walk.runTasks(workers);
    try walk.finalizeDirs();
    try request.cancellation.check();
}

pub const Boundary = enum {
    session_started,
    stage_registered,
    transfer_complete,
    before_publish,
    intent_published,
    published,
    before_capture,
    captured,
    capture_parent_synced,
    capture_directory_synced,
    before_unlink,
    unlinked,
    removal_directory_synced,
    before_parent_sync,
    parent_synced,
    intent_removed,
    intent_removal_synced,
    restored,
    stage_cleared,
    finished,
};

pub const Authorize = *const fn (Boundary) anyerror!void;

fn allow(_: Boundary) !void {}

const header_magic = "bpoz-transfer-journal-v1\n";

pub const Journal = struct {
    root: Root,
    io: Io,
    allocator: std.mem.Allocator,
    name: []u8,
    locked: bool = false,

    pub fn start(io: Io, root: Root, allocator: std.mem.Allocator) !Journal {
        _ = try recover(io, root, allocator);
        if (std.c.flock(root.fd, std.posix.LOCK.EX | std.posix.LOCK.NB) != 0)
            return error.SessionBusy;
        errdefer _ = std.c.flock(root.fd, std.posix.LOCK.UN);
        var entropy: [8]u8 = undefined;
        io.random(&entropy);
        const name = try allocator.alloc(u8, quarantine_prefix.len + 16);
        errdefer allocator.free(name);
        @memcpy(name[0..quarantine_prefix.len], quarantine_prefix);
        const digits = "0123456789abcdef";
        for (entropy, 0..) |byte, i| {
            name[quarantine_prefix.len + i * 2] = digits[byte >> 4];
            name[quarantine_prefix.len + i * 2 + 1] = digits[byte & 0xf];
        }
        return .{ .root = root, .io = io, .allocator = allocator, .name = name, .locked = true };
    }

    pub fn finish(self: *Journal) void {
        if (self.locked) {
            _ = std.c.flock(self.root.fd, std.posix.LOCK.UN);
            self.locked = false;
        }
        self.allocator.free(self.name);
        self.name = &[_]u8{};
    }

    fn path(self: *const Journal, leaf: []const u8) ![]u8 {
        return std.fs.path.join(self.allocator, &.{ self.name, leaf });
    }

    fn writeRecord(self: *Journal, leaf: []const u8, bytes: []const u8) !void {
        const pathname = try self.path(leaf);
        defer self.allocator.free(pathname);
        var record = try self.root.createFile(pathname, true, 0o600);
        defer record.close(self.io);
        try record.writePositionalAll(self.io, bytes, 0);
        try record.sync(self.io);
    }

    fn writeHeader(self: *Journal) !void {
        const mount = try mountId(self.root.fd);
        const header = try std.fmt.allocPrint(self.allocator,
            "{s}uid={d}\nmode=600\nmount={d}:{d}\n",
            .{ header_magic, currentUid(), mount.device, mount.mount_id });
        defer self.allocator.free(header);
        try self.writeRecord("header", header);
    }
};

fn kindCode(kind: Io.File.Kind) u8 {
    return @intFromEnum(kind);
}

fn kindName(kind: Io.File.Kind) []const u8 {
    return @tagName(kind);
}

fn currentUid() u32 {
    if (builtin.os.tag == .linux) return std.os.linux.getuid();
    return std.c.getuid();
}

fn identityText(identity: EntryIdentity, allocator: std.mem.Allocator) ![]const u8 {
    return std.fmt.allocPrint(allocator, "{d}:{d}:{s}", .{ identity.device, identity.inode, kindName(identity.kind) });
}

fn parseIdentity(text: []const u8) ?EntryIdentity {
    var it = std.mem.splitScalar(u8, text, ':');
    const device = std.fmt.parseInt(u64, it.next() orelse return null, 10) catch return null;
    const inode = std.fmt.parseInt(u64, it.next() orelse return null, 10) catch return null;
    const name = it.next() orelse return null;
    inline for (.{ Io.File.Kind.file, .directory, .sym_link, .named_pipe, .character_device, .block_device, .unix_domain_socket, .unknown }) |kind| {
        if (std.mem.eql(u8, name, @tagName(kind))) return .{ .device = device, .inode = inode, .kind = kind };
    }
    return null;
}

fn removeAny(io: Io, root: Root, path: []const u8) !void {
    const observed = observeEntry(root, io, path) catch return root.unlink(io, path);
    if (observed.identity.kind == .directory) return removeTree(io, root, path);
    return root.unlink(io, path);
}

fn removeTree(io: Io, root: Root, path: []const u8) !void {
    const scoped = try root.parent(io, path, true);
    defer scoped.close(io);
    const fd = try confine.open(root.fd, path, .dir, 0, true);
    var dir: Io.Dir = .{ .handle = fd };
    defer dir.close(io);
    try removeChildren(io, dir);
    try scoped.dir.deleteDir(io, scoped.name);
}

fn removeChildren(io: Io, dir: Io.Dir) !void {
    var iterator = dir.iterate();
    while (try iterator.next(io)) |entry| {
        switch (entry.kind) {
            .directory => {
                const child = try dir.openDir(io, entry.name, .{ .iterate = true });
                defer child.close(io);
                try removeChildren(io, child);
                try dir.deleteDir(io, entry.name);
            },
            else => try dir.deleteFile(io, entry.name),
        }
    }
}

pub const Recovery = struct {
    recovered: usize = 0,
    retained: usize = 0,
};

/// Restores any interrupted replacement capture and clears completed staging
/// directories. A journal whose header, owner, mount or captured identity no
/// longer matches is retained rather than guessing at a recovery.
pub fn recover(io: Io, root: Root, allocator: std.mem.Allocator) !Recovery {
    var result: Recovery = .{};
    var dir: Io.Dir = .{ .handle = root.fd };
    var iterator = dir.iterate();
    var names: std.ArrayListUnmanaged([]u8) = .empty;
    defer {
        for (names.items) |name| allocator.free(name);
        names.deinit(allocator);
    }
    while (try iterator.next(io)) |entry| {
        if (!std.mem.startsWith(u8, entry.name, quarantine_prefix)) continue;
        try names.ensureUnusedCapacity(allocator, 1);
        names.appendAssumeCapacity(try allocator.dupe(u8, entry.name));
    }
    for (names.items) |name| {
        const outcome = recoverOne(io, root, allocator, name) catch |err| switch (err) {
            error.JournalRetained => {
                result.retained += 1;
                continue;
            },
            else => return err,
        };
        if (outcome) result.recovered += 1;
    }
    return result;
}

/// Removes every quarantine directory, including journals recovery chose to
/// retain. Callers use this only after they have inspected a retained journal.
pub fn discardJournals(io: Io, root: Root, allocator: std.mem.Allocator) !usize {
    var dir: Io.Dir = .{ .handle = root.fd };
    var iterator = dir.iterate();
    var names: std.ArrayListUnmanaged([]u8) = .empty;
    defer {
        for (names.items) |name| allocator.free(name);
        names.deinit(allocator);
    }
    while (try iterator.next(io)) |entry| {
        if (!std.mem.startsWith(u8, entry.name, quarantine_prefix)) continue;
        try names.ensureUnusedCapacity(allocator, 1);
        names.appendAssumeCapacity(try allocator.dupe(u8, entry.name));
    }
    for (names.items) |name| try removeTree(io, root, name);
    return names.items.len;
}

pub fn checkRecovery(io: Io, root: Root, allocator: std.mem.Allocator) !Recovery {
    const result = try recover(io, root, allocator);
    if (result.retained != 0) return error.JournalRetained;
    return result;
}

fn readRecord(io: Io, root: Root, allocator: std.mem.Allocator, journal: []const u8, leaf: []const u8) !?[]u8 {
    const path = try std.fs.path.join(allocator, &.{ journal, leaf });
    defer allocator.free(path);
    const bytes = root.readAlloc(io, allocator, path, 64 * 1024) catch |err| switch (err) {
        error.FileNotFound => return null,
        else => return err,
    };
    return bytes;
}

fn recoverOne(io: Io, root: Root, allocator: std.mem.Allocator, journal: []const u8) !bool {
    const header = (try readRecord(io, root, allocator, journal, "header")) orelse return error.JournalRetained;
    defer allocator.free(header);
    if (!std.mem.startsWith(u8, header, header_magic)) return error.JournalRetained;
    const mount = try mountId(root.fd);
    const want_mount = try std.fmt.allocPrint(allocator, "mount={d}:{d}\n", .{ mount.device, mount.mount_id });
    defer allocator.free(want_mount);
    if (std.mem.indexOf(u8, header, "mode=600\n") == null) return error.JournalRetained;
    const want_uid = try std.fmt.allocPrint(allocator, "uid={d}\n", .{currentUid()});
    defer allocator.free(want_uid);
    if (std.mem.indexOf(u8, header, want_uid) == null) return error.JournalRetained;
    if (std.mem.indexOf(u8, header, want_mount) == null) return error.JournalRetained;

    const intent = (try readRecord(io, root, allocator, journal, "0.intent")) orelse return false;
    defer allocator.free(intent);
    var destination: ?[]const u8 = null;
    var expected: ?EntryIdentity = null;
    var published_identity: ?EntryIdentity = null;
    var lines = std.mem.splitScalar(u8, intent, '\n');
    while (lines.next()) |line| {
        if (std.mem.startsWith(u8, line, "destination=")) {
            destination = line["destination=".len..];
        } else if (std.mem.startsWith(u8, line, "destination_identity=")) {
            expected = parseIdentity(line["destination_identity=".len..]);
        } else if (std.mem.startsWith(u8, line, "source_identity=")) {
            published_identity = parseIdentity(line["source_identity=".len..]);
        }
    }
    const dest_name = destination orelse return error.JournalRetained;
    if (!isComponent(dest_name)) return error.JournalRetained;
    const capture = try std.fmt.allocPrint(allocator, "{s}/0.tree", .{journal});
    defer allocator.free(capture);
    if (observeMaybe(root, io, capture)) |captured| {
        const live = observeMaybe(root, io, dest_name);
        if (live == null) {
            try root.rename(io, capture, dest_name, false);
        } else if (published_identity != null and std.meta.eql(live.?.identity, published_identity.?)) {
            try removeAny(io, root, capture);
        } else if (expected != null and std.meta.eql(live.?.identity, expected.?)) {
            try removeAny(io, root, capture);
        } else if (std.meta.eql(captured.identity, expected orelse captured.identity)) {
            try removeAny(io, root, capture);
        } else return error.JournalRetained;
    }
    try removeAny(io, root, journal);
    return true;
}

fn exchange(io: Io, from: Io.Dir, from_name: []const u8, to: Io.Dir, to_name: []const u8) !void {
    const from_z = std.posix.toPosixPath(from_name) catch return error.NameTooLong;
    const to_z = std.posix.toPosixPath(to_name) catch return error.NameTooLong;
    if (builtin.os.tag == .linux) {
        const rc = std.os.linux.syscall5(.renameat2, @as(usize, @intCast(from.handle)), @intFromPtr(&from_z), @as(usize, @intCast(to.handle)), @intFromPtr(&to_z), 2);
        switch (std.os.linux.errno(rc)) {
            .SUCCESS => return,
            .INVAL, .OPNOTSUPP, .NOSYS => return fallbackExchange(io, from, from_name, to, to_name),
            else => return error.TransferFailed,
        }
    }
    if (builtin.os.tag == .macos) {
        const rc = darwin_renameatx(from.handle, &from_z, to.handle, &to_z, 2);
        if (rc == 0) return;
        switch (std.posix.errno(rc)) {
            .INVAL, .OPNOTSUPP => return fallbackExchange(io, from, from_name, to, to_name),
            else => return error.TransferFailed,
        }
    }
    return fallbackExchange(io, from, from_name, to, to_name);
}

extern "c" fn renameatx_np(fromfd: c_int, from: [*:0]const u8, tofd: c_int, to: [*:0]const u8, flags: c_uint) c_int;

fn darwin_renameatx(fromfd: c_int, from: [*:0]const u8, tofd: c_int, to: [*:0]const u8, flags: c_uint) c_int {
    return renameatx_np(fromfd, from, tofd, to, flags);
}

/// A journaled two-rename fallback: the journal intent names the capture that
/// recovery restores if the second rename fails.
fn fallbackExchange(io: Io, from: Io.Dir, from_name: []const u8, to: Io.Dir, to_name: []const u8) !void {
    try from.rename(from_name, from, "0.entry", io);
    try to.rename(to_name, from, from_name, io);
    try from.rename("0.entry", to, to_name, io);
}

fn syncFile(io: Io, root: Root, path: []const u8) !void {
    const opened = try root.openFile(path);
    defer opened.close(io);
    try opened.sync(io);
}

pub const PublishRequest = struct {
    root: Root,
    io: Io,
    allocator: std.mem.Allocator,
    source: []const u8,
    destination: []const u8,
    action: Action,
    expected_source: ?Observation = null,
    expected_destination: ?Observation = null,
    options: EngineOptions = .{},
    cancellation: *const Cancellation,
    progress: *Progress,
    authorize: Authorize = allow,
};

/// Transfers into a private quarantine directory and publishes only after the
/// whole tree is complete. A replacement records the displaced destination in
/// the journal before the exchange and never deletes it outside the journal.
pub fn publishTree(request: PublishRequest) !void {
    if (request.action != .transfer and request.action != .replace) return error.InvalidInput;
    try validatePath(request.source);
    try validatePath(request.destination);
    var journal = try Journal.start(request.io, request.root, request.allocator);
    defer journal.finish();
    try request.authorize(.session_started);
    try request.root.mkdir(request.io, journal.name, false, 0o700);
    try journal.writeHeader();
    const stage = try std.fmt.allocPrint(request.allocator, "{s}/0.tree", .{journal.name});
    defer request.allocator.free(stage);

    const source_identity = if (request.expected_source) |observed| observed.identity else
        (try observeEntry(request.root, request.io, request.source)).identity;
    const source_text = try identityText(source_identity, request.allocator);
    defer request.allocator.free(source_text);
    const dest_text = if (request.expected_destination) |observed|
        try identityText(observed.identity, request.allocator)
    else
        try request.allocator.dupe(u8, "absent");
    defer request.allocator.free(dest_text);
    const intent = try std.fmt.allocPrint(request.allocator,
        "kind=stage\nsource={s}\ndestination={s}\naction={s}\nsource_identity={s}\ndestination_identity={s}\n",
        .{ request.source, request.destination, @tagName(request.action), source_text, dest_text });
    defer request.allocator.free(intent);
    try journal.writeRecord("0.intent", intent);
    try request.authorize(.stage_registered);

    var progress: Progress = .{};
    try transferTree(.{
        .root = request.root,
        .io = request.io,
        .allocator = request.allocator,
        .source = request.source,
        .destination = stage,
        .options = request.options,
        .cancellation = request.cancellation,
        .progress = &progress,
    });
    request.progress.discovered_files += progress.discovered_files;
    request.progress.completed_files += progress.completed_files;
    request.progress.logical_bytes += progress.logical_bytes;
    request.progress.streamed_bytes += progress.streamed_bytes;
    request.progress.hole_bytes += progress.hole_bytes;
    try request.authorize(.transfer_complete);

    if (request.expected_source) |expected| {
        const actual = try observeEntry(request.root, request.io, request.source);
        if (!expected.sameVersion(actual)) return error.StaleSource;
    }
    if (request.action == .transfer and observeMaybe(request.root, request.io, request.destination) != null)
        return error.PathAlreadyExists;
    if (request.action == .replace) {
        if (request.expected_destination) |expected| {
            const actual = observeEntry(request.root, request.io, request.destination) catch return error.StaleDestination;
            if (!expected.sameVersion(actual)) return error.StaleDestination;
        }
    }
    try request.cancellation.check();
    try request.authorize(.before_publish);

    const staging_scoped = try request.root.parent(request.io, stage, true);
    defer staging_scoped.close(request.io);
    const dest_scoped = try request.root.parent(request.io, request.destination, true);
    defer dest_scoped.close(request.io);
    if (request.action == .replace) {
        try request.authorize(.intent_published);
        try exchange(request.io, staging_scoped.dir, staging_scoped.name, dest_scoped.dir, dest_scoped.name);
    } else {
        staging_scoped.dir.renamePreserve(staging_scoped.name, dest_scoped.dir, dest_scoped.name, request.io) catch |err| switch (err) {
            error.PathAlreadyExists => return error.PathAlreadyExists,
            else => return err,
        };
    }
    try request.authorize(.published);

    if (request.action == .replace) {
        try request.authorize(.before_capture);
        try file(staging_scoped.dir.handle).sync(request.io);
        try request.authorize(.captured);
        var parent_file: Io.File = .{ .handle = dest_scoped.dir.handle, .flags = .{ .nonblocking = false } };
        try parent_file.sync(request.io);
        try request.authorize(.capture_parent_synced);
        try syncFile(request.io, request.root, journal.name);
        try request.authorize(.capture_directory_synced);

        try request.authorize(.before_unlink);
        try removeAny(request.io, request.root, stage);
        try request.authorize(.unlinked);
        try syncFile(request.io, request.root, journal.name);
        try request.authorize(.removal_directory_synced);
        try request.authorize(.before_parent_sync);
        parent_file = .{ .handle = dest_scoped.dir.handle, .flags = .{ .nonblocking = false } };
        try parent_file.sync(request.io);
        try request.authorize(.parent_synced);
    }
    const intent_path = try std.fmt.allocPrint(request.allocator, "{s}/0.intent", .{journal.name});
    defer request.allocator.free(intent_path);
    try request.root.unlink(request.io, intent_path);
    try request.authorize(.intent_removed);
    try syncFile(request.io, request.root, journal.name);
    try request.authorize(.intent_removal_synced);
    try removeTree(request.io, request.root, journal.name);
    try request.authorize(.stage_cleared);
    try request.authorize(.finished);
}

pub const MergeRequest = struct {
    root: Root,
    io: Io,
    allocator: std.mem.Allocator,
    source: []const u8,
    destination: []const u8,
    options: PolicyOptions = .{ .merge = true },
    engine: EngineOptions = .{},
    cancellation: *const Cancellation,
    progress: *Progress,
};

/// Copies the children of one directory into an existing destination. The
/// destination directory keeps its own metadata; new children are transferred
/// through the same confined primitives.
pub fn mergeTree(request: MergeRequest) !void {
    const source_info = try observeEntry(request.root, request.io, request.source);
    const dest_info = try observeEntry(request.root, request.io, request.destination);
    if (source_info.identity.kind != .directory or dest_info.identity.kind != .directory)
        return error.InvalidInput;
    var dir = Io.Dir{ .handle = confine.open(request.root.fd, request.source, .dir, 0, true) catch return error.AccessDenied };
    defer dir.close(request.io);
    var iterator = dir.iterate();
    while (try iterator.next(request.io)) |entry| {
        try request.cancellation.check();
        const child_source = try std.fs.path.join(request.allocator, &.{ request.source, entry.name });
        defer request.allocator.free(child_source);
        const child_dest = try std.fs.path.join(request.allocator, &.{ request.destination, entry.name });
        defer request.allocator.free(child_dest);
        const child_obs = try observeEntry(request.root, request.io, child_source);
        const target: Target = if (observeMaybe(request.root, request.io, child_dest)) |observed|
            .{ .existing = observed }
        else
            .absent;
        const action = try decide(child_obs, target, request.options);
        switch (action) {
            .skip, .same_entry => {
                request.progress.skipped_files += 1;
                continue;
            },
            .transfer, .merge, .replace => {
                try publishTree(.{
                    .root = request.root,
                    .io = request.io,
                    .allocator = request.allocator,
                    .source = child_source,
                    .destination = child_dest,
                    .action = if (action == .replace) .replace else .transfer,
                    .expected_source = child_obs,
                    .expected_destination = if (target == .existing) target.existing else null,
                    .options = request.engine,
                    .cancellation = request.cancellation,
                    .progress = request.progress,
                });
            },
        }
    }
}

test {
    _ = confine;
    _ = metadata;
    _ = sparse;
    _ = sysstat;
    _ = kindCode;
}
