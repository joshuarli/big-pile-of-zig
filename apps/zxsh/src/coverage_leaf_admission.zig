//! Independent admission primitives for a future text-only selected leaf.
//! No production caller until the actual lowered product and worker handshake
//! are qualified. This does not alter ordinary, JSON, or counted coverage.
const std = @import("std");
const ir = @import("ir.zig");
const sites = @import("coverage_sites.zig");
const Span = @import("source.zig").Span;
const Allocator = std.mem.Allocator;
const Hash = std.crypto.hash.sha2.Sha256;
const Error = error{ OutOfMemory, UnsupportedCoverage };

/// The lowerer must call this independent sidecar before legacy Recorder.add,
/// including after a legacy semantic refusal. Only a genuine semantic refusal
/// belongs to a single known function start. Capacity and malformed-PC errors
/// invalidate the entire sidecar; they must never be treated as unselected.
pub const Sidecar = struct {
    observations: std.ArrayList(sites.Site) = .empty,
    refusals: std.AutoHashMapUnmanaged(u32, void) = .empty,
    hard_failed: bool = false,

    pub fn record(self: *Sidecar, arena: Allocator, site: sites.Site) Error!void {
        if (self.hard_failed) return;
        if (self.observations.items.len == sites.max_sites or site.span.start > site.span.end) {
            self.hard_failed = true;
            return;
        }
        try self.observations.append(arena, site);
    }
    pub fn refuseFunction(self: *Sidecar, arena: Allocator, code_start: u32) Error!void {
        if (self.hard_failed or self.refusals.contains(code_start)) return;
        if (self.refusals.count() == sites.max_sites) {
            self.hard_failed = true;
            return;
        }
        try self.refusals.put(arena, code_start, {});
    }
    pub fn hardRefusal(self: *Sidecar) void {
        self.hard_failed = true;
    }
};

pub const Snapshot = struct { path: []const u8, bytes: []const u8, reported: bool };

/// Bind every discovered authored source, including unselected and excluded
/// entries. The caller preserves the authenticated discovery order and canonical
/// identity spelling; a repeated path is invalid rather than deduplicated here.
pub fn snapshotDigest(arena: Allocator, files: []const Snapshot) Error![32]u8 {
    if (files.len == 0 or files.len > sites.max_sites) return error.UnsupportedCoverage;
    var names: std.StringHashMapUnmanaged(void) = .empty;
    defer names.deinit(arena);
    var hash = Hash.init(.{});
    var remaining: usize = 64 * 1024 * 1024; // zxsh.max_source_bytes
    hash.update("zxsht.coverage.discovered-sources.v1\x00");
    putInt(&hash, files.len);
    for (files) |file| {
        if (file.path.len == 0 or !std.unicode.utf8ValidateSlice(file.path) or std.mem.indexOfScalar(u8, file.path, 0) != null or file.path.len > remaining) return error.UnsupportedCoverage;
        remaining -= file.path.len;
        if (file.bytes.len > remaining) return error.UnsupportedCoverage;
        remaining -= file.bytes.len;
        if (names.contains(file.path)) return error.UnsupportedCoverage;
        try names.put(arena, file.path, {});
        putBytes(&hash, file.path);
        putBytes(&hash, file.bytes);
        hash.update(&.{@intFromBool(file.reported)});
    }
    return hash.finalResult();
}

fn putInt(hash: *Hash, value: u64) void {
    var bytes: [8]u8 = undefined;
    std.mem.writeInt(u64, &bytes, value, .little);
    hash.update(&bytes);
}
fn putBytes(hash: *Hash, bytes: []const u8) void {
    putInt(hash, bytes.len);
    hash.update(bytes);
}
fn sameSpan(a: Span, b: Span) bool {
    return a.start == b.start and a.end == b.end;
}
fn contains(range: ir.Range, pc: u32) bool {
    return pc >= range.start and pc - range.start < range.len;
}

