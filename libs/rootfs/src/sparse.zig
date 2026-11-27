//! Sparse-extent capture and restoration, ported from
//! `pmarreck/difz@7f621a7` (`src/native_sparse.zig`) and changed to take the
//! checked file descriptor instead of a path. Holes are returned as allocated
//! slices owned by the caller; `punch` consumes them without taking ownership.
const std = @import("std");
const builtin = @import("builtin");
const metadata = @import("metadata.zig");

pub const Range = extern struct { offset: i64, length: i64 };

const seek_hole: c_int = if (builtin.os.tag == .macos) 3 else 4;
const seek_data: c_int = if (builtin.os.tag == .macos) 4 else 3;
const copy_chunk = 64 * 1024;

pub fn holesFromAllocated(allocator: std.mem.Allocator, size: u64, ranges: []const Range) ![]const metadata.Hole {
    var holes: std.ArrayListUnmanaged(metadata.Hole) = .empty;
    errdefer holes.deinit(allocator);
    var cursor: u64 = 0;
    for (ranges) |range| {
        if (range.offset < 0 or range.length <= 0) return error.InvalidExtents;
        const offset: u64 = @intCast(range.offset);
        const end = std.math.add(u64, offset, @intCast(range.length)) catch return error.InvalidExtents;
        if (offset < cursor or offset >= size) return error.InvalidExtents;
        if (offset > cursor) try holes.append(allocator, .{ .offset = cursor, .length = offset - cursor });
        cursor = @min(size, end);
    }
    if (cursor < size) try holes.append(allocator, .{ .offset = cursor, .length = size - cursor });
    return holes.toOwnedSlice(allocator);
}

/// Reads allocated extents from `fd` with SEEK_HOLE/SEEK_DATA. A filesystem
/// that does not report holes returns an empty slice rather than an error.
/// The probes move the file position; it is restored before returning.
pub fn capture(allocator: std.mem.Allocator, fd: std.posix.fd_t, size: u64) ![]const metadata.Hole {
    if (size == 0) return &.{};
    if (size > std.math.maxInt(i64)) return error.InvalidExtents;
    const position = std.c.lseek(fd, 0, std.c.SEEK.CUR);
    if (position < 0) return error.ExtentReadFailed;
    defer _ = std.c.lseek(fd, position, std.c.SEEK.SET);
    var holes: std.ArrayListUnmanaged(metadata.Hole) = .empty;
    errdefer holes.deinit(allocator);
    var cursor: u64 = 0;
    while (cursor < size) {
        const hole = std.c.lseek(fd, @intCast(cursor), seek_hole);
        if (hole < 0) switch (std.c.errno(hole)) {
            .NXIO => break,
            .INVAL, .OPNOTSUPP => return &.{},
            else => return error.ExtentReadFailed,
        };
        if (hole < cursor) return error.InvalidExtents;
        if (hole >= size) break;
        const next = std.c.lseek(fd, hole, seek_data);
        const data: u64 = if (next >= 0) @min(size, @as(u64, @intCast(next))) else switch (std.c.errno(next)) {
            .NXIO => size,
            else => return error.ExtentReadFailed,
        };
        if (data <= hole) return error.InvalidExtents;
        try holes.append(allocator, .{ .offset = @intCast(hole), .length = data - @as(u64, @intCast(hole)) });
        cursor = data;
    }
    return holes.toOwnedSlice(allocator);
}

/// Punch previously validated holes into `fd`. On Linux this is
/// `fallocate(FALLOC_FL_PUNCH_HOLE | FALLOC_FL_KEEP_SIZE)`; on macOS it is
/// `fcntl(F_PUNCHHOLE)`.
pub fn punch(fd: std.posix.fd_t, holes: []const metadata.Hole) !void {
    if (holes.len == 0) return;
    for (holes) |hole| {
        if (hole.length == 0) return error.InvalidExtents;
        _ = std.math.add(u64, hole.offset, hole.length) catch return error.InvalidExtents;
        if (builtin.os.tag == .linux) {
            if (std.c.fallocate(fd, 3, @intCast(hole.offset), @intCast(hole.length)) != 0)
                return error.HolePunchFailed;
        } else {
            const Punch = extern struct {
                flags: u32 = 0,
                reserved: u32 = 0,
                offset: i64,
                length: i64,
            };
            var range: Punch = .{ .offset = @intCast(hole.offset), .length = @intCast(hole.length) };
            if (std.c.fcntl(fd, darwin_f_punchhole, &range) != 0) return error.HolePunchFailed;
        }
    }
}

const darwin_f_punchhole: c_int = 99;

/// Copies logical bytes through `io` and restores the source's hole layout on
/// the destination descriptor. Returns the holes captured from the source.
pub fn copy(allocator: std.mem.Allocator, io: std.Io, source_fd: std.posix.fd_t, dest_fd: std.posix.fd_t, size: u64) ![]const metadata.Hole {
    const holes = try capture(allocator, source_fd, size);
    errdefer allocator.free(@constCast(holes));
    const source: std.Io.File = .{ .handle = source_fd, .flags = .{ .nonblocking = false } };
    const dest: std.Io.File = .{ .handle = dest_fd, .flags = .{ .nonblocking = false } };
    var buffer: [copy_chunk]u8 = undefined;
    var offset: u64 = 0;
    while (offset < size) {
        const want: usize = @intCast(@min(size - offset, copy_chunk));
        const got = try source.readPositionalAll(io, buffer[0..want], offset);
        try dest.writePositionalAll(io, buffer[0..got], offset);
        if (got == 0) break;
        offset += got;
    }
    try punch(dest_fd, holes);
    return holes;
}

test "allocated ranges complement holes over every eight-byte layout" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    for (0..256) |mask| {
        var ranges: std.ArrayListUnmanaged(Range) = .empty;
        for (0..8) |byte| {
            if (mask & (@as(usize, 1) << @intCast(byte)) != 0)
                try ranges.append(alloc, .{ .offset = @intCast(byte), .length = 1 });
        }
        const holes = try holesFromAllocated(alloc, 8, ranges.items);
        var classified: [8]bool = @splat(false);
        for (holes) |hole| {
            for (hole.offset..hole.offset + hole.length) |byte| classified[@intCast(byte)] = true;
        }
        for (classified, 0..) |hole, byte|
            try std.testing.expectEqual(mask & (@as(usize, 1) << @intCast(byte)) == 0, hole);
    }
    const clipped = try holesFromAllocated(alloc, 10, &.{.{ .offset = 2, .length = 20 }});
    try std.testing.expectEqualDeep(&[_]metadata.Hole{.{ .offset = 0, .length = 2 }}, clipped);
    for ([_][]const Range{
        &.{.{ .offset = -1, .length = 1 }},
        &.{.{ .offset = 0, .length = 0 }},
        &.{.{ .offset = 0, .length = -1 }},
        &.{ .{ .offset = 2, .length = 1 }, .{ .offset = 1, .length = 1 } },
        &.{ .{ .offset = 0, .length = 3 }, .{ .offset = 2, .length = 1 } },
    }) |invalid| try std.testing.expectError(error.InvalidExtents, holesFromAllocated(alloc, 8, invalid));
}
