//! Links that lead through other links, and extraction into a directory that
//! exists: all of an archive gets there or none of it.
const std = @import("std");
const archive = @import("archive");
const extract = @import("extract");
const rootfs = @import("rootfs");
const shakedown = @import("shakedown");
const zio = @import("zio");
const testing = std.testing;
const Io = std.Io;
const Policy = extract.policy.Policy;

const Member = struct { []const u8, archive.Entry.Kind, []const u8 };

/// A TAR of members, each with its link target or its text.
fn tarOf(gpa: std.mem.Allocator, members: []const Member) ![]u8 {
    var out: Io.Writer.Allocating = .init(gpa);
    errdefer out.deinit();
    var writer: archive.tar.Writer = .init(&out.writer, &.{}, .{ .blocking_factor = 1 });
    for (members) |member| {
        const name, const kind, const text = member;
        const body = if (kind == .file) text else "";
        try writer.add(.{ .entry = .{ .kind = kind, .name = name, .size = body.len, .link = if (kind == .file) "" else text } }, body);
    }
    try writer.finish();
    return out.toOwnedSlice();
}

fn run(io: Io, gpa: std.mem.Allocator, dir: Io.Dir, bytes: []const u8, policy: Policy, budget: *extract.budget.Budget) !extract.Report {
    return extract.extract(io, gpa, .{ .root = .{ .fd = dir.handle }, .destination = "out", .archive = bytes, .policy = policy, .budget = budget });
}

/// Extracts members into `out` below dir.
fn unpack(dir: Io.Dir, policy: Policy, members: []const Member) !void {
    const bytes = try tarOf(testing.allocator, members);
    defer testing.allocator.free(bytes);
    var budget: extract.budget.Budget = .init(.{}, null);
    _ = try run(testing.io, testing.allocator, dir, bytes, policy, &budget);
}

/// Every path in `out`, sorted, with a directory's `/`, a link's target or a
/// file's text.
fn treeOf(dir: Io.Dir) ![]u8 {
    const gpa = testing.allocator;
    const io = testing.io;
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var out = try dir.openDir(io, "out", .{ .iterate = true });
    defer out.close(io);
    var walker = try out.walk(gpa);
    defer walker.deinit();
    var lines: std.ArrayList([]const u8) = .empty;
    while (try walker.next(io)) |entry| {
        var target: [256]u8 = undefined;
        try lines.append(arena, switch (entry.kind) {
            .directory => try std.fmt.allocPrint(arena, "{s}/\n", .{entry.path}),
            .sym_link => try std.fmt.allocPrint(arena, "{s}->{s}\n", .{ entry.path, target[0..try out.readLink(io, entry.path, &target)] }),
            else => try std.fmt.allocPrint(arena, "{s}={s}\n", .{ entry.path, try out.readFileAlloc(io, entry.path, arena, .limited(1 << 16)) }),
        });
    }
    std.mem.sort([]const u8, lines.items, {}, struct {
        fn lessThan(_: void, left: []const u8, right: []const u8) bool {
            return std.mem.lessThan(u8, left, right);
        }
    }.lessThan);
    return std.mem.concat(gpa, u8, lines.items);
}

fn expectTree(dir: Io.Dir, expected: []const u8) !void {
    const found = try treeOf(dir);
    defer testing.allocator.free(found);
    try testing.expectEqualStrings(expected, found);
}

const replace: Policy = .{ .collision = .replace };

