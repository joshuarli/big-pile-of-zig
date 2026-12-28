const std = @import("std");
const baseline = @import("baseline/priority_queue.zig");
const candidate = @import("candidate/priority_queue.zig");

const Item = struct { priority: u32, id: u32 };

fn compare(_: void, a: Item, b: Item) std.math.Order {
    return std.math.order(a.priority, b.priority);
}

fn random(seed: *u64) u64 {
    seed.* ^= seed.* << 13;
    seed.* ^= seed.* >> 7;
    seed.* ^= seed.* << 17;
    return seed.*;
}

fn value(seed: *u64, i: usize) Item {
    return .{ .priority = @truncate(random(seed) % 8191), .id = @truncate(i) };
}

fn minOrder(_: void, a: u32, b: u32) std.math.Order {
    return std.math.order(a, b);
}

// Same queue shape and burst as stdx's existing priority_queue_bench.
// The count of complete bursts is selected by the calibration driver.
fn runExisting(comptime implementation: type, iterations: usize) u64 {
    const Q = implementation.Custom(u32, void, 256, minOrder);
    var q: Q = .empty;
    var sink: u32 = 0;
    for (0..iterations) |i| {
        q.clear();
        var j: u32 = 0;
        while (j < 32) : (j += 1) q.pushAssumeCapacity(@as(u32, @truncate(i)) +% j);
        while (q.pop()) |item| sink +%= item;
    }
    return sink;
}

const Mode = enum { push_pop, update, mixed, existing_push_pop };

fn run(comptime implementation: type, comptime capacity: usize, comptime mode: Mode, iterations: usize) u64 {
    if (mode == .existing_push_pop) return runExisting(implementation, iterations);
    const Q = implementation.Custom(Item, void, capacity, compare);
    var q: Q = .empty;
    var seed: u64 = 0x698cc55b09fa131d;
    var digest: u64 = 0;
    for (0..capacity / 2) |i| q.pushAssumeCapacity(value(&seed, i));
    for (0..iterations) |i| {
        const item = value(&seed, i);
        if (mode == .push_pop) {
            q.pushAssumeCapacity(item);
            const popped = q.pop().?;
            digest +%= popped.id;
            digest ^= @as(u64, popped.priority) *% 4294967311;
        } else if (mode == .update) {
            const index: usize = @intCast(random(&seed) % @as(u64, q.count()));
            const old = q.buffer[index];
            q.update(old, item) catch unreachable;
            digest +%= q.peek().?.id;
        } else {
            switch (i % 4) {
                0, 2 => q.pushAssumeCapacity(item),
                1 => {
                    const index: usize = @intCast(random(&seed) % @as(u64, q.count()));
                    const popped = q.popIndex(index);
                    digest +%= popped.id;
                },
                3 => {
                    const popped = q.pop().?;
                    digest ^= @as(u64, popped.id) *% 4294967311;
                },
                else => unreachable,
            }
        }
    }
    while (q.pop()) |item| digest = digest *% 1099511628211 +% item.id +% item.priority;
    return digest;
}

pub fn main(init: std.process.Init.Minimal) !void {
    var args: std.process.Args.Iterator = .init(init.args);
    _ = args.next();
    const arm = args.next() orelse return error.MissingArm;
    const mode = args.next() orelse return error.MissingMode;
    const n = try std.fmt.parseInt(usize, args.next() orelse return error.MissingIterations, 10);
    const selected = std.meta.stringToEnum(Mode, mode) orelse return error.UnknownMode;
    const digest = switch (selected) {
        inline else => |m| if (std.mem.eql(u8, arm, "baseline"))
            run(baseline, 127, m, n)
        else if (std.mem.eql(u8, arm, "candidate"))
            run(candidate, 127, m, n)
        else
            return error.UnknownArm,
    };
    std.debug.print("{x}\n", .{digest});
}
