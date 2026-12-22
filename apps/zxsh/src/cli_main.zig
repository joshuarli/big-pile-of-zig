const std = @import("std");
const builtin = @import("builtin");

const trace_env = "ZXSH_ALLOC_STACK_TRACES";
const use_safe_allocator = builtin.mode == .debug or builtin.mode == .safe;

const PageCache = struct {
    const Alignment = std.mem.Alignment;
    const pages = std.heap.page_allocator;
    const max_cached_bytes = 128 * 1024;
    /// Always holds a whole aligned 2 MiB page.
    const min_huge_bytes = 4 * 1024 * 1024;
    const bucket_alignment: Alignment = @enumFromInt((std.heap.SafeAllocator.Options{}).bucket_size_log2);
    const bucket_size = bucket_alignment.toByteUnits();
    const block_classes = max_cached_bytes / std.heap.page_size_min;
    /// A script that lists files frees and takes back hundreds of buckets, a few dozen at a time.
    const max_cached_buckets = 1024 * 1024 / bucket_size;

    const Bucket = struct { next: ?*Bucket };

    mutex: std.Io.Mutex = .init,
    blocks: [block_classes]?[*]u8 = @splat(null),
    /// Freed buckets, each holding the next.
    buckets: ?*Bucket = null,
    bucket_count: usize = 0,

    fn allocator(self: *PageCache) std.mem.Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };
    }

    fn isBucket(len: usize, alignment: Alignment) bool {
        return len == bucket_size and alignment == bucket_alignment;
    }

    fn class(len: usize, alignment: Alignment) ?usize {
        const page = std.heap.pageSize();
        if (alignment.toByteUnits() > page or len > max_cached_bytes) return null;
        return (len - 1) / page;
    }

    fn exchange(self: *PageCache, index: usize, replacement: ?[*]u8) ?[*]u8 {
        std.Io.Threaded.mutexLockUncancelable(&self.mutex);
        defer std.Io.Threaded.mutexUnlock(&self.mutex);
        const previous = self.blocks[index];
        self.blocks[index] = replacement;
        return previous;
    }

    fn takeBucket(self: *PageCache) ?[*]u8 {
        std.Io.Threaded.mutexLockUncancelable(&self.mutex);
        defer std.Io.Threaded.mutexUnlock(&self.mutex);
        const bucket = self.buckets orelse return null;
        self.buckets = bucket.next;
        self.bucket_count -= 1;
        return @ptrCast(bucket);
    }

    fn keepBucket(self: *PageCache, ptr: [*]u8) bool {
        std.Io.Threaded.mutexLockUncancelable(&self.mutex);
        defer std.Io.Threaded.mutexUnlock(&self.mutex);
        if (self.bucket_count == max_cached_buckets) return false;
        const bucket: *Bucket = @ptrCast(@alignCast(ptr));
        bucket.* = .{ .next = self.buckets };
        self.buckets = bucket;
        self.bucket_count += 1;
        return true;
    }

    fn alloc(ctx: *anyopaque, len: usize, alignment: Alignment, ra: usize) ?[*]u8 {
        const self: *PageCache = @ptrCast(@alignCast(ctx));
        if (isBucket(len, alignment)) {
            if (self.takeBucket()) |ptr| return ptr;
        } else if (class(len, alignment)) |index| if (self.exchange(index, null)) |ptr| return ptr;
        const ptr = pages.rawAlloc(len, alignment, ra) orelse return null;
        if (len >= min_huge_bytes) preferHugePages(ptr, len);
        return ptr;
    }

    /// Preparing a large program fills blocks of many megabytes from start to end. One fault for
    /// every 4 KiB of them took a quarter of its time. Only a hint: a refusal changes nothing.
    fn preferHugePages(ptr: [*]u8, len: usize) void {
        if (builtin.os.tag != .linux) return;
        _ = std.os.linux.madvise(ptr, len, std.os.linux.MADV.HUGEPAGE);
    }

    fn resize(_: *anyopaque, memory: []u8, alignment: Alignment, len: usize, ra: usize) bool {
        return pages.rawResize(memory, alignment, len, ra);
    }

    fn remap(_: *anyopaque, memory: []u8, alignment: Alignment, len: usize, ra: usize) ?[*]u8 {
        return pages.rawRemap(memory, alignment, len, ra);
    }

    fn free(ctx: *anyopaque, memory: []u8, alignment: Alignment, ra: usize) void {
        const self: *PageCache = @ptrCast(@alignCast(ctx));
        if (isBucket(memory.len, alignment)) {
            if (!self.keepBucket(memory.ptr)) pages.rawFree(memory, alignment, ra);
        } else if (class(memory.len, alignment)) |index| {
            if (self.exchange(index, memory.ptr)) |old| pages.rawFree(old[0..memory.len], alignment, ra);
        } else pages.rawFree(memory, alignment, ra);
    }

    fn deinit(self: *PageCache) void {
        const page = std.heap.pageSize();
        for (self.blocks, 1..) |entry, count| {
            if (entry) |ptr| pages.rawFree(ptr[0 .. count * page], .of(u8), 0);
        }
        while (self.takeBucket()) |ptr| pages.rawFree(ptr[0..bucket_size], bucket_alignment, 0);
        self.* = undefined;
    }
};

