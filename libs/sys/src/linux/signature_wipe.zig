//! Pure selective signature removal. The caller supplies immutable geometry,
//! signed requested offsets and a positioned reader/writer. No pathname,
//! descriptor, device, or privilege operations. Recognition is exclusively
//! the existing device_signatures scanner.
const std = @import("std");
const signatures = @import("device_signatures.zig");

pub const Outcome = union(enum) {
    done,
    negative_offset: i64,
    unknown_offset: u64,
    changed_offset: u64,
};

/// The host adapter must use this validation before acquiring any image.
/// Keep the first negative argument and never let it become an unsigned
/// offset. The full pure operation also calls this function first.
pub fn validateOffsets(offsets: []const i64) ?Outcome {
    for (offsets) |offset| {
        if (offset < 0) return .{ .negative_offset = offset };
    }
    return null;
}

fn find(matches: *const signatures.Matches, offset: u64) ?signatures.Match {
    for (matches.items()) |item| {
        if (item.offset == offset) return item;
        if (item.offset > offset) break;
    }
    return null;
}

/// Match the pinned XSH order: validate every requested signed offset,
/// recognize the image once, resolve all selections, reread all selected
/// magic, then zero exact magic spans in requested order (including
/// duplicate requests), and sync. Bounds are inherited from recognition
/// and checked again before every preflight read. No writes happen on any
/// negative, unknown or changed selection. A driver error stops immediately;
/// already completed or partially completed writes are not rolled back.
pub fn wipeWith(size: u64, sector: u16, offsets: []const i64, driver: anytype) !Outcome {
    if (validateOffsets(offsets)) |invalid| return invalid;
    const matches = try signatures.scan(driver, size, sector);
    return wipeRecognized(size, &matches, offsets, driver);
}

const zero_magic: [10]u8 = @splat(0);

fn wipeRecognized(size: u64, matches: *const signatures.Matches, offsets: []const i64, driver: anytype) !Outcome {
    // Resolve all, even when an earlier valid capture has already changed.
    // The scanner's bounded result is immutable; repeated lookups avoid
    // allocating an unbounded vector for callers sending duplicate offsets.
    for (offsets) |requested| {
        const offset: u64 = @intCast(requested);
        const match = find(matches, offset) orelse return .{ .unknown_offset = offset };
        if (match.magic.len == 0 or match.magic.len > zero_magic.len or
            offset > size or match.magic.len > size - offset) return error.InvalidMatch;
    }
    for (offsets) |requested| {
        const offset: u64 = @intCast(requested);
        const item = find(matches, offset).?;
        var storage: [zero_magic.len]u8 = undefined;
        const current = storage[0..item.magic.len];
        if (!try driver.readAt(offset, current) or !std.mem.eql(u8, current, item.magic))
            return .{ .changed_offset = offset };
    }
    for (offsets) |requested| {
        const offset: u64 = @intCast(requested);
        const item = find(matches, offset).?;
        try driver.writeAt(offset, zero_magic[0..item.magic.len]);
    }
    try driver.sync();
    return .done;
}

const testing = std.testing;
const fixture = @import("device_signatures_fixture.zig");

const Event = union(enum) {
    read: Span,
    write: Span,
    sync,

    const Span = struct { offset: u64, len: usize };
};

const MemoryDriver = struct {
    bytes: []u8,
    trace: [256]Event = undefined,
    count: usize = 0,
    fail_at: ?usize = null,
    partial_write: bool = false,
    short_at: ?usize = null,

    fn note(self: *@This(), event: Event) error{Injected}!void {
        const index = self.count;
        self.trace[index] = event;
        self.count += 1;
        if (self.fail_at == index) return error.Injected;
    }

    pub fn readAt(self: *@This(), offset: u64, out: []u8) !bool {
        const index = self.count;
        try self.note(.{ .read = .{ .offset = offset, .len = out.len } });
        if (self.short_at == index) return false;
        return (signatures.BytesReader{ .bytes = self.bytes }).readAt(offset, out);
    }

    pub fn writeAt(self: *@This(), offset: u64, bytes: []const u8) !void {
        const start: usize = @intCast(offset);
        self.note(.{ .write = .{ .offset = offset, .len = bytes.len } }) catch |err| {
            if (self.partial_write) @memcpy(self.bytes[start..][0..1], bytes[0..1]);
            return err;
        };
        @memcpy(self.bytes[start..][0..bytes.len], bytes);
    }

    pub fn sync(self: *@This()) !void {
        try self.note(.sync);
    }
};

