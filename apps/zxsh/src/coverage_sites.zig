//! Source observations attached to a test preparation, not to its IR or cache.
const std = @import("std");
const Span = @import("source.zig").Span;

pub const Kind = enum(u8) { statement, procedure, if_true, if_false };
pub const Site = struct {
    pc: u32,
    span: Span,
    kind: Kind,

    fn lessThan(_: void, a: Site, b: Site) bool {
        if (a.pc != b.pc) return a.pc < b.pc;
        if (a.kind != b.kind) return @backingInt(a.kind) < @backingInt(b.kind);
        if (a.span.start != b.span.start) return a.span.start < b.span.start;
        return a.span.end < b.span.end;
    }

    fn same(a: Site, b: Site) bool {
        return a.pc == b.pc and a.kind == b.kind and
            a.span.start == b.span.start and a.span.end == b.span.end;
    }
};

pub const max_sites = 256 * 1024;

/// Rich direct-child observations are deliberately outside Site, Plan and all
/// cache fingerprints. Neither the parent collector nor ordinary lowering
/// allocates or consumes this sidecar.
pub const ChildRecorder = struct {
    pub const Decision = struct {
        pc: u32,
        span: Span,
        kind: @This().Kind,

        pub const Kind = enum { loop, propagate_result, propagate_failure, jobs_binding };
    };
    pub const Definition = struct { function: u32, span: Span };

    decisions: std.ArrayList(Decision) = .empty,
    statements: std.ArrayList(Site) = .empty,
    definitions: std.ArrayList(Definition) = .empty,
    unsupported: bool = false,

    pub fn statement(self: *ChildRecorder, arena: std.mem.Allocator, site: Site) !void {
        if (self.unsupported) return;
        if (self.statements.items.len == max_sites) {
            self.unsupported = true;
            return;
        }
        try self.statements.append(arena, site);
    }

    pub fn decision(self: *ChildRecorder, arena: std.mem.Allocator, site: Decision) !void {
        if (self.unsupported) return;
        if (self.decisions.items.len == max_sites) {
            self.unsupported = true;
            return;
        }
        try self.decisions.append(arena, site);
    }

    pub fn definition(self: *ChildRecorder, arena: std.mem.Allocator, item: Definition) !void {
        if (self.unsupported) return;
        if (self.definitions.items.len == max_sites) {
            self.unsupported = true;
            return;
        }
        try self.definitions.append(arena, item);
    }
};

/// Recorder.add records into this independent optional sidecar before the
/// legacy refusal check. Only a genuine semantic refusal
/// belongs to a single known function start. Capacity and malformed-PC errors
/// invalidate the entire sidecar; they must never be treated as unselected.
pub const SelectedRecorder = struct {
    observations: std.ArrayList(Site) = .empty,
    refusals: std.AutoHashMapUnmanaged(u32, void) = .empty,
    hard_failed: bool = false,

    pub fn record(self: *SelectedRecorder, arena: std.mem.Allocator, site: Site) error{OutOfMemory}!void {
        if (self.hard_failed) return;
        if (self.observations.items.len == max_sites or site.span.start > site.span.end) {
            self.hard_failed = true;
            return;
        }
        try self.observations.append(arena, site);
    }
    pub fn refuseFunction(self: *SelectedRecorder, arena: std.mem.Allocator, code_start: u32) error{OutOfMemory}!void {
        if (self.hard_failed or self.refusals.contains(code_start)) return;
        if (self.refusals.count() == max_sites) {
            self.hard_failed = true;
            return;
        }
        try self.refusals.put(arena, code_start, {});
    }
    pub fn hardRefusal(self: *SelectedRecorder) void {
        self.hard_failed = true;
    }
};

pub const Recorder = struct {
    child: ?*ChildRecorder = null,
    /// Opt-in selected-leaf proof only; ordinary coverage never installs it.
    selected: ?*SelectedRecorder = null,
    sites: std.ArrayList(Site) = .empty,
    unsupported: bool = false,

    pub fn add(self: *Recorder, arena: std.mem.Allocator, site: Site) !void {
        if (self.selected) |selected| try selected.record(arena, site);
        if (self.unsupported) return;
        if (self.sites.items.len == max_sites) {
            self.hardRefusal();
            return;
        }
        if (self.child) |child| {
            if (site.kind == .statement) try child.statement(arena, site);
        }
        try self.sites.append(arena, site);
    }

    /// A semantic refusal of the current lowered function stays fatal to
    /// legacy coverage. The independent optional proof records its exact
    /// function start without converting a hard failure into a soft one.
    pub fn semanticRefusal(self: *Recorder, arena: std.mem.Allocator, code_start: u32) error{OutOfMemory}!void {
        self.unsupported = true;
        if (self.selected) |selected| try selected.refuseFunction(arena, code_start);
    }

    pub fn hardRefusal(self: *Recorder) void {
        self.unsupported = true;
        if (self.selected) |selected| selected.hardRefusal();
    }

    /// Each PC denotes a real dispatch in exactly this lowered program.
    /// Several real source observations can share the same dispatch.
    pub fn finish(self: *Recorder, code_len: usize) error{UnsupportedCoverage}!Plan {
        if (self.unsupported) return error.UnsupportedCoverage;
        const n = std.math.cast(u32, code_len) orelse return error.UnsupportedCoverage;
        std.mem.sort(Site, self.sites.items, {}, Site.lessThan);
        var written: usize = 0;
        for (self.sites.items) |site| {
            if (site.pc >= n or site.span.start > site.span.end) return error.UnsupportedCoverage;
            if (written != 0 and site.same(self.sites.items[written - 1])) continue;
            self.sites.items[written] = site;
            written += 1;
        }
        self.sites.shrinkRetainingCapacity(written);
        return .{ .code_len = n, .sites = self.sites.items };
    }
};

