//! Linux native-runner private scratch capability transport. No environment
//! variable, user path or marker is sufficient to establish ownership.
const std = @import("std");
const builtin = @import("builtin");
const rootfs = @import("rootfs");
const linux = std.os.linux;
const c = std.c;
const fd_t = std.posix.fd_t;
const pid_t = c.pid_t;

pub const available = builtin.os.tag == .linux;
pub const nested_flag = "--zxsht-owned-scratch";
pub const Hop = enum { worker, nested };
const max_path = 4096;
const magic = "ZXSCOP01";
const timeout_ms = 3000;
const cmsg_header = std.mem.alignForward(usize, @sizeOf(linux.cmsghdr), linux.cmsg_align);
const cmsg_space = cmsg_header + std.mem.alignForward(usize, @sizeOf(fd_t), linux.cmsg_align);
const stat_mask: linux.STATX = .{ .TYPE = true, .MODE = true, .UID = true, .INO = true };

const Metadata = struct {
    device: u64,
    inode: u64,
    mode: u32,
    uid: u32,

    fn same(self: Metadata, rhs: Metadata) bool {
        return self.device == rhs.device and self.inode == rhs.inode;
    }
};

fn metadata(fd: fd_t) ?Metadata {
    if (comptime !available) return null;
    var value: linux.Statx = undefined;
    if (std.posix.errno(c.statx(fd, "", 0x1000, stat_mask, &value)) != .SUCCESS) return null;
    if (!value.mask.TYPE or !value.mask.MODE or !value.mask.UID or !value.mask.INO or value.ino == 0) return null;
    return .{
        .device = (@as(u64, value.dev_major) << 32) | value.dev_minor,
        .inode = value.ino,
        .mode = value.mode,
        .uid = value.uid,
    };
}

fn private(meta: Metadata) bool {
    return meta.mode & 0o177777 == 0o040700 and meta.uid == c.geteuid();
}

fn closeFd(fd: fd_t) void {
    _ = c.close(fd);
}

fn isCloexec(fd: fd_t) bool {
    const flags = c.fcntl(fd, c.F.GETFD);
    return flags >= 0 and flags & c.FD_CLOEXEC != 0;
}

fn procExecutable(path: [:0]const u8) ?Metadata {
    if (comptime !available) return null;
    const fd = c.open(path, .{ .PATH = true, .CLOEXEC = true });
    if (fd < 0) return null;
    defer closeFd(fd);
    const observed = metadata(fd) orelse return null;
    return if (observed.mode & 0o170000 == 0o100000) observed else null;
}

/// No path-string equality shortcut: compare the actual currently executing
/// native runner with the candidate executable.
pub fn sameNativeExecutable(path: [:0]const u8) bool {
    const fd = openSameNativeExecutable(path) orelse return false;
    closeFd(fd);
    return true;
}

/// Keep the exact native executable pinned through the capability-bearing
/// exec. Checking a pathname and then re-opening it during launch would
/// allow replacement between admission and the inherited descriptor.
pub fn openSameNativeExecutable(path: [:0]const u8) ?fd_t {
    if (comptime !available) return null;
    const own = procExecutable("/proc/self/exe") orelse return null;
    const fd = c.open(path, .{ .PATH = true, .CLOEXEC = true });
    if (fd < 0) return null;
    const actual = metadata(fd) orelse {
        closeFd(fd);
        return null;
    };
    if (actual.mode & 0o170000 != 0o100000 or !own.same(actual)) {
        closeFd(fd);
        return null;
    }
    return fd;
}

fn nativePid(pid: pid_t) bool {
    if (pid <= 1) return false;
    var path: [64]u8 = undefined;
    const exe = std.fmt.bufPrintSentinel(&path, "/proc/{d}/exe", .{pid}, 0) catch return false;
    return sameNativeExecutable(exe);
}

const Credentials = extern struct { pid: pid_t, uid: c.uid_t, gid: c.gid_t };

