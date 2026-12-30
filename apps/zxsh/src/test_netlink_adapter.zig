//! Only the local descriptor/file boundary of recorded Linux netlink tests.
//! Never opens a socket or reaches a network transport. All State methods
//! require its invocation-owned mutex to be held (except init/deinit).
const std = @import("std");
const builtin = @import("builtin");
const replay = @import("test_netlink_fake.zig");

const E = std.posix.E;
const linux = std.os.linux;
const AllocError = error{OutOfMemory};
const SnapshotError = AllocError;
pub const max_fixture = 64 * 1024 * 1024;

const Carrier = struct {
    identity: replay.Identity,
    // Keeps the inode alive even if the exposed descriptor is closed by
    // another operation. Its numeric value is never exposed in script data.
    pin: i32,
};

pub const State = struct {
    allocator: std.mem.Allocator,
    mutex: std.Io.Mutex = .init,
    registry: replay.Registry = .{},
    carriers: std.AutoHashMapUnmanaged(i32, Carrier) = .empty,

    pub fn init(allocator: std.mem.Allocator) State {
        return .{ .allocator = allocator };
    }

    pub const Access = union(enum) {
        unrelated,
        stale,
        private,
        recorded: *replay.Socket,
    };

    pub fn access(self: *State, fd: i32) Access {
        if (self.carriers.get(fd)) |carrier| {
            if (carrier.pin >= 0) {
                if (!matches(fd, carrier.identity) or !matches(carrier.pin, carrier.identity)) return .stale;
                const socket = self.registry.lookup(fd, carrier.identity) orelse return .stale;
                return .{ .recorded = socket };
            }
        }
        var items = self.carriers.valueIterator();
        while (items.next()) |carrier| {
            // A private pin may reuse an older normally closed exposed
            // descriptor. It wins over that tombstone, and even if an
            // out-of-band close replaced it, never falls through.
            if (carrier.pin == fd) return .private;
        }
        if (self.carriers.get(fd)) |carrier| {
            // A closed carrier's number is stale until the kernel
            // actually reuses it for a different, unrelated descriptor.
            if (std.c.fcntl(fd, std.c.F.GETFD) < 0 or matches(fd, carrier.identity)) return .stale;
        }
        return .unrelated;
    }

    /// Explicit descriptor replacement may reuse a normally closed number,
    /// but must not overwrite an active or out-of-band stale carrier/pin.
    pub fn blocksReplacement(self: *State, fd: i32) bool {
        if (self.carriers.get(fd)) |carrier| if (carrier.pin >= 0) return true;
        return self.access(fd) == .private;
    }

    pub const Open = union(enum) { fd: i32, errno: E };

    pub fn open(self: *State, protocol: u32, groups: u32) AllocError!Open {
        if (comptime builtin.os.tag != .linux) return .{ .errno = .NOSYS };
        const opened = linux.memfd_create("xsh-netlink-fake", linux.MFD.CLOEXEC);
        const code = linux.errno(opened);
        if (code != .SUCCESS) return .{ .errno = code };
        var fd: i32 = @intCast(opened);
        var committed = false;
        defer if (!committed) {
            _ = std.c.close(fd);
        };
        if (fd < 3) {
            const safe = std.c.fcntl(fd, std.c.F.DUPFD_CLOEXEC, @as(c_int, 3));
            if (safe < 0) return .{ .errno = std.posix.errno(safe) };
            _ = std.c.close(fd);
            fd = safe;
        }
        const identity = observe(fd) orelse return .{ .errno = .BADF };
        const pin = std.c.fcntl(fd, std.c.F.DUPFD_CLOEXEC, @as(c_int, 3));
        if (pin < 0) return .{ .errno = std.posix.errno(pin) };
        defer if (!committed) {
            _ = std.c.close(pin);
        };
        if (!matches(pin, identity)) return .{ .errno = .BADF };
        try self.carriers.ensureUnusedCapacity(self.allocator, 1);
        try self.registry.admit(self.allocator, fd, identity, protocol, groups);
        // Only after both allocations have succeeded may a recycled exposed
        // number replace its stale record. Never close that recycled fd.
        if (self.carriers.fetchRemove(fd)) |old| closeMatching(old.value.pin, old.value.identity);
        self.carriers.putAssumeCapacity(fd, .{ .identity = identity, .pin = pin });
        committed = true;
        return .{ .fd = fd };
    }

    /// A successful caller has already boxed the returned Unit before
    /// closing. Stale or private numbers must not reach a raw close path.
    pub fn close(self: *State, fd: i32) union(enum) { unrelated, refused, closed } {
        switch (self.access(fd)) {
            .unrelated => return .unrelated,
            .stale, .private => return .refused,
            .recorded => {},
        }
        const carrier = self.carriers.getPtr(fd).?;
        self.registry.forget(self.allocator, fd, carrier.identity);
        closeMatching(fd, carrier.identity);
        closeMatching(carrier.pin, carrier.identity);
        carrier.pin = -1; // retain an allocation-free closed-number tombstone
        return .closed;
    }

    /// All users have joined. Close only identities still belonging to us,
    /// and never an unrelated descriptor that recycled a raw number.
    pub fn deinit(self: *State) void {
        var items = self.carriers.iterator();
        while (items.next()) |item| {
            const carrier = item.value_ptr.*;
            if (carrier.pin >= 3 and matches(carrier.pin, carrier.identity)) {
                closeMatching(item.key_ptr.*, carrier.identity);
                closeMatching(carrier.pin, carrier.identity);
            }
        }
        self.registry.deinit(self.allocator);
        self.carriers.deinit(self.allocator);
    }
};

