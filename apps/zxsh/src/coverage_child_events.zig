//! Runtime coverage events share the xsht trace hook and existing child JSONL
//! codec. This leaf does not admit a program or infer observations. Its owner
//! must bind a complete source-site plan and join every evaluator worker.
const std = @import("std");
const Source = @import("source.zig").Source;
const Span = @import("source.zig").Span;
const wire = @import("coverage_child_wire.zig");

pub const Mode = enum {
    legacy,
    counted_v1,

    pub fn select(directory: []const u8, counted_directory: ?[]const u8) Mode {
        return if (counted_directory) |candidate|
            if (std.mem.eql(u8, directory, candidate)) .counted_v1 else .legacy
        else
            .legacy;
    }
};

const Site = struct {
    kind: wire.Kind,
    api_id: ?[]const u8 = null,
    name: ?[]const u8 = null,
    span: Span,
    definition: ?Span = null,
    outcome: ?[]const u8 = null,

    fn counted(self: Site) Site {
        var key = self;
        if (key.kind != .@"proc.enter" and key.kind != .@"pure.enter") key.name = null;
        return key;
    }

    fn cloned(self: Site, arena: std.mem.Allocator) !Site {
        var result = self;
        if (self.name) |name| result.name = try arena.dupe(u8, name);
        if (self.api_id) |api| result.api_id = try arena.dupe(u8, api);
        if (self.outcome) |outcome| result.outcome = try arena.dupe(u8, outcome);
        return result;
    }
};

fn optStringEqual(a: ?[]const u8, b: ?[]const u8) bool {
    if (a) |left| return if (b) |right| std.mem.eql(u8, left, right) else false;
    return b == null;
}

fn sameSpan(a: Span, b: Span) bool {
    return a.start == b.start and a.end == b.end;
}

fn sameOptionalSpan(a: ?Span, b: ?Span) bool {
    if (a) |left| return if (b) |right| sameSpan(left, right) else false;
    return b == null;
}

fn hashString(h: *std.hash.Wyhash, value: ?[]const u8) void {
    h.update(&.{@intFromBool(value != null)});
    if (value) |text| {
        const len: u64 = text.len;
        h.update(std.mem.asBytes(&len));
        h.update(text);
    }
}

fn hashSpan(h: *std.hash.Wyhash, span: Span) void {
    h.update(std.mem.asBytes(&span.start));
    h.update(std.mem.asBytes(&span.end));
}

const Context = struct {
    pub fn hash(_: Context, key: Site) u64 {
        var h = std.hash.Wyhash.init(0);
        h.update(&.{@backingInt(key.kind)});
        hashString(&h, key.api_id);
        hashString(&h, key.name);
        hashSpan(&h, key.span);
        h.update(&.{@intFromBool(key.definition != null)});
        if (key.definition) |span| hashSpan(&h, span);
        hashString(&h, key.outcome);
        return h.final();
    }

    pub fn eql(_: Context, a: Site, b: Site) bool {
        return a.kind == b.kind and optStringEqual(a.api_id, b.api_id) and optStringEqual(a.name, b.name) and
            sameSpan(a.span, b.span) and sameOptionalSpan(a.definition, b.definition) and optStringEqual(a.outcome, b.outcome);
    }
};

const Groups = std.HashMapUnmanaged(Site, u64, Context, std.hash_map.default_max_load_percentage);
const Group = struct { site: Site, count: u64 };

fn optStringOrder(a: ?[]const u8, b: ?[]const u8) std.math.Order {
    if (a) |left| return if (b) |right| std.mem.order(u8, left, right) else .gt;
    return if (b == null) .eq else .lt;
}

fn spanOrder(a: Span, b: Span) std.math.Order {
    if (a.start != b.start) return std.math.order(a.start, b.start);
    return std.math.order(a.end, b.end);
}

fn optSpanOrder(a: ?Span, b: ?Span) std.math.Order {
    if (a) |left| return if (b) |right| spanOrder(left, right) else .gt;
    return if (b == null) .eq else .lt;
}

fn sourceLess(_: void, a: Group, b: Group) bool {
    const span = spanOrder(a.site.span, b.site.span);
    if (span != .eq) return span == .lt;
    return optStringOrder(a.site.outcome, b.site.outcome) == .lt;
}