test "a link target is followed through the other links" {
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    for ([_][]const Member{
        &.{ .{ "s", .symlink, "." }, .{ "t", .symlink, "s/.." } },
        &.{ .{ "t", .symlink, "s/../outside" }, .{ "s", .symlink, "." } },
        &.{ .{ "d/up", .symlink, ".." }, .{ "t", .symlink, "d/up/.." } },
        // Another archive could put the link s there later.
        &.{.{ "t", .symlink, "s/.." }},
        &.{ .{ "t", .symlink, "s/.." }, .{ "s", .file, "1" } },
    }) |members| {
        try testing.expectError(error.UnsafeEntry, unpack(tmp.dir, .{}, members));
        var left = tmp.dir.iterate();
        try testing.expectEqual(null, try left.next(testing.io));
    }
    try unpack(tmp.dir, .{}, &.{
        .{ "d/up", .symlink, ".." },          .{ "d/file", .symlink, "up/d/data" }, .{ "d/data", .file, "1" },
        .{ "dangling", .symlink, "no/such" }, .{ "loop-a", .symlink, "loop-b" },    .{ "loop-b", .symlink, "loop-a" },
    });
    try expectTree(tmp.dir, "d/\nd/data=1\nd/file->up/d/data\nd/up->..\ndangling->no/such\nloop-a->loop-b\nloop-b->loop-a\n");
}

/// Counts the most memory in use at one time.
const Peak = struct {
    child: std.mem.Allocator,
    now: usize = 0,
    most: usize = 0,

    fn allocator(self: *Peak) std.mem.Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = std.mem.Allocator.noResize, .remap = std.mem.Allocator.noRemap, .free = free } };
    }

    fn alloc(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ra: usize) ?[*]u8 {
        const self: *Peak = @ptrCast(@alignCast(ctx));
        const memory = self.child.rawAlloc(len, alignment, ra) orelse return null;
        self.now += len;
        self.most = @max(self.most, self.now);
        return memory;
    }

    fn free(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ra: usize) void {
        const self: *Peak = @ptrCast(@alignCast(ctx));
        self.now -= memory.len;
        self.child.rawFree(memory, alignment, ra);
    }
};

test "many long links take little memory" {
    const gpa = testing.allocator;
    // Names that are not there, and names that all are.
    const missing: [2000][2]u8 = @splat("n/".*);
    const present: [800][5]u8 = @splat("d/../".*);
    for ([_][]const u8{ std.mem.sliceAsBytes(&missing), std.mem.sliceAsBytes(&present) }) |target| {
        var tmp = testing.tmpDir(.{});
        defer tmp.cleanup();
        var members: [101]Member = undefined;
        members[0] = .{ "d", .directory, "" };
        var names: [100][8]u8 = undefined;
        for (&names, members[1..], 0..) |*name, *member, index| {
            member.* = .{ try std.fmt.bufPrint(name, "l{d}", .{index}), .symlink, target };
        }
        const bytes = try tarOf(gpa, &members);
        defer gpa.free(bytes);
        var peak: Peak = .{ .child = gpa };
        var budget: extract.budget.Budget = .init(.{}, null);
        _ = try run(testing.io, peak.allocator(), tmp.dir, bytes, .{}, &budget);
        // The archive holds 400,000 bytes of targets.
        errdefer std.debug.print("{d} bytes\n", .{peak.most});
        try testing.expect(peak.most < 3 << 20);
        // One link's needs are part of the workspace budget.
        budget = .init(.{ .workspace_bytes = extract.fixed_workspace + 32 * 1024 }, null);
        try testing.expectError(error.LimitExceeded, extract.extract(testing.io, gpa, .{ .root = .{ .fd = tmp.dir.handle }, .destination = "other", .archive = bytes, .budget = &budget }));
    }
}

