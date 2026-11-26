//! Replay the recorded archive extraction cases against libs/extract.
//!
//! Cases live at tests/xsh-contract/extract and were recorded by
//! scripts/xsh-oracle.sh against XSH 88c37ad. Each case names its origin in
//! case.zon. The Zig implementation must produce the recorded stdout and
//! effect bytes, and the same observable filesystem state.
const std = @import("std");
const extract = @import("extract");
const contract = @import("contract");
const rootfs = @import("rootfs");
const testing = std.testing;
const Io = std.Io;

const case_names = [_][]const u8{
    "bad-gzip-checksum",
    "collision-refuse-replace",
    "corrupt-tar-trailer",
    "entry-budget",
    "hardlink-strip",
    "link-policy",
    "output-budget",
    "tar-gzip-extract",
    "unsafe-names",
};

const Observed = struct {
    stdout: []const u8,
    effect: []const u8,
};

const Fixture = struct {
    tmp: std.testing.TmpDir,
    root: rootfs.Root,

    fn deinit(f: *Fixture) void {
        f.root.close();
        f.tmp.cleanup();
    }
};

fn fixture(alloc: std.mem.Allocator) !Fixture {
    var tmp = std.testing.tmpDir(.{});
    const relative = try std.fs.path.join(alloc, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer alloc.free(relative);
    const resolved = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, relative, alloc);
    defer alloc.free(resolved);
    return .{ .tmp = tmp, .root = try rootfs.Root.open(resolved) };
}

fn readFixture(alloc: std.mem.Allocator, io: Io, name: []const u8, file: []const u8) ![]u8 {
    const path = try std.fmt.allocPrint(alloc, "tests/xsh-contract/extract/{s}/inputs/{s}", .{ name, file });
    defer alloc.free(path);
    return std.Io.Dir.cwd().readFileAlloc(io, path, alloc, .limited(16 * 1024 * 1024));
}

fn observed(alloc: std.mem.Allocator, text: []const u8) !Observed {
    return .{ .stdout = try std.fmt.allocPrint(alloc, "{s}\n", .{text}), .effect = try alloc.dupe(u8, text) };
}

fn outcomeOf(result: anytype, wanted: anyerror, matched: []const u8) []const u8 {
    _ = result catch |err| return if (err == wanted) matched else "other-error";
    return "accepted";
}

fn trimmed(input: []const u8) []const u8 {
    return std.mem.trim(u8, input, " \t\r\n");
}

fn readTrimmed(alloc: std.mem.Allocator, io: Io, root: rootfs.Root, path: []const u8) ![]u8 {
    const bytes = try root.readAlloc(io, alloc, path, 4096);
    defer alloc.free(bytes);
    return alloc.dupe(u8, trimmed(bytes));
}

fn stagedCount(alloc: std.mem.Allocator, io: Io, h: *Fixture) !usize {
    _ = alloc;
    var dir: Io.Dir = .{ .handle = h.root.fd };
    var iterator = dir.iterate();
    var count: usize = 0;
    while (try iterator.next(io)) |entry| {
        if (std.mem.startsWith(u8, entry.name, ".xsh-extract-")) count += 1;
    }
    return count;
}

