//! Inert product-preparation proof root. Materialize alongside the exact app
//! source and original b293 fixtures (basic.xsh, tooling-test.xsh).
//! This prepares and verifies IR twice; no test or script is executed.
const std = @import("std");
const zxsh = @import("zxsh.zig");
const ir = @import("ir.zig");
const sites = @import("coverage_sites.zig");
const leaf = @import("coverage_leaf_admission.zig");
const cache = @import("prepared_cache.zig");
const verify = @import("verify.zig");
const Span = @import("source.zig").Span;

const source_text = @embedFile("basic.xsh");
const tooling_text = @embedFile("tooling-test.xsh");
const source_path = "tests/xsh/basic.xsh";
const tooling_path = "tests/xsh/tooling-test.xsh";
const exact_id = "tests/xsh/basic.xsh::test_pass";
const selected_name = "test_pass";
const PreparedProof = struct {
    program: ir.Program,
    sidecar: sites.SelectedRecorder,
    plan: leaf.Plan,
    definition: Span,
    assertion: Span,
    digest: [32]u8,
    fingerprint: [32]u8,
};

fn sha256(bytes: []const u8) [64]u8 {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    return std.fmt.bytesToHex(digest, .lower);
}

fn prepare(arena: std.mem.Allocator, path: []const u8, text: []const u8, snapshots: [32]u8) !PreparedProof {
    const t = std.testing;
    var env: std.process.Environ.Map = .init(t.allocator);
    defer env.deinit();
    var selected: sites.SelectedRecorder = .{};
    var coverage: zxsh.CoveragePreparation = .{ .recorder = .{ .selected = &selected } };
    const result = try zxsh.prepareTestCoverage(arena, t.io, &env, path, text, &coverage);
    const prepared = switch (result) {
        .prepared => |proof| switch (proof) {
            .program => |ready| ready,
            .rejected => |bad| {
                for (bad.diagnostics) |diag| std.debug.print("unexpected preparation rejection {s}: {s}\n", .{ diag.code, diag.message });
                return error.TestUnexpectedResult;
            },
        },
        else => return error.TestUnexpectedResult,
    };
    const loaded = coverage.loaded orelse return error.TestUnexpectedResult;
    try t.expectEqual(@as(usize, 1), loaded.files.len);
    try t.expectEqual(@as(usize, 1), loaded.parsed.len);
    try t.expectEqual(@as(usize, 0), loaded.files[0].imports.len);
    try t.expectEqual(@as(usize, 0), loaded.parsed[0].diagnostics.len);
    try t.expectEqualStrings(path, loaded.files[0].absolute);
    try t.expectEqualStrings(text, loaded.files[0].text);
    try t.expect(prepared.source.text.ptr == loaded.source.text.ptr and prepared.source.text.len == loaded.source.text.len);
    try t.expect(prepared.source.files.ptr == loaded.source.files.ptr and prepared.source.files.len == loaded.source.files.len);
    const source_len = std.math.cast(u32, prepared.source.text.len) orelse return error.TestUnexpectedResult;
    const ast = loaded.parsed[0].program orelse return error.TestUnexpectedResult;
    var definition: ?Span = null;
    var assertion: ?Span = null;
    for (ast.stmts) |stmt| {
        if (stmt.kind != .func or !std.mem.eql(u8, stmt.kind.func.name, selected_name)) continue;
        try t.expect(definition == null);
        const f = stmt.kind.func;
        try t.expect(f.kind == .@"test" and f.signal == null and !f.cli and f.params.len == 0 and f.body.stmts.len == 1);
        const authored = f.body.stmts[0];
        try t.expect(authored.kind == .assert and authored.kind.assert.message == null);
        definition = f.span;
        assertion = authored.kind.assert.cond.span;
    }
    const def = definition orelse return error.TestUnexpectedResult;
    const assert = assertion orelse return error.TestUnexpectedResult;
    try t.expectEqual(@as(Span, .{ .start = 0, .end = 34 }), def);
    try t.expectEqual(@as(Span, .{ .start = 26, .end = 32 }), assert);
    try t.expectEqualStrings("1 == 1", prepared.source.text[assert.start..assert.end]);
    // Independently verify the unmodified entire actual lowered program.
    switch (try verify.verify(t.allocator, prepared.ir)) {
        .ok => {},
        .failed => |failure| {
            std.debug.print("unexpected verifier failure function {d} inst {d}: {s}\n", .{ failure.function, failure.inst, failure.reason });
            return error.TestUnexpectedResult;
        },
    }
    var function: ?u32 = null;
    for (prepared.ir.functions, 0..) |f, index| if (std.mem.eql(u8, f.name, selected_name)) {
        try t.expect(function == null);
        function = @intCast(index);
    };
    const id = function orelse return error.TestUnexpectedResult;
    // The original whole-source legacy refusal must remain visible. Selected
    // planning can succeed only with actual independent per-function evidence.
    try t.expect(coverage.recorder.unsupported);
    try t.expectError(error.UnsupportedCoverage, coverage.recorder.finish(prepared.ir.code.len));
    try t.expect(!selected.hard_failed);
    try t.expect(selected.refusals.count() > 0);
    for (prepared.ir.functions[0..], 0..) |f, index| {
        if (index == 0 or index == id) try t.expect(!selected.refusals.contains(f.code.start));
    }
    const plan = try leaf.Plan.admitVerified(prepared.ir, selected, id, selected_name, source_len, def, assert);
    try t.expectEqual(prepared.ir.functions[id].code.start, plan.procedure_pc);
    try t.expectEqual(prepared.ir.functions[id].code.start, plan.statement_pc);
    const digest = try cache.coverageProgramDigest(t.allocator, prepared.ir);
    return .{ .program = prepared.ir, .sidecar = selected, .plan = plan, .definition = def, .assertion = assert, .digest = digest, .fingerprint = plan.fingerprint(exact_id, digest, snapshots, def, assert) };
}