test "links in the destination are followed too, and nothing is written through them" {
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "outside");
    try tmp.dir.createDirPath(io, "out");
    try tmp.dir.symLink(io, "../outside", "out/away", .{});
    try tmp.dir.symLink(io, ".", "out/here", .{});
    for ([_]Policy{ .{}, replace }) |policy| {
        try testing.expectError(error.UnsafeEntry, unpack(tmp.dir, policy, &.{ .{ "new", .file, "1" }, .{ "t", .symlink, "away/secret" } }));
        try testing.expectError(error.UnsafeEntry, unpack(tmp.dir, policy, &.{ .{ "new", .file, "1" }, .{ "t", .symlink, "here/../outside" } }));
        try expectTree(tmp.dir, "away->../outside\nhere->.\n");
    }
    // A directory of the archive collides with a link, or takes its place.
    try testing.expectError(error.Collision, unpack(tmp.dir, .{}, &.{.{ "away/data", .file, "1" }}));
    try unpack(tmp.dir, replace, &.{ .{ "away/data", .file, "1" }, .{ "t", .symlink, "away/data" } });
    try expectTree(tmp.dir, "away/\naway/data=1\nhere->.\nt->away/data\n");
    try testing.expectError(error.FileNotFound, tmp.dir.statFile(io, "outside/data", .{}));
}

test "the links that stay are checked when an archive replaces one" {
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const plain: Policy = .{ .collision = .replace, .links = .refuse };
    const first = [_]Member{ .{ "sub/deep", .directory, "" }, .{ "x", .symlink, "sub/deep" }, .{ "y", .symlink, "x/.." }, .{ "t", .symlink, "y/.." } };
    const before = "sub/\nsub/deep/\nt->y/..\nx->sub/deep\ny->x/..\n";
    try unpack(tmp.dir, .{}, &first);
    for ([_]struct { Member, Policy }{
        .{ .{ "x", .symlink, "sub" }, replace },
        .{ .{ "x", .directory, "" }, replace },
        .{ .{ "x", .directory, "" }, plain },
        .{ .{ "x", .file, "1" }, plain },
        .{ .{ "x/below", .file, "1" }, plain },
    }) |case| {
        try testing.expectError(error.UnsafeEntry, unpack(tmp.dir, case[1], &.{ .{ "new", .file, "1" }, case[0] }));
        try expectTree(tmp.dir, before);
    }
    // One that led outside before is not this archive's doing.
    try tmp.dir.symLink(io, "../outside", "out/away", .{});
    try tmp.dir.symLink(io, "away/data", "out/far", .{});
    try unpack(tmp.dir, replace, &.{ .{ "v2", .directory, "" }, .{ "x", .symlink, "sub/deep" }, .{ "t", .symlink, "v2" }, .{ "y", .symlink, "v2" } });
    try expectTree(tmp.dir, "away->../outside\nfar->away/data\nsub/\nsub/deep/\nt->v2\nv2/\nx->sub/deep\ny->v2\n");
}

test "no link exists before all of them are checked, and no member uses one" {
    const io = testing.io;
    const gpa = testing.allocator;
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const Watch = struct {
        dir: Io.Dir,
        polls: usize = 0,
        links: usize = 0,

        fn hook(budget: *extract.budget.Budget) void {
            const self: *@This() = @ptrCast(@alignCast(budget.hook_context.?));
            self.polls += 1;
            var walker = self.dir.walk(gpa) catch @panic("no walk");
            defer walker.deinit();
            while (walker.next(testing.io) catch @panic("no entry")) |entry| self.links += @intFromBool(entry.kind == .sym_link);
        }
    };
    const bytes = try tarOf(gpa, &.{ .{ "a", .symlink, "." }, .{ "b", .symlink, "a/.." }, .{ "data", .file, "1" }, .{ "more", .file, "1" } });
    defer gpa.free(bytes);
    var watch: Watch = .{ .dir = tmp.dir };
    var budget: extract.budget.Budget = .init(.{}, null);
    budget.hook = Watch.hook;
    budget.hook_context = &watch;
    try testing.expectError(error.UnsafeEntry, run(io, gpa, tmp.dir, bytes, .{}, &budget));
    try testing.expect(watch.polls > 8);
    try testing.expectEqual(@as(usize, 0), watch.links);

    for ([_]Policy{ .{}, replace }) |policy| {
        try testing.expectError(error.UnsafeEntry, unpack(tmp.dir, policy, &.{ .{ "sub", .directory, "" }, .{ "a", .symlink, "sub" }, .{ "a/data", .file, "1" } }));
        try testing.expectError(error.UnsafeEntry, unpack(tmp.dir, policy, &.{ .{ "data", .file, "1" }, .{ "a", .symlink, "data" }, .{ "b", .hardlink, "a" } }));
        // A directory never gives way to a file or a link.
        try testing.expectError(error.Collision, unpack(tmp.dir, policy, &.{ .{ "a/data", .file, "1" }, .{ "a", .file, "1" } }));
        try testing.expectError(error.Collision, unpack(tmp.dir, policy, &.{ .{ "a", .directory, "" }, .{ "a", .symlink, "b" } }));
    }
    try testing.expectError(error.Collision, unpack(tmp.dir, .{}, &.{ .{ "a", .symlink, "b" }, .{ "a", .directory, "" } }));
    try unpack(tmp.dir, replace, &.{
        .{ "a", .symlink, "x" }, .{ "a", .directory, "" }, .{ "a/data", .file, "1" }, .{ "b", .symlink, "x" },
        .{ "b", .file, "2" },    .{ "c", .file, "3" },     .{ "c", .symlink, "b" },
    });
    try expectTree(tmp.dir, "a/\na/data=1\nb=2\nc->b\n");
}