fn runtimeLess(_: void, a: Group, b: Group) bool {
    // The pinned Rust CoverageTraceSite order: kind, API, declaration
    // name, source location, definition location.
    if (a.site.kind != b.site.kind) return @backingInt(a.site.kind) < @backingInt(b.site.kind);
    const api = optStringOrder(a.site.api_id, b.site.api_id);
    if (api != .eq) return api == .lt;
    const name = optStringOrder(a.site.name, b.site.name);
    if (name != .eq) return name == .lt;
    const span = spanOrder(a.site.span, b.site.span);
    if (span != .eq) return span == .lt;
    return optSpanOrder(a.site.definition, b.site.definition) == .lt;
}

fn validText(text: []const u8) bool {
    return text.len != 0 and text.len <= wire.max_row_bytes / 8 and
        std.unicode.utf8ValidateSlice(text) and std.mem.indexOfScalar(u8, text, 0) == null;
}

fn validOptionalText(text: ?[]const u8) bool {
    return if (text) |value| validText(value) else true;
}

/// Observations arrive under the existing Trace mutex. Do not attach this
/// collector to a runtime whose actual source/definition/decision event
/// coverage has not been admitted. The present child source decoder remains
/// strict. Incomplete or foreign observation discards the entire new wire.
pub const Events = struct {
    arena: std.mem.Allocator,
    source: Source,
    mode: Mode,
    legacy: std.ArrayList(Site) = .empty,
    runtime_counts: Groups = .empty,
    source_counts: Groups = .empty,
    incomplete: bool = false,
    remaining_identity_bytes: usize = wire.max_trace_bytes,

    pub fn init(arena: std.mem.Allocator, source: Source, mode: Mode) !Events {
        // The original direct-child contract admits only a single source.
        // A dynamic/imported source needs a new authenticated source registry.
        if (source.files.len != 1 or !validText(source.files[0].path) or !std.unicode.utf8ValidateSlice(source.text))
            return error.UnsupportedCoverage;
        return .{ .arena = arena, .source = source, .mode = mode };
    }

    fn bound(self: *const Events, source: Source, span: Span) bool {
        return source.text.ptr == self.source.text.ptr and source.text.len == self.source.text.len and
            source.files.ptr == self.source.files.ptr and source.files.len == self.source.files.len and
            span.end >= span.start and span.end <= self.source.text.len;
    }

    fn reserveIdentity(self: *Events, key: Site) !void {
        const bytes = (if (key.api_id) |api| api.len else 0) +
            (if (key.name) |name| name.len else 0) +
            (if (key.outcome) |outcome| outcome.len else 0);
        if (bytes > self.remaining_identity_bytes) return error.TraceBudget;
        self.remaining_identity_bytes -= bytes;
    }

    fn append(self: *Events, groups: *Groups, key: Site, count: u64) !void {
        if (groups.getPtr(key)) |total| {
            total.* = std.math.add(u64, total.*, count) catch return error.CoverageCountOverflow;
            return;
        }
        if (self.legacy.items.len + self.runtime_counts.count() + self.source_counts.count() >= wire.max_rows - 1)
            return error.TraceBudget;
        try self.reserveIdentity(key);
        try groups.put(self.arena, try key.cloned(self.arena), count);
    }

    /// One actual RuntimeTrace event, not an expansion of a count. Legacy
    /// keeps the order and names the runtime observed; counted drops
    /// nondeclaration names and merges exact source sites.
    pub fn runtime(self: *Events, kind: wire.Kind, name: ?[]const u8, api: ?[]const u8, source: Source, span: Span, definition: ?Span) void {
        if (self.incomplete) return;
        if (!self.bound(source, span) or !validOptionalText(name) or !validOptionalText(api)) {
            self.incomplete = true;
            return;
        }
        if (definition) |def| if (!self.bound(source, def)) {
            self.incomplete = true;
            return;
        };
        switch (kind) {
            .@"source.file", .@"coverage.statement", .@"coverage.branch" => {
                self.incomplete = true;
                return;
            },
            .@"proc.enter", .@"pure.enter" => if (name == null or definition == null) {
                self.incomplete = true;
                return;
            },
            .@"module.call", .@"module.result", .@"method.call", .@"method.result", .@"core.call", .@"core.result", .@"stream.stage.enter", .@"stream.stage.exit" => if (api == null) {
                self.incomplete = true;
                return;
            },
            else => {},
        }
        const site: Site = .{ .kind = kind, .name = name, .api_id = api, .span = span, .definition = definition };
        switch (self.mode) {
            .legacy => {
                if (self.legacy.items.len + self.source_counts.count() >= wire.max_rows - 1) {
                    self.incomplete = true;
                    return;
                }
                self.reserveIdentity(site) catch {
                    self.incomplete = true;
                    return;
                };
                const copy = site.cloned(self.arena) catch {
                    self.incomplete = true;
                    return;
                };
                self.legacy.append(self.arena, copy) catch {
                    self.incomplete = true;
                    return;
                };
            },
            .counted_v1 => self.append(&self.runtime_counts, site.counted(), 1) catch {
                self.incomplete = true;
            },
        }
    }

    /// A source observation from the verified actual dispatch/decision
    /// counter. Zero is permitted only for an observed decision's untaken
    /// outcome. A caller must not manufacture an arm or a zero row merely
    /// because an unexecuted source structure exists.
    pub fn coverage(self: *Events, kind: wire.Kind, source: Source, span: Span, outcome: ?[]const u8, count: u64) void {
        if (self.incomplete) return;
        if (!self.bound(source, span) or !validOptionalText(outcome) or switch (kind) {
            .@"coverage.statement" => count == 0 or outcome != null,
            .@"coverage.branch" => outcome == null,
            else => true,
        }) {
            self.incomplete = true;
            return;
        }
        const site: Site = .{ .kind = kind, .span = span, .outcome = outcome };
        self.append(&self.source_counts, site, count) catch {
            self.incomplete = true;
        };
    }

    fn wireSpan(self: *const Events, span: Span) wire.Span {
        const file = self.source.files[0];
        return .{
            .file = file.path,
            .start_offset = span.start - file.start,
            .end_offset = span.end - file.start,
            .start_line = self.source.position(span.start).line,
            .end_line = self.source.position(span.end).line,
        };
    }

    fn row(self: *const Events, site: Site, count: ?u64) wire.Row {
        return .{
            .kind = site.kind,
            .api_id = site.api_id,
            .name = site.name,
            .count = count,
            .outcome = site.outcome,
            .source_span = self.wireSpan(site.span),
            .definition_span = if (site.definition) |span| self.wireSpan(span) else null,
        };
    }

    fn write(self: *const Events, out: *std.Io.Writer.Allocating, value: wire.Row) !void {
        _ = self;
        const before = out.written().len;
        try wire.writeRow(&out.writer, value);
        if (out.written().len > wire.max_trace_bytes or out.written().len - before - 1 > wire.max_row_bytes)
            return error.TraceBudget;
    }

    fn writeGroups(self: *const Events, out: *std.Io.Writer.Allocating, groups: Groups, comptime less: fn (void, Group, Group) bool) !void {
        const ordered = try self.arena.alloc(Group, groups.count());
        var it = groups.iterator();
        var index: usize = 0;
        while (it.next()) |entry| : (index += 1)
            ordered[index] = .{ .site = entry.key_ptr.*, .count = entry.value_ptr.* };
        std.mem.sort(Group, ordered, {}, less);
        for (ordered) |entry| try self.write(out, self.row(entry.site, entry.count));
    }

    /// After the owner has joined all evaluators and validated complete
    /// instrumentation. No bytes are published by this leaf on failure.
    pub fn render(self: *const Events, include_digest: bool) ![]const u8 {
        if (self.incomplete) return error.IncompleteCoverage;
        var out: std.Io.Writer.Allocating = .init(self.arena);
        errdefer out.deinit();
        const file = self.source.files[0];
        var bytes: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(self.source.text, &bytes, .{});
        const digest = std.fmt.bytesToHex(bytes, .lower);
        try self.write(&out, .{
            .kind = .@"source.file",
            .file = file.path,
            .line_count = self.source.position(file.end).line,
            .source_digest = if (include_digest) &digest else null,
        });
        if (self.mode == .legacy) for (self.legacy.items) |event| try self.write(&out, self.row(event, null));
        try self.writeGroups(&out, self.source_counts, sourceLess);
        if (self.mode == .counted_v1) try self.writeGroups(&out, self.runtime_counts, runtimeLess);
        return out.toOwnedSlice();
    }
};

