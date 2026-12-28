# BPOZ-336: narrow standard-library substitutions

- Baseline: `e5cf0eae5a22092e9033cd3f337409a6ecf9b39c`
- Source candidate: `91a2498a2dc735977fe37e8607dfaaa6e7fcec15`
- Native Linux x86-64 musl, pinned Zig 0.17.1 LLVM ReleaseSafe, verified exact stable payload through BPOZ launcher. Focused checks passed.

The changes preserve public interfaces and remove only demonstrated,
overlapping implementations:

- `Uuid.parse` now delegates nibble-group decoding to pinned Zig
  `std.fmt.hexToBytes`, after the same 36-byte length and all four hyphen
  checks. Group widths are even and bounded: only invalid character can
  fail the decode in this use. V7 still uses the same timestamp source and
  keeps the low 48 bits as before, now through standard `mem.writeInt`.
  Random generation, version/variant bits and encoding format are unchanged.
- `fmt.parseBool` needs a literal string map, not the custom generic sparse
  map's public layout, ordered iteration, or customizable key context.
  Standard `StaticStringMap.initComptime` is already available on the exact
  Zig pin. This removes the fmt internal edge to `stdx.static_map`, without
  deprecating that exported module. The accepted Go spellings remain exact.
- `wire.Reader` and `wire.Writer` share their previously identical compile-time
  field-width rule. The context is a compile-time string preserving old
  diagnostics. Byte reading/writing, untrusted-data checked/unchecked
  boundary, cursor rollback, and packed/enum integer handling remain separate.
  PostgreSQL, TLS, and external z53 use the wire module; do not trade its
  compact unchecked path for a stream wrapper. No LEB128 or SIMD change.

These are independent of the queued first tranche and `multi_array`.
Review actual runtime performance of the UUID and bool paths before a
speed claim; the width-rule change is compile-time only. The known
downstream consumers of the wire module make compile-time layout/type
invariants worth testing rather than removing the module.

To qualify, copy the corresponding full stdx `src` trees for the two
pinned revisions under sibling `baseline/`, `candidate/` directories.
The partial source trees also work: `Uuid.zig` needs `random.zig`,
`time.zig` and `time/`; `fmt.zig` needs `fmt/atoi.zig` and on baseline
only, `static_map.zig` plus `bounded_array_hash_map.zig`.
Place the following harness in `compare.zig` alongside both trees.
Use the exact BPOZ launcher and current stable compiler:

```sh
./zig fmt --check candidate/Uuid.zig candidate/fmt.zig candidate/wire.zig
./zig test -fllvm -OReleaseSafe -target x86_64-linux-musl compare.zig
```

The unfiltered standalone suite passed 136/136 tests, including actual
Uuid v4/v7 runtime shape tests and stdx format/wire time dependencies.
All 27,107 independent controls (8,461 boolean spellings/mutations,
18,506 UUID grammar/format, 140 wire width/capacity/endian) passed.
Candidate src physically omits both static_map.zig and
bounded_array_hash_map.zig; baseline includes them and their tests.
Three fuzz tests were discovered by default, not a timed fuzz campaign.
Pinned format check passed. Independent positive oracle SHA-256
`2a7f2cbc5a2ec2b2747b63542f95d65d809ef29ea9b1d951771f276cd5572079`.
End-to-end compile/test 41.298s (36.554s user / 3.804s sys), not a
throughput benchmark.

Seven paired compile-failure controls also passed; both baseline and
candidate status 1 and identical diagnostic messages after source
locations are removed (including duplicate Reader messages). See exact
negative fixture below. No speed, ARM64, Darwin or full-product qualification
claim.

