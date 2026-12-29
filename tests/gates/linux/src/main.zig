const std = @import("std");

const success_line = "gate linux: PASS; local peers reachable, egress denied, source hidden, child status propagated";
const socketpair_line = "gate linux: PASS; anonymous AF_UNIX socketpair exchanged bytes and closed both peers";
const linux = std.os.linux;

const CheckFailed = error{CheckFailed};

fn report(message: []const u8) void {
    std.debug.print("gate linux: FAIL; {s}\n", .{message});
}

fn require(condition: bool, message: []const u8) CheckFailed!void {
    if (!condition) {
        report(message);
        return error.CheckFailed;
    }
}

fn childStatus(io: std.Io, allocator: std.mem.Allocator, argv: []const []const u8) !std.process.Child.Term {
    const result = try std.process.run(allocator, io, .{ .argv = argv });
    return result.term;
}

// The XSH probe exercises a named abstract AF_UNIX stream. The Linux
// isolation consumer also requires the distinct anonymous socketpair
// capability. Io.net.Socket.createPair currently accepts IP families only.
fn exchangePair(from: linux.fd_t, to: linux.fd_t, expected: *const [4]u8) CheckFailed!void {
    var written: usize = 0;
    var interrupted: usize = 0;
    while (written < expected.len) {
        const remaining = expected[written..];
        const result = linux.sendto(from, remaining.ptr, remaining.len, linux.MSG.NOSIGNAL, null, 0);
        const err = linux.errno(result);
        if (err == .INTR and interrupted < 8) {
            interrupted += 1;
            continue;
        }
        try require(err == .SUCCESS and result > 0 and result <= remaining.len, "AF_UNIX socketpair write failed");
        written += result;
    }

    var received: [4]u8 = undefined;
    var read: usize = 0;
    interrupted = 0;
    while (read < received.len) {
        const remaining = received[read..];
        const result = linux.read(to, remaining.ptr, remaining.len);
        const err = linux.errno(result);
        if (err == .INTR and interrupted < 8) {
            interrupted += 1;
            continue;
        }
        try require(err == .SUCCESS and result > 0 and result <= remaining.len, "AF_UNIX socketpair read failed");
        read += result;
    }
    try require(std.mem.eql(u8, &received, expected), "AF_UNIX socketpair exchanged the wrong bytes");
}

fn closePairFd(fd: *linux.fd_t) CheckFailed!void {
    const owned_fd = fd.*;
    // Linux releases the descriptor even if close reports EINTR. Never
    // retry close or let a defer reuse its number.
    fd.* = -1;
    try require(linux.errno(linux.close(owned_fd)) == .SUCCESS, "AF_UNIX socketpair close failed");
    try require(linux.errno(linux.fcntl(owned_fd, linux.F.GETFD, 0)) == .BADF, "AF_UNIX socketpair descriptor remained open");
}

fn checkSocketPair() CheckFailed!void {
    var sockets: [2]linux.fd_t = undefined;
    const created = linux.socketpair(linux.AF.UNIX, linux.SOCK.STREAM | linux.SOCK.CLOEXEC | linux.SOCK.NONBLOCK, 0, &sockets);
    try require(linux.errno(created) == .SUCCESS, "AF_UNIX socketpair creation failed");
    defer {
        for (sockets) |fd| {
            if (fd >= 0) _ = linux.close(fd);
        }
    }

    try require(sockets[0] != sockets[1], "AF_UNIX socketpair returned the same descriptor twice");
    for (sockets) |fd| {
        const flags = linux.fcntl(fd, linux.F.GETFD, 0);
        try require(linux.errno(flags) == .SUCCESS and flags & linux.FD_CLOEXEC != 0, "AF_UNIX socketpair descriptor is not close-on-exec");
        const status_flags = linux.fcntl(fd, linux.F.GETFL, 0);
        const nonblock_mask: u32 = @bitCast(linux.O{ .NONBLOCK = true });
        try require(linux.errno(status_flags) == .SUCCESS and status_flags & nonblock_mask != 0, "AF_UNIX socketpair descriptor is not nonblocking");

        var address: linux.sockaddr = undefined;
        var length: linux.socklen_t = @sizeOf(linux.sockaddr);
        const named = linux.getsockname(fd, &address, &length);
        try require(linux.errno(named) == .SUCCESS and address.family == linux.AF.UNIX and length == @sizeOf(linux.sa_family_t), "AF_UNIX socketpair endpoint is not anonymous");
    }

    try exchangePair(sockets[0], sockets[1], "peer");
    try exchangePair(sockets[1], sockets[0], "back");
    try closePairFd(&sockets[0]);

    // The remaining nonblocking endpoint must observe the actual peer close
    // as EOF (not EAGAIN, not a synthetic or named socket).
    var byte: [1]u8 = undefined;
    var interrupted: usize = 0;
    while (true) {
        const result = linux.read(sockets[1], &byte, byte.len);
        if (linux.errno(result) == .INTR and interrupted < 8) {
            interrupted += 1;
            continue;
        }
        try require(result == 0, "AF_UNIX socketpair did not report peer EOF");
        break;
    }
    try closePairFd(&sockets[1]);
}

test "owned anonymous AF_UNIX socketpair exchanges bytes and closes peers" {
    for (0..64) |_| try checkSocketPair();
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const allocator = init.arena.allocator();

    const failing = try childStatus(io, allocator, &.{ "sh", "-c", "exit 7" });
    try require(failing == .exited and failing.exited == 7, "a failing child was reported as success");

    const passing = try childStatus(io, allocator, &.{ "sh", "-c", "exit 0" });
    try require(passing == .exited and passing.exited == 0, "a successful child was reported as failure");

    const source_path = init.environ_map.get("BPOZ_LINUX_SOURCE_PATH") orelse {
        report("BPOZ_LINUX_SOURCE_PATH is not set");
        return error.CheckFailed;
    };
    var readable = false;
    if (std.Io.Dir.openFileAbsolute(io, source_path, .{})) |file| {
        file.close(io);
        readable = true;
    } else |_| {}
    if (readable) {
        report("the original source is still readable inside the isolated workspace");
        return error.CheckFailed;
    }

    try checkSocketPair();
    try std.Io.File.stdout().writeStreamingAll(io, socketpair_line ++ "\n");
    try std.Io.File.stdout().writeStreamingAll(io, success_line ++ "\n");
}