pub const Plan = struct {
    code_len: u32,
    selected: u32,
    entry: ir.Range,
    test_body: ir.Range,
    procedure_pc: u32,
    statement_pc: u32,
    assertion_failure_pc: u32,
    return_pc: u32,

    /// The actual ordinary IR verifier must pass independently in both the
    /// parent and worker before this bounded positive shape is inspected.
    /// Full verified-program digest must come from the canonical IR writer,
    /// not from this shape or a caller's chosen code length.
    pub fn admitVerified(program: ir.Program, sidecar: Sidecar, selected: u32, name: []const u8, source_len: u32, definition: Span, assertion: Span) Error!Plan {
        if (sidecar.hard_failed or selected == 0 or selected >= program.functions.len or name.len == 0) return error.UnsupportedCoverage;
        const code_len = std.math.cast(u32, program.code.len) orelse return error.UnsupportedCoverage;
        if (code_len == 0 or code_len > sites.max_sites or definition.start >= definition.end or definition.end > source_len or assertion.start >= assertion.end or assertion.start < definition.start or assertion.end > definition.end) return error.UnsupportedCoverage;
        // Check every range before indexing, even after verifier success.
        var cursor: u32 = 0;
        for (program.functions) |f| {
            if (f.code.start != cursor or f.code.len == 0 or f.code.len > code_len - cursor) return error.UnsupportedCoverage;
            cursor += f.code.len;
        }
        if (cursor != code_len) return error.UnsupportedCoverage;
        const root = program.functions[0];
        const chosen = program.functions[selected];
        if (root.kind != .entry or root.params != 0 or root.ret != .unit or root.code.len != 1 or
            chosen.kind != .@"test" or chosen.params != 0 or chosen.ret != .unit or !std.mem.eql(u8, chosen.name, name) or
            root.captures.len != 0 or chosen.captures.len != 0 or root.runtime_defaults.len != 0 or chosen.runtime_defaults.len != 0 or
            root.plain_defaults.len != 0 or chosen.plain_defaults.len != 0 or root.worker_slots != null or chosen.worker_slots != null or
            root.call_entrypoints != null or chosen.call_entrypoints != null) return error.UnsupportedCoverage;
        if (root.slots.len != 0 or chosen.slots.len != 3 or chosen.slots.start > program.slot_types.len or chosen.slots.len > program.slot_types.len - chosen.slots.start) return error.UnsupportedCoverage;
        const slot_types = program.slot_types[chosen.slots.start..][0..chosen.slots.len];
        const root_inst = program.code[0];
        if (root_inst.op != .halt or root_inst.a != ir.none) return error.UnsupportedCoverage;
        // First proof target: a single integer equality assertion, no message,
        // no calls, hooks, workers, resources, dynamic/child/other image and
        // no authored branch. Exact actual product shape still needs proof.
        const code = program.code[chosen.code.start..][0..chosen.code.len];
        if (code.len != 6 or code[0].op != .const_int or code[1].op != .const_int or code[2].op != .eq or code[3].op != .branch or code[4].op != .assert or code[5].op != .ret) return error.UnsupportedCoverage;
        if (code[0].b >= program.ints.len or code[1].b >= program.ints.len or
            program.ints[code[0].b] != program.ints[code[1].b] or code[0].a >= chosen.slots.len or code[1].a >= chosen.slots.len or code[2].a >= chosen.slots.len or
            slot_types[code[0].a] != .int or slot_types[code[1].a] != .int or slot_types[code[2].a] != .bool or
            code[0].a == code[1].a or code[2].a == code[0].a or code[2].a == code[1].a or code[2].b != code[0].a or code[2].c != code[1].a or
            code[3].a != code[2].a or code[3].b != 5 or code[3].c != 4 or code[4].b >= program.assertions.len or code[4].span >= program.spans.len or
            !sameSpan(program.spans[code[4].span], assertion) or code[5].a != ir.none or code[5].b != ir.body_end) return error.UnsupportedCoverage;
        const assert = program.assertions[code[4].b];
        if (assert.text >= program.strings.len or assert.message != ir.none or assert.detail != .operands or assert.detail.operands.left != code[0].a or assert.detail.operands.right != code[1].a) return error.UnsupportedCoverage;
        // Refusal offsets must be exact function-start identities; a semantic
        // refusal of either actually executed function is fatal.
        var refusals = sidecar.refusals.keyIterator();
        while (refusals.next()) |start| {
            const known = for (program.functions) |f| {
                if (f.code.start == start.*) break true;
            } else false;
            if (!known or start.* == root.code.start or start.* == chosen.code.start) return error.UnsupportedCoverage;
        }
        var procedure: ?u32 = null;
        var statement: ?u32 = null;
        for (sidecar.observations.items) |site| {
            if (site.pc >= code_len or site.span.start > site.span.end or site.span.end > source_len) return error.UnsupportedCoverage;
            if (contains(root.code, site.pc)) return error.UnsupportedCoverage;
            if (!contains(chosen.code, site.pc)) continue;
            switch (site.kind) {
                .procedure => {
                    if (site.pc != chosen.code.start or !sameSpan(site.span, definition) or (procedure != null and procedure.? != site.pc)) return error.UnsupportedCoverage;
                    procedure = site.pc;
                },
                .statement => {
                    if (site.pc != chosen.code.start or !sameSpan(site.span, assertion) or (statement != null and statement.? != site.pc)) return error.UnsupportedCoverage;
                    statement = site.pc;
                },
                else => return error.UnsupportedCoverage,
            }
        }
        return .{ .code_len = code_len, .selected = selected, .entry = root.code, .test_body = chosen.code, .procedure_pc = procedure orelse return error.UnsupportedCoverage, .statement_pc = statement orelse return error.UnsupportedCoverage, .assertion_failure_pc = chosen.code.start + 4, .return_pc = chosen.code.start + 5 };
    }

    pub fn fingerprint(self: Plan, selected_id: []const u8, program_digest: [32]u8, discovery_digest: [32]u8, definition: Span, assertion: Span) [32]u8 {
        var hash = Hash.init(.{});
        hash.update("zxsht.coverage.selected-leaf.v1\x00");
        hash.update(&program_digest);
        hash.update(&discovery_digest);
        putBytes(&hash, selected_id);
        for ([_]u32{ self.code_len, self.selected, self.entry.start, self.entry.len, self.test_body.start, self.test_body.len, self.procedure_pc, self.statement_pc, self.assertion_failure_pc, self.return_pc, definition.start, definition.end, assertion.start, assertion.end }) |n| putInt(&hash, n);
        return hash.finalResult();
    }

    pub fn bytes(self: Plan) usize {
        return (@as(usize, self.code_len) + 7) / 8;
    }

    /// Validate the complete post-join bitmap and counters before mutating
    /// aggregate coverage. This positive leaf's success path is known, so
    /// missing required observations, assertion failure, or any outside hit
    /// fails the entire receipt. No child payload is admissible.
    pub fn validate(self: Plan, bits: []const u8, counters: []const u64, invalid: bool, passed: bool, child: []const u8) Error!void {
        if (self.code_len == 0 or self.code_len > sites.max_sites or self.entry.start != 0 or self.entry.len != 1 or
            self.test_body.start == 0 or self.test_body.len != 6 or self.test_body.start >= self.code_len or self.test_body.len > self.code_len - self.test_body.start or
            self.procedure_pc != self.test_body.start or self.statement_pc != self.test_body.start or self.assertion_failure_pc != self.test_body.start + 4 or self.return_pc != self.test_body.start + 5) return error.UnsupportedCoverage;
        if (invalid or !passed or child.len != 0 or bits.len != self.bytes() or counters.len != self.code_len) return error.UnsupportedCoverage;
        for (0..bits.len * 8) |index| {
            const pc: u32 = @intCast(index);
            const hit = bits[index / 8] & (@as(u8, 1) << @as(u3, @truncate(index))) != 0;
            if (pc >= self.code_len) {
                if (hit) return error.UnsupportedCoverage;
                continue;
            }
            const count = counters[index];
            if (hit != (count != 0)) return error.UnsupportedCoverage;
            if (hit and (!contains(self.entry, pc) and !contains(self.test_body, pc))) return error.UnsupportedCoverage;
            if (pc == self.assertion_failure_pc and hit) return error.UnsupportedCoverage;
            // Exactly one selected leaf execution, with no loops or repeated
            // dispatch in the verified root/test bounds.
            if (count > 1) return error.UnsupportedCoverage;
            if ((contains(self.entry, pc) or contains(self.test_body, pc)) and pc != self.assertion_failure_pc and !hit) return error.UnsupportedCoverage;
        }
    }
};