pub fn run(
    init: std.process.Init.Minimal,
    comptime entry: fn (std.process.Args, *std.process.Environ.Map, std.mem.Allocator) anyerror!u8,
) !u8 {
    var backing: PageCache = .{};
    defer if (use_safe_allocator) backing.deinit();
    var heap = if (use_safe_allocator) std.heap.SafeAllocator.init(
        backing.allocator(),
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

test "CLI heap backing reuses freed page classes and aligned buckets" {
    var backing: PageCache = .{};
    defer backing.deinit();
    const allocator = backing.allocator();
    const page = std.heap.pageSize();
    const first = try allocator.alloc(u8, page + 1);
    const first_address = @intFromPtr(first.ptr);
    allocator.free(first);
    const second = try allocator.alloc(u8, 2 * page);
    defer allocator.free(second);
    try std.testing.expectEqual(first_address, @intFromPtr(second.ptr));

    const bucket = try allocator.alignedAlloc(u8, PageCache.bucket_alignment, PageCache.bucket_size);
    const bucket_address = @intFromPtr(bucket.ptr);
    allocator.free(bucket);
    const reused = try allocator.alignedAlloc(u8, PageCache.bucket_alignment, PageCache.bucket_size);
    defer allocator.free(reused);
    try std.testing.expectEqual(bucket_address, @intFromPtr(reused.ptr));
}

test "CLI heap backing keeps a bounded number of freed buckets" {
    var backing: PageCache = .{};
    defer backing.deinit();
    const allocator = backing.allocator();
    var buckets: [PageCache.max_cached_buckets + 2][]align(PageCache.bucket_size) u8 = undefined;
    for (&buckets) |*bucket| {
        bucket.* = try allocator.alignedAlloc(u8, PageCache.bucket_alignment, PageCache.bucket_size);
        @memset(bucket.*, 7);
    }
    for (buckets) |bucket| allocator.free(bucket);
    try std.testing.expectEqual(PageCache.max_cached_buckets, backing.bucket_count);
    // The last one kept comes back first.
    for (0..PageCache.max_cached_buckets) |i| {
        const kept = buckets[PageCache.max_cached_buckets - 1 - i];
        const again = try allocator.alignedAlloc(u8, PageCache.bucket_alignment, PageCache.bucket_size);
        defer std.heap.page_allocator.rawFree(again, PageCache.bucket_alignment, 0);
        try std.testing.expectEqual(kept.ptr, again.ptr);
    }
    try std.testing.expectEqual(0, backing.bucket_count);
}

test "CLI heap blocks that ask for huge pages hold what is written to them" {
    var backing: PageCache = .{};
    defer backing.deinit();
    const allocator = backing.allocator();
    const block = try allocator.alloc(u8, PageCache.min_huge_bytes + 1);
    defer allocator.free(block);
    @memset(block, 7);
    try std.testing.expect(std.mem.allEqual(u8, block, 7));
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