fn inputSpan(span: wire.Span) Span {
    return .{ .start = span.start_offset, .end = span.end_offset };
}

test "replay actual b293 legacy and counted child wire exactly" {
    var heap: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer heap.deinit();
    const arena = heap.allocator();
    const source = try Source.init(arena, "child.xsh", @embedFile("coverage-child-wire-fixture/child.xsh.txt"));
    const legacy = @embedFile("coverage-child-wire-fixture/legacy.jsonl");
    const stale = @embedFile("coverage-child-wire-fixture/stale-reader.jsonl");
    const counted = @embedFile("coverage-child-wire-fixture/counted-v1.jsonl");
    try std.testing.expectEqualStrings(legacy, stale);
    try std.testing.expectEqual(Mode.legacy, Mode.select("reader", null));
    try std.testing.expectEqual(Mode.legacy, Mode.select("reader", "./reader"));
    try std.testing.expectEqual(Mode.counted_v1, Mode.select("reader", "reader"));
    for ([_]Mode{ .legacy, .counted_v1 }) |mode| {
        var collector = try Events.init(arena, source, mode);
        var rows = std.mem.splitScalar(u8, legacy[0 .. legacy.len - 1], '\n');
        while (rows.next()) |line| {
            const row_value = try std.json.parseFromSliceLeaky(wire.Row, arena, line, .{});
            switch (row_value.kind) {
                .@"source.file" => {},
                .@"coverage.statement", .@"coverage.branch" => collector.coverage(row_value.kind, source, inputSpan(row_value.source_span.?), row_value.outcome, row_value.count.?),
                else => collector.runtime(row_value.kind, row_value.name, row_value.api_id, source, inputSpan(row_value.source_span.?), if (row_value.definition_span) |span| inputSpan(span) else null),
            }
        }
        try std.testing.expectEqualStrings(if (mode == .legacy) legacy else counted, try collector.render(false));
    }
}