/// Full recording independent from the legacy, source-site-masked map. Call
/// before every real dispatch after cancellation/checkpoints, never for an
/// unexecuted branch. The supervisor inspects only after joining all threads.
pub const Dispatch = struct {
    code: []const ir.Inst,
    bits: []u8,
    counters: []u64,
    invalid: *std.atomic.Value(bool),

    pub fn mark(self: Dispatch, code: []const ir.Inst, pc: usize) void {
        if (self.code.len == 0 or self.code.len > sites.max_sites or code.ptr != self.code.ptr or code.len != self.code.len or pc >= code.len or self.bits.len != (self.code.len + 7) / 8 or self.counters.len != self.code.len) {
            self.invalid.store(true, .monotonic);
            return;
        }
        const mask = @as(u8, 1) << @as(u3, @truncate(pc));
        _ = @atomicRmw(u8, &self.bits[pc / 8], .Or, mask, .monotonic);
        if (@atomicRmw(u64, &self.counters[pc], .Add, 1, .monotonic) == std.math.maxInt(u64)) self.invalid.store(true, .monotonic);
    }
};

// Synthetic indexed IR exercises only the admission primitives. It is not the
// actual authored fixture's lowered image or a substitute for the verifier.
const fixture_definition: Span = .{ .start = 0, .end = 34 };
const fixture_assertion: Span = .{ .start = 26, .end = 32 };
const test_code = [_]ir.Inst{
    .{ .op = .halt, .a = ir.none },
    .{ .op = .const_int, .a = 0, .b = 0 },
    .{ .op = .const_int, .a = 1, .b = 0 },
    .{ .op = .eq, .a = 2, .b = 0, .c = 1 },
    .{ .op = .branch, .a = 2, .b = 5, .c = 4 },
    .{ .op = .assert, .b = 0, .span = 0 },
    .{ .op = .ret, .a = ir.none, .b = ir.body_end },
    .{ .op = .ret, .a = ir.none, .b = ir.body_end },
    .{ .op = .ret, .a = ir.none, .b = ir.body_end },
};
const funcs = [_]ir.Function{
    .{ .name = "<script>", .kind = .entry, .params = 0, .ret = .unit, .slots = .{ .start = 0, .len = 0 }, .code = .{ .start = 0, .len = 1 } },
    .{ .name = "test_pass", .kind = .@"test", .params = 0, .ret = .unit, .slots = .{ .start = 0, .len = 3 }, .code = .{ .start = 1, .len = 6 } },
    .{ .name = "test_unselected", .kind = .@"test", .params = 0, .ret = .unit, .slots = .{ .start = 3, .len = 0 }, .code = .{ .start = 7, .len = 1 } },
    .{ .name = "test_later", .kind = .@"test", .params = 0, .ret = .unit, .slots = .{ .start = 3, .len = 0 }, .code = .{ .start = 8, .len = 1 } },
};
const test_program: ir.Program = .{
    .types = &.{},
    .functions = &funcs,
    .code = &test_code,
    .slot_types = &.{ .int, .int, .bool },
    .global_types = &.{},
    .global_names = &.{},
    .ints = &.{1},
    .strings = &.{"1 == 1"},
    .extra = &.{},
    .captures = &.{},
    .spans = &.{fixture_assertion},
    .assertions = &.{.{ .text = 0, .message = ir.none, .detail = .{ .operands = .{ .left = 0, .right = 1 } } }},
};
fn testSidecar(arena: Allocator) !Sidecar {
    var sidecar: Sidecar = .{};
    try sidecar.refuseFunction(arena, 7);
    // Simulate a legacy refusal before this independent selected site was
    // recorded: the sidecar still keeps its exact evidence.
    try sidecar.record(arena, .{ .pc = 1, .span = fixture_definition, .kind = .procedure });
    try sidecar.record(arena, .{ .pc = 1, .span = fixture_assertion, .kind = .statement });
    try sidecar.record(arena, .{ .pc = 8, .span = .{ .start = 44, .end = 49 }, .kind = .statement });
    return sidecar;
}