fn replay(alloc: std.mem.Allocator, io: Io, h: *Fixture, name: []const u8) !Observed {
    var budget = extract.budget.Budget.init(.{}, null);
    if (std.mem.eql(u8, name, "tar-gzip-extract")) {
        const bytes = try readFixture(alloc, io, name, "pkg.tar.gz");
        defer alloc.free(bytes);
        _ = try extract.extract(io, alloc, .{
            .root = h.root,
            .destination = "dest",
            .archive = bytes,
            .compression = .gzip,
            .budget = &budget,
        });
        const first = try readTrimmed(alloc, io, h.root, "dest/dir/a.txt");
        defer alloc.free(first);
        const other = try readTrimmed(alloc, io, h.root, "dest/dir/other.txt");
        defer alloc.free(other);
        var link_buffer: [1024]u8 = undefined;
        const target = try h.root.readLink(io, "dest/link", &link_buffer);
        const stat = try h.root.stat(io, "dest/dir/a.txt");
        const mode = stat.permissions.toMode() % 512;
        const staged = try stagedCount(alloc, io, h);
        return observed(alloc, try std.fmt.allocPrint(alloc, "{s}|{s}|{s}|{d}|{d}", .{ first, other, target, mode, staged }));
    }

    if (std.mem.eql(u8, name, "corrupt-tar-trailer") or
        std.mem.eql(u8, name, "bad-gzip-checksum"))
    {
        const file = if (std.mem.eql(u8, name, "corrupt-tar-trailer")) "no-trailer.tar" else "bad.tar.gz";
        const bytes = try readFixture(alloc, io, name, file);
        defer alloc.free(bytes);
        const compression: extract.Compression = if (std.mem.eql(u8, name, "bad-gzip-checksum")) .gzip else .plain;
        const wanted: anyerror = if (std.mem.eql(u8, name, "bad-gzip-checksum")) error.Corrupt else error.Truncated;
        const matched = if (std.mem.eql(u8, name, "bad-gzip-checksum")) "corrupt" else "truncated";
        const outcome = outcomeOf(extract.extract(io, alloc, .{
            .root = h.root,
            .destination = "dest",
            .archive = bytes,
            .compression = compression,
            .budget = &budget,
        }), wanted, matched);
        const exists = h.root.exists(io, "dest");
        return observed(alloc, try std.fmt.allocPrint(alloc, "{s}|{}", .{ outcome, exists }));
    }

    if (std.mem.eql(u8, name, "unsafe-names")) {
        var text: std.ArrayList(u8) = .empty;
        for ([_][]const u8{ "parent", "absolute", "symlink" }) |member_name| {
            const file = try std.fmt.allocPrint(alloc, "{s}.tar", .{member_name});
            defer alloc.free(file);
            const bytes = try readFixture(alloc, io, name, file);
            defer alloc.free(bytes);
            const destination = try std.fmt.allocPrint(alloc, "{s}", .{member_name});
            defer alloc.free(destination);
            const outcome = outcomeOf(extract.extract(io, alloc, .{
                .root = h.root,
                .destination = destination,
                .archive = bytes,
                .budget = &budget,
            }), error.UnsafeEntry, "unsafe");
            const piece = try std.fmt.allocPrint(alloc, "{s}:{s}|", .{ member_name, outcome });
            defer alloc.free(piece);
            try text.appendSlice(alloc, piece);
        }
        const escaped = h.root.exists(io, "evil");
        const tail = try std.fmt.allocPrint(alloc, "{}", .{escaped});
        defer alloc.free(tail);
        try text.appendSlice(alloc, tail);
        return observed(alloc, try text.toOwnedSlice(alloc));
    }

    if (std.mem.eql(u8, name, "entry-budget") or std.mem.eql(u8, name, "output-budget")) {
        const bytes = try readFixture(alloc, io, name, "many.tar");
        defer alloc.free(bytes);
        if (std.mem.eql(u8, name, "entry-budget")) {
            budget.limits.entries = 3;
        } else {
            budget.limits.total_output = 10;
        }
        const outcome = outcomeOf(extract.extract(io, alloc, .{
            .root = h.root,
            .destination = "dest",
            .archive = bytes,
            .budget = &budget,
        }), error.LimitExceeded, "limit");
        const exists = h.root.exists(io, "dest");
        return observed(alloc, try std.fmt.allocPrint(alloc, "{s}|{}", .{ outcome, exists }));
    }

    if (std.mem.eql(u8, name, "link-policy")) {
        const bytes = try readFixture(alloc, io, name, "policy.tar");
        defer alloc.free(bytes);
        const default_outcome = outcomeOf(extract.extract(io, alloc, .{
            .root = h.root,
            .destination = "default",
            .archive = bytes,
            .budget = &budget,
        }), error.UnsafeEntry, "unsafe");
        const refused = outcomeOf(extract.extract(io, alloc, .{
            .root = h.root,
            .destination = "refused",
            .archive = bytes,
            .policy = .{ .links = .refuse },
            .budget = &budget,
        }), error.UnsafeEntry, "unsafe");
        _ = try extract.extract(io, alloc, .{
            .root = h.root,
            .destination = "verbatim",
            .archive = bytes,
            .policy = .{ .links = .verbatim },
            .budget = &budget,
        });
        var buffer: [1024]u8 = undefined;
        const up = try alloc.dupe(u8, try h.root.readLink(io, "verbatim/dir/up", &buffer));
        defer alloc.free(up);
        const absolute = try alloc.dupe(u8, try h.root.readLink(io, "verbatim/dir/absolute", &buffer));
        defer alloc.free(absolute);
        return observed(alloc, try std.fmt.allocPrint(alloc, "{s}|{s}|{s}|{s}", .{ default_outcome, refused, up, absolute }));
    }

    if (std.mem.eql(u8, name, "hardlink-strip")) {
        const bytes = try readFixture(alloc, io, name, "hardlink.tar");
        defer alloc.free(bytes);
        _ = try extract.extract(io, alloc, .{
            .root = h.root,
            .destination = "dest",
            .archive = bytes,
            .policy = .{ .strip_components = 1 },
            .budget = &budget,
        });
        const first = try readTrimmed(alloc, io, h.root, "dest/source.txt");
        defer alloc.free(first);
        const second = try readTrimmed(alloc, io, h.root, "dest/copy.txt");
        defer alloc.free(second);
        const source = try rootfs.transfer.observeEntry(h.root, io, "dest/source.txt");
        const copy = try rootfs.transfer.observeEntry(h.root, io, "dest/copy.txt");
        const same = source.identity.inode == copy.identity.inode;
        return observed(alloc, try std.fmt.allocPrint(alloc, "{s}|{s}|{}", .{ first, second, same }));
    }

    if (std.mem.eql(u8, name, "collision-refuse-replace")) {
        const bytes = try readFixture(alloc, io, name, "pkg.tar");
        defer alloc.free(bytes);
        try h.root.mkdir(io, "dest/dir", true, 0o755);
        try h.root.write(io, "dest/dir/a.txt", "stale", 0o600);
        const first = outcomeOf(extract.extract(io, alloc, .{
            .root = h.root,
            .destination = "dest",
            .archive = bytes,
            .budget = &budget,
        }), error.Collision, "collision");
        const stale = try readTrimmed(alloc, io, h.root, "dest/dir/a.txt");
        defer alloc.free(stale);
        _ = try extract.extract(io, alloc, .{
            .root = h.root,
            .destination = "dest",
            .archive = bytes,
            .policy = .{ .collision = .replace },
            .budget = &budget,
        });
        const fresh = try readTrimmed(alloc, io, h.root, "dest/dir/a.txt");
        defer alloc.free(fresh);
        return observed(alloc, try std.fmt.allocPrint(alloc, "{s}|{s}|{s}", .{ first, stale, fresh }));
    }

    return error.UnknownExtractCase;
}

test "recorded extract cases replay against the staged implementation" {
    const alloc = testing.allocator;
    const io = testing.io;
    var replayed: usize = 0;
    for (case_names) |name| {
        var arena = std.heap.ArenaAllocator.init(alloc);
        defer arena.deinit();
        const case_alloc = arena.allocator();
        var h = try fixture(case_alloc);
        defer h.deinit();
        const case = try contract.load(case_alloc, io, ".", "extract", name);
        try testing.expect(case.spec.origin.len != 0);
        try testing.expectEqualStrings(case.spec.origin, case.expected.origin);
        try testing.expectEqual(@as(i32, 0), case.expected.status);
        try testing.expectEqual(@as(usize, 0), case.expected.stderr_hex.len);
        try testing.expectEqual(@as(usize, 1), case.expected.effects.len);

        const got = try replay(case_alloc, io, &h, name);
        try testing.expectEqualStrings(case.observation.stdout, got.stdout);
        try testing.expectEqualStrings(case.observation.effects[0].content, got.effect);
        std.debug.print("xsh-contract: case extract/{s} pass\n", .{name});
        replayed += 1;
    }
    try testing.expectEqual(case_names.len, replayed);
}