pub const File = struct {
    path: []const u8,
    text: []const u8,
};

pub const Plan = struct {
    code_len: u32,
    sites: []const Site,

    pub fn traceSize(self: Plan) usize {
        return self.code_len / 8 + @as(usize, @intFromBool(self.code_len % 8 != 0));
    }

    pub fn pcMask(self: Plan, arena: std.mem.Allocator) ![]const u8 {
        const mask = try arena.alloc(u8, self.traceSize());
        @memset(mask, 0);
        for (self.sites) |site| mask[site.pc / 8] |= @as(u8, 1) << @as(u3, @truncate(site.pc));
        return mask;
    }

    /// Sorted unique real branch target PCs. A non-branch run never
    /// allocates a count vector.
    pub fn branchPcs(self: Plan, arena: std.mem.Allocator) ![]const u32 {
        var pcs: std.ArrayList(u32) = .empty;
        for (self.sites) |site| {
            if (site.kind != .if_true and site.kind != .if_false) continue;
            if (pcs.getLastOrNull()) |last| if (last == site.pc) continue;
            try pcs.append(arena, site.pc);
        }
        return pcs.items;
    }

    /// Parent and worker independently prepare a test image. Bind the bit
    /// positions to the same loaded source closure and source-site plan.
    /// Length-prefix all variable-width inputs, and retain actual load order.
    pub fn fingerprint(self: Plan, files: []const File) [32]u8 {
        var hash = std.crypto.hash.sha2.Sha256.init(.{});
        hash.update("zxsht.coverage.source-sites.v1\x00");
        putInt(&hash, files.len);
        for (files) |file| {
            putBytes(&hash, file.path);
            putBytes(&hash, file.text);
        }
        putInt(&hash, self.code_len);
        putInt(&hash, self.sites.len);
        for (self.sites) |site| {
            putInt(&hash, site.pc);
            putInt(&hash, site.span.start);
            putInt(&hash, site.span.end);
            hash.update(&.{@backingInt(site.kind)});
        }
        return hash.finalResult();
    }
};

fn putInt(hash: *std.crypto.hash.sha2.Sha256, value: u64) void {
    var encoded: [8]u8 = undefined;
    std.mem.writeInt(u64, &encoded, value, .little);
    hash.update(&encoded);
}

fn putBytes(hash: *std.crypto.hash.sha2.Sha256, value: []const u8) void {
    putInt(hash, value.len);
    hash.update(value);
}

test "sort and deduplicate real observation sites without losing distinct spans" {
    const t = std.testing;
    var storage: std.heap.ArenaAllocator = .init(t.allocator);
    defer storage.deinit();
    const arena = storage.allocator();
    var recorder: Recorder = .{};
    const a: Site = .{ .pc = 8, .span = .{ .start = 12, .end = 18 }, .kind = .statement };
    const b: Site = .{ .pc = 2, .span = .{ .start = 4, .end = 6 }, .kind = .statement };
    const c: Site = .{ .pc = 2, .span = .{ .start = 4, .end = 6 }, .kind = .procedure };
    try recorder.add(arena, a);
    try recorder.add(arena, c);
    try recorder.add(arena, b);
    try recorder.add(arena, a);
    const plan = try recorder.finish(9);
    try t.expectEqualSlices(Site, &.{ b, c, a }, plan.sites);
    try t.expectEqualSlices(u8, &.{ 4, 1 }, try plan.pcMask(arena));
}

