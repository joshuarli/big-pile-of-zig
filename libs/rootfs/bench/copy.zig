//! Data-path cost of `transfer.copyDataWith`: the default path (Linux
//! `copy_file_range`) against the forced buffered path, on one dense large
//! file and on many small files, in the current directory's filesystem.
//! Reports wall time and this process's CPU time from `getrusage`. The first
//! run of each shape is a buffered warm-up that absorbs writeback of the
//! freshly written sources.
const std = @import("std");
const rootfs = @import("rootfs");

const c = std.c;
const transfer = rootfs.transfer;

fn usage() c.rusage {
    var value: c.rusage = undefined;
    _ = c.getrusage(c.rusage.SELF, &value);
    return value;
}

fn micros(t: c.timeval) i64 {
    return @as(i64, t.sec) * std.time.us_per_s + t.usec;
}

const Shape = struct { name: []const u8, files: usize, bytes: usize };
const shapes = [_]Shape{
    .{ .name = "1x256MiB", .files = 1, .bytes = 256 << 20 },
    .{ .name = "2048x64KiB", .files = 2048, .bytes = 64 << 10 },
};

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const gpa = std.heap.smp_allocator;
    const cwd = std.Io.Dir.cwd();
    try cwd.deleteTree(io, "rootfs-copy-bench");
    try cwd.createDirPath(io, "rootfs-copy-bench");
    defer cwd.deleteTree(io, "rootfs-copy-bench") catch {};
    var dir = try cwd.openDir(io, "rootfs-copy-bench", .{});
    defer dir.close(io);

    const block = try gpa.alloc(u8, 1 << 20);
    defer gpa.free(block);
    var prng: std.Random.DefaultPrng = .init(0xc0ffee);
    prng.random().bytes(block);

    var stdout_buffer: [512]u8 = undefined;
    var stdout_writer = std.Io.File.stdout().writer(io, &stdout_buffer);
    const out = &stdout_writer.interface;
    try out.print("{s:<12} {s:<9} {s:>9} {s:>9} {s:>9} {s:>12}\n", .{ "shape", "path", "wall_ms", "user_ms", "sys_ms", "kernel_MiB" });

    var name_buffer: [64]u8 = undefined;
    for (shapes) |shape| {
        for (0..shape.files) |index| {
            const name = try std.fmt.bufPrint(&name_buffer, "{s}-src-{d}", .{ shape.name, index });
            var file = try dir.createFile(io, name, .{});
            defer file.close(io);
            var offset: usize = 0;
            while (offset < shape.bytes) : (offset += block.len) {
                const len = @min(block.len, shape.bytes - offset);
                try file.writePositionalAll(io, block[0..len], offset);
            }
        }
        for ([_]struct { label: []const u8, options: transfer.CopyOptions }{
            .{ .label = "warmup", .options = .{ .kernel_copy = null } },
            .{ .label = "default", .options = .{} },
            .{ .label = "buffered", .options = .{ .kernel_copy = null } },
            .{ .label = "default", .options = .{} },
            .{ .label = "buffered", .options = .{ .kernel_copy = null } },
            .{ .label = "default", .options = .{} },
            .{ .label = "buffered", .options = .{ .kernel_copy = null } },
        }) |run| {
            var cancel: transfer.Cancellation = .{};
            var scratch: [transfer.buffer_bytes]u8 = undefined;
            var kernel: u64 = 0;
            const before = usage();
            const started = std.Io.Clock.Timestamp.now(io, .awake).raw.nanoseconds;
            for (0..shape.files) |index| {
                const src_name = try std.fmt.bufPrint(&name_buffer, "{s}-src-{d}", .{ shape.name, index });
                var source = try dir.openFile(io, src_name, .{});
                defer source.close(io);
                var dst_buffer: [64]u8 = undefined;
                const dst_name = try std.fmt.bufPrint(&dst_buffer, "{s}-dst-{d}", .{ shape.name, index });
                var dest = try dir.createFile(io, dst_name, .{ .truncate = true });
                defer dest.close(io);
                const stats = try transfer.copyDataWith(gpa, io, source.handle, dest.handle, shape.bytes, &scratch, &cancel, run.options);
                if (stats.streamed_bytes + stats.hole_bytes != shape.bytes) return error.ShortCopy;
                kernel += stats.kernel_bytes;
            }
            const elapsed = std.Io.Clock.Timestamp.now(io, .awake).raw.nanoseconds - started;
            const after = usage();
            try out.print("{s:<12} {s:<9} {d:>9.1} {d:>9.1} {d:>9.1} {d:>12}\n", .{
                shape.name,
                run.label,
                @as(f64, @floatFromInt(elapsed)) / std.time.ns_per_ms,
                @as(f64, @floatFromInt(micros(after.utime) - micros(before.utime))) / 1000,
                @as(f64, @floatFromInt(micros(after.stime) - micros(before.stime))) / 1000,
                kernel >> 20,
            });
            try out.flush();
        }
    }
}
