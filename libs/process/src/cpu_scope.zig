//! Linux cgroup v2 CPU quota for a single launch and its descendants.
const std = @import("std");
const builtin = @import("builtin");
const c = std.c;
const posix = std.posix;

var next_id: std.atomic.Value(u64) = .init(1);

pub const CpuScope = struct {
    allocator: std.mem.Allocator,
    path: ?[:0]const u8,
    directory: posix.fd_t = -1,
    fixture: bool,
    join_failure: ?struct { pid: posix.pid_t, errno: posix.E } = null,

    pub const Prefix = enum { run, spawn };
    pub const Preparation = union(enum) { ready: ?CpuScope, failed: []const u8 };

    /// The caller owns a prepared scope until a successful launch takes it.
    /// Error text is owned by the caller's diagnostics allocator.
    pub fn prepare(allocator: std.mem.Allocator, diagnostics: std.mem.Allocator, io: std.Io, percent: i64, prefix: Prefix) error{OutOfMemory}!Preparation {
        comptime std.debug.assert(builtin.os.tag == .linux);
        var scratch: std.heap.ArenaAllocator = .init(allocator);
        defer scratch.deinit();
        const temp = scratch.allocator();
        const override = c.getenv("XSH_CGROUP_ROOT");
        const root = if (override) |raw| std.mem.span(raw) else blk: {
            const proc = std.Io.Dir.cwd().openFile(io, "/proc/self/cgroup", .{}) catch |err|
                return .{ .failed = try std.fmt.allocPrint(diagnostics, "failed to read /proc/self/cgroup: {s}", .{@errorName(err)}) };
            defer proc.close(io);
            // The file reports size zero even when the kernel has data.
            var buffer: [4096]u8 = undefined;
            var reader = proc.readerStreaming(io, &buffer);
            const membership = reader.interface.allocRemaining(temp, .limited(64 * 1024)) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => return .{ .failed = try std.fmt.allocPrint(diagnostics, "failed to read /proc/self/cgroup: {s}", .{@errorName(err)}) },
            };
            var lines = std.mem.splitScalar(u8, membership, '\n');
            while (lines.next()) |line| if (std.mem.startsWith(u8, line, "0::")) {
                break :blk try std.fs.path.join(temp, &.{ "/sys/fs/cgroup", std.mem.trimStart(u8, line[3..], "/") });
            };
            return .{ .failed = "current process is not in a cgroups v2 hierarchy" };
        };
        const separator = if (root.len == 0 or root[root.len - 1] == '/') "" else "/";
        const controllers = try std.fmt.allocPrintSentinel(temp, "{s}{s}cgroup.controllers", .{ root, separator }, 0);
        const real = c.access(controllers, c.F_OK) == 0;
        if (!real and override == null) {
            return .{ .failed = try std.fmt.allocPrint(diagnostics, "cgroups v2 is not available at '{s}'", .{root}) };
        }
        // The oracle accepts an explicit ordinary-directory root for its
        // fixture tests. The automatically discovered root must be cgroup v2.
        if (!real and root.len != 0) {
            std.Io.Dir.cwd().createDirPath(io, root) catch |err| return .{
                .failed = try std.fmt.allocPrint(diagnostics, "failed to access cgroup root '{s}': {s}", .{ root, @errorName(err) }),
            };
        }
        const id = next_id.fetchAdd(1, .monotonic);
        const path = try std.fmt.allocPrintSentinel(allocator, "{s}{s}xsh-{s}-{d}-{d}", .{
            root, separator, @tagName(prefix), c.getpid(), id,
        }, 0);
        const mkdir = posix.errno(c.mkdir(path, 0o777));
        if (mkdir != .SUCCESS) {
            defer allocator.free(path);
            const context = try std.fmt.allocPrint(temp, "failed to create cgroup '{s}'", .{path});
            return fromErrno(diagnostics, context, mkdir);
        }

        var scope: CpuScope = .{ .allocator = allocator, .path = path, .fixture = !real };
        var ready = false;
        defer if (!ready) scope.deinit();
        const quota = std.math.mul(i64, percent, 1000) catch
            return .{ .failed = "cpu_max is too large for cgroup cpu.max" };
        scope.directory = c.open(path, .{ .ACCMODE = .RDONLY, .DIRECTORY = true, .CLOEXEC = true });
        if (scope.directory < 0) return fromErrno(diagnostics, "failed to open cgroup", posix.errno(scope.directory));
        const cpu = c.openat(scope.directory, "cpu.max", .{ .ACCMODE = .WRONLY, .CLOEXEC = true, .CREAT = scope.fixture }, @as(c.mode_t, 0o666));
        if (cpu < 0) return fromErrno(diagnostics, "failed to write cpu.max", posix.errno(cpu));
        defer _ = c.close(cpu);
        var buffer: [32]u8 = undefined;
        const config = std.fmt.bufPrint(&buffer, "{d} 100000\n", .{quota}) catch unreachable;
        const written = writeControl(cpu, config);
        if (written != .SUCCESS) return fromErrno(diagnostics, "failed to write cpu.max", written);
        ready = true;
        return .{ .ready = scope };
    }

    pub fn joinMessage(self: CpuScope, diagnostics: std.mem.Allocator) error{OutOfMemory}![]const u8 {
        const failure = self.join_failure.?;
        const context = try std.fmt.allocPrint(diagnostics, "failed to move pid {d} into '{s}'", .{ failure.pid, self.path.? });
        return (try fromErrno(diagnostics, context, failure.errno)).failed;
    }

    pub fn take(self: *CpuScope) CpuScope {
        const owned = self.*;
        self.path = null;
        return owned;
    }

    pub fn deinit(self: *CpuScope) void {
        const path = self.path orelse return;
        if (self.directory >= 0) {
            if (self.fixture) {
                _ = c.unlinkat(self.directory, "cgroup.procs", 0);
                _ = c.unlinkat(self.directory, "cpu.max", 0);
            }
            _ = c.close(self.directory);
        }
        // A live descendant can keep a real scope populated and still capped.
        _ = c.rmdir(path);
        self.allocator.free(path);
        self.path = null;
    }
};

fn fromErrno(allocator: std.mem.Allocator, context: []const u8, errno: posix.E) error{OutOfMemory}!CpuScope.Preparation {
    const number = @backingInt(errno);
    return .{ .failed = try std.fmt.allocPrint(allocator, "{s}: {s} (os error {d})", .{ context, std.mem.span(strerror(@intCast(number))), number }) };
}

/// Uses only the inherited scope descriptor, a stack buffer, and POSIX
/// async-signal-safe calls. Called in the forked child before exec.
pub fn join(directory: posix.fd_t, fixture: bool) posix.E {
    const procs = c.openat(directory, "cgroup.procs", .{ .ACCMODE = .WRONLY, .CLOEXEC = true, .CREAT = fixture }, @as(c.mode_t, 0o666));
    if (procs < 0) return posix.errno(procs);
    defer _ = c.close(procs);
    var buffer: [16]u8 = undefined;
    const pid = std.fmt.bufPrint(&buffer, "{d}\n", .{c.getpid()}) catch unreachable;
    return writeControl(procs, pid);
}

// cgroup control files take one whole command per write.
fn writeControl(fd: posix.fd_t, bytes: []const u8) posix.E {
    while (true) {
        const count = c.write(fd, bytes.ptr, bytes.len);
        if (count >= 0) return if (count == bytes.len) .SUCCESS else .IO;
        const errno = posix.errno(count);
        if (errno != .INTR) return errno;
    }
}

extern "c" fn strerror(c_int) [*:0]const u8;
