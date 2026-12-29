const std = @import("std");

const process = @import("process");
const testing = std.testing;
const c = std.c;
const posix = std.posix;

test "post-fork setup allocates nothing and takes no lock" {
    const io = testing.io;
    inline for (@typeInfo(process.post_fork.Setup).@"struct".field_names) |name| {
        const Field = @FieldType(process.post_fork.Setup, name);
        try testing.expect(Field != std.mem.Allocator);
        try testing.expect(Field != std.Io.Mutex);
        try testing.expect(Field != *std.Io.Mutex);
    }
    const signature = @typeInfo(@TypeOf(process.post_fork.verify)).@"fn";
    try testing.expectEqual(@as(usize, 1), signature.param_types.len);
    try testing.expect(signature.param_types[0].? == *const process.post_fork.Setup);

    const argv = [_:null]?[*:0]const u8{ "/bin/true", null };
    const envp = [_:null]?[*:0]const u8{null};
    const candidates: [0][*:0]const u8 = .{};
    const null_file = try std.Io.Dir.cwd().openFile(io, "/dev/null", .{ .mode = .read_write });
    defer null_file.close(io);

    var ends: [2]posix.fd_t = undefined;
    try testing.expectEqual(@as(c_int, 0), c.pipe(&ends));
    defer {
        _ = c.close(ends[0]);
        _ = c.close(ends[1]);
    }

    const setup = process.post_fork.Setup{
        .argv = @ptrCast(&argv),
        .envp = @ptrCast(&envp),
        .candidates = &candidates,
        .cwd = null,
        .report_fd = ends[1],
        .child_fds = .{ null_file.handle, null_file.handle, null_file.handle },
        .close_fds = &.{},
        .process_group = null,
        .join_process_group = false,
        .new_session = false,
        .controlling_tty = null,
        .foreground_tty = null,
        .groups = &.{},
        .gid = null,
        .uid = null,
        .umask = null,
        .default_signals = &.{},
        .ignored_signals = &.{},
        .sigpipe_ignored = false,
        .signal_mask = posix.sigemptyset(),
    };

    var mutex: std.Io.Mutex = std.Io.Mutex.init;
    mutex.lockUncancelable(io);
    defer mutex.unlock(io);

    const pid = c.fork();
    try testing.expect(pid >= 0);
    if (pid == 0) {
        const failed = process.post_fork.verify(&setup);
        const byte: [1]u8 = .{if (failed == null) 0 else 1};
        _ = c.write(ends[1], &byte, 1);
        c._exit(0);
    }

    var byte: [1]u8 = undefined;
    const read = c.read(ends[0], &byte, 1);
    try testing.expectEqual(@as(isize, 1), read);
    try testing.expectEqual(@as(u8, 0), byte[0]);
    var raw: c_int = 0;
    try testing.expectEqual(pid, c.waitpid(pid, &raw, 0));
}

test "private and ordinary inherited descriptors clear only in the forked child" {
    if (comptime @import("builtin").os.tag != .linux) return error.SkipZigTest;
    var ordinary: [2]posix.fd_t = undefined;
    var private: [2]posix.fd_t = undefined;
    var report: [2]posix.fd_t = undefined;
    try testing.expectEqual(posix.E.SUCCESS, process.descriptors.pipe(&ordinary));
    defer for (ordinary) |fd| {
        _ = c.close(fd);
    };
    try testing.expectEqual(posix.E.SUCCESS, process.descriptors.socketPair(c.AF.UNIX, c.SOCK.STREAM, 0, &private));
    defer for (private) |fd| {
        _ = c.close(fd);
    };
    try testing.expectEqual(posix.E.SUCCESS, process.descriptors.pipe(&report));
    defer for (report) |fd| {
        _ = c.close(fd);
    };
    const argv = [_:null]?[*:0]const u8{ "/bin/true", null };
    const envp = [_:null]?[*:0]const u8{null};
    const setup: process.post_fork.Setup = .{
        .argv = @ptrCast(&argv),
        .envp = @ptrCast(&envp),
        .candidates = &.{},
        .cwd = null,
        .report_fd = report[1],
        .child_fds = .{ -1, -1, -1 },
        .close_fds = &.{},
        .inherited_fd = ordinary[0],
        .private_inherited_fd = private[1],
        .process_group = null,
        .join_process_group = false,
        .new_session = false,
        .controlling_tty = null,
        .foreground_tty = null,
        .groups = &.{},
        .gid = null,
        .uid = null,
        .umask = null,
        .default_signals = &.{},
        .ignored_signals = &.{},
        .sigpipe_ignored = false,
        .signal_mask = posix.sigemptyset(),
    };
    const pid = c.fork();
    try testing.expect(pid >= 0);
    if (pid == 0) {
        const failed = process.post_fork.verify(&setup);
        const ordinary_flags = c.fcntl(ordinary[0], c.F.GETFD);
        const private_flags = c.fcntl(private[1], c.F.GETFD);
        const other_flags = c.fcntl(private[0], c.F.GETFD);
        const ok = failed == null and ordinary_flags >= 0 and private_flags >= 0 and other_flags >= 0 and
            ordinary_flags & c.FD_CLOEXEC == 0 and private_flags & c.FD_CLOEXEC == 0 and other_flags & c.FD_CLOEXEC != 0;
        c._exit(if (ok) 0 else 1);
    }
    var status: c_int = 0;
    try testing.expectEqual(pid, c.waitpid(pid, &status, 0));
    try testing.expectEqual(@as(c_int, 0), status);
    for ([_]posix.fd_t{ ordinary[0], ordinary[1], private[0], private[1] }) |fd| {
        const flags = c.fcntl(fd, c.F.GETFD);
        try testing.expect(flags >= 0 and flags & c.FD_CLOEXEC != 0);
    }
}