/// Linux SO_PEERCRED on a pre-fork socketpair reports its creator. The
/// authenticated receiver must be the creator's direct child of the same
/// executable, not an arbitrary child that merely knows a descriptor number.
fn authenticatedParent(channel: fd_t) !pid_t {
    if (comptime !available) return error.UntrustedScratch;
    var cred: Credentials = undefined;
    var size: c.socklen_t = @sizeOf(Credentials);
    if (c.getsockopt(channel, c.SOL.SOCKET, linux.SO.PEERCRED, &cred, &size) != 0 or size != @sizeOf(Credentials))
        return error.UntrustedScratch;
    if (cred.pid != c.getppid() or cred.uid != c.geteuid() or !nativePid(cred.pid))
        return error.UntrustedScratch;
    return cred.pid;
}

const max_proc_status = 64 * 1024;

fn parseParentStatus(text: []const u8) ?pid_t {
    if (text.len == 0 or text.len > max_proc_status or text[text.len - 1] != '\n' or
        std.mem.indexOfScalar(u8, text, 0) != null) return null;
    var parent: ?pid_t = null;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        if (!std.mem.startsWith(u8, line, "PPid")) continue;
        if (!std.mem.startsWith(u8, line, "PPid:") or parent != null) return null;
        const digits = std.mem.trim(u8, line[5..], " \t");
        if (digits.len == 0) return null;
        for (digits) |digit| if (!std.ascii.isDigit(digit)) return null;
        parent = std.fmt.parseInt(pid_t, digits, 10) catch return null;
    }
    return parent;
}

/// Procfs reports st_size=0 even when status has content. The generic
/// allocating file reader can treat that reported size as EOF; use actual
/// streaming reads, requiring EOF within the bounded byte budget.
fn readParentStatus(arena: std.mem.Allocator, fd: fd_t) ?pid_t {
    const text = arena.alloc(u8, max_proc_status + 1) catch return null;
    defer arena.free(text);
    var used: usize = 0;
    var interrupts: u8 = 0;
    while (used < text.len) {
        const count = c.read(fd, text[used..].ptr, text.len - used);
        switch (std.posix.errno(count)) {
            .SUCCESS => {
                if (count == 0) return parseParentStatus(text[0..used]);
                used += @intCast(count);
            },
            .INTR => {
                // Bound total interrupted reads, not merely consecutive ones.
                if (interrupts == 32) return null;
                interrupts += 1;
            },
            else => return null,
        }
    }
    return null;
}

fn parentOf(arena: std.mem.Allocator, pid: pid_t) ?pid_t {
    if (comptime !available) return null;
    if (pid <= 1) return null;
    var path: [64]u8 = undefined;
    const status = std.fmt.bufPrintSentinel(&path, "/proc/{d}/status", .{pid}, 0) catch return null;
    const fd = c.open(status, .{ .CLOEXEC = true, .NOFOLLOW = true, .NONBLOCK = true });
    if (fd < 0) return null;
    defer closeFd(fd);
    const actual = metadata(fd) orelse return null;
    if (actual.mode & 0o170000 != 0o100000) return null;
    return readParentStatus(arena, fd);
}

fn validScopeName(path: []const u8) bool {
    const name = std.Io.Dir.path.basename(path);
    const prefix = "xsh-run-";
    if (!std.mem.startsWith(u8, name, prefix) or name.len != prefix.len + 32) return false;
    for (name[prefix.len..]) |digit| if (std.mem.indexOfScalar(u8, "0123456789abcdef", digit) == null) return false;
    return true;
}