const request_order = [_]i64{ 4086, 0, 4086, 1080 };
const expected_writes = [_]Event{
    .{ .write = .{ .offset = 4086, .len = 10 } },
    .{ .write = .{ .offset = 0, .len = 4 } },
    .{ .write = .{ .offset = 4086, .len = 10 } },
    .{ .write = .{ .offset = 1080, .len = 2 } },
};
const expected_suffix = [_]Event{
    .{ .read = .{ .offset = 4086, .len = 10 } },
    .{ .read = .{ .offset = 0, .len = 4 } },
    .{ .read = .{ .offset = 4086, .len = 10 } },
    .{ .read = .{ .offset = 1080, .len = 2 } },
    expected_writes[0],
    expected_writes[1],
    expected_writes[2],
    expected_writes[3],
    .sync,
};

fn initialBytes() [8192]u8 {
    var image: [8192]u8 = @splat(0x6d);
    @memcpy(image[0..4], "XFSB");
    @memcpy(image[1080..1082], "\x53\xef");
    @memcpy(image[4086..4096], "SWAPSPACE2");
    return image;
}

fn applyWrites(image: []u8, events: []const Event) void {
    for (events) |event| switch (event) {
        .write => |span| @memset(image[@intCast(span.offset)..][0..span.len], 0),
        else => {},
    };
}

test "recognition and selective wipe preserve request order duplicates and untouched bytes" {
    const original = initialBytes();
    var image = original;
    var driver: MemoryDriver = .{ .bytes = &image };
    try testing.expectEqualDeep(@as(Outcome, .done), try wipeWith(image.len, 512, &request_order, &driver));
    try testing.expectEqualDeep(&expected_suffix, driver.trace[driver.count - expected_suffix.len .. driver.count]);
    var expected = original;
    applyWrites(&expected, &expected_writes);
    try testing.expectEqualSlices(u8, &expected, &image);
    try testing.expectEqual(@as(usize, 0), signatures.scanBytes(&image).items().len);
}

test "negative and unknown selections cannot mutate a partially valid request" {
    const original = initialBytes();
    var image = original;
    var negative: MemoryDriver = .{ .bytes = &image };
    try testing.expectEqualDeep(Outcome{ .negative_offset = -2 }, try wipeWith(image.len, 512, &.{ 0, -2, -1 }, &negative));
    try testing.expectEqual(@as(usize, 0), negative.count);
    try testing.expectEqualSlices(u8, &original, &image);
    var unknown: MemoryDriver = .{ .bytes = &image };
    try testing.expectEqualDeep(Outcome{ .unknown_offset = 1 }, try wipeWith(image.len, 512, &.{ 0, 1, 4086 }, &unknown));
    try testing.expect(unknown.count > 0);
    for (unknown.trace[0..unknown.count]) |event| try testing.expect(event == .read);
    try testing.expectEqualSlices(u8, &original, &image);

    // Unknown selection takes precedence even when a valid magic would
    // fail a subsequent reread. No preflight read is allowed yet.
    const matches = signatures.scanBytes(&original);
    image[0] = 0;
    const changed = image;
    var driver: MemoryDriver = .{ .bytes = &image };
    try testing.expectEqualDeep(Outcome{ .unknown_offset = 1 }, try wipeRecognized(image.len, &matches, &.{ 0, 1 }, &driver));
    try testing.expectEqual(@as(usize, 0), driver.count);
    try testing.expectEqualSlices(u8, &changed, &image);
}

