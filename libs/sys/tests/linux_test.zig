//! Linux-side decoding with recorded proc-style fixtures. Every test here is
//! host-independent; privileged live calls live in `privileged_test.zig`.
const std = @import("std");
const sys = @import("sys");
const testing = std.testing;

const stat_text =
    "cpu 100 2 30 400 5 6 7 8 9 10\n" ++
    "ctxt 900\nprocesses 40\nprocs_running 2\nprocs_blocked 1\n" ++
    "intr 777 1 2\nbtime 100\n";
const uptime_text = "123.45 67.89\n";
const vmstat_text = "pgpgin 11\npgpgout 12\npswpin 13\npswpout 14\n";
const meminfo_text =
    "MemTotal: 1024 kB\nMemFree: 100 kB\nMemAvailable: 800 kB\n" ++
    "Buffers: 20 kB\nCached: 30 kB\nShmem: 40 kB\nSReclaimable: 50 kB\n" ++
    "SwapTotal: 64 kB\nSwapFree: 60 kB\n";
const diskstats_text = "8 0 sda 1 2 3 4 5 6 7 8 9 10 11 12 13\n8 1 sda1 20 21 22 23 24 25 26 27 28 29 30\n";
const process_stat = "123 (worker ) with spaces) S 1 42 43 34821 0 0 0 0 0 0 17 19 0 0 20 -3 4 0 1250 65536 7 0 0 0 0 0 0 0 0 0 0 0 0 0 0 3\n";
const process_cmdline = "worker\x00argument\x00";

fn realPath(alloc: std.mem.Allocator, tmp: *std.testing.TmpDir) ![]u8 {
    const rel = try std.fs.path.join(alloc, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer alloc.free(rel);
    const resolved = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, rel, alloc);
    defer alloc.free(resolved);
    return alloc.dupe(u8, resolved);
}

fn writeFixture(tmp: *std.testing.TmpDir) !void {
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "stat", .data = stat_text });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "uptime", .data = uptime_text });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "vmstat", .data = vmstat_text });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "meminfo", .data = meminfo_text });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "diskstats", .data = diskstats_text });
    try tmp.dir.createDirPath(testing.io, "123");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "123/stat", .data = process_stat });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "123/cmdline", .data = process_cmdline });
}

test "sampling decodes a proc fixture including process and disk counters" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try writeFixture(&tmp);
    const root = try realPath(alloc, &tmp);
    const sample = try sys.linux.sampling.sample(alloc, testing.io, root, .{
        .ticks_per_second = 100,
        .page_size = 4096,
        .sampled_at_ms = 0,
    });
    try testing.expectEqual(@as(i64, 123450), sample.uptime_ms);
    try testing.expectEqual(@as(i64, 100), sample.cpu.user);
    try testing.expectEqual(@as(i64, 400), sample.cpu.idle);
    try testing.expectEqual(@as(i64, 5), sample.cpu.iowait);
    try testing.expectEqual(@as(i64, 8), sample.cpu.steal);
    try testing.expectEqual(@as(i64, 900), sample.context_switches);
    try testing.expectEqual(@as(i64, 777), sample.interrupts);
    try testing.expectEqual(@as(i64, 1048576), sample.memory.total);
    try testing.expectEqual(@as(i64, 40960), sample.memory.shared);
    try testing.expectEqual(@as(i64, 51200), sample.memory.sreclaimable);
    try testing.expectEqual(@as(usize, 2), sample.disks.len);
    try testing.expectEqualStrings("sda", sample.disks[0].name);
    try testing.expectEqual(@as(i64, 3), sample.disks[0].sectors_read);
    try testing.expectEqual(@as(usize, 1), sample.processes.len);
    const process = sample.processes[0];
    try testing.expectEqual(@as(i64, 123), process.pid);
    try testing.expectEqualStrings("worker ) with spaces", process.command);
    try testing.expectEqualStrings("worker argument", process.argv);
    try testing.expectEqual(@as(i64, 17), process.user_ticks);
    try testing.expectEqual(@as(i64, 19), process.system_ticks);
    try testing.expectEqual(@as(i64, 1250), process.start_ticks);
    try testing.expectEqual(@as(i64, 100000 + 12500), process.start_time_ms);
    try testing.expectEqual(@as(i64, 42), process.pgrp);
    try testing.expectEqual(@as(i64, 43), process.session);
    try testing.expectEqualStrings("pts/5", process.tty);
    try testing.expectEqual(@as(i64, -3), process.nice);
    try testing.expectEqual(@as(i64, 4), process.thread_count);
    try testing.expectEqual(@as(i64, 3), process.processor);
    try testing.expectEqual(@as(i64, 7 * 4096), process.rss_bytes);
    try testing.expectEqual(@as(i64, 65536), process.vsize_bytes);
}