test "coverage identity changes for an edited import, load order or site" {
    const t = std.testing;
    const root: File = .{ .path = "/root/test.xsh", .text = "use dep" };
    const dep: File = .{ .path = "/root/dep.xsh", .text = "24" };
    const edit: File = .{ .path = dep.path, .text = "25" };
    const plan: Plan = .{ .code_len = 4, .sites = &.{
        .{ .pc = 2, .span = .{ .start = 0, .end = 7 }, .kind = .statement },
    } };
    const edit_site: Plan = .{ .code_len = 4, .sites = &.{
        .{ .pc = 3, .span = .{ .start = 0, .end = 7 }, .kind = .statement },
    } };
    const matching = plan.fingerprint(&.{ root, dep });
    try t.expectEqual(matching, plan.fingerprint(&.{ root, dep }));
    for ([_][32]u8{
        plan.fingerprint(&.{ root, edit }),
        plan.fingerprint(&.{ dep, root }),
        edit_site.fingerprint(&.{ root, dep }),
        plan.fingerprint(&.{.{ .path = root.path, .text = root.text ++ dep.path ++ dep.text }}),
    }) |different| try t.expect(!std.mem.eql(u8, &matching, &different));
}

test "out-of-range PCs and inverted source spans do not produce a plan" {
    const t = std.testing;
    var storage: std.heap.ArenaAllocator = .init(t.allocator);
    defer storage.deinit();
    const arena = storage.allocator();
    for ([_]Site{
        .{ .pc = 7, .span = .{ .start = 1, .end = 1 }, .kind = .statement },
        .{ .pc = 0, .span = .{ .start = 2, .end = 1 }, .kind = .statement },
    }) |bad| {
        var recorder: Recorder = .{};
        try recorder.add(arena, bad);
        try t.expectError(error.UnsupportedCoverage, recorder.finish(7));
    }
}

test "count actual distinct branch target PCs and retain shared source sites" {
    var storage: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer storage.deinit();
    const arena = storage.allocator();
    const origin: Span = .{ .start = 1, .end = 20 };
    var recorder: Recorder = .{};
    try recorder.add(arena, .{ .pc = 2, .span = origin, .kind = .if_true });
    try recorder.add(arena, .{ .pc = 7, .span = origin, .kind = .if_false });
    try recorder.add(arena, .{ .pc = 2, .span = origin, .kind = .if_true });
    try recorder.add(arena, .{ .pc = 2, .span = .{ .start = 5, .end = 10 }, .kind = .statement });
    const plan = try recorder.finish(8);
    try std.testing.expectEqual(@as(usize, 3), plan.sites.len);
    try std.testing.expectEqualSlices(u8, &.{0b10000100}, try plan.pcMask(arena));
    try std.testing.expectEqualSlices(u32, &.{ 2, 7 }, try plan.branchPcs(arena));
    const other: Plan = .{ .code_len = 8, .sites = &.{
        .{ .pc = 2, .span = origin, .kind = .statement },
    } };
    try std.testing.expectEqualSlices(u32, &.{}, try other.branchPcs(arena));
}


test "selected sidecar keeps actual later sites after legacy semantic refusal" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    var sidecar: SelectedRecorder = .{};
    var recorder: Recorder = .{ .selected = &sidecar };
    const first: Site = .{ .pc = 1, .span = .{ .start = 0, .end = 3 }, .kind = .statement };
    const later: Site = .{ .pc = 7, .span = .{ .start = 8, .end = 13 }, .kind = .procedure };
    try recorder.add(arena, first);
    try recorder.semanticRefusal(arena, 4);
    try recorder.add(arena, later);
    try std.testing.expect(recorder.unsupported);
    try std.testing.expectError(error.UnsupportedCoverage, recorder.finish(8));
    try std.testing.expectEqual(@as(usize, 1), recorder.sites.items.len);
    try std.testing.expectEqualSlices(Site, &.{ first, later }, sidecar.observations.items);
    try std.testing.expect(sidecar.refusals.contains(4));
    try std.testing.expect(!sidecar.hard_failed);
    recorder.hardRefusal();
    try recorder.semanticRefusal(arena, 7);
    try recorder.add(arena, later);
    try std.testing.expect(sidecar.hard_failed);
    try std.testing.expect(!sidecar.refusals.contains(7));
    try std.testing.expectEqual(@as(usize, 2), sidecar.observations.items.len);
}

test "selected sidecar hard overflow does not weaken legacy or selected refusal" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    var sidecar: SelectedRecorder = .{};
    var recorder: Recorder = .{ .selected = &sidecar };
    try recorder.sites.resize(arena, max_sites);
    try recorder.add(arena, .{ .pc = 0, .span = .{ .start = 0, .end = 1 }, .kind = .statement });
    try std.testing.expect(recorder.unsupported);
    try std.testing.expect(sidecar.hard_failed);
    try std.testing.expectError(error.UnsupportedCoverage, recorder.finish(1));
    var ordinary: Recorder = .{};
    try ordinary.semanticRefusal(arena, 0);
    try ordinary.add(arena, .{ .pc = 0, .span = .{ .start = 0, .end = 1 }, .kind = .statement });
    try std.testing.expectEqual(@as(usize, 0), ordinary.sites.items.len);
    try std.testing.expectError(error.UnsupportedCoverage, ordinary.finish(1));
}