test "a directory gets its mode after its members" {
    const io = testing.io;
    const gpa = testing.allocator;
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const paths = [_][]const u8{ "closed", "closed/in", "closed/in/ro" };
    const modes = [_]u32{ 0, 0o200, 0o555 };
    var out: Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    var writer: archive.tar.Writer = .init(&out.writer, &.{}, .{ .blocking_factor = 1 });
    for (paths, modes) |path, mode| try writer.add(.{ .entry = .{ .kind = .directory, .name = path, .mode = mode } }, "");
    try writer.add(.{ .entry = .{ .kind = .file, .name = "closed/in/ro/file", .size = 1 } }, "1");
    try writer.add(.{ .entry = .{ .kind = .symlink, .name = "closed/link", .link = "in/ro/file" } }, "");
    try writer.finish();

    // Stopped wherever it can be, it leaves nothing.
    var checks: usize = 0;
    while (true) : (checks += 1) {
        const Stop = struct {
            left: usize,
            cancellation: rootfs.transfer.Cancellation = .{},

            fn hook(budget: *extract.budget.Budget) void {
                const self: *@This() = @ptrCast(@alignCast(budget.hook_context.?));
                if (self.left == 0) self.cancellation.cancel() else self.left -= 1;
            }
        };
        var stop: Stop = .{ .left = checks };
        var budget: extract.budget.Budget = .init(.{}, &stop.cancellation);
        budget.hook = Stop.hook;
        budget.hook_context = &stop;
        _ = run(io, gpa, tmp.dir, out.written(), .{}, &budget) catch |err| {
            try testing.expectEqual(error.Canceled, err);
            var left = tmp.dir.iterate();
            try testing.expectEqual(null, try left.next(io));
            continue;
        };
        break;
    }
    try testing.expect(checks > 10);
    for (paths, modes) |path, mode| {
        const full = try std.fmt.allocPrint(gpa, "out/{s}", .{path});
        defer gpa.free(full);
        try testing.expectEqual(mode, (try tmp.dir.statFile(io, full, .{})).permissions.toMode() & 0o777);
        try tmp.dir.setFilePermissions(io, full, .fromMode(0o700), .{});
    }
    try expectTree(tmp.dir, "closed/\nclosed/in/\nclosed/in/ro/\nclosed/in/ro/file=1\nclosed/link->in/ro/file\n");
}