test "sampling rejects missing and malformed required counters" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try writeFixture(&tmp);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "vmstat", .data = "pgpgin 11\npgpgout 12\npswpin 13\n" });
    const root = try realPath(alloc, &tmp);
    const options = sys.linux.sampling.Options{ .ticks_per_second = 100, .page_size = 4096 };
    try testing.expectError(error.MissingCounter, sys.linux.sampling.sample(alloc, testing.io, root, options));
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "vmstat", .data = vmstat_text });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "123/stat", .data = "123 (truncated) S 1\n" });
    try testing.expectError(error.MalformedProcessStat, sys.linux.sampling.sample(alloc, testing.io, root, options));
}

test "capability masks from /proc/status are ascending 64-bit numbers" {
    const text =
        "Name:\tsh\nCapInh:\t0000000000000000\nCapPrm:\t00000000a80425fb\n" ++
        "CapEff:\t00000000a80425fb\nCapBnd:\t00000000ffffffff\nCapAmb:\t0000000000000000\n";
    const status = try sys.linux.capabilities.parseStatus(text);
    try testing.expectEqual(@as(u64, 0), status.inheritable);
    try testing.expectEqual(@as(u64, 0xa80425fb), status.effective);
    try testing.expectEqual(@as(u64, 0xffffffff), status.bounding);
    try testing.expectError(error.InvalidCapability, sys.linux.capabilities.validateCapability(64));
    try testing.expectError(error.InvalidCapability, sys.linux.capabilities.validateCapability(-1));
    try testing.expectError(error.MalformedStatus, sys.linux.capabilities.parseStatus("CapEff: 1\n"));
}

test "namespace links and packed step failures decode exactly" {
    const parsed = try sys.linux.namespace.parseLink("mnt:[4026531840]");
    try testing.expectEqualStrings("mnt", parsed.kind);
    try testing.expectEqual(@as(u64, 4026531840), parsed.ns);
    try testing.expectError(error.UnknownNamespace, sys.linux.namespace.parseLink("bogus:[1]"));
    const failure = sys.linux.namespace.stepFailure(-(3 << 12) - 22);
    try testing.expectEqual(@as(i32, 3), failure.?.step);
    try testing.expectEqual(@as(i32, 22), failure.?.errno);
    try testing.expect(sys.linux.namespace.stepFailure(0) == null);
}

test "a stopped subreaper classifies exit and signal statuses" {
    const exited = sys.linux.pid1.statusFromWait(23 << 8, 991);
    try testing.expect(exited.exited);
    try testing.expectEqual(@as(u8, 23), exited.code);
    const signaled = sys.linux.pid1.statusFromWait(15, 992);
    try testing.expectEqual(@as(u8, 15), signaled.signal);
}

