//! Namespace observation and the `unshare`/`setns` step numbering XSH uses
//! when it runs a command in namespaces. Listing is a `/proc` scan so it can
//! be replayed from a fixture; mutations are Linux-only.

const std = @import("std");
const builtin = @import("builtin");

pub const kinds = [_][]const u8{ "mnt", "uts", "ipc", "net", "pid", "user", "cgroup", "time" };

pub const step_shift: u5 = 12;
pub const errno_mask: i32 = (1 << step_shift) - 1;

pub const Entry = struct {
    ns: u64,
    kind: []const u8,
    pid: i64,
    nprocs: usize,
};

pub const Error = error{ UnsupportedPlatform, UnknownNamespace, MalformedLink, MalformedStat, OutOfMemory };

pub fn isKind(name: []const u8) bool {
    for (kinds) |kind| if (std.mem.eql(u8, kind, name)) return true;
    return false;
}

pub fn parseLink(text: []const u8) Error!struct { kind: []const u8, ns: u64 } {
    const open = std.mem.findScalar(u8, text, '[') orelse return error.MalformedLink;
    const close = std.mem.findScalarLast(u8, text, ']') orelse return error.MalformedLink;
    if (close <= open) return error.MalformedLink;
    const kind = std.mem.trimEnd(u8, text[0..open], ":");
    const remainder = text[open + 1 .. close];
    if (!isKind(kind)) return error.UnknownNamespace;
    var end: usize = 0;
    while (end < remainder.len and remainder[end] >= '0' and remainder[end] <= '9') : (end += 1) {}
    if (end == 0) return error.MalformedLink;
    const ns = std.fmt.parseInt(u64, remainder[0..end], 10) catch return error.MalformedLink;
    return .{ .kind = kind, .ns = ns };
}

/// Decode a packed step failure: the util-linux style step index in the high
/// bits and the OS errno in the low bits.
pub fn stepFailure(raw: i32) ?struct { step: i32, errno: i32 } {
    if (raw >= 0) return null;
    return .{ .step = -raw >> step_shift, .errno = -raw & errno_mask };
}

pub fn list(alloc: std.mem.Allocator, io: std.Io, proc_root: []const u8, only_pid: ?i64) Error![]Entry {
    if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
    var entries: std.ArrayList(Entry) = .empty;
    errdefer {
        for (entries.items) |entry| alloc.free(entry.kind);
        entries.deinit(alloc);
    }
    var dir = std.Io.Dir.cwd().openDir(io, proc_root, .{ .iterate = true }) catch return error.MalformedStat;
    defer dir.close(io);
    var iterator = dir.iterate();
    while (iterator.next(io) catch return error.MalformedStat) |item| {
        if (item.kind != .directory) continue;
        const pid = std.fmt.parseInt(i64, item.name, 10) catch continue;
        if (only_pid) |wanted| if (pid != wanted) continue;
        const ns_dir = try std.Io.Dir.path.join(alloc, &.{ proc_root, item.name, "ns" });
        defer alloc.free(ns_dir);
        var ns_handle = std.Io.Dir.cwd().openDir(io, ns_dir, .{ .iterate = true }) catch continue;
        defer ns_handle.close(io);
        var ns_iterator = ns_handle.iterate();
        while (ns_iterator.next(io) catch return error.MalformedStat) |ns_item| {
            if (!isKind(ns_item.name)) continue;
            const link_path = try std.Io.Dir.path.join(alloc, &.{ ns_dir, ns_item.name });
            defer alloc.free(link_path);
            var target_buffer: [256]u8 = undefined;
            const length = std.Io.Dir.cwd().readLink(io, link_path, &target_buffer) catch continue;
            const parsed = parseLink(target_buffer[0..length]) catch continue;
            try entries.ensureUnusedCapacity(alloc, 1);
            entries.appendAssumeCapacity(.{ .ns = parsed.ns, .kind = try alloc.dupe(u8, parsed.kind), .pid = pid, .nprocs = 1 });
        }
    }
    std.mem.sort(Entry, entries.items, {}, struct {
        fn less(_: void, a: Entry, b: Entry) bool {
            if (a.ns != b.ns) return a.ns < b.ns;
            return std.mem.order(u8, a.kind, b.kind) == .lt;
        }
    }.less);
    return entries.toOwnedSlice(alloc);
}

pub fn formatProbe(entries: []const Entry, writer: anytype) !void {
    for (entries) |entry| {
        try writer.print("ns={d},{s},{d},{d}\n", .{ entry.ns, entry.kind, entry.pid, entry.nprocs });
    }
}
