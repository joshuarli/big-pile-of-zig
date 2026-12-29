//! Linux block discovery. The acquisition snapshot owns names and paths only;
//! every record is read at pull time. The caller supplies the sysfs root, and
//! no actual device node is opened.
const std = @import("std");

pub const PullError = error{ OutOfMemory, Canceled };
pub const Error = PullError || error{UnexpectedIo};
pub const Device = struct {
    name: []const u8,
    path: []const u8,
    size: i64,
    sectors: i64,
    sector_size: i64,
    removable: bool,
    rotational: bool,
    partitioned: bool,
    partitions: [][]const u8,

    pub fn deinit(self: Device, alloc: std.mem.Allocator) void {
        alloc.free(self.name);
        alloc.free(self.path);
        for (self.partitions) |partition| alloc.free(partition);
        alloc.free(self.partitions);
    }
};

pub fn freeDevices(alloc: std.mem.Allocator, devices: []Device) void {
    for (devices) |device| device.deinit(alloc);
    alloc.free(devices);
}

fn devicePath(alloc: std.mem.Allocator, name: []const u8) error{OutOfMemory}![]u8 {
    return alloc.print("/dev/{s}", .{name});
}

// Rust str::trim uses Unicode White_Space (not merely ASCII whitespace).
fn whitespace(point: u21) bool {
    return switch (point) {
        0x09...0x0d, 0x20, 0x85, 0xa0, 0x1680, 0x2000...0x200a, 0x2028, 0x2029, 0x202f, 0x205f, 0x3000 => true,
        else => false,
    };
}

fn counter(bytes: []const u8) ?i64 {
    const view = std.unicode.Utf8View.init(bytes) catch return null;
    var it = view.iterator();
    var first: ?usize = null;
    var end: usize = 0;
    var offset: usize = 0;
    while (it.nextCodepoint()) |point| {
        if (!whitespace(point)) {
            if (first == null) first = offset;
            end = it.i;
        }
        offset = it.i;
    }
    const begin = first orelse return 0;
    const text = bytes[begin..end];
    const digits = if (text[0] == '+' or text[0] == '-') text[1..] else text;
    if (digits.len == 0) return 0;
    for (digits) |byte| if (byte < '0' or byte > '9') return 0;
    return std.fmt.parseInt(i64, text, 10) catch 0;
}

fn readCounter(alloc: std.mem.Allocator, io: std.Io, sys_path: []const u8, name: []const u8) PullError!?i64 {
    const path = try std.Io.Dir.path.join(alloc, &.{ sys_path, name });
    defer alloc.free(path);
    // The production inputs are kernel sysfs counters. Match Rust's complete
    // read_to_string even in private fixtures rather than silently truncating.
    const bytes = std.Io.Dir.cwd().readFileAllocOptions(io, path, alloc, .unlimited, .@"1", 0) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Canceled => return error.Canceled,
        else => return null,
    };
    defer alloc.free(bytes);
    return counter(bytes);
}

fn lessPath(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.order(u8, a, b) == .lt;
}

fn readPartitions(alloc: std.mem.Allocator, io: std.Io, sys_path: []const u8, comptime nameCodec: anytype) PullError![][]const u8 {
    var partitions: std.ArrayList([]const u8) = .empty;
    errdefer {
        for (partitions.items) |partition| alloc.free(partition);
        partitions.deinit(alloc);
    }
    const dir = std.Io.Dir.cwd().openDir(io, sys_path, .{ .iterate = true }) catch |err| switch (err) {
        error.Canceled => return error.Canceled,
        else => return partitions.toOwnedSlice(alloc),
    };
    defer dir.close(io);
    var iterator = dir.iterate();
    while (true) {
        const entry = (iterator.next(io) catch |err| switch (err) {
            error.Canceled => return error.Canceled,
            else => break,
        }) orelse break;
        // Rust checks the raw directory entry's marker, not its lossy display.
        const marker = try std.Io.Dir.path.join(alloc, &.{ entry.name, "partition" });
        defer alloc.free(marker);
        dir.access(io, marker, .{}) catch |err| switch (err) {
            error.Canceled => return error.Canceled,
            else => continue,
        };
        const name = try nameCodec(alloc, entry.name);
        defer alloc.free(name);
        const path = try devicePath(alloc, name);
        errdefer alloc.free(path);
        try partitions.append(alloc, path);
    }
    std.mem.sort([]const u8, partitions.items, {}, lessPath);
    return partitions.toOwnedSlice(alloc);
}

const Entry = struct {
    sys_path: []const u8,
    name: []const u8,
    path: []const u8,

    fn deinit(self: Entry, alloc: std.mem.Allocator) void {
        alloc.free(self.sys_path);
        alloc.free(self.name);
        alloc.free(self.path);
    }
};