test "all selected magic is checked before the first zero write" {
    const original = initialBytes();
    const matches = signatures.scanBytes(&original);
    var image = original;
    image[1080] = 0x54; // A later recognized magic changed after the scan.
    const changed = image;
    var driver: MemoryDriver = .{ .bytes = &image };
    try testing.expectEqualDeep(Outcome{ .changed_offset = 1080 }, try wipeRecognized(image.len, &matches, &request_order, &driver));
    try testing.expectEqualDeep(expected_suffix[0..4], driver.trace[0..driver.count]);
    try testing.expectEqualSlices(u8, &changed, &image);

    image = original;
    driver = .{ .bytes = &image, .short_at = 3 };
    try testing.expectEqualDeep(Outcome{ .changed_offset = 1080 }, try wipeRecognized(image.len, &matches, &request_order, &driver));
    try testing.expectEqualDeep(expected_suffix[0..4], driver.trace[0..driver.count]);
    try testing.expectEqualSlices(u8, &original, &image);
}

test "every first read write and sync fault stops in order without rollback" {
    const original = initialBytes();
    var normal_image = original;
    var normal: MemoryDriver = .{ .bytes = &normal_image };
    try testing.expectEqualDeep(@as(Outcome, .done), try wipeWith(normal_image.len, 512, &request_order, &normal));
    const baseline = normal.trace[0..normal.count];
    for (baseline, 0..) |_, at| {
        var image = original;
        var driver: MemoryDriver = .{ .bytes = &image, .fail_at = at };
        try testing.expectError(error.Injected, wipeWith(image.len, 512, &request_order, &driver));
        try testing.expectEqualDeep(baseline[0 .. at + 1], driver.trace[0..driver.count]);
        var expected = original;
        applyWrites(&expected, baseline[0..at]);
        try testing.expectEqualSlices(u8, &expected, &image);
    }

    const first_write = baseline.len - expected_suffix.len + 4;
    var partial = original;
    var driver: MemoryDriver = .{ .bytes = &partial, .fail_at = first_write, .partial_write = true };
    try testing.expectError(error.Injected, wipeWith(partial.len, 512, &request_order, &driver));
    try testing.expectEqualDeep(baseline[0 .. first_write + 1], driver.trace[0..driver.count]);
    var expected = original;
    expected[4086] = 0;
    try testing.expectEqualSlices(u8, &expected, &partial);
    std.debug.print("{d} injected first-fault positions plus partial-write control\n", .{baseline.len});
}

test "empty selection still scans and syncs; invalid geometry never writes" {
    const original = initialBytes();
    var image = original;
    var driver: MemoryDriver = .{ .bytes = &image };
    try testing.expectEqualDeep(@as(Outcome, .done), try wipeWith(image.len, 512, &.{}, &driver));
    try testing.expect(driver.count > 1 and driver.trace[driver.count - 1] == .sync);
    for (driver.trace[0 .. driver.count - 1]) |event| try testing.expect(event == .read);
    try testing.expectEqualSlices(u8, &original, &image);
    driver = .{ .bytes = &image };
    try testing.expectError(error.InvalidSectorSize, wipeWith(image.len, 513, &.{0}, &driver));
    try testing.expectEqual(@as(usize, 0), driver.count);
    try testing.expectEqualSlices(u8, &original, &image);
}

