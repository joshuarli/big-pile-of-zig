// Ported from yottayoshida/sideeye@fdc8c9d:src/engine/judge.zig and
// src/engine/snapshot.zig. The verdict rules, the vocabulary and the tests are
// the donor's; the OS-dependent parts are replaced by plain data so this
// module can judge observations from any executable.
//
// The donor's judge ignores permission bits (`Entry.mode` is "Not judged").
// `judgeMetadata` below is the added checker: a crash state must hold one of
// the two observed modes, never a mode neither clean run produced.

const std = @import("std");

const Allocator = std.mem.Allocator;

pub const Kind = enum { file, dir, symlink, other, missing };

pub const Entry = struct {
    rel: []const u8,
    kind: Kind,
    content: []const u8,
    mode: ?u16 = null,
};

pub const Snapshot = struct {
    arena: std.heap.ArenaAllocator,
    entries: std.ArrayList(Entry),

    pub fn init(allocator: Allocator) Snapshot {
        return .{ .arena = std.heap.ArenaAllocator.init(allocator), .entries = .empty };
    }

    pub fn deinit(self: *Snapshot) void {
        self.arena.deinit();
    }

    pub fn alloc(self: *Snapshot) Allocator {
        return self.arena.allocator();
    }

    pub fn find(self: Snapshot, rel: []const u8) ?Entry {
        for (self.entries.items) |entry| {
            if (std.mem.eql(u8, entry.rel, rel)) return entry;
        }
        return null;
    }

    pub fn finalize(self: *Snapshot) !void {
        std.mem.sort(Entry, self.entries.items, {}, lessThanRel);
        if (self.entries.items.len < 2) return;
        for (self.entries.items[1..], 0..) |entry, i| {
            switch (std.mem.order(u8, self.entries.items[i].rel, entry.rel)) {
                .lt => {},
                .eq => return error.DuplicateEntry,
                .gt => return error.UnsortedEntries,
            }
        }
    }
};

fn lessThanRel(_: void, a: Entry, b: Entry) bool {
    return std.mem.lessThan(u8, a.rel, b.rel);
}

fn isJudgedKind(kind: Kind) bool {
    return kind == .file or kind == .symlink or kind == .dir;
}

pub const Violation = union(enum) {
    missing: []const u8,
    hybrid: []const u8,
    rewritten: []const u8,
    not_durable: []const u8,
    /// The added metadata checker: mode bits at a crash point matched neither
    /// the pre nor the post clean run.
    mode: []const u8,
};

pub const FileForm = enum { standard, history };

pub const PlannedFile = struct {
    rel: []const u8,
    pre_kind: Kind,
    post_kind: Kind,
    form: FileForm,
    pre_content: []const u8,
    post_content: []const u8,
    pre_mode: ?u16,
    post_mode: ?u16,
};

pub const L0Plan = struct {
    arena: std.heap.ArenaAllocator,
    files: std.ArrayList(PlannedFile),
    history_count: u32 = 0,
    scratch: []const []const u8 = &.{},
    scratch_matched: u32 = 0,

    pub fn deinit(self: *L0Plan) void {
        self.arena.deinit();
    }

    pub fn isScratch(self: L0Plan, rel: []const u8) bool {
        return scratchMatches(self.scratch, rel);
    }

    pub fn find(self: L0Plan, rel: []const u8) ?PlannedFile {
        for (self.files.items) |file| if (std.mem.eql(u8, file.rel, rel)) return file;
        return null;
    }
};

pub fn scratchMatches(scratch: []const []const u8, rel: []const u8) bool {
    for (scratch) |path| {
        if (std.mem.eql(u8, rel, path)) return true;
        if (rel.len > path.len and std.mem.startsWith(u8, rel, path) and rel[path.len] == '/') return true;
    }
    return false;
}

pub fn classify(allocator: Allocator, pre: Snapshot, post: Snapshot) !L0Plan {
    return classifyWith(allocator, pre, post, &.{});
}

