const std = @import("std");

pub fn init() std.heap.SafeAllocator {
    return .init(std.heap.page_allocator, .{
        .check_write_after_free = true,
        .stack_trace_frames = 0,
    });
}