/// The acquisition phase is independent of OS iteration: a host adapter
/// supplies raw directory names and a display-name codec. Sorting is by
/// displayed /dev path; raw sysfs paths survive invalid UTF-8 unchanged.
pub const Snapshot = struct {
    entries: std.ArrayList(Entry) = .empty,
    next_index: usize = 0,

    pub fn appendName(self: *Snapshot, alloc: std.mem.Allocator, root: []const u8, raw: []const u8, comptime nameCodec: anytype) error{OutOfMemory}!void {
        const sys_path = try std.Io.Dir.path.join(alloc, &.{ root, raw });
        errdefer alloc.free(sys_path);
        const name = try nameCodec(alloc, raw);
        errdefer alloc.free(name);
        const path = try devicePath(alloc, name);
        errdefer alloc.free(path);
        try self.entries.append(alloc, .{ .sys_path = sys_path, .name = name, .path = path });
    }

    pub fn sort(self: *Snapshot) void {
        std.mem.sort(Entry, self.entries.items, {}, struct {
            fn less(_: void, left: Entry, right: Entry) bool {
                return lessPath({}, left.path, right.path);
            }
        }.less);
    }

    /// No host file or directory descriptors are retained between pulls.
    pub fn close(self: *Snapshot, alloc: std.mem.Allocator) void {
        for (self.entries.items) |entry| entry.deinit(alloc);
        self.entries.deinit(alloc);
        self.* = .{};
    }

    pub fn deinit(self: *Snapshot, alloc: std.mem.Allocator) void {
        self.close(alloc);
        self.* = undefined;
    }

    /// The returned Device belongs to the supplied allocator, independently
    /// of the snapshot. Name/path membership never changes after acquisition.
    pub fn next(self: *Snapshot, alloc: std.mem.Allocator, io: std.Io, comptime nameCodec: anytype) PullError!?Device {
        if (self.next_index == self.entries.items.len) return null;
        const entry = self.entries.items[self.next_index];
        const name = try alloc.dupe(u8, entry.name);
        errdefer alloc.free(name);
        const path = try alloc.dupe(u8, entry.path);
        errdefer alloc.free(path);
        const sectors = (try readCounter(alloc, io, entry.sys_path, "size")) orelse 0;
        const sector_size = (try readCounter(alloc, io, entry.sys_path, "queue/logical_block_size")) orelse 512;
        const removable = ((try readCounter(alloc, io, entry.sys_path, "removable")) orelse 0) != 0;
        const rotational = ((try readCounter(alloc, io, entry.sys_path, "queue/rotational")) orelse 0) != 0;
        const partitions = try readPartitions(alloc, io, entry.sys_path, nameCodec);
        // A canceled or failed read never silently advances past a saved name.
        self.next_index += 1;
        return .{
            .name = name,
            .path = path,
            .sectors = sectors,
            .sector_size = sector_size,
            // The Rust record formula intentionally preserves these units.
            .size = sectors *| sector_size,
            .removable = removable,
            .rotational = rotational,
            .partitioned = partitions.len != 0,
            .partitions = partitions,
        };
    }
};

fn rawName(alloc: std.mem.Allocator, bytes: []const u8) error{OutOfMemory}![]u8 {
    return alloc.dupe(u8, bytes);
}

/// Compatibility eager API for raw-byte library clients. It shares the
/// acquisition/pull implementation with the live host adapter. The XSH
/// adapter supplies its existing lossy UTF-8 display codec instead.
pub fn discover(alloc: std.mem.Allocator, io: std.Io, sys_block_root: []const u8) Error![]Device {
    var snapshot: Snapshot = .{};
    defer snapshot.deinit(alloc);
    {
        const root = std.Io.Dir.cwd().openDir(io, sys_block_root, .{ .iterate = true }) catch |err| switch (err) {
            error.Canceled => return error.Canceled,
            else => return error.UnexpectedIo,
        };
        defer root.close(io);
        var iterator = root.iterate();
        while (iterator.next(io) catch |err| switch (err) {
            error.Canceled => return error.Canceled,
            else => return error.UnexpectedIo,
        }) |entry| try snapshot.appendName(alloc, sys_block_root, entry.name, rawName);
    }
    snapshot.sort();
    var devices: std.ArrayList(Device) = .empty;
    errdefer {
        for (devices.items) |device| device.deinit(alloc);
        devices.deinit(alloc);
    }
    while (try snapshot.next(alloc, io, rawName)) |device| {
        errdefer device.deinit(alloc);
        try devices.append(alloc, device);
    }
    return devices.toOwnedSlice(alloc);
}

test "block counters preserve Rust Unicode trim and malformed/default difference" {
    const testing = std.testing;
    const cases = [_]struct { bytes: []const u8, expected: ?i64 }{
        .{ .bytes = "\xc2\xa0+17\xe3\x80\x80", .expected = 17 },
        .{ .bytes = "\xe2\x80\xa8-7\xc2\x85", .expected = -7 },
        .{ .bytes = "\xe2\x80\x8b3", .expected = 0 },
        .{ .bytes = "\x1c17", .expected = 0 },
        .{ .bytes = "\xef\xbb\xbf17", .expected = 0 },
        .{ .bytes = "4_096", .expected = 0 },
        .{ .bytes = "4\xc2\xa09", .expected = 0 },
        .{ .bytes = "\xff", .expected = null },
        .{ .bytes = "9223372036854775808", .expected = 0 },
        .{ .bytes = "-9223372036854775808", .expected = std.math.minInt(i64) },
        .{ .bytes = "\xe2\x80\x83", .expected = 0 },
    };
    for (cases) |case| try testing.expectEqual(case.expected, counter(case.bytes));
}
