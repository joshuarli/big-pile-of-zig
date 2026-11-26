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
        .previous_mask = posix.sigemptyset(),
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
