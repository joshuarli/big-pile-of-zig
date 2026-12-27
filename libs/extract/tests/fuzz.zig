//! Archives extracted into a directory, and the name rules against plain
//! models of them, on Zig's coverage-guided fuzzer. `zig build fuzz` runs
//! each target once over its seeds.

const std = @import("std");
const archive = @import("archive");
const extract = @import("extract");
const Io = std.Io;
const Smith = std.testing.Smith;
const gpa = std.testing.allocator;
const io = std.testing.io;

/// A name of a few short parts, some of which lead out of a directory.
fn path(arena: std.mem.Allocator, smith: *Smith) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    const parts = [_][]const u8{ "a", "b", "c", "..", ".", "" };
    for (0..smith.valueRangeAtMost(u8, 1, 4)) |index| {
        if (index > 0) try out.append(arena, '/');
        try out.appendSlice(arena, parts[smith.index(parts.len)]);
    }
    return out.items;
}

fn names(_: void, smith: *Smith) !void {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const name = try path(arena, smith);
    var kept: std.ArrayList([]const u8) = .empty;
    var safe = name.len > 0 and name[0] != '/';
    var parts = std.mem.splitScalar(u8, name, '/');
    while (parts.next()) |part| {
        if (std.mem.eql(u8, part, "..")) safe = false;
        if (part.len > 0 and part[0] != '.') try kept.append(arena, part);
    }
    const components = extract.policy.normalize(gpa, name) catch |err| {
        try std.testing.expectEqual(error.UnsafeEntry, err);
        return std.testing.expect(!safe);
    };
    defer gpa.free(components);
    try std.testing.expect(safe);
    try std.testing.expectEqualDeep(@as([]const []const u8, kept.items), components);

    // A member selects itself and what is below it.
    const member = try path(arena, smith);
    if (extract.policy.normalize(arena, member)) |prefix| {
        const below = prefix.len <= components.len and for (prefix, components[0..@min(prefix.len, components.len)]) |a, b| {
            if (!std.mem.eql(u8, a, b)) break false;
        } else true;
        try std.testing.expectEqual(below, extract.policy.selected(.{ .members = &.{member} }, components));
    } else |_| {}
}

const Tree = struct {
    arena: std.mem.Allocator,
    links: std.array_hash_map.String([]const u8) = .empty,

    fn read(tree: *Tree, dir: Io.Dir) !void {
        var walker = try dir.walk(gpa);
        defer walker.deinit();
        while (try walker.next(io)) |entry| switch (entry.kind) {
            .directory, .file => {},
            .sym_link => {
                var buffer: [256]u8 = undefined;
                const len = try entry.dir.readLink(io, entry.basename, &buffer);
                try tree.links.put(tree.arena, try tree.arena.dupe(u8, entry.path), try tree.arena.dupe(u8, buffer[0..len]));
            },
            else => return error.UnexpectedKind,
        };
    }

    /// Whether following `target` from the directory `from` leads out of the
    /// tree, with every link on the way followed too.
    fn leaves(tree: *Tree, from: []const u8, target: []const u8, budget: *u32) !?[]const u8 {
        var at = from;
        if (std.mem.startsWith(u8, target, "/")) return error.Left;
        var parts = std.mem.tokenizeScalar(u8, target, '/');
        while (parts.next()) |part| {
            if (budget.* == 0) return null;
            budget.* -= 1;
            if (std.mem.eql(u8, part, ".")) continue;
            if (std.mem.eql(u8, part, "..")) {
                if (at.len == 0) return error.Left;
                at = std.fs.path.dirname(at) orelse "";
                continue;
            }
            const next = if (at.len == 0) part else try std.fmt.allocPrint(tree.arena, "{s}/{s}", .{ at, part });
            at = if (tree.links.get(next)) |link|
                (try tree.leaves(at, link, budget)) orelse return null
            else
                next;
        }
        return at;
    }
};

/// An archive of a few members with names from a small set.
fn tarOf(arena: std.mem.Allocator, smith: *Smith) ![]const u8 {
    var tar: Io.Writer.Allocating = .init(arena);
    var writer: archive.tar.Writer = .init(&tar.writer, &.{}, .{ .blocking_factor = 1 });
    for (0..smith.valueRangeAtMost(u8, 0, 5)) |_| {
        const kinds = [_]archive.Entry.Kind{ .file, .directory, .symlink, .symlink, .hardlink };
        const kind = kinds[smith.index(kinds.len)];
        try writer.add(.{ .entry = .{
            .kind = kind,
            .name = try path(arena, smith),
            .link = if (kind == .symlink or kind == .hardlink) try path(arena, smith) else "",
        } }, if (kind == .file) "text" else "");
    }
    try writer.finish();
    return tar.written();
}

/// The inode, kind and path of everything in dir, in one order.
fn listing(arena: std.mem.Allocator, dir: Io.Dir) ![]const []const u8 {
    var lines: std.ArrayList([]const u8) = .empty;
    var walker = try dir.walk(arena);
    defer walker.deinit();
    while (try walker.next(io)) |entry| {
        const info = try entry.dir.statFile(io, entry.basename, .{ .follow_symlinks = false });
        try lines.append(arena, try std.fmt.allocPrint(arena, "{s} {t} {d}", .{ entry.path, info.kind, info.inode }));
    }
    std.mem.sort([]const u8, lines.items, {}, struct {
        fn lessThan(_: void, left: []const u8, right: []const u8) bool {
            return std.mem.lessThan(u8, left, right);
        }
    }.lessThan);
    return lines.items;
}

/// Two archives into the same directory: each gets there whole or changes
/// nothing, and no link leads out of what they make together.
fn extraction(_: void, smith: *Smith) !void {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    for (0..2) |_| {
        const before = try listing(arena, tmp.dir);
        var budget: extract.budget.Budget = .init(.{ .entries = 4 }, null);
        const report = extract.extract(io, gpa, .{
            .root = .{ .fd = tmp.dir.handle },
            .destination = "out",
            .archive = try tarOf(arena, smith),
            .policy = .{ .collision = smith.value(extract.policy.Collision), .strip_components = smith.valueRangeAtMost(u8, 0, 1) },
            .budget = &budget,
        }) catch {
            try std.testing.expectEqualDeep(before, try listing(arena, tmp.dir));
            continue;
        };
        try std.testing.expect(report.entries <= 4);
        try std.testing.expectEqual(report.files * "text".len, report.bytes);
        var out = try tmp.dir.openDir(io, "out", .{ .iterate = true });
        defer out.close(io);
        for (try listing(arena, out)) |line| try std.testing.expect(line[0] != '.');
        var tree: Tree = .{ .arena = arena };
        try tree.read(out);
        for (tree.links.keys(), tree.links.values()) |link, target| {
            var steps: u32 = 64;
            _ = tree.leaves(std.fs.path.dirname(link) orelse "", target, &steps) catch |err| {
                std.debug.print("{s} -> {s}\n", .{ link, target });
                return err;
            };
        }
    }
}

test "a name keeps its parts or is refused" {
    try std.testing.fuzz({}, names, .{});
}

test "two archives in one directory get there whole and no link leads out" {
    try std.testing.fuzz({}, extraction, .{});
}