fn identityOf(stat: linux.Statx) replay.Identity {
    return .{
        .device = (@as(u64, stat.dev_major) << 32) | stat.dev_minor,
        .inode = stat.ino,
    };
}

fn statRegular(fd: i32) ?linux.Statx {
    if (comptime builtin.os.tag != .linux) return null;
    var stat: linux.Statx = undefined;
    const mask: linux.STATX = .{ .TYPE = true, .MODE = true, .INO = true };
    const code = std.posix.errno(std.c.statx(fd, "", 0x1000, mask, &stat));
    if (code != .SUCCESS or !stat.mask.INO or !stat.mask.TYPE or stat.mode & 0o170000 != 0o100000) return null;
    return stat;
}

fn observe(fd: i32) ?replay.Identity {
    return identityOf(statRegular(fd) orelse return null);
}

fn matches(fd: i32, identity: replay.Identity) bool {
    return std.meta.eql(observe(fd) orelse return false, identity);
}

fn closeMatching(fd: i32, identity: replay.Identity) void {
    if (fd >= 3 and matches(fd, identity)) _ = std.c.close(fd);
}

pub const Snapshot = union(enum) {
    bytes: []const u8,
    errno: E,
    invalid: []const u8,
};

/// Pin the fixture's resolved regular-file identity before opening for data,
/// not a FIFO, socket or device. The fixture is re-read on every call.
/// Opening the pinned local file is the only data I/O in this adapter.
pub fn snapshot(allocator: std.mem.Allocator, path: []const u8) SnapshotError!Snapshot {
    if (comptime builtin.os.tag != .linux) return .{ .errno = .NOSYS };
    if (std.mem.findScalar(u8, path, 0) != null)
        return .{ .invalid = "file name contained an unexpected NUL byte" };
    const path_z = try allocator.dupeSentinel(u8, path, 0);
    defer allocator.free(path_z);
    const pin = std.c.open(path_z, .{ .PATH = true, .CLOEXEC = true });
    if (pin < 0) return .{ .errno = std.posix.errno(pin) };
    defer _ = std.c.close(pin);
    const identity = observe(pin) orelse return .{ .invalid = "fixture must be a regular file" };
    var path_buffer: [64]u8 = undefined;
    const pinned_path = std.mem.printSentinel(&path_buffer, "/proc/self/fd/{d}", .{pin}, 0) catch unreachable;
    const fd = std.c.open(pinned_path, .{ .ACCMODE = .RDONLY, .NONBLOCK = true, .CLOEXEC = true });
    if (fd < 0) return .{ .errno = std.posix.errno(fd) };
    defer _ = std.c.close(fd);
    if (!matches(fd, identity)) return .{ .invalid = "fixture identity changed" };
    var bytes: std.ArrayList(u8) = .empty;
    defer bytes.deinit(allocator);
    var chunk: [16384]u8 = undefined;
    while (true) {
        const n = std.c.read(fd, &chunk, chunk.len);
        if (n < 0) {
            const code = std.posix.errno(n);
            if (code == .INTR) continue;
            return .{ .errno = code };
        }
        if (n == 0) break;
        const count: usize = @intCast(n);
        if (count > max_fixture - bytes.items.len) return .{ .invalid = "fixture exceeds 67108864 bytes" };
        try bytes.appendSlice(allocator, chunk[0..count]);
    }
    if (!std.unicode.utf8ValidateSlice(bytes.items)) return .{ .invalid = "stream did not contain valid UTF-8" };
    return .{ .bytes = try bytes.toOwnedSlice(allocator) };
}