test "selected leaf admission binds exact ranges and required sites independently" {
    var area: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer area.deinit();
    const a = area.allocator();
    var sidecar = try testSidecar(a);
    const admitted = try Plan.admitVerified(test_program, sidecar, 1, "test_pass", 50, fixture_definition, fixture_assertion);
    try std.testing.expectEqual(@as(u32, 1), admitted.procedure_pc);
    try std.testing.expectEqual(@as(u32, 1), admitted.statement_pc);
    try std.testing.expectError(error.UnsupportedCoverage, Plan.admitVerified(test_program, sidecar, 1, "wrong", 50, fixture_definition, fixture_assertion));
    try std.testing.expectError(error.UnsupportedCoverage, Plan.admitVerified(test_program, sidecar, 2, "test_unselected", 50, fixture_definition, fixture_assertion));
    try sidecar.refuseFunction(a, 6);
    try std.testing.expectError(error.UnsupportedCoverage, Plan.admitVerified(test_program, sidecar, 1, "test_pass", 50, fixture_definition, fixture_assertion));
    sidecar = try testSidecar(a);
    try sidecar.refuseFunction(a, 1);
    try std.testing.expectError(error.UnsupportedCoverage, Plan.admitVerified(test_program, sidecar, 1, "test_pass", 50, fixture_definition, fixture_assertion));
    sidecar = try testSidecar(a);
    try sidecar.observations.resize(a, sites.max_sites);
    try sidecar.record(a, .{ .pc = 1, .span = fixture_definition, .kind = .procedure });
    try std.testing.expect(sidecar.hard_failed);
    try std.testing.expectError(error.UnsupportedCoverage, Plan.admitVerified(test_program, sidecar, 1, "test_pass", 50, fixture_definition, fixture_assertion));
    sidecar = try testSidecar(a);
    var bad_program = test_program;
    var bad_code = test_code;
    bad_code[4].b = 0;
    bad_program.code = &bad_code;
    try std.testing.expectError(error.UnsupportedCoverage, Plan.admitVerified(bad_program, sidecar, 1, "test_pass", 50, fixture_definition, fixture_assertion));
    bad_code = test_code;
    bad_code[2].op = .module_call;
    try std.testing.expectError(error.UnsupportedCoverage, Plan.admitVerified(bad_program, sidecar, 1, "test_pass", 50, fixture_definition, fixture_assertion));
    sidecar = try testSidecar(a);
    sidecar.observations.items[2].span.end = 51;
    try std.testing.expectError(error.UnsupportedCoverage, Plan.admitVerified(test_program, sidecar, 1, "test_pass", 50, fixture_definition, fixture_assertion));
    sidecar = try testSidecar(a);
    sidecar.observations.items[1].span.end -= 1;
    try std.testing.expectError(error.UnsupportedCoverage, Plan.admitVerified(test_program, sidecar, 1, "test_pass", 50, fixture_definition, fixture_assertion));
}