fn verifyScope(arena: std.mem.Allocator, io: std.Io, path: []const u8, fd: fd_t) !Metadata {
    if (!std.fs.path.isAbsolute(path) or path.len > max_path or std.mem.indexOfScalar(u8, path, 0) != null or
        !validScopeName(path) or fd < 3 or !isCloexec(fd)) return error.UntrustedScratch;
    const held = metadata(fd) orelse return error.UntrustedScratch;
    if (!private(held)) return error.UntrustedScratch;
    const canonical = try std.Io.Dir.cwd().realPathFileAlloc(io, path, arena);
    defer arena.free(canonical);
    if (!std.mem.eql(u8, canonical, path)) return error.UntrustedScratch;
    const parent = try rootfs.Root.open(std.Io.Dir.path.dirname(path) orelse return error.UntrustedScratch);
    defer parent.close();
    const actual_fd = try rootfs.confine.open(parent.fd, std.Io.Dir.path.basename(path), .dir, 0, true);
    defer closeFd(actual_fd);
    const actual = metadata(actual_fd) orelse return error.UntrustedScratch;
    if (!private(actual) or !held.same(actual)) return error.UntrustedScratch;
    return held;
}

/// The creator borrows its PrivateScope descriptor; each received context
/// owns the descriptor created by SCM_RIGHTS and must close it. A context is
/// constructed only by the creator or authenticated receive below.
pub const Context = struct {
    path: []const u8,
    fd: fd_t,
    creator: pid_t,
    device: u64,
    inode: u64,

    pub fn fromOwned(arena: std.mem.Allocator, io: std.Io, path: []const u8, held: fd_t, device: u64, inode: u64) !Context {
        if (comptime !available) return error.UntrustedScratch;
        const actual = try verifyScope(arena, io, path, held);
        if (actual.device != device or actual.inode != inode) return error.UntrustedScratch;
        return .{ .path = path, .fd = held, .creator = c.getpid(), .device = device, .inode = inode };
    }

    pub fn close(self: Context) void {
        closeFd(self.fd);
    }

    pub fn current(self: Context, arena: std.mem.Allocator, io: std.Io) bool {
        if (comptime !available) return false;
        const actual = verifyScope(arena, io, self.path, self.fd) catch return false;
        return actual.device == self.device and actual.inode == self.inode;
    }

    /// Only the default discovery root as a strict lexical ancestor may
    /// receive a candidate pruning path; Walker then reopens the exact
    /// confined inode at descent. An explicit or nested root is not hidden.
    pub fn descendant(self: Context, root: []const u8) ?[]const u8 {
        if (std.mem.eql(u8, root, "/")) return if (self.path.len > 1) self.path[1..] else null;
        if (self.path.len <= root.len or !std.mem.startsWith(u8, self.path, root) or self.path[root.len] != '/') return null;
        return self.path[root.len + 1 ..];
    }
};

const Deadline = struct {
    io: std.Io,
    start: std.Io.Clock.Timestamp,

    fn init(io: std.Io) Deadline {
        return .{ .io = io, .start = .now(io, .awake) };
    }

    fn wait(self: Deadline, channel: fd_t, events: i16) !void {
        while (true) {
            const elapsed = self.start.durationTo(.now(self.io, .awake)).raw.toMilliseconds();
            const left = timeout_ms - elapsed;
            if (left <= 0) return error.ScratchTimeout;
            var polled = [_]c.pollfd{.{ .fd = channel, .events = events, .revents = 0 }};
            const result = c.poll(&polled, 1, @intCast(left));
            if (result > 0) return;
            if (result == 0) return error.ScratchTimeout;
            if (std.posix.errno(result) != .INTR) return error.ScratchChannel;
        }
    }
};

