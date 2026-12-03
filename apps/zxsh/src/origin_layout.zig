//! Replays the pinned checker's span-keyed stream origin map. The checker
//! reports pending origins in bucket order after material type diagnostics.
const std = @import("std");
const builtin = @import("builtin");
const Span = @import("source.zig").Span;
const probe_group_width = if (builtin.cpu.arch == .x86_64) 16 else 8;

pub const Event = struct {
    span: Span,
    source: u32,
    source_start: u32,
    pending: bool,

    fn hash(key: Event) usize {
        const multiplier: usize = 0xf1357aea2e62a9c5;
        var hash_value = @as(usize, key.source) *% multiplier;
        hash_value = (hash_value +% (key.span.start - key.source_start)) *% multiplier;
        hash_value = (hash_value +% key.span.len()) *% multiplier;
        return std.math.rotl(usize, hash_value, 26);
    }
};

pub const Layout = struct {
    buckets: []?Event = &.{},
    count: usize = 0,

    pub fn put(self: *Layout, arena: std.mem.Allocator, event: Event) error{OutOfMemory}!void {
        const capacity = if (self.buckets.len < 8) self.buckets.len -| 1 else self.buckets.len * 7 / 8;
        if (self.count == capacity) {
            const larger = try arena.alloc(?Event, @max(4, self.buckets.len * 2));
            @memset(larger, null);
            for (self.buckets) |old| if (old) |entry| {
                larger[slot(probe_group_width, larger, entry)] = entry;
            };
            arena.free(self.buckets);
            self.buckets = larger;
        }
        const index = slot(probe_group_width, self.buckets, event);
        if (self.buckets[index] == null) self.count += 1;
        self.buckets[index] = event;
    }

    fn slot(comptime group_width: usize, buckets: []const ?Event, event: Event) usize {
        const mask = buckets.len - 1;
        var group = event.hash() & mask;
        var stride: usize = 0;
        for (0..@max(1, buckets.len / group_width)) |_| {
            for (0..group_width) |offset| {
                const index = (group +% offset) & mask;
                const entry = buckets[index] orelse return index;
                if (entry.span.start == event.span.start and entry.span.end == event.span.end) return index;
            }
            stride += group_width;
            group = (group +% stride) & mask;
        }
        // The load factor guarantees a free bucket for every insertion.
        unreachable;
    }
};

test "arm64 and x86_64 origin probes cross occupied groups" {
    const incoming: Event = .{ .span = .{ .start = 0, .end = 0 }, .source = 0, .source_start = 0, .pending = true };
    const allocator = std.testing.allocator;
    var layout: Layout = .{};
    defer allocator.free(layout.buckets);
    for (1..4096) |start| {
        const entry: Event = .{ .span = .{ .start = @intCast(start), .end = @intCast(start + 1) }, .source = 0, .source_start = 0, .pending = false };
        if (entry.hash() & 31 != 0) continue;
        try layout.put(allocator, entry);
        if (layout.count == 16) break;
    }
    try std.testing.expectEqual(@as(usize, 16), layout.count);
    try std.testing.expectEqual(@as(usize, 24), Layout.slot(8, layout.buckets, incoming));
    try std.testing.expectEqual(@as(usize, 16), Layout.slot(16, layout.buckets, incoming));

    try layout.put(allocator, incoming);
    const expected_bucket = if (builtin.cpu.arch == .x86_64) 16 else 24;
    try std.testing.expectEqual(@as(?Event, incoming), layout.buckets[expected_bucket]);
}

/// Expression checks in the declaration pass run in reverse dependency
/// order. Cyclic components are visited along their incoming edges.
pub fn declarationOrder(arena: std.mem.Allocator, dependencies: []const std.ArrayList(u32)) error{OutOfMemory}![]u32 {
    const visited = try arena.alloc(bool, dependencies.len);
    defer arena.free(visited);
    @memset(visited, false);

    const Visit = struct { node: u32, next: usize = 0 };
    var stack: std.ArrayList(Visit) = .empty;
    defer stack.deinit(arena);
    var finished: std.ArrayList(u32) = .empty;
    defer finished.deinit(arena);
    try finished.ensureTotalCapacity(arena, dependencies.len);
    for (visited, 0..) |done, start| {
        if (done) continue;
        visited[start] = true;
        try stack.append(arena, .{ .node = @intCast(start) });
        while (stack.getLastOrNull()) |top| {
            const outgoing = dependencies[top.node].items;
            if (top.next == outgoing.len) {
                _ = stack.pop();
                finished.appendAssumeCapacity(top.node);
                continue;
            }
            const child = outgoing[top.next];
            stack.items[stack.items.len - 1].next += 1;
            if (visited[child]) continue;
            visited[child] = true;
            try stack.append(arena, .{ .node = child });
        }
    }

    const incoming = try arena.alloc(std.ArrayList(u32), dependencies.len);
    defer arena.free(incoming);
    @memset(incoming, .empty);
    defer for (incoming) |*peers| peers.deinit(arena);
    for (dependencies, 0..) |edges, node| {
        for (edges.items) |child| try incoming[child].append(arena, @intCast(node));
    }

    @memset(visited, false);
    var pending: std.ArrayList(u32) = .empty;
    defer pending.deinit(arena);
    const order = try arena.alloc(u32, dependencies.len);
    errdefer arena.free(order);
    var end = order.len;
    while (finished.pop()) |start| {
        if (visited[start]) continue;
        visited[start] = true;
        try pending.append(arena, start);
        var begin = end;
        while (pending.pop()) |node| {
            begin -= 1;
            order[begin] = node;
            for (incoming[node].items) |parent| {
                if (visited[parent]) continue;
                visited[parent] = true;
                try pending.append(arena, parent);
            }
        }
        std.mem.reverse(u32, order[begin..end]);
        end = begin;
    }
    return order;
}
