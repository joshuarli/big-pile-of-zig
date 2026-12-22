//! Blocks of a `Cache` that a search fills as it goes. A safe build's `Allocator.alloc` and `free`
//! write every byte, which for the megabytes set aside here costs more than most searches, and
//! makes them resident when a search reads a few pages of them.
const std = @import("std");
const Allocator = std.mem.Allocator;

/// `n` items that hold whatever the allocator left there. For `free`, not `Allocator.free`.
pub fn alloc(gpa: Allocator, comptime T: type, n: usize) Allocator.Error![]T {
    if (n == 0) return &.{};
    const size = std.math.mul(usize, n, @sizeOf(T)) catch return error.OutOfMemory;
    const memory = gpa.rawAlloc(size, .of(T), @returnAddress()) orelse return error.OutOfMemory;
    return @as([*]T, @ptrCast(@alignCast(memory)))[0..n];
}

pub fn free(gpa: Allocator, comptime T: type, items: []T) void {
    if (items.len == 0) return;
    gpa.rawFree(std.mem.sliceAsBytes(items), .of(T), @returnAddress());
}