fn sendDescriptor(deadline: Deadline, channel: fd_t, fd: fd_t) !void {
    if (comptime !available) return error.UntrustedScratch;
    var control: [cmsg_space]u8 align(@alignOf(linux.cmsghdr)) = @splat(0);
    const header: *linux.cmsghdr = @ptrCast(&control);
    header.* = .{ .len = cmsg_header + @sizeOf(fd_t), .level = @intCast(c.SOL.SOCKET), .type = 1 }; // SCM_RIGHTS
    @memcpy(control[cmsg_header..][0..@sizeOf(fd_t)], std.mem.asBytes(&fd));
    const marker = [_]u8{0xa7};
    const iov = [_]std.posix.iovec_const{.{ .base = &marker, .len = 1 }};
    const msg: linux.msghdr_const = .{ .name = null, .namelen = 0, .iov = &iov, .iovlen = 1, .control = &control, .controllen = control.len, .flags = 0 };
    while (true) {
        const result = linux.sendmsg(channel, &msg, linux.MSG.DONTWAIT | linux.MSG.NOSIGNAL);
        switch (linux.errno(result)) {
            .SUCCESS => return if (result == 1) {} else error.ScratchChannel,
            .INTR => continue,
            .AGAIN => try deadline.wait(channel, c.POLL.OUT),
            else => return error.ScratchChannel,
        }
    }
}

/// Receive exactly one descriptor. Kernel CLOEXEC happens atomically with
/// receipt. On malformed/truncated ancillary data, close every delivered
/// SCM_RIGHTS descriptor before rejecting.
fn receiveDescriptor(deadline: Deadline, channel: fd_t) !fd_t {
    if (comptime !available) return error.UntrustedScratch;
    var control: [cmsg_header + 8 * @sizeOf(fd_t)]u8 align(@alignOf(linux.cmsghdr)) = @splat(0);
    var marker: [1]u8 = undefined;
    var iov = [_]std.posix.iovec{.{ .base = &marker, .len = 1 }};
    var msg: linux.msghdr = .{ .name = null, .namelen = 0, .iov = &iov, .iovlen = 1, .control = &control, .controllen = control.len, .flags = 0 };
    var result: usize = undefined;
    while (true) {
        msg.controllen = control.len;
        msg.flags = 0;
        result = linux.recvmsg(channel, &msg, linux.MSG.DONTWAIT | linux.MSG.CMSG_CLOEXEC);
        switch (linux.errno(result)) {
            .SUCCESS => break,
            .INTR => continue,
            .AGAIN => try deadline.wait(channel, c.POLL.IN),
            else => return error.ScratchChannel,
        }
    }
    var received: [8]fd_t = undefined;
    var count: usize = 0;
    var invalid = result != 1 or marker[0] != 0xa7 or msg.flags & (linux.MSG.CTRUNC | linux.MSG.TRUNC) != 0 or msg.controllen > control.len;
    var offset: usize = 0;
    const used = @min(msg.controllen, control.len);
    while (used - offset >= @sizeOf(linux.cmsghdr)) {
        const header: *const linux.cmsghdr = @ptrCast(@alignCast(&control[offset]));
        if (header.len < cmsg_header or header.len > used - offset) {
            invalid = true;
            break;
        }
        if (header.level == c.SOL.SOCKET and header.type == 1) {
            const payload = control[offset + cmsg_header .. offset + header.len];
            if (payload.len == 0 or payload.len % @sizeOf(fd_t) != 0) invalid = true;
            var index: usize = 0;
            while (index + @sizeOf(fd_t) <= payload.len) : (index += @sizeOf(fd_t)) {
                var fd: fd_t = undefined;
                @memcpy(std.mem.asBytes(&fd), payload[index..][0..@sizeOf(fd_t)]);
                if (count == received.len) {
                    closeFd(fd);
                    invalid = true;
                } else {
                    received[count] = fd;
                    count += 1;
                }
            }
        } else {
            invalid = true;
        }
        offset += @min(std.mem.alignForward(usize, header.len, linux.cmsg_align), used - offset);
    }
    if (invalid or count != 1 or received[0] < 3 or !isCloexec(received[0])) {
        for (received[0..count]) |fd| closeFd(fd);
        return error.UntrustedScratch;
    }
    return received[0];
}