pub fn classifyWith(
    allocator: Allocator,
    pre: Snapshot,
    post: Snapshot,
    scratch: []const []const u8,
) !L0Plan {
    var plan: L0Plan = .{
        .arena = std.heap.ArenaAllocator.init(allocator),
        .files = .empty,
        .scratch = scratch,
    };
    errdefer plan.arena.deinit();
    const arena = plan.arena.allocator();
    if (scratch.len > 0) {
        for (pre.entries.items) |pre_entry| {
            if (scratchMatches(scratch, pre_entry.rel)) plan.scratch_matched += 1;
        }
        for (post.entries.items) |post_entry| {
            if (pre.find(post_entry.rel) == null and scratchMatches(scratch, post_entry.rel))
                plan.scratch_matched += 1;
        }
    }
    for (pre.entries.items) |pre_entry| {
        if (!isJudgedKind(pre_entry.kind)) continue;
        if (scratchMatches(scratch, pre_entry.rel)) continue;
        const post_entry = post.find(pre_entry.rel) orelse continue;
        if (!isJudgedKind(post_entry.kind)) continue;
        const history = pre_entry.kind == .file and post_entry.kind == .file and
            pre_entry.content.len > 0 and
            !std.mem.eql(u8, post_entry.content, pre_entry.content) and
            std.mem.startsWith(u8, post_entry.content, pre_entry.content);
        if (history) plan.history_count += 1;
        try plan.files.append(arena, .{
            .rel = pre_entry.rel,
            .pre_kind = pre_entry.kind,
            .post_kind = post_entry.kind,
            .form = if (history) .history else .standard,
            .pre_content = pre_entry.content,
            .post_content = post_entry.content,
            .pre_mode = pre_entry.mode,
            .post_mode = post_entry.mode,
        });
    }
    return plan;
}

/// L0: the operation must leave every shared path holding one of the two
/// clean-run states. This is the donor's rule, byte for byte.
pub fn judgeL0(plan: L0Plan, crashed: Snapshot) ?Violation {
    for (plan.files.items) |file| {
        const entry = crashed.find(file.rel) orelse return .{ .missing = file.rel };
        switch (file.form) {
            .standard => {
                if (entry.kind == file.pre_kind and std.mem.eql(u8, entry.content, file.pre_content)) continue;
                if (entry.kind == file.post_kind and std.mem.eql(u8, entry.content, file.post_content)) continue;
                return .{ .hybrid = file.rel };
            },
            .history => {
                if (entry.kind != .file) return .{ .rewritten = file.rel };
                if (std.mem.startsWith(u8, entry.content, file.pre_content)) continue;
                return .{ .rewritten = file.rel };
            },
        }
    }
    return null;
}

/// L1: after a reported success the whole post state must be present. This is
/// the donor's rule, byte for byte.
pub fn judgeL1(plan: L0Plan, pre: Snapshot, post: Snapshot, crashed: Snapshot) ?Violation {
    for (plan.files.items) |file| {
        const entry = crashed.find(file.rel) orelse return .{ .not_durable = file.rel };
        switch (file.form) {
            .standard => {
                if (entry.kind != file.post_kind or !std.mem.eql(u8, entry.content, file.post_content))
                    return .{ .not_durable = file.rel };
            },
            .history => {
                if (entry.kind != .file) return .{ .not_durable = file.rel };
                if (!std.mem.startsWith(u8, entry.content, file.pre_content)) return .{ .not_durable = file.rel };
                if (entry.content.len <= file.pre_content.len) return .{ .not_durable = file.rel };
            },
        }
    }
    for (post.entries.items) |entry| {
        if (pre.find(entry.rel) != null) continue;
        if (plan.isScratch(entry.rel)) continue;
        const crashed_entry = crashed.find(entry.rel) orelse return .{ .not_durable = entry.rel };
        if (crashed_entry.kind != entry.kind) return .{ .not_durable = entry.rel };
        if (entry.kind == .symlink and !std.mem.eql(u8, crashed_entry.content, entry.content))
            return .{ .not_durable = entry.rel };
    }
    for (pre.entries.items) |entry| {
        if (post.find(entry.rel) != null) continue;
        if (plan.isScratch(entry.rel)) continue;
        if (crashed.find(entry.rel) != null) return .{ .not_durable = entry.rel };
    }
    return null;
}

/// The added checker. Mode bits are not part of the donor's L0/L1 identity, so
/// a world that swaps 0644 for 0777 would be accepted there. The checker
/// requires a shared path's mode to equal the mode observed in at least one
/// clean run. A mode absent from both clean runs is a violation.
pub fn judgeMetadata(plan: L0Plan, crashed: Snapshot) ?Violation {
    for (plan.files.items) |file| {
        const entry = crashed.find(file.rel) orelse continue;
        const mode = entry.mode orelse continue;
        if (file.pre_mode) |pre_mode| {
            if (mode == pre_mode) continue;
        }
        if (file.post_mode) |post_mode| {
            if (mode == post_mode) continue;
        }
        return .{ .mode = file.rel };
    }
    return null;
}

pub fn violationName(violation: Violation) []const u8 {
    return switch (violation) {
        .missing => "missing",
        .hybrid => "hybrid",
        .rewritten => "rewritten",
        .not_durable => "not_durable",
        .mode => "mode",
    };
}

pub fn violationPath(violation: Violation) []const u8 {
    return switch (violation) {
        .missing => |p| p,
        .hybrid => |p| p,
        .rewritten => |p| p,
        .not_durable => |p| p,
        .mode => |p| p,
    };
}

