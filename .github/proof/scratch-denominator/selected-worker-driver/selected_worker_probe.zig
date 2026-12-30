//! Inert exact selected-worker qualification unit, materialized beside the
//! pinned source and unchanged b293 original fixtures by a future proof-only
//! build rule. No ordinary native test root/CLI is changed.
const std = @import("std");
const selected = @import("coverage_selected_worker.zig");
const main_xsht = @import("main_xsht.zig");
const leaf = @import("coverage_leaf_admission.zig");
const zxsh = @import("zxsh.zig");
const t = std.testing;
const basic_path = "tests/xsh/basic.xsh";
const tooling_path = "tests/xsh/tooling-test.xsh";
const exact_id = basic_path ++ "::test_pass";
const basic = @embedFile("basic.xsh");
const tooling = @embedFile("tooling-test.xsh");

fn sha256(bytes: []const u8) [64]u8 {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    return std.fmt.bytesToHex(digest, .lower);
}
fn fixture(tmp: *std.testing.TmpDir, arena: std.mem.Allocator) ![]const u8 {
    try t.expectEqualStrings("239e1491f47f6067cac43fb9638f3311d4bda48dec4c1a6b25c694f5b8eb061b", &sha256(basic));
    try t.expectEqualStrings("e0a1c35b272502b2468ca88a207e7fc19555290133ee0b4e2839429950ba7b2a", &sha256(tooling));
    try tmp.dir.setPermissions(t.io, .fromMode(0o700));
    try tmp.dir.createDirPath(t.io, "tests/xsh");
    try tmp.dir.writeFile(t.io, .{ .sub_path = basic_path, .data = basic });
    try tmp.dir.writeFile(t.io, .{ .sub_path = tooling_path, .data = tooling });
    return tmp.dir.realPathFileAlloc(t.io, ".", arena);
}
fn prepare(arena: std.mem.Allocator, root: []const u8) !selected.Admission {
    var env: std.process.Environ.Map = .init(t.allocator);
    defer env.deinit();
    var out: std.Io.Writer.Allocating = .init(t.allocator);
    defer out.deinit();
    const result = try selected.prepare(arena, t.io, &env, &out.writer, root, exact_id);
    try t.expectEqual(@as(usize, 0), out.written().len);
    return result;
}
fn sourceCounts(parent: selected.Admission) !void {
    try t.expectEqual(@as(usize, 2), parent.sources.len);
    try t.expectEqualStrings(basic_path, parent.sources[0].relative);
    try t.expectEqualStrings(tooling_path, parent.sources[1].relative);
    try t.expectEqualStrings(basic, parent.sources[0].snapshot.bytes);
    try t.expectEqualStrings(tooling, parent.sources[1].snapshot.bytes);
    for (parent.sources, [_]usize{210, 268}, [_]usize{24, 22}, [_]usize{35, 54}, [_]usize{74, 108}) |source, lines, procs, branches, arms| {
        try t.expect(source.snapshot.reported);
        try t.expectEqual(lines, source.metadata.lines.len);
        try t.expectEqual(procs, source.metadata.procedures.len);
        try t.expectEqual(branches, source.metadata.branches.len);
        var count: usize = 0;
        for (source.metadata.branches) |branch| count += branch.arms;
        try t.expectEqual(arms, count);
    }
}
fn request(admission: selected.Admission) selected.Request {
    var nonce: [32]u8 = undefined;
    t.io.random(&nonce);
    return .from(admission, nonce);
}
fn absent(tmp: *std.testing.TmpDir) !void {
    try t.expectError(error.FileNotFound, tmp.dir.statFile(t.io, "selected-worker-empty", .{}));
}