fn sendBytes(deadline: Deadline, channel: fd_t, bytes: []const u8) !void {
    var rest = bytes;
    while (rest.len != 0) {
        const size = c.send(channel, rest.ptr, rest.len, linux.MSG.DONTWAIT | linux.MSG.NOSIGNAL);
        switch (std.posix.errno(size)) {
            .SUCCESS => if (size == 0) return error.ScratchChannel else {
                rest = rest[@intCast(size)..];
            },
            .INTR => continue,
            .AGAIN => try deadline.wait(channel, c.POLL.OUT),
            else => return error.ScratchChannel,
        }
    }
}

fn receiveBytes(deadline: Deadline, channel: fd_t, bytes: []u8) !void {
    var rest = bytes;
    while (rest.len != 0) {
        const size = c.recv(channel, rest.ptr, rest.len, linux.MSG.DONTWAIT);
        switch (std.posix.errno(size)) {
            .SUCCESS => if (size == 0) return error.ScratchChannel else {
                rest = rest[@intCast(size)..];
            },
            .INTR => continue,
            .AGAIN => try deadline.wait(channel, c.POLL.IN),
            else => return error.ScratchChannel,
        }
    }
}

pub fn send(io: std.Io, channel: fd_t, context: Context) !void {
    if (comptime !available) return error.UntrustedScratch;
    if (context.path.len == 0 or context.path.len > max_path or !isCloexec(context.fd)) return error.UntrustedScratch;
    const deadline = Deadline.init(io);
    try sendDescriptor(deadline, channel, context.fd);
    var frame: [32]u8 = undefined;
    @memcpy(frame[0..8], magic);
    std.mem.writeInt(u32, frame[8..12], @intCast(context.path.len), .little);
    std.mem.writeInt(i32, frame[12..16], context.creator, .little);
    std.mem.writeInt(u64, frame[16..24], context.device, .little);
    std.mem.writeInt(u64, frame[24..32], context.inode, .little);
    try sendBytes(deadline, channel, &frame);
    try sendBytes(deadline, channel, context.path);
}

pub fn receive(arena: std.mem.Allocator, io: std.Io, channel: fd_t, hop: Hop) !Context {
    if (comptime !available) return error.UntrustedScratch;
    if (channel < 3 or c.fcntl(channel, c.F.SETFD, @as(c_int, c.FD_CLOEXEC)) < 0) return error.UntrustedScratch;
    const peer = try authenticatedParent(channel);
    const deadline = Deadline.init(io);
    const descriptor = try receiveDescriptor(deadline, channel);
    errdefer closeFd(descriptor);
    var frame: [32]u8 = undefined;
    try receiveBytes(deadline, channel, &frame);
    if (!std.mem.eql(u8, frame[0..8], magic)) return error.UntrustedScratch;
    const length = std.mem.readInt(u32, frame[8..12], .little);
    const creator = std.mem.readInt(i32, frame[12..16], .little);
    const device = std.mem.readInt(u64, frame[16..24], .little);
    const inode = std.mem.readInt(u64, frame[24..32], .little);
    if (length == 0 or length > max_path or creator <= 1) return error.UntrustedScratch;
    switch (hop) {
        .worker => if (creator != peer) return error.UntrustedScratch,
        .nested => if (parentOf(arena, peer) != creator or !nativePid(creator)) return error.UntrustedScratch,
    }
    const path = try arena.alloc(u8, length);
    errdefer arena.free(path);
    try receiveBytes(deadline, channel, path);
    const actual = try verifyScope(arena, io, path, descriptor);
    // A nested hop must still name the live worker's parent after the
    // potentially slower path/descriptor verification, not merely before it.
    if (hop == .nested and (parentOf(arena, peer) != creator or !nativePid(creator)))
        return error.UntrustedScratch;
    if (device != actual.device or inode != actual.inode or c.getppid() != peer or !nativePid(peer))
        return error.UntrustedScratch;
    return .{ .path = path, .fd = descriptor, .creator = creator, .device = device, .inode = inode };
}

