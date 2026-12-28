const std = @import("std");
const sys = @import("sys");
const testing = std.testing;

test "netlink constants match the generic 64-bit ABI" {
    try testing.expectEqual(@as(i64, 2), sys.linux.net_constants.value("AF_INET").?);
    try testing.expectEqual(@as(i64, 16), sys.linux.net_constants.value("AF_NETLINK").?);
    try testing.expectEqual(@as(i64, 524288), sys.linux.net_constants.value("SOCK_CLOEXEC").?);
    try testing.expectEqual(@as(i64, 768), sys.linux.net_constants.value("NLM_F_DUMP").?);
    try testing.expectEqual(@as(i64, 40), sys.linux.net_constants.value("IFREQ_SIZE").?);
    try testing.expectEqual(@as(i64, 35142), sys.linux.net_constants.value("SIOCETHTOOL").?);
    try testing.expect(sys.linux.net_constants.value("NLM_F_DUMP").? ==
        (sys.linux.net_constants.value("NLM_F_ROOT").? | sys.linux.net_constants.value("NLM_F_MATCH").?));
}

test "netlink headers and attributes round trip with alignment" {
    var frame: [24]u8 = @splat(0);
    try sys.linux.netlink.encodeHeader(&frame, 20, 1536, 1, 4242, 8);
    const decoded = try sys.linux.netlink.decodeHeader(&frame);
    try testing.expectEqual(@as(usize, 24), decoded.len);
    try testing.expectEqual(@as(u16, 20), decoded.kind);
    try testing.expectEqual(@as(u16, 1536), decoded.flags);
    try testing.expectEqual(@as(u32, 1), decoded.seq);
    try testing.expectEqual(@as(u32, 4242), decoded.port);

    var attribute_bytes: [12]u8 = undefined;
    const used = try sys.linux.netlink.encodeAttribute(&attribute_bytes, 3, "lo");
    try testing.expectEqual(@as(usize, 8), used);
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const attributes = try sys.linux.netlink.decodeAttributes(alloc, attribute_bytes[0..used], 8);
    try testing.expectEqual(@as(usize, 1), attributes.len);
    try testing.expectEqual(@as(u16, 3), attributes[0].kind);
    try testing.expectEqualStrings("lo", attributes[0].data);
}

test "netlink rejects truncated and inconsistent wire data" {
    const short: [12]u8 = @splat(0);
    try testing.expectError(error.TruncatedHeader, sys.linux.netlink.decodeHeader(&short));
    var header: [16]u8 = undefined;
    try sys.linux.netlink.encodeHeader(&header, 20, 0, 1, 2, 8);
    try testing.expectError(error.InvalidLength, sys.linux.netlink.decodeHeader(&header));
    const bad_attribute = [_]u8{ 2, 0, 1, 0 };
    try testing.expectError(error.InvalidLength, sys.linux.netlink.decodeAttributes(testing.allocator, &bad_attribute, 8));
}

test "netlink acknowledgment carries the assigned numbers and rejects mismatch" {
    const datagram = try sys.linux.netlink.buildAcknowledgment(testing.allocator, 0, 20, 1, 4242);
    defer testing.allocator.free(datagram);
    const ack = try sys.linux.netlink.decodeAcknowledgment(datagram, 1, 4242, 20);
    try testing.expectEqual(@as(u16, 0), ack.errno);
    try testing.expectEqual(@as(u32, 1), ack.seq);
    try testing.expectEqual(@as(u32, 4242), ack.port);
    try testing.expectEqual(@as(u16, 20), ack.request_type);
    var overflow: [36]u8 = @splat(0);
    @memcpy(overflow[0..16], datagram[0..16]);
    std.mem.writeInt(i32, overflow[16..20], std.math.minInt(i32), .little);
    @memcpy(overflow[20..], datagram[20..]);
    try testing.expectError(error.MalformedAcknowledgment, sys.linux.netlink.decodeAcknowledgment(&overflow, 1, 4242, 20));
    try testing.expectError(error.SequenceMismatch, sys.linux.netlink.decodeAcknowledgment(datagram, 2, 4242, 20));
    try testing.expectError(error.PortMismatch, sys.linux.netlink.decodeAcknowledgment(datagram, 1, 7, 20));
    try testing.expectError(error.RequestTypeMismatch, sys.linux.netlink.decodeAcknowledgment(datagram, 1, 4242, 21));
}