fn snapshotFrom(allocator: Allocator, pairs: []const struct { []const u8, Kind, []const u8, ?u16 }) !Snapshot {
    var snap = Snapshot.init(allocator);
    errdefer snap.deinit();
    for (pairs) |pair| {
        try snap.entries.append(snap.alloc(), .{
            .rel = pair[0],
            .kind = pair[1],
            .content = pair[2],
            .mode = pair[3],
        });
    }
    try snap.finalize();
    return snap;
}

fn snapshotFromTexts(allocator: Allocator, pairs: []const [2][]const u8) !Snapshot {
    var snap = Snapshot.init(allocator);
    errdefer snap.deinit();
    for (pairs) |pair| {
        try snap.entries.append(snap.alloc(), .{
            .rel = pair[0],
            .kind = .file,
            .content = pair[1],
            .mode = 0o644,
        });
    }
    try snap.finalize();
    return snap;
}

test "L0 catches the delete-before-rename window" {
    const allocator = std.testing.allocator;
    var pre = try snapshotFromTexts(allocator, &.{.{ "key.json", "k=1\n" }});
    defer pre.deinit();
    var post = try snapshotFromTexts(allocator, &.{.{ "key.json", "k=2\n" }});
    defer post.deinit();
    var crashed = try snapshotFromTexts(allocator, &.{.{ "key.json.tmp", "k=2\n" }});
    defer crashed.deinit();
    var plan = try classify(allocator, pre, post);
    defer plan.deinit();
    try std.testing.expectEqualStrings("key.json", judgeL0(plan, crashed).?.missing);
}

test "L0 accepts the old state, the new state and a leftover temporary" {
    const allocator = std.testing.allocator;
    var pre = try snapshotFromTexts(allocator, &.{.{ "key.json", "k=1\n" }});
    defer pre.deinit();
    var post = try snapshotFromTexts(allocator, &.{.{ "key.json", "k=2\n" }});
    defer post.deinit();
    var plan = try classify(allocator, pre, post);
    defer plan.deinit();
    var old = try snapshotFromTexts(allocator, &.{
        .{ "key.json", "k=1\n" },
        .{ "key.json.tmp", "k=2\n" },
    });
    defer old.deinit();
    try std.testing.expectEqual(@as(?Violation, null), judgeL0(plan, old));
    var done = try snapshotFromTexts(allocator, &.{.{ "key.json", "k=2\n" }});
    defer done.deinit();
    try std.testing.expectEqual(@as(?Violation, null), judgeL0(plan, done));
}

test "L0 catches a hybrid and a standard file does not get history tolerance" {
    const allocator = std.testing.allocator;
    var pre = try snapshotFromTexts(allocator, &.{.{ "key.json", "k=1\n" }});
    defer pre.deinit();
    var post = try snapshotFromTexts(allocator, &.{.{ "key.json", "k=2\n" }});
    defer post.deinit();
    var plan = try classify(allocator, pre, post);
    defer plan.deinit();
    var torn = try snapshotFromTexts(allocator, &.{.{ "key.json", "k=" }});
    defer torn.deinit();
    try std.testing.expectEqualStrings("key.json", judgeL0(plan, torn).?.hybrid);
    var extended = try snapshotFromTexts(allocator, &.{.{ "key.json", "k=1\ngarbage" }});
    defer extended.deinit();
    try std.testing.expectEqualStrings("key.json", judgeL0(plan, extended).?.hybrid);
}

test "history form tolerates a different tail but not a rewritten prefix" {
    const allocator = std.testing.allocator;
    var pre = try snapshotFromTexts(allocator, &.{.{ "audit.log", "entry-1\n" }});
    defer pre.deinit();
    var post = try snapshotFromTexts(allocator, &.{.{ "audit.log", "entry-1\nentry-2\n" }});
    defer post.deinit();
    var plan = try classify(allocator, pre, post);
    defer plan.deinit();
    try std.testing.expectEqual(@as(u32, 1), plan.history_count);
    var tail = try snapshotFromTexts(allocator, &.{.{ "audit.log", "entry-1\nentry-2 different tail\n" }});
    defer tail.deinit();
    try std.testing.expectEqual(@as(?Violation, null), judgeL0(plan, tail));
    var rewritten = try snapshotFromTexts(allocator, &.{.{ "audit.log", "Xntry-1\n" }});
    defer rewritten.deinit();
    try std.testing.expectEqualStrings("audit.log", judgeL0(plan, rewritten).?.rewritten);
}