pub fn socketPair() ![2]fd_t {
    if (comptime !available) return error.SkipZigTest;
    var pair: [2]fd_t = undefined;
    if (c.socketpair(c.AF.UNIX, c.SOCK.STREAM | c.SOCK.CLOEXEC, 0, &pair) != 0) return error.ScratchChannel;
    return pair;
}

/// A prequeued, exact-native direct nested launch. Both parent endpoints
/// and the pinned executable remain CLOEXEC and caller-owned; close every
/// one as soon as Child.spawn returns, including on launch refusal.
pub const NestedLaunch = struct {
    argv: []const []const u8,
    pair: [2]fd_t,
    executable_fd: fd_t,

    pub fn prepare(arena: std.mem.Allocator, io: std.Io, executable: [:0]const u8, argv: []const []const u8, context: Context) !?NestedLaunch {
        if (comptime !available) return null;
        if (argv.len < 2 or !@import("xsht_test_options.zig").coverageInvocation(argv[1..])) return null;
        const executable_fd = openSameNativeExecutable(executable) orelse return null;
        errdefer closeFd(executable_fd);
        if (!context.current(arena, io)) return error.UntrustedScratch;
        const pair = try socketPair();
        errdefer {
            closeFd(pair[0]);
            closeFd(pair[1]);
        }
        try send(io, pair[0], context);
        const launch_argv = try arena.alloc([]const u8, argv.len + 2);
        launch_argv[0] = argv[0];
        launch_argv[1] = nested_flag;
        launch_argv[2] = try std.fmt.allocPrint(arena, "{d}", .{pair[1]});
        @memcpy(launch_argv[3..], argv[1..]);
        return .{ .argv = launch_argv, .pair = pair, .executable_fd = executable_fd };
    }

    pub fn close(self: NestedLaunch) void {
        closeFd(self.pair[0]);
        closeFd(self.pair[1]);
        closeFd(self.executable_fd);
    }
};

test "proc status streaming admission rejects incomplete and over-limit input" {
    if (comptime !available) return error.SkipZigTest;
    const testing = std.testing;
    // The native self-status is a size-zero procfs file, not an empty file.
    try testing.expectEqual(@as(?pid_t, c.getppid()), parentOf(testing.allocator, c.getpid()));
    try testing.expectEqual(@as(?pid_t, 42), parseParentStatus("Name:\tworker\nPPid:\t42\nState:\tS\n"));
    try testing.expectEqual(@as(?pid_t, 0), parseParentStatus("PPid:\t0\n"));
    for ([_][]const u8{
        "",
        "Name:\tworker\n",
        "PPid: 42",
        "PPid: 42\nState: S",
        "PPid: 42\nPPid: 42\n",
        "PPid: 42\nPPid: 43\n",
        "PPid : 42\n",
        "PPid:\n",
        "PPid: -1\n",
        "PPid: +1\n",
        "PPid: 0x2a\n",
        "PPid: 42x\n",
        "PPid: 42 43\n",
        "PPid: 9999999999999999999999\n",
        "PPid: 42\nName: a\x00b\n",
    }) |bad| try testing.expectEqual(@as(?pid_t, null), parseParentStatus(bad));
    try testing.expectEqual(@as(?pid_t, null), readParentStatus(testing.allocator, -1));

    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const text = try testing.allocator.alloc(u8, max_proc_status + 1);
    defer testing.allocator.free(text);
    @memset(text, 'x');
    @memcpy(text[0..8], "PPid:\t7\n");
    text[max_proc_status - 1] = '\n';
    text[max_proc_status] = '\n';
    for ([_]usize{ max_proc_status, max_proc_status + 1 }) |length| {
        try tmp.dir.writeFile(testing.io, .{ .sub_path = "status", .data = text[0..length] });
        const file = try tmp.dir.openFile(testing.io, "status", .{});
        defer file.close(testing.io);
        try testing.expectEqual(if (length == max_proc_status) @as(?pid_t, 7) else null, readParentStatus(testing.allocator, file.handle));
    }
}