test "resource limit names and infinity policy" {
    try testing.expectEqual(@as(u32, 5), sys.rlimit.number("nofile").?);
    try testing.expectEqual(@as(u32, 15), sys.rlimit.number("rttime").?);
    try testing.expectEqualStrings("cpu", sys.rlimit.nameOf(0).?);
    try testing.expectEqual(@as(?u64, null), sys.rlimit.finite(sys.rlimit.infinity));
    try testing.expectEqual(@as(?u64, 1024), sys.rlimit.finite(1024));
    const text = try sys.rlimit.formatLimit(testing.allocator, .{ .soft = null, .hard = 4096 });
    defer testing.allocator.free(text);
    try testing.expectEqualStrings("unlimited/4096", text);
}

test "scheduler policy names and ioprio packing" {
    try testing.expectEqual(@as(i32, 0), sys.sched.policyNumber("other").?);
    try testing.expectEqualStrings("deadline", sys.sched.policyName(6).?);
    const priority = try sys.sched.packIoPriority(2, 4);
    const unpacked = sys.sched.unpackIoPriority(priority);
    try testing.expectEqual(@as(usize, 2), unpacked.class);
    try testing.expectEqual(@as(u16, 4), unpacked.level);
    try testing.expectError(error.InvalidPriority, sys.sched.packIoPriority(4, 0));
    try testing.expectError(error.InvalidPriority, sys.sched.packIoPriority(1, 1 << 13));
    try testing.expectEqual(@as(i32, 0), sys.sched.priorityRange(1).?.min);
    const cpus = try sys.sched.maskCpus(testing.allocator, &.{ 0b1011, 0 });
    defer testing.allocator.free(cpus);
    try testing.expectEqualSlices(u32, &.{ 0, 1, 3 }, cpus);
}

test "IPC names and ids are validated before a handle is opened" {
    try sys.linux.ipc.validateName("/xsh");
    try testing.expectError(error.EmbeddedNul, sys.linux.ipc.validateName("/xsh\x00suffix"));
    try sys.linux.ipc.validateSycl(0, 0);
    try testing.expectError(error.OutOfRange, sys.linux.ipc.validateSycl(-1, 0));
    try testing.expectError(error.OutOfRange, sys.linux.ipc.validateSycl(0, 2147483648));
    try testing.expectEqual(@as(i32, 22), sys.linux.ipc.errno(error.EmbeddedNul));
}

test "cgroup cpu.max parses max and bounded quotas" {
    const unbounded = try sys.linux.cgroup.parseCpuMax("max 100000");
    try testing.expectEqual(@as(i64, std.math.maxInt(i64)), unbounded.quota);
    const bounded = try sys.linux.cgroup.parseCpuMax("50000 100000");
    try testing.expectEqual(@as(i64, 50), sys.linux.cgroup.cpuPercent(bounded.quota));
    try testing.expectError(error.MalformedCpuMax, sys.linux.cgroup.parseCpuMax("50000"));
    try testing.expectError(error.OutOfRange, sys.linux.cgroup.parseCpuMax("0 100000"));
    try testing.expectEqual(@as(i64, std.math.maxInt(i64)), sys.linux.cgroup.cpuPercent(unbounded.quota));
}

