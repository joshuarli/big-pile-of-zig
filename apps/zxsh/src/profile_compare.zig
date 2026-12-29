//! Compare two real xsht-profile/1 attribution reports. This does not
//! generate profile observations or approximate runtime counters.
const std = @import("std");

pub const Location = struct { start: usize };
pub const Site = struct {
    kind: []const u8,
    name: []const u8,
    file: []const u8,
    definition_span: ?Location = null,
    call_site_span: ?Location = null,
    calls: u64,
    inclusive_ns: u64,
    exclusive_ns: u64,
};
pub const Completeness = struct {
    mode: ?[]const u8 = null,
    dropped: ?u64 = null,
    omitted_path_calls: ?u64 = null,
    overhead_ns_per_hook: ?u64 = null,
};
pub const Input = struct {
    format: []const u8,
    execution_status: ?u8 = null,
    complete: ?bool = null,
    completeness: ?Completeness = null,
    sites: ?[]const Site = null,
};
pub const Outcome = enum {
    clean,
    regressed,
    inconclusive,

    pub fn status(self: Outcome) u8 {
        return switch (self) {
            .clean => 0,
            .regressed => 1,
            .inconclusive => 3,
        };
    }
};
pub const Row = struct {
    kind: []const u8,
    name: []const u8,
    file: []const u8,
    definition_start: ?usize,
    new_definition_start: ?usize,
    match_method: []const u8,
    side: ?[]const u8,
    status: []const u8,
    exclusive_delta_ns: i128,
    inclusive_delta_ns: i128,
    calls_delta: i128,
    regressed: bool,
};
pub const Result = struct {
    format: []const u8 = "xsht-profile-comparison/1",
    threshold_pct: f64,
    outcome: Outcome,
    reasons: []const []const u8,
    sites: []const Row,

    /// The Rust serializer emits a floating-point field (including .0 for
    /// integral percentages). Keep the rest on the standard JSON writer.
    pub fn writeJson(result: Result, out: *std.Io.Writer) !void {
        try out.writeAll("{\"format\":");
        try std.json.Stringify.value(result.format, .{}, out);
        try out.writeAll(",\"threshold_pct\":");
        var number: [512]u8 = undefined;
        const written = std.fmt.bufPrint(&number, "{d}", .{result.threshold_pct}) catch return error.InvalidThreshold;
        try out.writeAll(written);
        if (std.mem.indexOfScalar(u8, written, '.') == null and std.mem.indexOfScalar(u8, written, 'e') == null)
            try out.writeAll(".0");
        try out.writeAll(",\"outcome\":");
        try std.json.Stringify.value(result.outcome, .{}, out);
        try out.writeAll(",\"reasons\":");
        try std.json.Stringify.value(result.reasons, .{}, out);
        try out.writeAll(",\"sites\":");
        try std.json.Stringify.value(result.sites, .{}, out);
        try out.writeAll("}\n");
    }

    pub fn writeText(result: Result, out: *std.Io.Writer) !void {
        try out.writeAll("profile comparison: exclusive ns  inclusive ns  calls  site\n");
        for (result.sites) |row| {
            try writeSigned(out, row.exclusive_delta_ns);
            try out.writeByte(' ');
            try writeSigned(out, row.inclusive_delta_ns);
            try out.writeByte(' ');
            try writeSigned(out, row.calls_delta);
            try out.print(" {s} {s} {s}", .{ row.name, row.file, row.status });
            if (row.side) |side| try out.print(" {s}", .{side});
            if (row.regressed) try out.writeAll(" REGRESSED");
            try out.writeByte('\n');
        }
        try out.print("profile comparison: {s}\n", .{@tagName(result.outcome)});
        for (result.reasons) |reason| try out.print("  {s}\n", .{reason});
    }
};

fn writeSigned(out: *std.Io.Writer, value: i128) !void {
    if (value >= 0) try out.writeByte('+');
    try out.print("{d}", .{value});
}

pub const format = "xsht-profile/1";
pub const max_sites = 512 * 1024;

