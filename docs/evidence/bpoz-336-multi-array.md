# BPOZ-336: fixed multi-array kernels

- Baseline: `e5cf0eae5a22092e9033cd3f337409a6ecf9b39c`
- Source-only candidate: `540a2fe7f54fbf0e6f398e589c564a10db1e8c2d`
- Candidate source blob: `9a6d5b279288cf1f23b9e95062ce14edb98fea3c`
- Native Linux x86-64 musl, pinned Zig 0.17.1, LLVM and ReleaseSafe, exact extracted compiler payload verified through the BPOZ launcher candidate-prefix mode. Focused qualification passed; performance/full product evidence remains separate.

The inline fixed-size Array and inline bounded Buffer keep their same
storage/return types, field names, element and index shapes, per-operation
checks and sort semantics. They now share gather/scatter, swap, overlapping
row moves and sorting code. This removes duplicated operations, not
distinct layouts. Tagged unions use pinned Zig 0.17.1's
`std.meta.BareUnion(T)`, which constructs the same untagged union layout
from the original names, types and field attributes; it is also what
`std.MultiArrayList` uses. Using heap-backed std.MultiArrayList itself
would not preserve inline fixed storage.

Production source delta is −43 lines (−25 including a sparse-discriminant
and zero-sized payload regression). The candidate retains the public
Array's array pointers, the Buffer's live-prefix slices and compact length,
stable/unstable policy, and the source's zero-sized-field skip. The
potentially type-sensitive union and field-shape cases must actually compile;
facade or binary equality is not assumed from reading the patch.

Place the baseline and candidate `multi_array.zig` in sibling
`baseline/` and `candidate/` directories. Save this exact harness as
`compare.zig` next to them and use BPOZ's pinned `./zig` launcher:

```sh
./zig fmt --check candidate/multi_array.zig
./zig test -fllvm -OReleaseSafe -target x86_64-linux-musl compare.zig
```

The test compares layout, sizes and alignment at nine capacities for both
representations and ordinary/tagged rows, then checks 4,096 deterministic
mixed operations against an independent array-of-structs oracle, including
stable order, direct column reads and equal-key insertion ordering.
All 30/30 tests passed, including the independent mixed-operation oracle and
both module suites. Pinned format check passed. The first compile rejected
`@bitSizeOf` for an automatic-layout container; that oracle assertion was
removed before rerunning, while size, alignment, offset and compact Index
bit-size checks remain. Product source never changed. Corrected oracle
SHA-256 `a8173620d445f6d3c6f2bd3a35e35c92d1df1882c75bf3fd8bcd83e3d9434cc4`.
End-to-end focused compile/test 26.426s (23.165s user / 2.953s sys).
No runtime performance or full product claim.

