//! Read-only block-device discovery for XSH's linux.block_devices record.
//! The caller supplies the sysfs block root; no device node is opened.

const std = @import("std");

pub const Error = error{ OutOfMemory, UnexpectedIo, Canceled };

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

    fn deinit(self: Device, alloc: std.mem.Allocator) void {
        alloc.free(self.name);
        alloc.free(self.path);
        for (self.partitions) |partition| alloc.free(partition);
        alloc.free(self.partitions);
    }
};

/// Release the snapshot returned by discover.
pub fn freeDevices(alloc: std.mem.Allocator, devices: []Device) void {
    for (devices) |device| device.deinit(alloc);
    alloc.free(devices);
}

fn devicePath(alloc: std.mem.Allocator, name: []const u8) Error![]u8 {
    return std.fmt.allocPrint(alloc, "/dev/{s}", .{name});
}

// XSH's sysfs integer parser maps malformed contents to zero, but missing
// attributes have caller-selected defaults. Keep that distinction.
fn readCounter(alloc: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, name: []const u8) Error!?i64 {
    const bytes = dir.readFileAllocOptions(io, name, alloc, .limited(4096), .@"1", 0) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Canceled => return error.Canceled,
        error.StreamTooLong => return 0,
        else => return null,
    };
    defer alloc.free(bytes);
    if (!std.unicode.utf8ValidateSlice(bytes)) return null;
    const text = std.mem.trim(u8, bytes, " \t\r\n\x0b\x0c");
    if (text.len == 0) return 0;
    const digits = if (text[0] == '+' or text[0] == '-') text[1..] else text;
    if (digits.len == 0) return 0;
    for (digits) |byte| if (byte < '0' or byte > '9') return 0;
    return std.fmt.parseInt(i64, text, 10) catch 0;
}

fn lessPath(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.order(u8, a, b) == .lt;
}

fn readPartitions(alloc: std.mem.Allocator, io: std.Io, dir: std.Io.Dir) Error![][]const u8 {
    var partitions: std.ArrayList([]const u8) = .empty;
    errdefer {
        for (partitions.items) |partition| alloc.free(partition);
        partitions.deinit(alloc);
    }
    var iterator = dir.iterate();
    while (true) {
        const entry = (iterator.next(io) catch |err| switch (err) {
            error.Canceled => return error.Canceled,
            else => break,
        }) orelse break;
        const marker = try std.fs.path.join(alloc, &.{ entry.name, "partition" });
        defer alloc.free(marker);
        dir.access(io, marker, .{}) catch |err| switch (err) {
            error.Canceled => return error.Canceled,
            else => continue,
        };
        const path = try devicePath(alloc, entry.name);
        errdefer alloc.free(path);
        try partitions.append(alloc, path);
    }
    std.mem.sort([]const u8, partitions.items, {}, lessPath);
    return partitions.toOwnedSlice(alloc);
}

fn readDevice(alloc: std.mem.Allocator, io: std.Io, root: std.Io.Dir, name: []const u8) Error!Device {
    const owned_name = try alloc.dupe(u8, name);
    errdefer alloc.free(owned_name);
    const path = try devicePath(alloc, name);
    errdefer alloc.free(path);
    var result: Device = .{
        .name = owned_name,
        .path = path,
        .size = 0,
        .sectors = 0,
        .sector_size = 512,
        .removable = false,
        .rotational = false,
        .partitioned = false,
        .partitions = undefined,
    };
    const dir = root.openDir(io, name, .{ .iterate = true }) catch |err| switch (err) {
        error.Canceled => return error.Canceled,
        else => {
            result.partitions = try alloc.alloc([]const u8, 0);
            return result;
        },
    };
    defer dir.close(io);
    result.sectors = (try readCounter(alloc, io, dir, "size")) orelse 0;
    result.sector_size = (try readCounter(alloc, io, dir, "queue/logical_block_size")) orelse 512;
    result.removable = ((try readCounter(alloc, io, dir, "removable")) orelse 0) != 0;
    result.rotational = ((try readCounter(alloc, io, dir, "queue/rotational")) orelse 0) != 0;
    // Preserve the pinned XSH record formula rather than changing its units
    // implicitly. Linux sysfs reports size in 512-byte units; the XSH
    // reference multiplies this count by logical_block_size.
    result.size = result.sectors *| result.sector_size;
    result.partitions = try readPartitions(alloc, io, dir);
    result.partitioned = result.partitions.len != 0;
    return result;
}

/// Return an owned, path-sorted snapshot from a fixture or sysfs block root.
/// The caller chooses the root (normally /sys/block). The derived /dev paths
/// are names only; discovery never opens them. Directory symlinks are
/// followed to support the normal sysfs class layout.
pub fn discover(alloc: std.mem.Allocator, io: std.Io, sys_block_root: []const u8) Error![]Device {
    const root = std.Io.Dir.cwd().openDir(io, sys_block_root, .{ .iterate = true }) catch |err| switch (err) {
        error.Canceled => return error.Canceled,
        else => return error.UnexpectedIo,
    };
    defer root.close(io);
    var devices: std.ArrayList(Device) = .empty;
    errdefer {
        for (devices.items) |device| device.deinit(alloc);
        devices.deinit(alloc);
    }
    var iterator = root.iterate();
    while (iterator.next(io) catch |err| switch (err) {
        error.Canceled => return error.Canceled,
        else => return error.UnexpectedIo,
    }) |entry| {
        const device = try readDevice(alloc, io, root, entry.name);
        errdefer device.deinit(alloc);
        try devices.append(alloc, device);
    }
    std.mem.sort(Device, devices.items, {}, struct {
        fn less(_: void, a: Device, b: Device) bool {
            return lessPath({}, a.path, b.path);
        }
    }.less);
    return devices.toOwnedSlice(alloc);
}