```zig
const std = @import("std");
const old_uuid = @import("baseline/Uuid.zig");
const new_uuid = @import("candidate/Uuid.zig");
const old_fmt = @import("baseline/fmt.zig");
const new_fmt = @import("candidate/fmt.zig");
const old_wire = @import("baseline/wire.zig");
const new_wire = @import("candidate/wire.zig");
const testing = std.testing;

const true_words = [_][]const u8{ "true", "TRUE", "True", "t", "T", "1" };
const false_words = [_][]const u8{ "false", "FALSE", "False", "f", "F", "0" };

fn checkBool(candidate: []const u8) !void {
    var expected: ?bool = null;
    for (true_words) |word| {
        if (std.mem.eql(u8, word, candidate)) expected = true;
    }
    for (false_words) |word| {
        if (std.mem.eql(u8, word, candidate)) expected = false;
    }
    try testing.expectEqual(expected, old_fmt.parseBool(candidate));
    try testing.expectEqual(expected, new_fmt.parseBool(candidate));
}

test "strict bool spellings agree with the finite specification" {
    try checkBool("");
    for (true_words ++ false_words) |word| {
        try checkBool(word);
        var buf: [5]u8 = undefined;
        @memcpy(buf[0..word.len], word);
        for (0..word.len) |i| {
            for (0..256) |b| {
                buf[i] = @intCast(b);
                try checkBool(buf[0..word.len]);
            }
            buf[i] = word[i];
        }
    }
}

fn nibble(x: u8) ?u4 {
    return switch (x) {
        '0'...'9' => @intCast(x - '0'),
        'a'...'f' => @intCast(x - 'a' + 10),
        'A'...'F' => @intCast(x - 'A' + 10),
        else => null,
    };
}

fn referenceUuid(s: []const u8) error{ InvalidLength, InvalidHyphen, InvalidCharacter }![16]u8 {
    if (s.len != 36) return error.InvalidLength;
    for ([_]usize{ 8, 13, 18, 23 }) |at| if (s[at] != '-') return error.InvalidHyphen;
    var bytes: [16]u8 = undefined;
    var count: usize = 0;
    var hi: ?u4 = null;
    for (s, 0..) |byte, index| {
        if (index == 8 or index == 13 or index == 18 or index == 23) continue;
        const n = nibble(byte) orelse return error.InvalidCharacter;
        if (hi) |upper| {
            bytes[count] = (@as(u8, upper) << 4) | @as(u8, n);
            count += 1;
            hi = null;
        } else hi = n;
    }
    return bytes;
}

fn checkUuid(raw: []const u8) !void {
    const a = old_uuid.parse(raw);
    const b = new_uuid.parse(raw);
    if (referenceUuid(raw)) |expected| {
        const aa = try a;
        const bb = try b;
        try testing.expectEqual(expected, aa.bytes);
        try testing.expectEqual(expected, bb.bytes);
        var as: [36]u8 = undefined;
        var bs: [36]u8 = undefined;
        var aw: std.Io.Writer = .fixed(&as);
        var bw: std.Io.Writer = .fixed(&bs);
        try aa.format(&aw);
        try bb.format(&bw);
        try testing.expectEqualStrings(aw.buffered(), bw.buffered());
        for (bw.buffered(), raw) |x, y| try testing.expectEqual(std.ascii.toLower(y), x);
    } else |err| {
        if (a) |_| return error.OldUnexpectedSuccess else |e| try testing.expectEqualStrings(@errorName(err), @errorName(e));
        if (b) |_| return error.NewUnexpectedSuccess else |e| try testing.expectEqualStrings(@errorName(err), @errorName(e));
    }
}

test "canonical UUID grammar and rendering at every byte position" {
    const seeds = [_][36]u8{
        "01234567-89ab-cdef-0123-456789abcdef".*,
        "FEDCBA98-7654-3210-FEDC-BA9876543210".*,
    };
    for (seeds) |seed| {
        try checkUuid(&seed);
        var mutated = seed;
        for (0..seed.len) |i| {
            for (0..256) |b| {
                mutated[i] = @intCast(b);
                try checkUuid(&mutated);
            }
            mutated[i] = seed[i];
        }
        for (0..seed.len) |n| try checkUuid(seed[0..n]);
    }
}

fn compareWire(comptime order: std.builtin.Endian, comptime T: type, value: T) !void {
    const width = @divExact(@bitSizeOf(T), 8);
    const Raw = @Int(.unsigned, @bitSizeOf(T));
    const repr: Raw = switch (@typeInfo(T)) {
        .@"enum" => @bitCast(@backingInt(value)),
        else => @bitCast(value),
    };
    var expected: [width]u8 = undefined;
    std.mem.writeInt(Raw, &expected, repr, order);
    for (3..3 + width + 2) |cap| {
        var x: [32]u8 = @splat(0xa5);
        var y: [32]u8 = @splat(0xa5);
        var wa: old_wire.Writer(order) = .init(x[0..cap]);
        var wb: new_wire.Writer(order) = .init(y[0..cap]);
        try wa.advance(3);
        try wb.advance(3);
        if (cap - 3 < width) {
            try testing.expectError(error.NoSpaceLeft, wa.append(T, value));
            try testing.expectError(error.NoSpaceLeft, wb.append(T, value));
            try testing.expectEqual(@as(usize, 3), wa.end);
            try testing.expectEqual(wa.end, wb.end);
            const untouched: [32]u8 = @splat(0xa5);
            try testing.expectEqual(untouched, x);
        } else {
            try wa.append(T, value);
            try wb.append(T, value);
            try testing.expectEqualSlices(u8, &expected, y[3..][0..width]);
            try testing.expectEqual(@as(usize, 3 + width), wa.end);
            try testing.expectEqual(wa.end, wb.end);
        }
        try testing.expectEqual(x, y);

        @memcpy(x[3..][0..width], &expected);
        var ra: old_wire.Reader(order) = .init(x[0..cap]);
        var rb: new_wire.Reader(order) = .init(x[0..cap]);
        try ra.skip(3);
        try rb.skip(3);
        if (cap - 3 < width) {
            try testing.expectError(error.UnexpectedEof, ra.peek(T));
            try testing.expectError(error.UnexpectedEof, rb.peek(T));
            try testing.expectError(error.UnexpectedEof, ra.read(T));
            try testing.expectError(error.UnexpectedEof, rb.read(T));
            try testing.expectEqual(@as(usize, 3), ra.end);
            try testing.expectEqual(ra.end, rb.end);
        } else {
            try testing.expectEqual(value, try ra.peek(T));
            try testing.expectEqual(value, try rb.peek(T));
            try testing.expectEqual(@as(usize, 3), ra.end);
            try testing.expectEqual(ra.end, rb.end);
            try testing.expectEqual(value, try ra.read(T));
            try testing.expectEqual(value, try rb.read(T));
            try testing.expectEqual(@as(usize, 3 + width), rb.end);
        }
    }
}

test "Wire width validation preserves checks and standard integer representations" {
    const E = enum(u16) { begin = 0x1234, _ };
    const Pack = packed struct(u24) { count: u9, mode: u3, flags: u12 };
    inline for (.{ .little, .big }) |order| {
        try compareWire(order, u8, 0x7f);
        try compareWire(order, i16, -32199);
        try compareWire(order, u24, 0xab1234);
        try compareWire(order, i24, -109733);
        try compareWire(order, u48, 0x8fb12ca912de);
        try compareWire(order, u128, 0x1234567890abcdef1234567890abcdef);
        try compareWire(order, i128, -9999111122223333444555666);
        try compareWire(order, E, @fromBackingInt(0x6162));
        try compareWire(order, Pack, .{ .count = 41, .mode = 5, .flags = 0xabc });
    }
}
```

