const std = @import("std");
const baseline = @import("baseline/priority_queue.zig");
const candidate = @import("candidate/priority_queue.zig");
const testing = std.testing;
const Item = struct { priority: u8, id: u32 };
const Event = struct { count: usize, left: Item, right: Item };
const Trace = struct {
    entries: [1024]Event = undefined,
    len: usize = 0,

    fn record(self: *Trace, count: usize, a: Item, b: Item) void {
        self.entries[self.len] = .{ .count = count, .left = a, .right = b };
        self.len += 1;
    }
};

fn Shape(comptime size: usize, comptime reverse: bool) type {
    const Index = std.math.IntFittingRange(0, size);
    return struct {
        const Context = struct { count: *const Index, trace: *Trace };

        fn compare(ctx: Context, a: Item, b: Item) std.math.Order {
            ctx.trace.record(@as(usize, ctx.count.*), a, b);
            const order = std.math.order(a.priority, b.priority);
            return if (reverse) order.invert() else order;
        }

        const A = baseline.Custom(Item, Context, size, compare);
        const B = candidate.Custom(Item, Context, size, compare);

        fn check(a: *A, b: *B, trace_a: *Trace, trace_b: *Trace) !void {
            try testing.expectEqual(a.count(), b.count());
            try testing.expectEqual(a.peek(), b.peek());
            try testing.expectEqualSlices(Item, a.buffer[0..a.count()], b.buffer[0..b.count()]);
            try testing.expectEqualSlices(Event, trace_a.entries[0..trace_a.len], trace_b.entries[0..trace_b.len]);
            var ia = a.iterator();
            var ib = b.iterator();
            while (ia.next()) |value| try testing.expectEqual(@as(?Item, value), ib.next());
            try testing.expect(ib.next() == null);
            ia.reset();
            ib.reset();
            try testing.expectEqual(ia.next(), ib.next());

            // Independently check the heap relation, without invoking the
            // traced comparator (that would alter exactly what we compare).
            for (a.buffer[0..a.count()], 0..) |value, i| {
                if (i == 0) continue;
                const parent = a.buffer[(i - 1) / 2];
                try testing.expect(if (reverse) value.priority <= parent.priority else value.priority >= parent.priority);
            }
        }

        fn run() !void {
            try testing.expectEqual(@sizeOf(A), @sizeOf(B));
            try testing.expectEqual(@alignOf(A), @alignOf(B));
            try testing.expectEqual(@bitSizeOf(A.Index), @bitSizeOf(B.Index));
            inline for (.{ "buffer", "len", "context" }) |field| {
                try testing.expectEqual(@offsetOf(A, field), @offsetOf(B, field));
            }

            // The incumbent cannot instantiate zero-capacity mutating
            // methods (notably pushSlice). Preserve that API boundary:
            // check its representation here, and qualify actual mutation
            // only for the four supported nonzero capacities.
            if (comptime size == 0) {
                const a: A = .empty;
                const b: B = .empty;
                try testing.expectEqual(a.count(), b.count());
                return;
            }

            var ta: Trace = .{};
            var tb: Trace = .{};
            var a: A = .empty;
            var b: B = .empty;
            a.context = .{ .count = &a.len, .trace = &ta };
            b.context = .{ .count = &b.len, .trace = &tb };
            var seed: u64 = 0x739cb116752dc98a ^ size;
            for (0..4096) |iteration| {
                ta.len = 0;
                tb.len = 0;
                const value: Item = .{
                    .priority = @intCast(next(&seed) % 11),
                    .id = @intCast(iteration),
                };
                switch (next(&seed) % 10) {
                    0, 1, 2 => {
                        try testing.expectEqual(a.push(value), b.push(value));
                    },
                    3 => {
                        const items = [_]Item{ value, .{ .priority = value.priority, .id = value.id + 1 } };
                        const count: usize = @intCast(next(&seed) % 3);
                        try testing.expectEqual(a.pushSlice(items[0..count]), b.pushSlice(items[0..count]));
                    },
                    4 => try testing.expectEqual(a.pop(), b.pop()),
                    5 => if (a.count() != 0) {
                        const index: usize = @intCast(next(&seed) % @as(u64, a.count()));
                        try testing.expectEqual(a.popIndex(index), b.popIndex(index));
                    },
                    6, 7 => {
                        const old: Item = if (a.count() != 0 and next(&seed) % 2 == 0)
                            a.buffer[@intCast(next(&seed) % @as(u64, a.count()))]
                        else
                            .{ .priority = 255, .id = value.id };
                        try testing.expectEqual(a.update(old, value), b.update(old, value));
                    },
                    8 => {
                        if (a.count() < size) {
                            a.pushAssumeCapacity(value);
                            b.pushAssumeCapacity(value);
                        }
                    },
                    9 => if (iteration % 17 == 0) {
                        a.clear();
                        b.clear();
                    },
                    else => unreachable,
                }
                try check(&a, &b, &ta, &tb);
            }

            // Copy/move values after use. The view cannot be retained or
            // persist a pointer into the previous embedded buffer.
            var moved_a = a;
            var moved_b = b;
            moved_a.context.count = &moved_a.len;
            moved_b.context.count = &moved_b.len;
            ta.len = 0;
            tb.len = 0;
            try testing.expectEqual(moved_a.pop(), moved_b.pop());
            try check(&moved_a, &moved_b, &ta, &tb);
            try testing.expectEqualSlices(Item, a.buffer[0..a.count()], b.buffer[0..b.count()]);
        }
    };
}

fn next(state: *u64) u64 {
    state.* ^= state.* << 13;
    state.* ^= state.* >> 7;
    state.* ^= state.* << 17;
    return state.*;
}

test "embedded heap parity: exact storage, comparator trace and layout" {
    inline for (.{ 0, 1, 7, 31, 255 }) |size| {
        try Shape(size, false).run();
        try Shape(size, true).run();
    }
}