/// What a destination has, and an archive that replaces files and links in it
/// and adds to it.
const before_members = [_]Member{
    .{ "sub", .directory, "" }, .{ "x", .symlink, "sub" },    .{ "t", .symlink, "x/.." },   .{ "u", .symlink, "x/.." },
    .{ "data", .file, "1" },    .{ "both/file", .file, "1" }, .{ "both/kept", .file, "1" }, .{ "was-link", .symlink, "both" },
};
const after_members = [_]Member{
    .{ "t", .symlink, "sub" },    .{ "x", .symlink, "." },          .{ "u", .symlink, "sub" },        .{ "data", .file, "2" },
    .{ "both/file", .file, "2" }, .{ "both/new/deep", .file, "2" }, .{ "was-link/file", .file, "2" }, .{ "new", .file, "2" },
};
const before_tree = "both/\nboth/file=1\nboth/kept=1\ndata=1\nsub/\nt->x/..\nu->x/..\nwas-link->both\nx->sub\n";
const after_tree = "both/\nboth/file=2\nboth/kept=1\nboth/new/\nboth/new/deep=2\ndata=2\nnew=2\nsub/\nt->sub\nu->sub\nwas-link/\nwas-link/file=2\nx->.\n";

test "an extraction that is canceled while it publishes changes nothing" {
    const gpa = testing.allocator;
    const Stop = struct {
        dir: Io.Dir,
        at: usize,
        polls: usize = 0,
        partly: bool = false,
        cancellation: rootfs.transfer.Cancellation = .{},

        fn hook(budget: *extract.budget.Budget) void {
            const self: *@This() = @ptrCast(@alignCast(budget.hook_context.?));
            defer self.polls += 1;
            if (self.polls != self.at) return;
            const now = treeOf(self.dir) catch @panic("no tree");
            defer gpa.free(now);
            // The stage's own names come first, because they start with a dot.
            self.partly = !std.mem.endsWith(u8, now, before_tree);
            self.cancellation.cancel();
        }
    };
    const bytes = try tarOf(gpa, &after_members);
    defer gpa.free(bytes);
    var midway: usize = 0;
    for (0..1000) |at| {
        errdefer std.debug.print("stop {d}\n", .{at});
        var tmp = testing.tmpDir(.{});
        defer tmp.cleanup();
        try unpack(tmp.dir, .{}, &before_members);
        var stop: Stop = .{ .dir = tmp.dir, .at = at };
        var budget: extract.budget.Budget = .init(.{}, &stop.cancellation);
        budget.hook = Stop.hook;
        budget.hook_context = &stop;
        if (run(testing.io, gpa, tmp.dir, bytes, replace, &budget)) |_| {
            try expectTree(tmp.dir, after_tree);
            break;
        } else |err| try testing.expectEqual(error.Canceled, err);
        try expectTree(tmp.dir, before_tree);
        midway += @intFromBool(stop.partly);
    } else return error.NeverFinished;
    // The first change comes after one check, or after two in a directory.
    try testing.expect(midway >= after_members.len - 1);
}

test "a file over a directory is refused before anything is published" {
    const io = testing.io;
    const gpa = testing.allocator;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try unpack(tmp.dir, .{}, &before_members);
    const Watch = struct {
        dir: Io.Dir,
        changes: usize = 0,

        fn hook(budget: *extract.budget.Budget) void {
            const self: *@This() = @ptrCast(@alignCast(budget.hook_context.?));
            const now = treeOf(self.dir) catch @panic("no tree");
            defer gpa.free(now);
            self.changes += @intFromBool(!std.mem.endsWith(u8, now, before_tree));
        }
    };
    // Whichever of the two the merge would take first.
    for ([_][]const Member{
        &.{ .{ "data", .file, "2" }, .{ "sub", .file, "2" }, .{ "new", .file, "2" } },
        &.{ .{ "both/file", .file, "2" }, .{ "new", .file, "2" }, .{ "both/more", .file, "2" }, .{ "sub", .symlink, "new" } },
    }) |members| {
        const bytes = try tarOf(gpa, members);
        defer gpa.free(bytes);
        var watch: Watch = .{ .dir = tmp.dir };
        var budget: extract.budget.Budget = .init(.{}, null);
        budget.hook = Watch.hook;
        budget.hook_context = &watch;
        try testing.expectError(error.Collision, run(io, gpa, tmp.dir, bytes, replace, &budget));
        try testing.expectEqual(@as(usize, 0), watch.changes);
        try expectTree(tmp.dir, before_tree);
    }
}