test "pre-fork peer credentials bind real worker and nested scope transfers" {
    if (comptime !available) return error.SkipZigTest;
    const testing = std.testing;
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const name = "xsh-run-0123456789abcdef0123456789abcdef";
    try tmp.dir.createDir(testing.io, name, .fromMode(0o700));
    const path = try tmp.dir.realPathFileAlloc(testing.io, name, testing.allocator);
    defer testing.allocator.free(path);
    const scope = try rootfs.Root.open(path);
    defer scope.close();
    const id = metadata(scope.fd).?;
    const context = try Context.fromOwned(testing.allocator, testing.io, path, scope.fd, id.device, id.inode);
    const pair = try socketPair();
    defer closeFd(pair[0]);
    // A socketpair's creator is this process, not its actual parent. A
    // command line naming this ordinary endpoint does not authenticate.
    try testing.expectError(error.UntrustedScratch, authenticatedParent(pair[1]));
    const pid = c.fork();
    if (pid < 0) {
        closeFd(pair[1]);
        return error.ScratchChannel;
    }
    if (pid == 0) {
        closeFd(pair[0]);
        var threaded = std.Io.Threaded.init(std.heap.page_allocator, .{});
        const io = threaded.io();
        var memory: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        const arena = memory.allocator();
        const worker = receive(arena, io, pair[1], .worker) catch c._exit(10);
        closeFd(pair[1]);
        if (!std.mem.eql(u8, worker.path, path) or !isCloexec(worker.fd) or worker.creator != context.creator)
            c._exit(11);
        const nested_pair = socketPair() catch c._exit(12);
        const nested_pid = c.fork();
        if (nested_pid < 0) c._exit(13);
        if (nested_pid == 0) {
            closeFd(nested_pair[0]);
            var nested_threaded = std.Io.Threaded.init(std.heap.page_allocator, .{});
            var nested_memory: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
            const nested = receive(nested_memory.allocator(), nested_threaded.io(), nested_pair[1], .nested) catch c._exit(14);
            closeFd(nested_pair[1]);
            if (nested.creator != context.creator or nested.device != id.device or nested.inode != id.inode or !isCloexec(nested.fd))
                c._exit(15);
            if (nested.descendant(path) != null or nested.descendant("/") == null) c._exit(16);
            nested.close();
            c._exit(0);
        }
        closeFd(nested_pair[1]);
        send(io, nested_pair[0], worker) catch {
            closeFd(nested_pair[0]);
            var ignored: c_int = 0;
            _ = c.waitpid(nested_pid, &ignored, 0);
            c._exit(17);
        };
        closeFd(nested_pair[0]);
        var nested_status: c_int = 0;
        if (c.waitpid(nested_pid, &nested_status, 0) != nested_pid or nested_status != 0) c._exit(18);
        worker.close();
        c._exit(0);
    }
    closeFd(pair[1]);
    var result: c_int = 0;
    // Always reap the owned child, even if a failed send causes rejection.
    const sent = send(testing.io, pair[0], context);
    try testing.expectEqual(pid, c.waitpid(pid, &result, 0));
    try sent;
    try testing.expectEqual(@as(c_int, 0), result);
}

fn openFdCount(io: std.Io) !usize {
    const directory = try std.Io.Dir.cwd().openDir(io, "/proc/self/fd", .{ .iterate = true });
    defer directory.close(io);
    var iterator = directory.iterate();
    var count: usize = 0;
    while (try iterator.next(io)) |_| count += 1;
    return count;
}