test "actual selected worker independently discovers and executes original closed leaf over private socket" {
    var first_memory: std.heap.ArenaAllocator = .init(t.allocator);
    defer first_memory.deinit();
    var final_memory: std.heap.ArenaAllocator = .init(t.allocator);
    defer final_memory.deinit();
    const a = first_memory.allocator();
    const b = final_memory.allocator();
    var project = t.tmpDir(.{});
    defer project.cleanup();
    const root = try fixture(&project, a);
    const parent = try prepare(a, root);
    try sourceCounts(parent);
    try t.expect(parent.legacy_refused);
    try t.expectEqual(@as(u32, 0), parent.definition.start);
    try t.expectEqual(@as(u32, 34), parent.definition.end);
    try t.expectEqual(@as(u32, 26), parent.assertion.start);
    try t.expectEqual(@as(u32, 32), parent.assertion.end);
    const assigned = request(parent);
    const receipt = try main_xsht.selectedWorkerUnitProof(t.allocator, a, t.io, root, assigned, parent.plan, .ordinary);
    try absent(&project);
    // Parent reacquires every discovered fixture after the real worker has
    // joined and closed the socket; no application aggregate is mutated.
    const final = try prepare(b, root);
    try assigned.matches(final);
    try sourceCounts(final);
    try t.expect(final.legacy_refused);
    try t.expect(parent.program.ir.code.ptr != final.program.ir.code.ptr);
    var session: selected.Session = .{ .request = assigned, .plan = parent.plan };
    try session.finish(receipt.header, receipt.bits, receipt.counters, true, "", "");
    try t.expect(session.consumed);
    var total: u64 = 0;
    for (receipt.counters) |n| total += n;
    try t.expectEqual(@as(u64, 6), total);
    try t.expectEqual(@as(u64, 1), receipt.counters[parent.plan.entry.start]);
    try t.expectEqual(@as(u64, 1), receipt.counters[parent.plan.procedure_pc]);
    try t.expectEqual(@as(u64, 1), receipt.counters[parent.plan.statement_pc]);
    try t.expectEqual(@as(u64, 0), receipt.counters[parent.plan.assertion_failure_pc]);
    try t.expectEqual(@as(u64, 1), receipt.counters[parent.plan.return_pc]);
    try t.expectError(error.UnsupportedCoverage, session.finish(receipt.header, receipt.bits, receipt.counters, true, "", ""));
    try writeRaw(parent, assigned, receipt);
}

test "selected worker refuses stale or malformed independent assignment before execution" {
    var memory: std.heap.ArenaAllocator = .init(t.allocator);
    defer memory.deinit();
    const a = memory.allocator();
    var project = t.tmpDir(.{});
    defer project.cleanup();
    const root = try fixture(&project, a);
    const parent = try prepare(a, root);
    const assigned = request(parent);
    var bad = assigned;
    bad.ranges[1] += 1; // wrong selected function
    try t.expectError(error.UnsupportedCoverage, main_xsht.selectedWorkerUnitProof(t.allocator, a, t.io, root, bad, parent.plan, .ordinary));
    try absent(&project);
    bad = assigned;
    bad.ranges[5] -= 1; // same program, wrong range
    try t.expectError(error.UnsupportedCoverage, main_xsht.selectedWorkerUnitProof(t.allocator, a, t.io, root, bad, parent.plan, .ordinary));
    bad = assigned;
    bad.program_digest[0] ^= 1;
    try t.expectError(error.UnsupportedCoverage, main_xsht.selectedWorkerUnitProof(t.allocator, a, t.io, root, bad, parent.plan, .ordinary));
    bad = assigned;
    bad.id = "tests/xsh/basic.xsh::absent";
    try t.expectError(error.UnsupportedCoverage, main_xsht.selectedWorkerUnitProof(t.allocator, a, t.io, root, bad, parent.plan, .ordinary));
    bad = assigned;
    const changed_manifest = try a.dupe(u8, assigned.manifest);
    changed_manifest[changed_manifest.len - 1] ^= 1;
    bad.manifest = changed_manifest;
    try t.expectError(error.UnsupportedCoverage, main_xsht.selectedWorkerUnitProof(t.allocator, a, t.io, root, bad, parent.plan, .ordinary));
    try t.expectError(error.ChannelClosed, main_xsht.selectedWorkerUnitProof(t.allocator, a, t.io, root, assigned, parent.plan, .truncate));
    try t.expectError(error.UnsupportedCoverage, main_xsht.selectedWorkerUnitProof(t.allocator, a, t.io, root, assigned, parent.plan, .trailing));
    try absent(&project);
    // Valid same-length unselected comment edit changes the full discovered
    // bytes, without changing selected program or authored line/proc count.
    const changed = try a.dupe(u8, tooling);
    const comment = std.mem.indexOf(u8, changed, "Writes each") orelse return error.TestUnexpectedResult;
    changed[comment] = 'w';
    try project.dir.writeFile(t.io, .{ .sub_path = tooling_path, .data = changed });
    try t.expectError(error.UnsupportedCoverage, main_xsht.selectedWorkerUnitProof(t.allocator, a, t.io, root, assigned, parent.plan, .ordinary));
    try project.dir.deleteFile(t.io, tooling_path);
    try t.expectError(error.UnsupportedCoverage, main_xsht.selectedWorkerUnitProof(t.allocator, a, t.io, root, assigned, parent.plan, .ordinary));
    try project.dir.writeFile(t.io, .{ .sub_path = tooling_path, .data = tooling });
    try project.dir.writeFile(t.io, .{ .sub_path = "tests/xsh/unselected-extra.xsh", .data = "test test_extra { assert 1 == 1 }\n" });
    try t.expectError(error.UnsupportedCoverage, main_xsht.selectedWorkerUnitProof(t.allocator, a, t.io, root, assigned, parent.plan, .ordinary));
    try project.dir.deleteFile(t.io, "tests/xsh/unselected-extra.xsh");
    try project.dir.writeFile(t.io, .{ .sub_path = "xsht-config.ini", .data = "[coverage]\nexclude=tests/xsh/tooling-test.xsh\n" });
    try t.expectError(error.UnsupportedCoverage, main_xsht.selectedWorkerUnitProof(t.allocator, a, t.io, root, assigned, parent.plan, .ordinary));
    try project.dir.deleteFile(t.io, "xsht-config.ini");
    try absent(&project);
    const restored = try prepare(a, root);
    try assigned.matches(restored);
}