const Identity = struct {
    kind: []const u8,
    name: []const u8,
    file: []const u8,

    fn order(a: Identity, b: Identity) std.math.Order {
        for ([_][2][]const u8{ .{ a.kind, b.kind }, .{ a.name, b.name }, .{ a.file, b.file } }) |pair| {
            const ordering = std.mem.order(u8, pair[0], pair[1]);
            if (ordering != .eq) return ordering;
        }
        return .eq;
    }
};
const LocationKey = struct {
    kind: enum(u8) { definition, call_site, unknown },
    start: usize = 0,

    fn same(a: LocationKey, b: LocationKey) bool {
        return a.kind == b.kind and a.start == b.start;
    }
    fn definitionStart(self: LocationKey) ?usize {
        return if (self.kind == .definition) self.start else null;
    }
};
const Totals = struct {
    calls: u64,
    inclusive_ns: u64,
    exclusive_ns: u64,

    fn add(self: *Totals, other: Totals) void {
        self.calls +|= other.calls;
        self.inclusive_ns +|= other.inclusive_ns;
        self.exclusive_ns +|= other.exclusive_ns;
    }
};
const Entry = struct {
    identity: Identity,
    side: u1,
    location: LocationKey,
    totals: Totals,

    fn lessThan(_: void, a: Entry, b: Entry) bool {
        const ordering = a.identity.order(b.identity);
        if (ordering != .eq) return ordering == .lt;
        if (a.side != b.side) return a.side < b.side;
        if (a.location.kind != b.location.kind) return @backingInt(a.location.kind) < @backingInt(b.location.kind);
        return a.location.start < b.location.start;
    }

    fn same(a: Entry, b: Entry) bool {
        return a.identity.order(b.identity) == .eq and a.side == b.side and a.location.same(b.location);
    }
};
const labels = [_][]const u8{ "base", "new" };

fn sideReason(arena: std.mem.Allocator, reasons: *std.ArrayList([]const u8), side: usize, message: []const u8) !void {
    try reasons.append(arena, try std.fmt.allocPrint(arena, "{s} profile {s}", .{ labels[side], message }));
}

fn qualified(report: Input, arena: std.mem.Allocator, reasons: *std.ArrayList([]const u8), side: usize, overhead: *u64) !void {
    if (report.complete != true) try sideReason(arena, reasons, side, "is incomplete or missing completeness");
    if (report.completeness) |meta| {
        if (!std.mem.eql(u8, meta.mode orelse "", "attribution"))
            try sideReason(arena, reasons, side, "has missing or unsupported collection mode");
        if (meta.dropped != 0 or (meta.omitted_path_calls orelse 0) != 0)
            try sideReason(arena, reasons, side, "has dropped or unknown attribution");
        if (meta.overhead_ns_per_hook) |value| {
            overhead.* = @max(overhead.*, value);
        } else try sideReason(arena, reasons, side, "has no calibration");
    } else try sideReason(arena, reasons, side, "has no collection metadata");
    if (report.sites == null) try sideReason(arena, reasons, side, "has no sites");
}