test "poll requests are bounded and have distinct descriptors" {
    const alloc = testing.allocator;
    var requests = [_]sys.unix.poll.Request{.{ .fd = 3, .events = &.{"readable"} }};
    const entries = try sys.unix.poll.validate(alloc, &requests);
    defer sys.unix.poll.free(alloc, entries);
    try testing.expectEqual(@as(i16, sys.unix.poll.readable), entries[0].events);
    requests[0].fd = -1;
    try testing.expectError(error.InvalidFd, sys.unix.poll.validate(alloc, &requests));
    requests[0].fd = 0;
    requests[0].events = &.{"unknown"};
    try testing.expectError(error.UnknownEvent, sys.unix.poll.validate(alloc, &requests));
    var duplicate = [_]sys.unix.poll.Request{
        .{ .fd = 5, .events = &.{} },
        .{ .fd = 5, .events = &.{} },
    };
    try testing.expectError(error.DuplicateFd, sys.unix.poll.validate(alloc, &duplicate));
}

test "daemon signal names and wait status classification" {
    try testing.expectEqual(@as(u8, 1), sys.unix.daemon.signalNumber("SIGHUP").?);
    try testing.expectEqualStrings("TERM", sys.unix.daemon.signalName("term").?);
    try testing.expectError(error.UncatchableSignal, sys.unix.daemon.setup(testing.allocator, &.{"KILL"}));
    try testing.expectError(error.DuplicateSignal, sys.unix.daemon.setup(testing.allocator, &.{ "HUP", "SIGHUP" }));
    try testing.expectEqual(@as(u8, @intFromEnum(std.posix.SIG.USR1)), sys.unix.daemon.signalNumber("USR1").?);
    try testing.expectError(error.UncatchableSignal, sys.unix.daemon.setup(testing.allocator, &.{"CHLD"}));
    const exited = sys.unix.daemon.statusFromWait(23 << 8);
    try testing.expectEqual(@as(i32, 23), sys.unix.daemon.statusCode(exited));
    const signaled = sys.unix.daemon.statusFromWait(15);
    try testing.expectEqual(@as(i32, 143), sys.unix.daemon.statusCode(signaled));
}

test "account records validate names and reject malformed lines" {
    const passwd = try sys.user.parsePasswd(testing.allocator,
        "root:x:0:0:root:/root:/bin/sh\ndaemon:x:1:1:daemon:/usr/sbin:/bin/sh\n");
    defer {
        for (passwd) |user| user.deinit(testing.allocator);
        testing.allocator.free(passwd);
    }
    try testing.expectEqualStrings("root", sys.user.nameForUid(passwd, 0).?);
    try testing.expectEqual(@as(u64, 1), sys.user.byName(passwd, "daemon").?.gid);
    try testing.expectError(error.InvalidName, sys.user.validateName("a:b"));
    try testing.expectError(error.InvalidId, sys.user.validateId(-1));

    const groups = try sys.group.parseGroups(testing.allocator, "root:x:0:\nwheel:x:10:alice,bob\n");
    defer {
        for (groups) |g| g.deinit(testing.allocator);
        testing.allocator.free(groups);
    }
    try testing.expectEqual(@as(usize, 2), sys.group.byName(groups, "wheel").?.members.len);
}

test "mount options follow XSH's operation priority" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var spec = try sys.linux.mount.parseOptions(alloc, &.{ "ro", "rbind", "private", "noatime", "x-systemd.requires=" });
    defer spec.deinit(alloc);
    try testing.expect(spec.bind);
    try testing.expect(spec.recursive);
    try testing.expect(spec.propagation != 0);
    try testing.expectEqual(@as(usize, 4096), sys.linux.mount.ms.bind);
    try testing.expectEqual(@as(usize, 1 << 18), sys.linux.mount.ms.private);
    try testing.expectEqual(@as(usize, 1), sys.linux.mount.ms.rdonly & spec.flags);
    try testing.expectEqual(@as(usize, 1), spec.data.items.len);

    const mounts = try sys.linux.mount.parseMounts(alloc,
        "/dev/sda1 / ext4 rw,relatime 0 0\nproc /proc proc rw 0 0\n", false);
    try testing.expectEqual(@as(usize, 2), mounts.len);
    try testing.expectEqualStrings("/dev/sda1", mounts[0].source);
}