test "foreign source, missing definition and synthetic zero statement refuse complete wire" {
    var heap: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer heap.deinit();
    const arena = heap.allocator();
    const source = try Source.init(arena, "source.xsh", "assert true\n");
    const foreign = try Source.init(arena, "source.xsh", "assert true\n");
    const span: Span = .{ .start = 0, .end = 11 };
    var collector = try Events.init(arena, source, .counted_v1);
    collector.runtime(.@"module.call", "bytes.unpack_be", "module.bytes.unpack_be", foreign, span, null);
    try std.testing.expectError(error.IncompleteCoverage, collector.render(true));
    collector = try Events.init(arena, source, .legacy);
    collector.runtime(.@"proc.enter", "main", null, source, span, null);
    try std.testing.expectError(error.IncompleteCoverage, collector.render(true));
    collector = try Events.init(arena, source, .counted_v1);
    collector.coverage(.@"coverage.statement", source, span, null, 0);
    try std.testing.expectError(error.IncompleteCoverage, collector.render(true));
    collector = try Events.init(arena, source, .counted_v1);
    collector.coverage(.@"coverage.branch", source, span, "try:exit", 0);
    try std.testing.expect(std.mem.indexOf(u8, try collector.render(true), "\"count\":0") != null);
    collector.coverage(.@"coverage.branch", source, span, "try:exit", std.math.maxInt(u64));
    collector.coverage(.@"coverage.branch", source, span, "try:exit", 1);
    try std.testing.expectError(error.IncompleteCoverage, collector.render(true));
}

test "allocation exhaustion cannot publish a child receipt prefix" {
    var input: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer input.deinit();
    const source = try Source.init(input.allocator(), "source.xsh", "assert true\n");
    const span: Span = .{ .start = 0, .end = 11 };
    for ([_]Mode{ .legacy, .counted_v1 }) |mode| {
        var denied = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = 0 });
        var storage: std.heap.ArenaAllocator = .init(denied.allocator());
        defer storage.deinit();
        var events = try Events.init(storage.allocator(), source, mode);
        // First runtime-site allocation fails. A later source observation
        // cannot repair the receipt into seemingly useful partial success.
        events.runtime(.@"module.call", "bytes.unpack_be", "module.bytes.unpack_be", source, span, null);
        try std.testing.expect(denied.has_induced_failure);
        events.coverage(.@"coverage.statement", source, span, null, 1);
        try std.testing.expectError(error.IncompleteCoverage, events.render(true));
    }
    // Separately fail the first render allocation, not event accumulation.
    var denied = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = 0 });
    var storage: std.heap.ArenaAllocator = .init(denied.allocator());
    defer storage.deinit();
    const events = try Events.init(storage.allocator(), source, .counted_v1);
    if (events.render(true)) |_| {
        return error.ExpectedAllocationFailure;
    } else |failure| {
        try std.testing.expect(failure == error.OutOfMemory or failure == error.WriteFailed);
        try std.testing.expect(denied.has_induced_failure);
    }
}