// The existing 92 pinned Rust recognition fixtures and four separately
// identified 4-KiB model fixtures are immutable sparse byte inputs. The
// driver records only zero spans and overlays them on reads, so even the
// 256 GiB signature offset consumes no real image or large allocation.
const SparseDriver = struct {
    case: fixture.Case,
    writes: [signatures.max_matches * 2]Event.Span = undefined,
    count: usize = 0,
    synced: bool = false,

    pub fn readAt(self: *@This(), offset: u64, out: []u8) !bool {
        if (offset > self.case.size or out.len > self.case.size - offset) return false;
        @memset(out, 0);
        const end = offset + out.len;
        for (self.case.patches) |patch| {
            const start = @max(offset, patch.offset);
            const stop = @min(end, patch.offset + patch.bytes.len);
            if (start >= stop) continue;
            @memcpy(out[@intCast(start - offset)..][0..@intCast(stop - start)], patch.bytes[@intCast(start - patch.offset)..][0..@intCast(stop - start)]);
        }
        for (self.writes[0..self.count]) |span| {
            const start = @max(offset, span.offset);
            const stop = @min(end, span.offset + span.len);
            if (start < stop) @memset(out[@intCast(start - offset)..][0..@intCast(stop - start)], 0);
        }
        return true;
    }

    pub fn writeAt(self: *@This(), offset: u64, bytes: []const u8) !void {
        try testing.expect(!self.synced);
        try testing.expect(offset <= self.case.size and bytes.len <= self.case.size - offset);
        for (bytes) |byte| try testing.expectEqual(@as(u8, 0), byte);
        self.writes[self.count] = .{ .offset = offset, .len = bytes.len };
        self.count += 1;
    }

    pub fn sync(self: *@This()) !void {
        try testing.expect(!self.synced);
        self.synced = true;
    }
};

test "selective wipe derives only the exact recognized magic spans over all sparse scanner fixtures" {
    try testing.expectEqual(@as(usize, 92), fixture.cases.len);
    try testing.expectEqual(@as(usize, 4), fixture.geometry_cases.len);
    var total_writes: usize = 0;
    for (fixture.cases ++ fixture.geometry_cases) |case| {
        var driver: SparseDriver = .{ .case = case };
        var offsets: [signatures.max_matches * 2]i64 = undefined;
        var count: usize = 0;
        // Wipe every expected witness in reverse order, twice. The model
        // derives expected offsets/magic from the separate recognized fixture,
        // not from the candidate's scanner output.
        for (0..2) |_| {
            for (0..case.expected.len) |i| {
                offsets[count] = @intCast(case.expected[case.expected.len - 1 - i].offset);
                count += 1;
            }
        }
        try testing.expectEqualDeep(@as(Outcome, .done), try wipeWith(case.size, case.sector_size, offsets[0..count], &driver));
        try testing.expect(driver.synced);
        try testing.expectEqual(count, driver.count);
        total_writes += count;
        for (driver.writes[0..count], 0..) |actual, i| {
            const expected = case.expected[case.expected.len - 1 - i % case.expected.len];
            try testing.expectEqual(expected.offset, actual.offset);
            try testing.expectEqual(expected.magic.len, actual.len);
            var got: [zero_magic.len]u8 = undefined;
            const bytes = got[0..actual.len];
            try testing.expect(try driver.readAt(actual.offset, bytes));
            try testing.expectEqualSlices(u8, zero_magic[0..actual.len], bytes);
        }
    }
    std.debug.print("92 pinned + 4 model sparse recognized fixtures, {d} exact ordered zero spans\n", .{total_writes});
}

test "selective GPT wipe does not erase the other valid header" {
    const gpt = for (fixture.cases) |case| {
        if (std.mem.eql(u8, case.name, "gpt-primary-and-backup")) break case;
    } else unreachable;
    var driver: SparseDriver = .{ .case = gpt };
    try testing.expectEqualDeep(@as(Outcome, .done), try wipeWith(gpt.size, gpt.sector_size, &.{512}, &driver));
    const remaining = try signatures.scan(&driver, gpt.size, gpt.sector_size);
    var seen_backup = false;
    for (remaining.items()) |item| {
        try testing.expect(item.offset != 512);
        if (item.offset == 130560 and item.format == .gpt) seen_backup = true;
    }
    try testing.expect(seen_backup);
}
