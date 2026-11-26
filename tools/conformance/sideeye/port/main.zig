// Independent verdict driver for crash-point observations.
//
// Reads a JSON document describing the two clean-run snapshots and the worlds
// captured at crash points, then applies the ported sideeye judge (L0, L1 and
// the added mode-bits checker). It imports neither implementation under test.

const std = @import("std");
const judge = @import("judge.zig");

const EntryJson = struct {
    rel: []const u8,
    kind: []const u8,
    content: []const u8,
    mode: ?u16 = null,
};

const WorldJson = struct {
    name: []const u8,
    entries: []const EntryJson,
};

const CaseJson = struct {
    pre: []const EntryJson,
    post: []const EntryJson,
    scratch: []const []const u8 = &.{},
    expect_success: bool = false,
    worlds: []const WorldJson,
};

fn parseKind(text: []const u8) !judge.Kind {
    if (std.mem.eql(u8, text, "file")) return .file;
    if (std.mem.eql(u8, text, "dir")) return .dir;
    if (std.mem.eql(u8, text, "symlink")) return .symlink;
    if (std.mem.eql(u8, text, "other")) return .other;
    if (std.mem.eql(u8, text, "missing")) return .missing;
    return error.UnknownKind;
}

fn buildSnapshot(allocator: std.mem.Allocator, entries: []const EntryJson) !judge.Snapshot {
    var snap = judge.Snapshot.init(allocator);
    errdefer snap.deinit();
    for (entries) |entry| {
        try snap.entries.append(snap.alloc(), .{
            .rel = entry.rel,
            .kind = try parseKind(entry.kind),
            .content = entry.content,
            .mode = entry.mode,
        });
    }
    try snap.finalize();
    return snap;
}

fn report(name: []const u8, rule: []const u8, violation: ?judge.Violation) void {
    if (violation) |v| {
        std.debug.print("world {s}: VIOLATION {s} {s} {s}\n", .{
            name,
            rule,
            judge.violationName(v),
            judge.violationPath(v),
        });
    } else {
        std.debug.print("world {s}: PASS {s}\n", .{ name, rule });
    }
}

fn run(allocator: std.mem.Allocator, io: std.Io, path: []const u8) !u8 {
    const bytes = try std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(64 * 1024 * 1024));
    defer allocator.free(bytes);
    const parsed = try std.json.parseFromSlice(CaseJson, allocator, bytes, .{
        .allocate = .alloc_always,
        .ignore_unknown_fields = true,
    });
    defer parsed.deinit();

    var pre = try buildSnapshot(allocator, parsed.value.pre);
    defer pre.deinit();
    var post = try buildSnapshot(allocator, parsed.value.post);
    defer post.deinit();
    var plan = try judge.classifyWith(allocator, pre, post, parsed.value.scratch);
    defer plan.deinit();

    var passed: usize = 0;
    for (parsed.value.worlds) |world| {
        var crashed = try buildSnapshot(allocator, world.entries);
        defer crashed.deinit();
        const l0 = judge.judgeL0(plan, crashed);
        const metadata = judge.judgeMetadata(plan, crashed);
        const l1 = if (parsed.value.expect_success)
            judge.judgeL1(plan, pre, post, crashed)
        else
            null;
        if (l0 == null and metadata == null and l1 == null) {
            passed += 1;
            std.debug.print("world {s}: PASS\n", .{world.name});
            continue;
        }
        if (l0) |v| report(world.name, "l0", v);
        if (metadata) |v| report(world.name, "metadata", v);
        if (l1) |v| report(world.name, "l1", v);
    }
    std.debug.print("summary: {d}/{d} worlds passed\n", .{ passed, parsed.value.worlds.len });
    return if (passed == parsed.value.worlds.len and passed > 0) 0 else 1;
}

pub fn main(init: std.process.Init) void {
    const allocator = init.arena.allocator();
    const args = init.minimal.args.toSlice(allocator) catch {
        std.debug.print("judge: cannot read arguments\n", .{});
        std.process.exit(2);
    };
    if (args.len != 2) {
        std.debug.print("usage: judge <worlds.json>\n", .{});
        std.process.exit(2);
    }
    const code = run(allocator, init.io, args[1]) catch |err| {
        std.debug.print("judge: {s}: {s}\n", .{ args[1], @errorName(err) });
        std.process.exit(2);
    };
    std.process.exit(code);
}

test {
    _ = @import("judge.zig");
}