test "selected leaf full dispatch refuses unmeasured, missing, foreign and forged receipts" {
    var area: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer area.deinit();
    const a = area.allocator();
    const admitted = try Plan.admitVerified(test_program, try testSidecar(a), 1, "test_pass", 50, fixture_definition, fixture_assertion);
    var bits: [2]u8 = @splat(0);
    var counters: [test_code.len]u64 = @splat(0);
    var invalid: std.atomic.Value(bool) = .init(false);
    const recorder: Dispatch = .{ .code = &test_code, .bits = &bits, .counters = &counters, .invalid = &invalid };
    try std.testing.expectError(error.UnsupportedCoverage, admitted.validate(&bits, &counters, false, true, ""));
    for ([_]u32{ 0, 1, 2, 3, 4, 6 }) |pc| recorder.mark(&test_code, pc);
    try admitted.validate(&bits, &counters, invalid.load(.monotonic), true, "");
    try std.testing.expectError(error.UnsupportedCoverage, admitted.validate(&bits, &counters, false, false, ""));
    try std.testing.expectError(error.UnsupportedCoverage, admitted.validate(&bits, &counters, false, true, "child"));
    var malformed = admitted;
    malformed.code_len = std.math.maxInt(u32);
    try std.testing.expectError(error.UnsupportedCoverage, malformed.validate(&bits, &counters, false, true, ""));
    const saved_bits = bits;
    const saved_counts = counters;
    recorder.mark(&test_code, 7);
    try std.testing.expectError(error.UnsupportedCoverage, admitted.validate(&bits, &counters, false, true, ""));
    bits = saved_bits;
    counters = saved_counts;
    recorder.mark(&test_code, 5);
    try std.testing.expectError(error.UnsupportedCoverage, admitted.validate(&bits, &counters, false, true, ""));
    bits = saved_bits;
    counters = saved_counts;
    bits[1] = 0x80;
    try std.testing.expectError(error.UnsupportedCoverage, admitted.validate(&bits, &counters, false, true, ""));
    bits = saved_bits;
    counters = saved_counts;
    counters[3] = 0;
    try std.testing.expectError(error.UnsupportedCoverage, admitted.validate(&bits, &counters, false, true, ""));
    counters = saved_counts;
    var foreign = test_code;
    foreign[0].checkpoint = true;
    recorder.mark(&foreign, 0);
    try std.testing.expect(invalid.load(.monotonic));
    try std.testing.expectEqualSlices(u8, &saved_bits, &bits);
    try std.testing.expectError(error.UnsupportedCoverage, admitted.validate(&bits, &counters, invalid.load(.monotonic), true, ""));
}