test "selected worker raw receipt rejects replay foreign missing outside child and budget" {
    var memory: std.heap.ArenaAllocator = .init(t.allocator);
    defer memory.deinit();
    const a = memory.allocator();
    var project = t.tmpDir(.{});
    defer project.cleanup();
    const root = try fixture(&project, a);
    const parent = try prepare(a, root);
    const assigned = request(parent);
    const receipt = try main_xsht.selectedWorkerUnitProof(t.allocator, a, t.io, root, assigned, parent.plan, .ordinary);
    try absent(&project);
    const expected = selected.Session{ .request = assigned, .plan = parent.plan };
    var session = expected;
    var header = receipt.header;
    header.nonce[0] ^= 1;
    try t.expectError(error.UnsupportedCoverage, session.checkHeader(header));
    try t.expectError(error.UnsupportedCoverage, session.finish(header, receipt.bits, receipt.counters, true, "", ""));
    try t.expectError(error.UnsupportedCoverage, session.finish(receipt.header, receipt.bits, receipt.counters, true, "", ""));
    session = expected;
    header = receipt.header;
    header.fingerprint[0] ^= 1;
    try t.expectError(error.UnsupportedCoverage, session.checkHeader(header));
    header = receipt.header;
    header.invalid = true;
    try t.expectError(error.UnsupportedCoverage, session.checkHeader(header));
    header = receipt.header;
    header.counters = std.math.maxInt(u32);
    try t.expectError(error.UnsupportedCoverage, session.checkHeader(header));
    header = receipt.header;
    header.bits -= 1;
    try t.expectError(error.UnsupportedCoverage, session.checkHeader(header));
    var bad_request_header = try selected.encodeRequest(assigned);
    bad_request_header[0] ^= 1;
    try t.expectError(error.UnsupportedCoverage, selected.requestSizes(&bad_request_header));
    bad_request_header = try selected.encodeRequest(assigned);
    std.mem.writeInt(u32, bad_request_header[208..212], std.math.maxInt(u32), .little);
    try t.expectError(error.UnsupportedCoverage, selected.requestSizes(&bad_request_header));
    bad_request_header = try selected.encodeRequest(assigned);
    std.mem.writeInt(u32, bad_request_header[212..216], std.math.maxInt(u32), .little);
    try t.expectError(error.UnsupportedCoverage, selected.requestSizes(&bad_request_header));
    var encoded = selected.encodeReceipt(receipt.header);
    encoded[0] ^= 1;
    try t.expectError(error.UnsupportedCoverage, selected.decodeReceipt(&encoded));
    encoded = selected.encodeReceipt(receipt.header);
    encoded[84] = 2;
    try t.expectError(error.UnsupportedCoverage, selected.decodeReceipt(&encoded));
    const bits = try a.dupe(u8, receipt.bits);
    const counts = try a.dupe(u64, receipt.counters);
    @memset(bits, 0);
    @memset(counts, 0);
    try t.expectError(error.UnsupportedCoverage, session.finish(receipt.header, bits, counts, true, "", ""));
    try t.expectError(error.UnsupportedCoverage, session.finish(receipt.header, receipt.bits, receipt.counters, true, "", ""));
    session = expected;
    try t.expectError(error.UnsupportedCoverage, session.finish(receipt.header, receipt.bits, receipt.counters, false, "", ""));
    session = expected;
    try t.expectError(error.UnsupportedCoverage, session.finish(receipt.header, receipt.bits, receipt.counters, true, "child", ""));
    session = expected;
    try t.expectError(error.UnsupportedCoverage, session.finish(receipt.header, receipt.bits, receipt.counters, true, "", "cleanup"));
    @memcpy(bits, receipt.bits);
    @memcpy(counts, receipt.counters);
    // Authenticated actual code image is nontrivial: choose an unselected PC.
    const outside = parent.plan.test_body.start + parent.plan.test_body.len;
    try t.expect(outside < parent.plan.code_len);
    bits[outside / 8] |= @as(u8, 1) << @as(u3, @truncate(outside));
    counts[outside] = 1;
    session = expected;
    try t.expectError(error.UnsupportedCoverage, session.finish(receipt.header, bits, counts, true, "", ""));
    @memcpy(bits, receipt.bits);
    @memcpy(counts, receipt.counters);
    counts[parent.plan.statement_pc] = 2;
    session = expected;
    try t.expectError(error.UnsupportedCoverage, session.finish(receipt.header, bits, counts, true, "", ""));
    @memset(bits, 0);
    @memset(counts, 0);
    var invalid: std.atomic.Value(bool) = .init(false);
    const observer: leaf.Dispatch = .{ .code = parent.program.ir.code, .bits = bits, .counters = counts, .invalid = &invalid };
    const foreign = try a.dupe(zxsh.ir.Inst, parent.program.ir.code);
    observer.mark(foreign, parent.plan.statement_pc);
    try t.expect(invalid.load(.monotonic));
    var oversized = parent.plan;
    oversized.code_len = std.math.maxInt(u32);
    try t.expectError(error.UnsupportedCoverage, selected.receiptBudget(oversized));
}