test "module metadata and names" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const fields = try sys.linux.module.parseInfo(arena.allocator(), "name=nf_tables\nversion=1.2\npadding\n");
    try testing.expectEqualStrings("nf_tables", sys.linux.module.lookup(fields, "name").?);
    try testing.expectEqual(@as(usize, 2), fields.len);
    try testing.expect(!sys.linux.module.isModuleName("bad/name"));
}

test "device ifreq and signature offsets" {
    var frame = try sys.linux.device.Ifreq.init("eth0");
    try testing.expectEqualStrings("eth0", frame.name());
    frame.setInt(1500);
    try testing.expectEqual(@as(i32, 1500), frame.int());
    try testing.expectError(error.InvalidInterfaceName, sys.linux.device.Ifreq.init(""));
    var bytes: [1024]u8 = @splat(0);
    bytes[510] = 0x55;
    bytes[511] = 0xaa;
    try testing.expectEqual(sys.linux.device.Signature.mbr, sys.linux.device.detectSignature(&bytes));
    @memcpy(bytes[512..520], "EFI PART");
    try testing.expectEqual(sys.linux.device.Signature.gpt, sys.linux.device.detectSignature(&bytes));
}

test "confinement plans admit only declared absolute paths" {
    try sys.confinement.validate(.{ .read = &.{"/bin"}, .write = &.{"/tmp"}, .tcp = false });
    try testing.expectError(error.RelativePath, sys.confinement.validate(.{ .read = &.{"bin"}, .write = &.{} }));
    try testing.expectError(error.DuplicatePath, sys.confinement.validate(.{ .read = &.{"/bin"}, .write = &.{"/bin"} }));
    const spec = sys.confinement.ruleset(.{ .read = &.{"/bin"}, .write = &.{"/tmp"}, .tcp = true });
    try testing.expectEqual(@as(u64, 0), spec.handled_access_net);
    try testing.expectEqual(@as(u64, 3), sys.confinement.ruleset(.{ .read = &.{}, .write = &.{} }).handled_access_net);
    try testing.expectEqual(@as(u64, 0xffff), spec.handled_access_fs);
    try testing.expectEqual(@as(u64, 3), spec.scoped);
}

test "account tables free the records before a bad line or a failed allocation" {
    try testing.expectError(error.MalformedRecord, sys.user.parsePasswd(testing.allocator, "root:x:0:0:root:/root:/bin/sh\nbad:x:-:0:::\n"));
    try testing.expectError(error.MalformedRecord, sys.group.parseGroups(testing.allocator, "root:x:0:\nbad:x:-:alice\n"));
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn run(alloc: std.mem.Allocator) !void {
            const users = try sys.user.parsePasswd(alloc, "root:x:0:0:root:/root:/bin/sh\na:x:1:1:b:/c:/d\n");
            for (users) |user| user.deinit(alloc);
            alloc.free(users);
            const groups = try sys.group.parseGroups(alloc, "root:x:0:\nwheel:x:10:alice,bob\n");
            for (groups) |group| group.deinit(alloc);
            alloc.free(groups);
        }
    }.run, .{});
}

test "the host's accounts, groups and namespaces leave nothing behind" {
    if (@import("builtin").os.tag != .linux) return;
    if (sys.user.current(testing.allocator, testing.io)) |user| {
        defer user.deinit(testing.allocator);
        try testing.expectEqual(@as(u64, std.os.linux.getuid()), user.uid);
    } else |err| if (err != error.NotFound) return err;
    const ids = try sys.group.supplementary(testing.allocator);
    testing.allocator.free(ids);
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn run(alloc: std.mem.Allocator) !void {
            const entries = try sys.linux.namespace.list(alloc, testing.io, "/proc", std.os.linux.getpid());
            for (entries) |entry| alloc.free(entry.kind);
            alloc.free(entries);
        }
    }.run, .{});
}
