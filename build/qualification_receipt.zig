const std = @import("std");

const Step = std.Build.Step;
const RunKind = enum { @"test", driver, command };
const RunRow = struct {
    id: usize,
    name: []const u8,
    kind: RunKind,
    disposition: []const u8 = "accepted",
    cached: bool = false,
};
const Lane = struct {
    name: []const u8,
    runs: []const usize,
};

/// Only traverses the execution graph of the selected test lanes. A compile
/// dependency can contain code-generators which are not test executions.
fn collect(
    b: *std.Build,
    step: *Step,
    visited: *std.AutoHashMapUnmanaged(*Step, void),
    run_ids: *std.AutoHashMapUnmanaged(*Step, usize),
    rows: *std.ArrayList(RunRow),
    ids: *std.ArrayList(usize),
) void {
    const visit = visited.getOrPut(b.allocator, step) catch @panic("OOM");
    if (visit.found_existing) return;
    if (step.cast(Step.Compile) != null) return;
    if (step.cast(Step.Run)) |run| {
        const id = run_ids.getOrPut(b.allocator, step) catch @panic("OOM");
        if (!id.found_existing) {
            id.value_ptr.* = rows.items.len;
            const kind: RunKind = if (run.producer) |producer|
                if (producer.kind.isTest()) .@"test" else .driver
            else
                .command;
            rows.append(b.allocator, .{ .id = id.value_ptr.*, .name = step.name, .kind = kind }) catch @panic("OOM");
            // Zig Maker skips cached Run steps unless they have side effects.
            // A qualification receipt requires actual execution, not a cache hit.
            run.has_side_effects = true;
            run.skip_foreign_checks = false;
            run.failing_to_execute_foreign_is_an_error = true;
        }
        ids.append(b.allocator, id.value_ptr.*) catch @panic("OOM");
    }
    for (step.dependencies.items) |dep| collect(b, dep, visited, run_ids, rows, ids);
}

pub fn add(b: *std.Build) void {
    const destination = b.option([]const u8, "qualification-receipt", "New absolute path for the executed test-lane receipt");
    const selection = b.option([]const u8, "qualification-lanes", "Comma-separated selected qualification test lanes");
    const revision = b.option([]const u8, "qualification-revision", "Exact qualification source revision");
    const target = b.option([]const u8, "qualification-target", "Exact qualification host target");
    const profile = b.option([]const u8, "qualification-profile", "Qualification test profile");
    const invocation = b.option([]const u8, "qualification-invocation", "Unique qualification invocation identifier");
    if (destination == null and selection == null and revision == null and target == null and profile == null and invocation == null) return;
    const path = destination orelse @panic("missing qualification-receipt");
    if (!std.Io.Dir.path.isAbsolute(path)) @panic("qualification-receipt must be absolute");
    const selected = selection orelse @panic("missing qualification-lanes");
    const rev = revision orelse @panic("missing qualification-revision");
    const host_target = target orelse @panic("missing qualification-target");
    const shard = profile orelse @panic("missing qualification-profile");
    const nonce = invocation orelse @panic("missing qualification-invocation");
    if (rev.len != 40 or host_target.len == 0 or shard.len == 0 or nonce.len == 0) @panic("invalid qualification identity");

    var lanes: std.ArrayList(Lane) = .empty;
    var roots: std.ArrayList(*Step) = .empty;
    var rows: std.ArrayList(RunRow) = .empty;
    var run_ids: std.AutoHashMapUnmanaged(*Step, usize) = .empty;
    var names: std.StringHashMapUnmanaged(void) = .empty;
    var split = std.mem.splitScalar(u8, selected, ',');
    while (split.next()) |name| {
        if (!(std.mem.startsWith(u8, name, "test-unit-") or
            std.mem.eql(u8, name, "test-component") or
            std.mem.eql(u8, name, "test-xsh-contract") or
            std.mem.eql(u8, name, "fuzz-http"))) @panic("not a qualification test lane");
        const seen = names.getOrPut(b.allocator, name) catch @panic("OOM");
        if (seen.found_existing) @panic("duplicate qualification test lane");
        const package = if (comptime @hasField(std.Build, "package")) b.package else b;
        const top = package.top_level_steps.get(name) orelse @panic("unknown qualification test lane");
        const lane = &top.step;
        var visited: std.AutoHashMapUnmanaged(*Step, void) = .empty;
        var ids: std.ArrayList(usize) = .empty;
        collect(b, lane, &visited, &run_ids, &rows, &ids);
        if (ids.items.len == 0) @panic("qualification test lane has no run");
        const fuzz = std.mem.eql(u8, name, "fuzz-http");
        for (ids.items) |id| {
            if (rows.items[id].kind == .@"test" or (fuzz and rows.items[id].kind == .driver)) break;
        } else @panic("qualification test lane has no test executable or registered fuzz driver");
        lanes.append(b.allocator, .{ .name = name, .runs = ids.items }) catch @panic("OOM");
        roots.append(b.allocator, lane) catch @panic("OOM");
    }
    if (lanes.items.len == 0) @panic("no qualification test lanes");

    // This file describes the actual graph, not a hand-maintained coverage list.
    // Publishing it is a separate graph step that depends on every selected
    // lane; Zig will not run it after a failed or skipped dependency.
    const json = std.json.Stringify.valueAlloc(b.allocator, .{
        .schema = "bpoz.linux.test-execution.v1",
        .revision = rev,
        .target = host_target,
        .profile = shard,
        .invocation = nonce,
        .lanes = lanes.items,
        .runs = rows.items,
    }, .{}) catch @panic("OOM");
    const data = b.addWriteFiles().add("qualification.json", json);
    const write = b.addSystemCommand(&.{ "sh", "-eu", "-c", "test ! -e \"$2\"; umask 077; cp \"$1\" \"$2.tmp\"; mv \"$2.tmp\" \"$2\"", "qualification-receipt" });
    write.addFileArg(data);
    write.addArg(path);
    write.has_side_effects = true;
    for (roots.items) |root| write.step.dependOn(root);
    b.step("qualification-test-receipt", "Publish actual completed test-lane graph receipt").dependOn(&write.step);
}