// Proof-driver-only retained evidence. The ordinary probe's assertions and
// actual worker exchange remain unchanged. One exclusive fixed file in the
// proof runner's new private direct working directory records the complete
// actual admitted response and all authored metadata before arenas deinit.
fn rawBytes(writer: *std.Io.Writer, bytes: []const u8) !void {
    try writer.writeInt(u32, std.math.cast(u32, bytes.len) orelse return error.UnsupportedCoverage, .little);
    try writer.writeAll(bytes);
}
fn writeRaw(parent: selected.Admission, assigned: selected.Request, receipt: main_xsht.SelectedProofReceipt) !void {
    const file = try std.Io.Dir.cwd().createFile(t.io, "selected-worker-raw.receipt", .{ .exclusive = true, .permissions = .fromMode(0o600) });
    defer file.close(t.io);
    var buffer: [8192]u8 = undefined;
    var output = file.writerStreaming(t.io, &buffer);
    const writer = &output.interface;
    try writer.writeAll("ZXRW0001");
    try writer.writeAll(&assigned.nonce);
    try writer.writeAll(&assigned.fingerprint);
    try writer.writeAll(&assigned.program_digest);
    try writer.writeAll(&assigned.discovery_digest);
    try writer.writeAll(&assigned.metadata_digest);
    for ([_]u32{ parent.plan.code_len, parent.plan.selected, parent.plan.entry.start, parent.plan.entry.len,
        parent.plan.test_body.start, parent.plan.test_body.len, parent.plan.procedure_pc, parent.plan.statement_pc,
        parent.plan.assertion_failure_pc, parent.plan.return_pc, parent.definition.start, parent.definition.end,
        parent.assertion.start, parent.assertion.end }) |n| try writer.writeInt(u32, n, .little);
    try writer.writeByte(@intFromBool(parent.legacy_refused));
    try rawBytes(writer, assigned.id);
    try rawBytes(writer, assigned.manifest);
    try writer.writeAll(&selected.encodeReceipt(receipt.header));
    try writer.writeAll(receipt.bits);
    for (receipt.counters) |n| try writer.writeInt(u64, n, .little);
    try writer.writeInt(u32, @intCast(parent.sources.len), .little);
    for (parent.sources) |source| {
        try rawBytes(writer, source.relative);
        try rawBytes(writer, source.snapshot.path);
        try writer.writeByte(@intFromBool(source.snapshot.reported));
        try writer.writeAll(&source.metadata.source_hash);
        try writer.writeInt(u32, @intCast(source.metadata.lines.len), .little);
        for (source.metadata.lines) |line| try writer.writeInt(u32, line, .little);
        try writer.writeInt(u32, @intCast(source.metadata.procedures.len), .little);
        for (source.metadata.procedures) |proc| {
            try rawBytes(writer, proc.name);
            try writer.writeInt(u32, proc.line, .little);
        }
        try writer.writeInt(u32, @intCast(source.metadata.branches.len), .little);
        for (source.metadata.branches) |branch| {
            try writer.writeInt(u32, branch.key.start, .little);
            try writer.writeInt(u32, branch.key.end, .little);
            try writer.writeInt(u32, branch.key.line, .little);
            try rawBytes(writer, @tagName(branch.key.kind));
            try writer.writeInt(u32, branch.arms, .little);
        }
    }
    try writer.flush();
}