pub fn compare(arena: std.mem.Allocator, base: Input, new: Input, threshold: f64) !Result {
    if (!std.mem.eql(u8, base.format, format) or !std.mem.eql(u8, new.format, format))
        return error.UnsupportedProfileFormat;
    if (!std.math.isFinite(threshold) or threshold < 0) return error.InvalidThreshold;
    var reasons: std.ArrayList([]const u8) = .empty;
    if (base.execution_status) |before| {
        if (new.execution_status) |after| {
            if (before != after) try reasons.append(arena, "workload exit statuses differ");
        } else try reasons.append(arena, "workload exit status is missing");
    } else try reasons.append(arena, "workload exit status is missing");

    var overhead: u64 = 0;
    var total = [2]u128{ 0, 0 };
    var entries: std.ArrayList(Entry) = .empty;
    for ([_]Input{ base, new }, 0..) |report, side| {
        try qualified(report, arena, &reasons, side, &overhead);
        const sites = report.sites orelse continue;
        if (sites.len > max_sites - entries.items.len) return error.ProfileBudget;
        try entries.ensureUnusedCapacity(arena, sites.len);
        for (sites) |site| {
            const location: LocationKey = if (site.definition_span) |span|
                .{ .kind = .definition, .start = span.start }
            else if (site.call_site_span) |span|
                .{ .kind = .call_site, .start = span.start }
            else
                .{ .kind = .unknown };
            entries.appendAssumeCapacity(.{
                .identity = .{ .kind = site.kind, .name = site.name, .file = site.file },
                .side = @intCast(side),
                .location = location,
                .totals = .{ .calls = site.calls, .inclusive_ns = site.inclusive_ns, .exclusive_ns = site.exclusive_ns },
            });
            total[side] +|= site.exclusive_ns;
        }
    }
    std.mem.sort(Entry, entries.items, {}, Entry.lessThan);
    var written: usize = 0;
    for (entries.items) |entry| {
        if (written != 0 and entry.same(entries.items[written - 1])) {
            entries.items[written - 1].totals.add(entry.totals);
        } else {
            entries.items[written] = entry;
            written += 1;
        }
    }
    entries.shrinkRetainingCapacity(written);

    var rows: std.ArrayList(Row) = .empty;
    var unmatched = [2]u128{ 0, 0 };
    var matched: usize = 0;
    var any_regression = false;
    var start: usize = 0;
    while (start < entries.items.len) {
        const identity = entries.items[start].identity;
        var end = start + 1;
        while (end < entries.items.len and identity.order(entries.items[end].identity) == .eq) : (end += 1) {}
        const group = entries.items[start..end];
        var split: usize = 0;
        while (split < group.len and group[split].side == 0) : (split += 1) {}
        const before = group[0..split];
        const after = group[split..];
        var identifiable = identity.name.len != 0 and identity.file.len != 0;
        for (group) |item| if (item.location.kind == .unknown) {
            identifiable = false;
            break;
        };
        var exact = identifiable and before.len != 0 and before.len == after.len;
        if (exact) for (before, after) |a, b| {
            if (!a.location.same(b.location)) {
                exact = false;
                break;
            }
        };
        const unique = identifiable and before.len == 1 and after.len == 1 and before[0].location.kind == after[0].location.kind;
        if (exact or unique) {
            for (before, after) |a, b| {
                const exclusive_delta = @as(i128, b.totals.exclusive_ns) - a.totals.exclusive_ns;
                const noise = @as(u128, overhead) *| 10 *| @as(u128, @max(a.totals.calls, b.totals.calls));
                const old: f64 = @floatFromInt(a.totals.exclusive_ns);
                const newer: f64 = @floatFromInt(b.totals.exclusive_ns);
                const regressed = exclusive_delta > 0 and @as(u128, @intCast(exclusive_delta)) > noise and newer > old * (1.0 + threshold / 100.0);
                any_regression = any_regression or regressed;
                matched += 1;
                try rows.append(arena, .{
                    .kind = identity.kind,
                    .name = identity.name,
                    .file = identity.file,
                    .definition_start = a.location.definitionStart(),
                    .new_definition_start = b.location.definitionStart(),
                    .match_method = if (a.location.same(b.location)) "location" else "unique-name",
                    .side = null,
                    .status = "matched",
                    .exclusive_delta_ns = exclusive_delta,
                    .inclusive_delta_ns = @as(i128, b.totals.inclusive_ns) - a.totals.inclusive_ns,
                    .calls_delta = @as(i128, b.totals.calls) - a.totals.calls,
                    .regressed = regressed,
                });
            }
        } else {
            const ambiguous = before.len != 0 and after.len != 0;
            for (group) |item| {
                const side = item.side;
                unmatched[side] +|= item.totals.exclusive_ns;
                const sign: i128 = if (side == 0) -1 else 1;
                try rows.append(arena, .{
                    .kind = identity.kind,
                    .name = identity.name,
                    .file = identity.file,
                    .definition_start = item.location.definitionStart(),
                    .new_definition_start = if (side == 1) item.location.definitionStart() else null,
                    .match_method = "none",
                    .side = labels[side],
                    .status = if (ambiguous) "ambiguous" else if (side == 0) "removed" else "added",
                    .exclusive_delta_ns = sign * @as(i128, item.totals.exclusive_ns),
                    .inclusive_delta_ns = sign * @as(i128, item.totals.inclusive_ns),
                    .calls_delta = sign * @as(i128, item.totals.calls),
                    .regressed = false,
                });
            }
        }
        start = end;
    }
    if (matched == 0) try reasons.append(arena, "no unambiguous matching sites");
    for (total, unmatched, 0..) |attributed, missed, side| {
        if (attributed == 0) {
            try sideReason(arena, &reasons, side, "has no attributed exclusive time");
        } else if (missed *| 10 >= attributed) try sideReason(arena, &reasons, side, "has at least 10% unmatched exclusive time");
    }
    return .{
        .threshold_pct = threshold,
        .outcome = if (reasons.items.len != 0) .inconclusive else if (any_regression) .regressed else .clean,
        .reasons = reasons.items,
        .sites = rows.items,
    };
}

fn admitted(sites: []const Site) Input {
    return .{ .format = format, .execution_status = 0, .complete = true, .completeness = .{
        .mode = "attribution",
        .dropped = 0,
        .overhead_ns_per_hook = 1,
    }, .sites = sites };
}

fn fixture(name: []const u8, offset: usize, ns: u64) Site {
    return .{ .kind = "pure", .name = name, .file = "compare.xsh", .definition_span = .{ .start = offset }, .calls = 2, .inclusive_ns = ns, .exclusive_ns = ns };
}