fn readScope(arena: std.mem.Allocator, project: std.Io.Dir) ![2]leaf.Snapshot {
    const t = std.testing;
    const names = [_][]const u8{ source_path, tooling_path };
    const originals = [_][]const u8{ source_text, tooling_text };
    var out: [2]leaf.Snapshot = undefined;
    for (names, originals, &out) |name, original, *file| {
        const path = try project.realPathFileAlloc(t.io, name, arena);
        const bytes = try project.readFileAlloc(t.io, name, arena, .limited(zxsh.max_source_bytes));
        try t.expectEqualStrings(original, bytes);
        file.* = .{ .path = path, .bytes = bytes, .reported = true };
    }
    return out;
}

test "original selected coverage actual lowerer and verifier admit both independent preparations" {
    const t = std.testing;
    try t.expectEqualStrings("239e1491f47f6067cac43fb9638f3311d4bda48dec4c1a6b25c694f5b8eb061b", &sha256(source_text));
    try t.expectEqualStrings("e0a1c35b272502b2468ca88a207e7fc19555290133ee0b4e2839429950ba7b2a", &sha256(tooling_text));
    var parent_arena: std.heap.ArenaAllocator = .init(t.allocator);
    defer parent_arena.deinit();
    var worker_arena: std.heap.ArenaAllocator = .init(t.allocator);
    defer worker_arena.deinit();
    const a = parent_arena.allocator();
    const b = worker_arena.allocator();
    var project = t.tmpDir(.{});
    defer project.cleanup();
    try project.dir.createDirPath(t.io, "tests/xsh");
    try project.dir.writeFile(t.io, .{ .sub_path = source_path, .data = source_text });
    try project.dir.writeFile(t.io, .{ .sub_path = tooling_path, .data = tooling_text });
    // Each preparation reads the same canonical fixture paths independently.
    // This is explicit fixture-scope framing, not future real discovery or
    // worker transport. Both original source blobs are authenticated above.
    const first_scope = try readScope(a, project.dir);
    const second_scope = try readScope(b, project.dir);
    const first_snapshot = try leaf.snapshotDigest(a, &first_scope);
    const second_snapshot = try leaf.snapshotDigest(b, &second_scope);
    try t.expectEqual(first_snapshot, second_snapshot);
    const first = try prepare(a, first_scope[0].path, first_scope[0].bytes, first_snapshot);
    const second = try prepare(b, second_scope[0].path, second_scope[0].bytes, second_snapshot);
    try t.expect(first.program.code.ptr != second.program.code.ptr);
    try t.expectEqual(first.plan, second.plan);
    try t.expectEqual(first.digest, second.digest);
    try t.expectEqual(first.fingerprint, second.fingerprint);
    const selected = first.plan.selected;
    const source_len: u32 = @intCast(source_text.len);
    var refused = first.sidecar;
    refused.hardRefusal();
    try t.expectError(error.UnsupportedCoverage, leaf.Plan.admitVerified(first.program, refused, selected, selected_name, source_len, first.definition, first.assertion));
    // Preserve original evidence; mutate a fresh copy of the actual refusal map.
    refused = first.sidecar;
    refused.refusals = try first.sidecar.refusals.clone(a);
    try refused.refuseFunction(a, first.plan.test_body.start);
    try t.expectError(error.UnsupportedCoverage, leaf.Plan.admitVerified(first.program, refused, selected, selected_name, source_len, first.definition, first.assertion));
    refused = first.sidecar;
    refused.observations = .fromOwnedSlice(try a.dupe(sites.Site, first.sidecar.observations.items));
    const actual_statement = for (refused.observations.items) |*site| {
        if (site.kind == .statement and site.pc == first.plan.statement_pc and site.span.start == first.assertion.start and site.span.end == first.assertion.end) break site;
    } else return error.TestUnexpectedResult;
    actual_statement.span.end -= 1;
    try t.expectError(error.UnsupportedCoverage, leaf.Plan.admitVerified(first.program, refused, selected, selected_name, source_len, first.definition, first.assertion));
    var different = first.program;
    const copied = try a.dupe(ir.Inst, first.program.code);
    copied[first.plan.statement_pc].checkpoint = !copied[first.plan.statement_pc].checkpoint;
    different.code = copied;
    try t.expect(!std.mem.eql(u8, &first.digest, &(try cache.coverageProgramDigest(t.allocator, different))));
}
