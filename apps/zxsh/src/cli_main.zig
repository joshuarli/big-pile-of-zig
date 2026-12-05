const std = @import("std");
const builtin = @import("builtin");

const trace_env = "ZXSH_ALLOC_STACK_TRACES";
const use_safe_allocator = builtin.mode == .debug or builtin.mode == .safe;

pub fn run(
    init: std.process.Init.Minimal,
    comptime entry: fn (std.process.Args, *std.process.Environ.Map, std.mem.Allocator) anyerror!u8,
) !u8 {
    var heap = if (use_safe_allocator) std.heap.SafeAllocator.init(
        std.heap.page_allocator,
        heapOptions(init.environ.getPosix(trace_env)),
    ) else {};
    defer if (use_safe_allocator) {
        _ = heap.deinit();
    };
    const gpa = if (use_safe_allocator) heap.allocator() else std.heap.c_allocator;
    var env = try init.environ.createMap(gpa);
    defer env.deinit();
    return entry(init.args, &env, gpa);
}

fn heapOptions(trace: ?[]const u8) std.heap.SafeAllocator.Options {
    var options: std.heap.SafeAllocator.Options = .{};
    if (!std.mem.eql(u8, trace orelse "", "1")) options.stack_trace_frames = 0;
    return options;
}

test "the CLI allocator defaults to zero stack unwinds and still counts leaks" {
    const defaults: std.heap.SafeAllocator.Options = .{};
    const options = heapOptions(null);
    try std.testing.expectEqual(@as(usize, 0), options.stack_trace_frames);
    try std.testing.expectEqual(defaults.check_write_after_free, options.check_write_after_free);
    try std.testing.expectEqual(defaults.stack_trace_frames, heapOptions("1").stack_trace_frames);

    var heap: std.heap.SafeAllocator = .init(std.testing.allocator, options);
    _ = try heap.allocator().alloc(u8, 16);
    try std.testing.expectEqual(@as(usize, 1), heap.deinitLog(false));
}