test "regressions require threshold and calibration floor; identities sort" {
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    const before = admitted(&.{ fixture("changed", 0, 1000), fixture("stable", 30, 1000), fixture("below_threshold", 60, 1000), fixture("at_calibration_floor", 100, 100) });
    const after = admitted(&.{ fixture("changed", 0, 2000), fixture("stable", 30, 1000), fixture("below_threshold", 60, 1090), fixture("at_calibration_floor", 100, 120) });
    const result = try compare(state.allocator(), before, after, 10);
    try std.testing.expectEqual(Outcome.regressed, result.outcome);
    try std.testing.expectEqualStrings("changed", result.sites[2].name);
    try std.testing.expect(result.sites[2].regressed);
    try std.testing.expect(!result.sites[0].regressed and !result.sites[1].regressed and !result.sites[3].regressed);
    var actual_text: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer actual_text.deinit();
    var actual_json: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer actual_json.deinit();
    try result.writeText(&actual_text.writer);
    try result.writeJson(&actual_json.writer);
    try std.testing.expectEqualStrings("profile comparison: exclusive ns  inclusive ns  calls  site\n+20 +20 +0 at_calibration_floor compare.xsh matched\n+90 +90 +0 below_threshold compare.xsh matched\n+1000 +1000 +0 changed compare.xsh matched REGRESSED\n+0 +0 +0 stable compare.xsh matched\nprofile comparison: regressed\n", actual_text.written());
    try std.testing.expectEqualStrings("{\"format\":\"xsht-profile-comparison/1\",\"threshold_pct\":10.0,\"outcome\":\"regressed\",\"reasons\":[],\"sites\":[{\"kind\":\"pure\",\"name\":\"at_calibration_floor\",\"file\":\"compare.xsh\",\"definition_start\":100,\"new_definition_start\":100,\"match_method\":\"location\",\"side\":null,\"status\":\"matched\",\"exclusive_delta_ns\":20,\"inclusive_delta_ns\":20,\"calls_delta\":0,\"regressed\":false},{\"kind\":\"pure\",\"name\":\"below_threshold\",\"file\":\"compare.xsh\",\"definition_start\":60,\"new_definition_start\":60,\"match_method\":\"location\",\"side\":null,\"status\":\"matched\",\"exclusive_delta_ns\":90,\"inclusive_delta_ns\":90,\"calls_delta\":0,\"regressed\":false},{\"kind\":\"pure\",\"name\":\"changed\",\"file\":\"compare.xsh\",\"definition_start\":0,\"new_definition_start\":0,\"match_method\":\"location\",\"side\":null,\"status\":\"matched\",\"exclusive_delta_ns\":1000,\"inclusive_delta_ns\":1000,\"calls_delta\":0,\"regressed\":true},{\"kind\":\"pure\",\"name\":\"stable\",\"file\":\"compare.xsh\",\"definition_start\":30,\"new_definition_start\":30,\"match_method\":\"location\",\"side\":null,\"status\":\"matched\",\"exclusive_delta_ns\":0,\"inclusive_delta_ns\":0,\"calls_delta\":0,\"regressed\":false}]}\n", actual_json.written());
    try std.testing.expectEqual(Outcome.clean, (try compare(state.allocator(), before, after, 130)).outcome);
}

test "duplicate sites saturate, unique movement matches, ambiguity remains inconclusive" {
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const max = std.math.maxInt(u64);
    const moved = try compare(arena, admitted(&.{ fixture("moved", 1, max), fixture("moved", 1, 20) }), admitted(&.{fixture("moved", 2, max)}), 0);
    try std.testing.expectEqual(Outcome.clean, moved.outcome);
    try std.testing.expectEqualStrings("unique-name", moved.sites[0].match_method);
    try std.testing.expectEqual(@as(i128, 0), moved.sites[0].exclusive_delta_ns);
    const ambiguous = try compare(arena, admitted(&.{ fixture("same", 1, 100), fixture("same", 2, 100) }), admitted(&.{ fixture("same", 1, 100), fixture("same", 3, 100) }), 0);
    try std.testing.expectEqual(Outcome.inconclusive, ambiguous.outcome);
    for (ambiguous.sites) |row| try std.testing.expectEqualStrings("ambiguous", row.status);
}

test "missing metadata and nonmatching workload statuses dominate regression" {
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    const before = admitted(&.{fixture("changed", 0, 100)});
    var after = admitted(&.{fixture("changed", 0, 500)});
    after.execution_status = 1;
    after.completeness = null;
    const result = try compare(state.allocator(), before, after, 10);
    try std.testing.expectEqual(Outcome.inconclusive, result.outcome);
    try std.testing.expectEqual(@as(usize, 2), result.reasons.len);
    try std.testing.expectEqualStrings("workload exit statuses differ", result.reasons[0]);
    try std.testing.expectEqualStrings("new profile has no collection metadata", result.reasons[1]);
}