test "selected leaf discovery and verified-program fingerprint changes on every identity seam" {
    var area: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer area.deinit();
    const a = area.allocator();
    const original = [_]Snapshot{ .{ .path = "selected.xsh", .bytes = "a", .reported = true }, .{ .path = "unselected.xsh", .bytes = "b", .reported = false } };
    const source_hash = try snapshotDigest(a, &original);
    var changed = original;
    changed[1].bytes = "c";
    const changed_hash = try snapshotDigest(a, &changed);
    try std.testing.expect(!std.mem.eql(u8, &source_hash, &changed_hash));
    changed = original;
    changed[1].reported = true;
    try std.testing.expect(!std.mem.eql(u8, &source_hash, &(try snapshotDigest(a, &changed))));
    changed = .{ original[1], original[0] };
    try std.testing.expect(!std.mem.eql(u8, &source_hash, &(try snapshotDigest(a, &changed))));
    changed[1].path = changed[0].path;
    try std.testing.expectError(error.UnsupportedCoverage, snapshotDigest(a, &changed));
    const admitted = try Plan.admitVerified(test_program, try testSidecar(a), 1, "test_pass", 50, fixture_definition, fixture_assertion);
    const first = admitted.fingerprint("selected.xsh::test_pass", @splat(7), source_hash, fixture_definition, fixture_assertion);
    try std.testing.expect(!std.mem.eql(u8, &first, &admitted.fingerprint("selected.xsh::test_pass", @splat(8), source_hash, fixture_definition, fixture_assertion)));
    try std.testing.expect(!std.mem.eql(u8, &first, &admitted.fingerprint("selected.xsh::test_pass", @splat(7), changed_hash, fixture_definition, fixture_assertion)));
    try std.testing.expect(!std.mem.eql(u8, &first, &admitted.fingerprint("selected.xsh::other", @splat(7), source_hash, fixture_definition, fixture_assertion)));
}