const testing = std.testing;

fn carriersUnderAllocator(allocator: std.mem.Allocator) !void {
    var state = State.init(allocator);
    defer state.deinit();
    state.mutex.lockUncancelable(testing.io);
    defer state.mutex.unlock(testing.io);
    const opened = state.open(16, 0) catch |err| {
        try testing.expectEqual(@as(usize, 0), @as(usize, state.carriers.count()));
        try testing.expectEqual(@as(usize, 0), @as(usize, state.registry.sockets.count()));
        return err;
    };
    const fd = opened.fd;
    try testing.expect(fd >= 3);
    try testing.expect(state.access(fd) == .recorded);
    const carrier = state.carriers.get(fd).?;
    try testing.expect(state.access(carrier.pin) == .private);
    try testing.expect((std.c.fcntl(fd, std.c.F.GETFD) & std.c.FD_CLOEXEC) != 0);
    try testing.expect((std.c.fcntl(carrier.pin, std.c.F.GETFD) & std.c.FD_CLOEXEC) != 0);
    try testing.expect(state.close(carrier.pin) == .refused);
    try testing.expect(state.close(fd) == .closed);
    try testing.expect(state.access(fd) == .stale);
    try testing.expect(!state.blocksReplacement(fd));
    try testing.expect(!matches(carrier.pin, carrier.identity));
}

test "recorded carrier open and close release exact ownership on allocation failure" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    try testing.checkAllAllocationFailures(testing.allocator, carriersUnderAllocator, .{});
}

test "recorded carrier stale identity refuses a recycled private descriptor" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    var state = State.init(testing.allocator);
    defer state.deinit();
    state.mutex.lockUncancelable(testing.io);
    var locked = true;
    defer if (locked) state.mutex.unlock(testing.io);
    const fd = (try state.open(16, 0)).fd;
    const carrier = state.carriers.get(fd).?;
    _ = std.c.close(fd); // Simulate an out-of-band close of our own local carrier.
    const raw = linux.memfd_create("xsh-netlink-recycled-control", linux.MFD.CLOEXEC);
    try testing.expect(linux.errno(raw) == .SUCCESS);
    const unrelated: i32 = @intCast(raw);
    defer _ = std.c.close(unrelated);
    // The test owns both local carriers, but a concurrent allocator may
    // have won this number; don't risk changing anyone else's descriptor.
    try testing.expectEqual(fd, unrelated);
    const other = observe(unrelated).?;
    try testing.expect(!std.meta.eql(other, carrier.identity));
    try testing.expect(state.access(fd) == .stale);
    try testing.expect(state.blocksReplacement(fd));
    try testing.expect(state.close(fd) == .refused);
    try testing.expect(matches(fd, other));
    // State teardown must not close the substituted unrelated descriptor.
    state.mutex.unlock(testing.io);
    locked = false;
    state.deinit();
    state = State.init(testing.allocator);
    try testing.expect(matches(fd, other));
}

fn snapshotUnderAllocator(allocator: std.mem.Allocator, path: []const u8, expected: []const u8) !void {
    const result = try snapshot(allocator, path);
    const bytes = result.bytes;
    defer allocator.free(bytes);
    try testing.expectEqualSlices(u8, expected, bytes);
}