## Paired negative controls

Save this identical source as `wire_negative.zig` inside each of the
two fixture trees. For each of the seven named tests, run both arms with
the pinned `./zig test -fllvm -OReleaseSafe -target x86_64-linux-musl
ARM/wire_negative.zig --test-filter TEST_NAME`. Require exit status 1 and
the same complete `wire.Reader` or `wire.Writer` diagnostic text after
removing source location prefixes. Negative source SHA-256:
`725e0f31700c83cb9f393e3255ac5375c2c039bb0aed5b5e5d91db01e1e654a2`.

```zig
const wire = @import("wire.zig");

const Plain = struct { x: u8 };
const Bits = packed struct(u7) { x: u7 };
const Closed = enum(u8) { yes = 1 };

test "writer_plain" {
    var bytes: [8]u8 = undefined;
    var w: wire.Writer(.little) = .init(&bytes);
    try w.append(Plain, .{ .x = 1 });
}

test "reader_plain" {
    var r: wire.Reader(.little) = .init(&.{1});
    _ = try r.read(Plain);
}

test "writer_packed_bits" {
    var bytes: [8]u8 = undefined;
    var w: wire.Writer(.little) = .init(&bytes);
    try w.append(Bits, .{ .x = 1 });
}

test "reader_packed_bits" {
    var r: wire.Reader(.little) = .init(&.{1});
    _ = try r.read(Bits);
}

test "writer_unsupported_float" {
    var bytes: [8]u8 = undefined;
    var w: wire.Writer(.little) = .init(&bytes);
    try w.append(f32, 1.0);
}

test "reader_unsupported_float" {
    var r: wire.Reader(.little) = .init(&.{ 1, 2, 3, 4 });
    _ = try r.read(f32);
}

test "reader_exhaustive_enum" {
    var r: wire.Reader(.little) = .init(&.{1});
    _ = try r.read(Closed);
}
```

Observed identical refusals on both arms:

```text
wire.Writer: wire_negative.Plain has no wire form; only a packed struct does
wire.Reader: wire_negative.Plain has no wire form; only a packed struct does
wire.Writer: wire_negative.Bits is not a whole number of bytes
wire.Reader: wire_negative.Bits is not a whole number of bytes
wire.Writer: unsupported type f32
wire.Reader: unsupported type f32
wire.Reader: enum wire_negative.Closed must be non-exhaustive, so the caller validates an unknown tag
```