test "block discovery replays sorted sysfs devices and partition markers" {
    const alloc = testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(testing.io, "sys-block");
    try tmp.dir.createDirPath(testing.io, "devices/vda/queue");
    try tmp.dir.createDirPath(testing.io, "devices/vda/vda2");
    try tmp.dir.createDirPath(testing.io, "devices/vda/vda10");
    try tmp.dir.createDirPath(testing.io, "devices/vda/not-a-partition");
    try tmp.dir.createDirPath(testing.io, "devices/loop0/queue");
    try tmp.dir.createDirPath(testing.io, "devices/huge/queue");
    try tmp.dir.symLink(testing.io, "../devices/vda", "sys-block/vda", .{ .is_directory = true });
    try tmp.dir.symLink(testing.io, "../devices/missing", "sys-block/zbroken", .{ .is_directory = true });
    try tmp.dir.symLink(testing.io, "../devices/loop0", "sys-block/loop0", .{ .is_directory = true });
    try tmp.dir.symLink(testing.io, "../devices/huge", "sys-block/huge", .{ .is_directory = true });

    try tmp.dir.writeFile(testing.io, .{ .sub_path = "devices/vda/size", .data = "8\n" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "devices/vda/queue/logical_block_size", .data = "4096\n" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "devices/vda/removable", .data = "1\n" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "devices/vda/queue/rotational", .data = "0\n" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "devices/vda/vda2/partition", .data = "2\n" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "devices/vda/vda10/partition", .data = "10\n" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "devices/loop0/size", .data = "+7\n" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "devices/loop0/queue/logical_block_size", .data = "4_096\n" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "devices/loop0/queue/rotational", .data = "-1\n" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "devices/huge/size", .data = "9223372036854775807\n" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "devices/huge/queue/logical_block_size", .data = "4096\n" });

    const fixture = try realPath(alloc, &tmp);
    defer alloc.free(fixture);
    const root = try std.fs.path.join(alloc, &.{ fixture, "sys-block" });
    defer alloc.free(root);
    const devices = try sys.linux.block_discovery.discover(alloc, testing.io, root);
    defer sys.linux.block_discovery.freeDevices(alloc, devices);

    try testing.expectEqual(@as(usize, 4), devices.len);
    try testing.expectEqualStrings("huge", devices[0].name);
    try testing.expectEqual(@as(i64, std.math.maxInt(i64)), devices[0].size);
    try testing.expectEqualStrings("loop0", devices[1].name);
    try testing.expectEqual(@as(i64, 7), devices[1].sectors);
    try testing.expectEqual(@as(i64, 0), devices[1].sector_size);
    try testing.expectEqual(@as(i64, 0), devices[1].size);
    try testing.expect(devices[1].rotational);

    const device = devices[2];
    try testing.expectEqualStrings("vda", device.name);
    try testing.expectEqualStrings("/dev/vda", device.path);
    try testing.expectEqual(@as(i64, 8), device.sectors);
    try testing.expectEqual(@as(i64, 4096), device.sector_size);
    // Recorded XSH uses logical sector size for its reported byte count.
    try testing.expectEqual(@as(i64, 32768), device.size);
    try testing.expect(device.removable);
    try testing.expect(!device.rotational);
    try testing.expect(device.partitioned);
    try testing.expectEqual(@as(usize, 2), device.partitions.len);
    try testing.expectEqualStrings("/dev/vda10", device.partitions[0]);
    try testing.expectEqualStrings("/dev/vda2", device.partitions[1]);

    const broken = devices[3];
    try testing.expectEqualStrings("zbroken", broken.name);
    try testing.expectEqualStrings("/dev/zbroken", broken.path);
    try testing.expectEqual(@as(i64, 0), broken.sectors);
    try testing.expectEqual(@as(i64, 512), broken.sector_size);
    try testing.expectEqual(@as(i64, 0), broken.size);
    try testing.expect(!broken.removable);
    try testing.expect(!broken.rotational);
    try testing.expect(!broken.partitioned);
    try testing.expectEqual(@as(usize, 0), broken.partitions.len);
}

test "block discovery handles empty roots and reports a missing root" {
    const alloc = testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try realPath(alloc, &tmp);
    defer alloc.free(root);
    const devices = try sys.linux.block_discovery.discover(alloc, testing.io, root);
    defer sys.linux.block_discovery.freeDevices(alloc, devices);
    try testing.expectEqual(@as(usize, 0), devices.len);

    const missing = try std.fs.path.join(alloc, &.{ root, "missing" });
    defer alloc.free(missing);
    try testing.expectError(error.UnexpectedIo, sys.linux.block_discovery.discover(alloc, testing.io, missing));
}