test "recorded adapter snapshots pinned regular fixture bytes on every call" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", testing.allocator);
    defer testing.allocator.free(root);
    const path = try testing.allocator.print("{s}/fixture.jsonl", .{root});
    defer testing.allocator.free(path);
    const first = "{\"op\":\"netlink_event\",\"type\":28,\"payload\":\"AQIDBA==\"}";
    const second = first ++ "\n{\"op\":\"netlink_event\",\"type\":29,\"payload\":\"BQYHCA==\"}";
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "fixture.jsonl", .data = first });
    try testing.checkAllAllocationFailures(testing.allocator, snapshotUnderAllocator, .{ path, first });
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var state = State.init(testing.allocator);
    defer state.deinit();
    state.mutex.lockUncancelable(testing.io);
    defer state.mutex.unlock(testing.io);
    const fd = (try state.open(16, 0)).fd;
    const socket = state.access(fd).recorded;
    const initial = (try replay.Fixture.load(a, path, (try snapshot(a, path)).bytes)).value;
    try testing.expectEqualSlices(u8, "\x01\x02\x03\x04", (try initial.receive(a, socket, 4096)).value.data[16..20]);
    try testing.expectEqual(@as(usize, 1), socket.delivered);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "fixture.jsonl", .data = second });
    try testing.checkAllAllocationFailures(testing.allocator, snapshotUnderAllocator, .{ path, second });
    const refreshed = (try replay.Fixture.load(a, path, (try snapshot(a, path)).bytes)).value;
    try testing.expectEqualSlices(u8, "\x05\x06\x07\x08", (try refreshed.receive(a, socket, 4096)).value.data[16..20]);
    try testing.expectEqual(@as(usize, 2), socket.delivered);
    try testing.expect((try snapshot(a, root)) == .invalid);
    const with_nul = try a.print("{s}\x00ignored", .{path});
    const rejected = try snapshot(a, with_nul);
    try testing.expectEqualStrings("file name contained an unexpected NUL byte", rejected.invalid);
}

// Despite an out-of-band close of our own hidden pin, neither lookup nor
// teardown is allowed to transfer or close the substituted descriptor.
test "recorded carrier private pin does not fall through after out-of-band reuse" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    var state = State.init(testing.allocator);
    defer state.deinit();
    state.mutex.lockUncancelable(testing.io);
    var locked = true;
    defer if (locked) state.mutex.unlock(testing.io);
    const fd = (try state.open(16, 0)).fd;
    defer _ = std.c.close(fd);
    const carrier = state.carriers.get(fd).?;
    _ = std.c.close(carrier.pin);
    const raw = linux.memfd_create("xsh-netlink-pin-recycled-control", linux.MFD.CLOEXEC);
    try testing.expect(linux.errno(raw) == .SUCCESS);
    const unrelated: i32 = @intCast(raw);
    defer _ = std.c.close(unrelated);
    try testing.expectEqual(carrier.pin, unrelated);
    const other = observe(unrelated).?;
    try testing.expect(!std.meta.eql(other, carrier.identity));
    try testing.expect(state.access(fd) == .stale);
    try testing.expect(state.access(unrelated) == .private);
    try testing.expect(state.blocksReplacement(unrelated));
    try testing.expect(state.close(unrelated) == .refused);
    state.mutex.unlock(testing.io);
    locked = false;
    state.deinit();
    state = State.init(testing.allocator);
    try testing.expect(matches(unrelated, other));
}

test "recorded carrier private pin wins over an older closed exposed number" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    var state = State.init(testing.allocator);
    defer state.deinit();
    state.mutex.lockUncancelable(testing.io);
    defer state.mutex.unlock(testing.io);
    // Deliberately leave a lower numeric gap so a later carrier's private
    // duplicate can reuse the earlier carrier's exposed tombstone.
    const raw = linux.memfd_create("xsh-netlink-gap-control", linux.MFD.CLOEXEC);
    try testing.expect(linux.errno(raw) == .SUCCESS);
    const gap: i32 = @intCast(raw);
    var gap_open = true;
    defer if (gap_open) {
        _ = std.c.close(gap);
    };
    const first = (try state.open(16, 0)).fd;
    try testing.expect(first > gap);
    try testing.expect(state.close(first) == .closed);
    try testing.expect(state.access(first) == .stale);
    _ = std.c.close(gap);
    gap_open = false;
    const second = (try state.open(16, 0)).fd;
    try testing.expectEqual(gap, second);
    try testing.expectEqual(first, state.carriers.get(second).?.pin);
    try testing.expect(state.access(second) == .recorded);
    try testing.expect(state.access(first) == .private);
    try testing.expect(state.blocksReplacement(first));
    try testing.expect(state.close(first) == .refused);
    try testing.expect(state.close(second) == .closed);
}
