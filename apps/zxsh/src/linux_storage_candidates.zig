const std = @import("std");
const parseUnsigned = @import("test_linux_fake.zig").parseUnsigned;
const parseSigned = @import("test_linux_fake.zig").parseSigned;

const Kind = enum { scsi_disk, nvme_controller, nvme_namespace };

pub const Candidate = struct {
    name: []const u8,
    path: []const u8,
    kind: Kind,
    controller: ?[]const u8,
    model: ?[]const u8,
    serial: ?[]const u8,
    firmware: ?[]const u8,
    removable: ?bool,
    rotational: ?bool,
    size_bytes: ?i64,
    controller_number: u64,
    namespace_number: u64,

    pub fn protocol(self: Candidate) []const u8 {
        return if (self.kind == .scsi_disk) "scsi" else "nvme";
    }

    fn lessThan(_: void, a: Candidate, b: Candidate) bool {
        if (a.kind == .scsi_disk and b.kind == .scsi_disk) {
            if (a.name.len != b.name.len) return a.name.len < b.name.len;
            return std.mem.lessThan(u8, a.name, b.name);
        }
        if (a.kind == .scsi_disk or b.kind == .scsi_disk) return a.kind == .scsi_disk;
        if (a.controller_number != b.controller_number) return a.controller_number < b.controller_number;
        if (a.kind != b.kind) return a.kind == .nvme_controller;
        return a.namespace_number < b.namespace_number;
    }
};

const DeviceName = struct { controller: u64, namespace: ?u64 };

fn nvmeName(name: []const u8) ?DeviceName {
    if (!std.mem.startsWith(u8, name, "nvme")) return null;
    const tail = name[4..];
    const split = std.mem.findScalar(u8, tail, 'n') orelse tail.len;
    if (split == 0 or !std.ascii.isDigit(tail[0])) return null;
    const controller = parseUnsigned(u64, tail[0..split]) orelse return null;
    if (split == tail.len) return .{ .controller = controller, .namespace = null };
    const digits = tail[split + 1 ..];
    if (digits.len == 0 or !std.ascii.isDigit(digits[0])) return null;
    return .{ .controller = controller, .namespace = parseUnsigned(u64, digits) orelse return null };
}

fn scsiName(name: []const u8) bool {
    if (name.len <= 2 or !std.mem.startsWith(u8, name, "sd")) return false;
    for (name[2..]) |byte| {
        if (!std.ascii.isLower(byte)) return false;
    }
    return true;
}

pub fn list(scratch: std.mem.Allocator, io: std.Io, sys_root: []const u8, dev_root: []const u8) ![]Candidate {
    var found: std.ArrayList(Candidate) = .empty;
    for ([_][]const u8{ "block", "class/nvme" }, 0..) |branch, branch_index| {
        const sys_path = try std.Io.Dir.path.join(scratch, &.{ sys_root, branch });
        var dir = std.Io.Dir.cwd().openDir(io, sys_path, .{ .iterate = true }) catch |err| switch (err) {
            error.FileNotFound => continue,
            else => return err,
        };
        defer dir.close(io);
        var iterator = dir.iterate();
        while (try iterator.next(io)) |entry| {
            const nvme = nvmeName(entry.name);
            const kind: Kind = if (branch_index == 0)
                if (scsiName(entry.name)) .scsi_disk else if (nvme != null and nvme.?.namespace != null) .nvme_namespace else continue
            else if (nvme != null and nvme.?.namespace == null)
                .nvme_controller
            else
                continue;
            const name = try scratch.dupe(u8, entry.name);
            const directory = try std.Io.Dir.path.join(scratch, &.{ sys_path, name });
            const attributes = if (kind == .nvme_controller) directory else try std.Io.Dir.path.join(scratch, &.{ directory, "device" });
            const controller = if (kind == .nvme_namespace)
                try std.Io.Dir.path.join(scratch, &.{ dev_root, try scratch.print("nvme{d}", .{nvme.?.controller}) })
            else
                null;
            const sectors = if (kind != .nvme_controller) try number(scratch, io, directory, "size") else null;
            const removable = if (kind != .nvme_controller) try number(scratch, io, directory, "removable") else null;
            const rotational = if (kind != .nvme_controller) try number(scratch, io, directory, "queue/rotational") else null;
            try found.append(scratch, .{
                .name = name,
                .path = try std.Io.Dir.path.join(scratch, &.{ dev_root, name }),
                .kind = kind,
                .controller = controller,
                .model = try attribute(scratch, io, attributes, "model"),
                .serial = try attribute(scratch, io, attributes, "serial"),
                .firmware = try attribute(scratch, io, attributes, if (kind == .scsi_disk) "rev" else "firmware_rev"),
                .removable = if (removable) |value| value != 0 else null,
                .rotational = if (rotational) |value| value != 0 else null,
                .size_bytes = if (sectors) |value| value *| 512 else null,
                .controller_number = if (nvme) |value| value.controller else 0,
                .namespace_number = if (nvme) |value| value.namespace orelse 0 else 0,
            });
        }
    }
    std.mem.sort(Candidate, found.items, {}, Candidate.lessThan);
    return found.items;
}

fn attribute(scratch: std.mem.Allocator, io: std.Io, sys_dir: []const u8, name: []const u8) error{ OutOfMemory, Canceled }!?[]const u8 {
    const path = try std.Io.Dir.path.join(scratch, &.{ sys_dir, name });
    const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, scratch, .limited(64 * 1024)) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Canceled => return error.Canceled,
        else => return null,
    };
    if (!std.unicode.utf8ValidateSlice(bytes)) return null;
    return std.mem.trim(u8, bytes, " \t\r\n\x0b\x0c");
}

fn number(scratch: std.mem.Allocator, io: std.Io, sys_dir: []const u8, name: []const u8) error{ OutOfMemory, Canceled }!?i64 {
    return parseSigned(try attribute(scratch, io, sys_dir, name) orelse return null);
}