const Merging = struct {
    dir: Io.Dir,
    bytes: []const u8,
    alloc: std.mem.Allocator = undefined,

    pub fn setUp(m: *Merging, fio: *shakedown.FaultIo) !void {
        m.alloc = try fio.allocator(testing.allocator);
        try m.dir.deleteTree(testing.io, "out");
        try unpack(m.dir, .{}, &before_members);
    }

    pub fn run(m: *Merging, io: Io) !void {
        var budget: extract.budget.Budget = .init(.{}, null);
        _ = extractAgain(io, m, &budget) catch {};
    }

    fn extractAgain(io: Io, m: *Merging, budget: *extract.budget.Budget) !extract.Report {
        return extract.extract(io, m.alloc, .{ .root = .{ .fd = m.dir.handle }, .destination = "out", .archive = m.bytes, .policy = replace, .budget = budget });
    }

    pub fn check(m: *Merging, _: Io, result: anyerror!void, injected: ?shakedown.Injected) !void {
        try result;
        const now = try treeOf(m.dir);
        defer testing.allocator.free(now);
        // A fault while the stage or the old entries are removed can leave
        // some of them, beside a tree that is whole.
        if (std.mem.endsWith(u8, now, "\n" ++ after_tree) or std.mem.eql(u8, now, after_tree)) return;
        if (injected == null) return error.CleanRunIncomplete;
        if (!std.mem.endsWith(u8, now, "\n" ++ before_tree) and !std.mem.eql(u8, now, before_tree)) {
            std.debug.print("{s}", .{now});
            return error.PartialPublication;
        }
    }

    pub fn tearDown(m: *Merging) void {
        m.dir.deleteTree(testing.io, "out") catch {};
    }
};

fn sweepMergeAllocation(gpa: std.mem.Allocator, bytes: []const u8) !void {
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try unpack(tmp.dir, .{}, &before_members);
    var budget: extract.budget.Budget = .init(.{}, null);

    _ = run(testing.io, gpa, tmp.dir, bytes, replace, &budget) catch |err| {
        try testing.expectEqual(error.OutOfMemory, err);
        try testing.expectEqual(@as(u64, 0), budget.workspace_bytes);
        // Unlike I/O fault injection, an allocation failure must roll back
        // without leaving an aside directory or a partial destination.
        try expectTree(tmp.dir, before_tree);
        return err;
    };
    try testing.expectEqual(@as(u64, 0), budget.workspace_bytes);
    try expectTree(tmp.dir, after_tree);
}

test "every allocation failure restores the existing destination during a merge" {
    const bytes = try tarOf(testing.allocator, &after_members);
    defer testing.allocator.free(bytes);
    try testing.checkAllAllocationFailures(testing.allocator, sweepMergeAllocation, .{bytes});
}

test "a fault at every site of a merge leaves the old tree or the new one" {
    const rt = try zio.Runtime.init(testing.allocator, .{});
    defer rt.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const bytes = try tarOf(testing.allocator, &after_members);
    defer testing.allocator.free(bytes);
    var merging: Merging = .{ .dir = tmp.dir, .bytes = bytes };
    var diagnostics: shakedown.EveryFaultReport = .{};
    var report = shakedown.everyFault(testing.allocator, rt.io(), &merging, .{ .random_seed = 0xb056, .diagnostics = &diagnostics }) catch |err| {
        if (diagnostics.failure) |failure| std.debug.print("{s} at step {d}, trace:\n{s}\n", .{ @errorName(failure.err), if (failure.injected) |injected| injected.step else 0, failure.trace });
        diagnostics.deinit();
        return err;
    };
    defer report.deinit();
    try testing.expect(report.sites.len > 50);
}