test "a scratch pair leaves the plan and a hybrid there is not a violation" {
    const allocator = std.testing.allocator;
    var pre = try snapshotFromTexts(allocator, &.{
        .{ "key.json", "k=1\n" },
        .{ "nondet.txt", "a\n" },
    });
    defer pre.deinit();
    var post = try snapshotFromTexts(allocator, &.{
        .{ "key.json", "k=2\n" },
        .{ "nondet.txt", "b\n" },
    });
    defer post.deinit();
    const scratch = [_][]const u8{"nondet.txt"};
    var plan = try classifyWith(allocator, pre, post, &scratch);
    defer plan.deinit();
    try std.testing.expectEqual(@as(usize, 1), plan.files.items.len);
    try std.testing.expectEqual(@as(u32, 1), plan.scratch_matched);
    var world = try snapshotFromTexts(allocator, &.{
        .{ "key.json", "k=2\n" },
        .{ "nondet.txt", "zzz\n" },
    });
    defer world.deinit();
    try std.testing.expectEqual(@as(?Violation, null), judgeL0(plan, world));
    try std.testing.expectEqual(@as(?Violation, null), judgeL1(plan, pre, post, world));
}

test "L1 judges the whole post state, including kind and new paths" {
    const allocator = std.testing.allocator;
    var pre = try snapshotFromTexts(allocator, &.{.{ "key.json", "k=1\n" }});
    defer pre.deinit();
    var post = try snapshotFromTexts(allocator, &.{
        .{ "key.json", "k=2\n" },
        .{ "receipt.txt", "ok\n" },
    });
    defer post.deinit();
    var plan = try classify(allocator, pre, post);
    defer plan.deinit();
    var durable = try snapshotFromTexts(allocator, &.{
        .{ "key.json", "k=2\n" },
        .{ "receipt.txt", "different-content\n" },
    });
    defer durable.deinit();
    try std.testing.expectEqual(@as(?Violation, null), judgeL1(plan, pre, post, durable));
    var missing = try snapshotFromTexts(allocator, &.{.{ "key.json", "k=2\n" }});
    defer missing.deinit();
    try std.testing.expectEqualStrings("receipt.txt", judgeL1(plan, pre, post, missing).?.not_durable);
    var stale = try snapshotFromTexts(allocator, &.{
        .{ "key.json", "k=1\n" },
        .{ "receipt.txt", "ok\n" },
    });
    defer stale.deinit();
    try std.testing.expectEqualStrings("key.json", judgeL1(plan, pre, post, stale).?.not_durable);
}

test "a symlink pair is judged by kind and target, not content alone" {
    const allocator = std.testing.allocator;
    var pre = try snapshotFrom(allocator, &.{.{ "current", .symlink, "versions/v1", 0 }});
    defer pre.deinit();
    var post = try snapshotFrom(allocator, &.{.{ "current", .symlink, "versions/v2", 0 }});
    defer post.deinit();
    var plan = try classify(allocator, pre, post);
    defer plan.deinit();
    var old = try snapshotFrom(allocator, &.{.{ "current", .symlink, "versions/v1", 0 }});
    defer old.deinit();
    try std.testing.expectEqual(@as(?Violation, null), judgeL0(plan, old));
    var as_file = try snapshotFrom(allocator, &.{.{ "current", .file, "versions/v1", 0o644 }});
    defer as_file.deinit();
    try std.testing.expectEqualStrings("current", judgeL0(plan, as_file).?.hybrid);
}

test "metadata checker rejects a mode neither clean run observed" {
    const allocator = std.testing.allocator;
    var pre = try snapshotFrom(allocator, &.{.{ "key.json", .file, "k=1\n", 0o600 }});
    defer pre.deinit();
    var post = try snapshotFrom(allocator, &.{.{ "key.json", .file, "k=2\n", 0o600 }});
    defer post.deinit();
    var plan = try classify(allocator, pre, post);
    defer plan.deinit();
    var good = try snapshotFrom(allocator, &.{.{ "key.json", .file, "k=2\n", 0o600 }});
    defer good.deinit();
    try std.testing.expectEqual(@as(?Violation, null), judgeMetadata(plan, good));
    var widened = try snapshotFrom(allocator, &.{.{ "key.json", .file, "k=2\n", 0o777 }});
    defer widened.deinit();
    try std.testing.expectEqualStrings("key.json", judgeMetadata(plan, widened).?.mode);
    // Content and kind are still clean, so the added checker is the only judge
    // that sees this violation.
    try std.testing.expectEqual(@as(?Violation, null), judgeL0(plan, widened));
    try std.testing.expectEqual(@as(?Violation, null), judgeL1(plan, pre, post, widened));
}

test "scratchMatches covers a path and its subtree, never a sibling prefix" {
    const declared = [_][]const u8{ "COMMIT_EDITMSG", ".hg/wcache" };
    try std.testing.expect(scratchMatches(&declared, "COMMIT_EDITMSG"));
    try std.testing.expect(scratchMatches(&declared, ".hg/wcache/checkisexec"));
    try std.testing.expect(!scratchMatches(&declared, ".hg/wcachex"));
    try std.testing.expect(!scratchMatches(&declared, ".hg"));
}