test "native executable pin rejects replacement and nonnative child" {
    if (comptime !available) return error.SkipZigTest;
    const testing = std.testing;
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try tmp.dir.symLink(testing.io, "/proc/self/exe", "runner", .{});
    const path = try tmp.dir.realPathFileAlloc(testing.io, ".", testing.allocator);
    defer testing.allocator.free(path);
    const entry = try std.fmt.allocPrintSentinel(testing.allocator, "{s}/runner", .{path}, 0);
    defer testing.allocator.free(entry);
    const pinned = openSameNativeExecutable(entry) orelse return error.UntrustedScratch;
    defer closeFd(pinned);
    const held = metadata(pinned).?;
    try testing.expect(isCloexec(pinned));
    try tmp.dir.deleteFile(testing.io, "runner");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "runner", .data = "different inode" });
    try testing.expect(openSameNativeExecutable(entry) == null);
    try testing.expect(held.same(metadata(pinned).?));
    try testing.expect(!held.same(procExecutable(entry).?));
}

test "descriptor transfer rejects forged path identity and extra rights" {
    if (comptime !available) return error.SkipZigTest;
    const testing = std.testing;
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const name = "xsh-run-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
    try tmp.dir.createDir(testing.io, name, .fromMode(0o700));
    const path = try tmp.dir.realPathFileAlloc(testing.io, name, testing.allocator);
    defer testing.allocator.free(path);
    const scope = try rootfs.Root.open(path);
    defer scope.close();
    const id = metadata(scope.fd).?;
    try testing.expectError(error.UntrustedScratch, Context.fromOwned(testing.allocator, testing.io, path, scope.fd, id.device, id.inode + 1));
    const context = try Context.fromOwned(testing.allocator, testing.io, path, scope.fd, id.device, id.inode);
    // No transport is prepared for nonnative programs, a literal option
    // value, or ordinary test runs that lack a coverage request.
    try testing.expect((try NestedLaunch.prepare(testing.allocator, testing.io, "/bin/sh", &.{ "sh", "test", "--cov" }, context)) == null);
    try testing.expect((try NestedLaunch.prepare(testing.allocator, testing.io, "/proc/self/exe", &.{ "xsht", "test", "--events-jsonl", "--cov" }, context)) == null);
    try testing.expect((try NestedLaunch.prepare(testing.allocator, testing.io, "/proc/self/exe", &.{ "xsht", "test", "filter" }, context)) == null);
    const pair = try socketPair();
    defer closeFd(pair[0]);
    defer closeFd(pair[1]);
    // Two real rights are sent. Reject the control and close both received
    // copies; the original owner handle remains valid.
    var ancillary: [cmsg_header + 2 * @sizeOf(fd_t)]u8 align(@alignOf(linux.cmsghdr)) = @splat(0);
    const header: *linux.cmsghdr = @ptrCast(&ancillary);
    header.* = .{ .len = ancillary.len, .level = @intCast(c.SOL.SOCKET), .type = 1 };
    @memcpy(ancillary[cmsg_header..][0..@sizeOf(fd_t)], std.mem.asBytes(&scope.fd));
    @memcpy(ancillary[cmsg_header + @sizeOf(fd_t) ..][0..@sizeOf(fd_t)], std.mem.asBytes(&scope.fd));
    const marker = [_]u8{0xa7};
    const iov = [_]std.posix.iovec_const{.{ .base = &marker, .len = 1 }};
    const msg: linux.msghdr_const = .{ .name = null, .namelen = 0, .iov = &iov, .iovlen = 1, .control = &ancillary, .controllen = ancillary.len, .flags = 0 };
    const before = try openFdCount(testing.io);
    try testing.expectEqual(@as(usize, 1), linux.sendmsg(pair[0], &msg, linux.MSG.NOSIGNAL));
    try testing.expectError(error.UntrustedScratch, receiveDescriptor(Deadline.init(testing.io), pair[1]));
    try testing.expectEqual(before, try openFdCount(testing.io));
    try testing.expect(metadata(scope.fd) != null);
}