```zig
const std = @import("std");
const old = @import("baseline/multi_array.zig");
const new = @import("candidate/multi_array.zig");
const testing = std.testing;

const Row = struct { key: u16, serial: u32, payload: [3]u8, unit: void };
const Tag = enum(u8) { absent = 3, vector = 19 };
const Variant = union(Tag) { absent: void, vector: [3]u16 };
const Ctx = struct {
    keys: []const u16,
    pub fn lessThan(self: Ctx, a: usize, b: usize) bool {
        return self.keys[a] < self.keys[b];
    }
};

fn layoutPair(comptime A: type, comptime B: type) !void {
    try testing.expectEqual(@sizeOf(A), @sizeOf(B));
    try testing.expectEqual(@alignOf(A), @alignOf(B));
    try testing.expectEqual(@offsetOf(A, "storage"), @offsetOf(B, "storage"));
    if (@hasField(A, "len")) {
        try testing.expectEqual(@offsetOf(A, "len"), @offsetOf(B, "len"));
        try testing.expectEqual(@bitSizeOf(A.Index), @bitSizeOf(B.Index));
    }
}

fn sortModel(rows: []Row) void {
    for (1..rows.len) |at| {
        var i = at;
        while (i > 0 and rows[i].key < rows[i - 1].key) : (i -= 1) {
            std.mem.swap(Row, &rows[i], &rows[i - 1]);
        }
    }
}

fn rowFor(seed: u32, serial: usize) Row {
    return .{ .key = @intCast(seed % 11), .serial = @intCast(serial), .payload = .{
        @truncate(seed),
        @truncate(seed >> 8),
        @truncate(seed >> 16),
    }, .unit = {} };
}

fn check(a: anytype, b: anytype, expected: []const Row) !void {
    try testing.expectEqual(expected.len, a.len);
    try testing.expectEqual(expected.len, b.len);
    for (expected, 0..) |want, i| {
        try testing.expectEqual(want, a.get(i));
        try testing.expectEqual(want, b.get(i));
        try testing.expectEqual(want.key, a.constItems(.key)[i]);
        try testing.expectEqual(want.key, b.constItems(.key)[i]);
    }
}

test "multi_array layouts, row kernels and stable order agree with AoS" {
    inline for (.{ 0, 1, 3, 31, 32, 63, 64, 255, 256 }) |cap| {
        try layoutPair(old.Array(Row, cap), new.Array(Row, cap));
        try layoutPair(old.Buffer(Row, cap), new.Buffer(Row, cap));
        try layoutPair(old.Array(Variant, cap), new.Array(Variant, cap));
        try layoutPair(old.Buffer(Variant, cap), new.Buffer(Variant, cap));
        try testing.expectEqual(
            @sizeOf(@FieldType(@FieldType(old.Array(Variant, cap), "storage"), "data")),
            @sizeOf(@FieldType(@FieldType(new.Array(Variant, cap), "storage"), "data")),
        );
    }

    var a: old.Buffer(Row, 64) = .empty;
    var b: new.Buffer(Row, 64) = .empty;
    var scratch: [64]Row = undefined;
    var model: std.ArrayList(Row) = .initBuffer(&scratch);
    var state: u32 = 0x50a0336;
    for (0..4096) |round| {
        state = state *% 1664525 +% 1013904223;
        const len = model.items.len;
        const i = if (len > 0) (state >> 10) % len else 0;
        const value = rowFor(state >> 5, round);
        switch ((state >> 2) % 8) {
            0 => {
                if (len < 64) {
                    try a.append(value);
                    try b.append(value);
                    try model.appendBounded(value);
                }
            },
            1 => {
                if (len < 64) {
                    const dest = if (state & 1 != 0) len else i;
                    try a.insert(dest, value);
                    try b.insert(dest, value);
                    model.insertAssumeCapacity(dest, value);
                }
            },
            2 => if (len > 0) {
                a.orderedRemove(i);
                b.orderedRemove(i);
                _ = model.orderedRemove(i);
            },
            3 => if (len > 0) {
                a.swapRemove(i);
                b.swapRemove(i);
                _ = model.swapRemove(i);
            },
            4 => if (len > 0) {
                a.set(i, value);
                b.set(i, value);
                model.items[i] = value;
            },
            5 => {
                const expected = model.pop();
                try testing.expectEqual(expected, a.pop());
                try testing.expectEqual(expected, b.pop());
            },
            6 => if (len > 1) {
                a.sort(Ctx{ .keys = a.constItems(.key) });
                b.sort(Ctx{ .keys = b.constItems(.key) });
                sortModel(model.items);
            },
            else => if (len <= 62) {
                const pair = [_]Row{ value, rowFor(state >> 17, round) };
                try a.appendSlice(&pair);
                try b.appendSlice(&pair);
                try model.appendSliceBounded(&pair);
            },
        }
        try check(&a, &b, model.items);
    }

    var aa: old.Array(Row, 32) = .fromArray(@splat(rowFor(0, 0)));
    var bb: new.Array(Row, 32) = .fromArray(@splat(rowFor(0, 0)));
    var model_exact: [32]Row = @splat(rowFor(0, 0));
    for (&model_exact, 0..) |*row, i| {
        const value = rowFor(@intCast((i * 119) % 13), i);
        aa.set(i, value);
        bb.set(i, value);
        row.* = value;
    }
    for (0..32) |i| {
        aa.swap(i, 31 - i);
        bb.swap(i, 31 - i);
        std.mem.swap(Row, &model_exact[i], &model_exact[31 - i]);
    }
    aa.sort(Ctx{ .keys = aa.constItems(.key) });
    bb.sort(Ctx{ .keys = bb.constItems(.key) });
    sortModel(&model_exact);
    try testing.expectEqual(model_exact, aa.toArray());
    try testing.expectEqual(model_exact, bb.toArray());
}
```
