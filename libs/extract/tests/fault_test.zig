//! Budgets, cancellation and a fault at every staging and publication site.
const std = @import("std");
const zio = @import("zio");
const shakedown = @import("shakedown");
const extract = @import("extract");
const rootfs = @import("rootfs");
const testing = std.testing;
const Io = std.Io;
const Root = rootfs.Root;

const archive_fixture = "tests/xsh-contract/extract/tar-gzip-extract/inputs/pkg.tar.gz";
const many_fixture = "tests/xsh-contract/extract/entry-budget/inputs/many.tar";
const hardlink_fixture = "tests/xsh-contract/extract/hardlink-strip/inputs/hardlink.tar";
const first_content = " alpha\n";
const other_content = " other\n";

fn readFixture(alloc: std.mem.Allocator, io: Io, path: []const u8) ![]u8 {
    return std.Io.Dir.cwd().readFileAlloc(io, path, alloc, .limited(16 * 1024 * 1024));
}

const Holder = struct {
    tmp: std.testing.TmpDir,
    root: Root,
    path: []u8,

    fn deinit(h: *Holder) void {
        h.root.close();
        testing.allocator.free(h.path);
        h.tmp.cleanup();
    }
};

fn testRoot() !Holder {
    var tmp = std.testing.tmpDir(.{});
    const relative = try std.fs.path.join(testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer testing.allocator.free(relative);
    const resolved = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, relative, testing.allocator);
    defer testing.allocator.free(resolved);
    return .{ .tmp = tmp, .root = try Root.open(resolved), .path = try testing.allocator.dupe(u8, resolved) };
}

fn removeAll(io: Io, dir: Io.Dir, path: []const u8) void {
    var nested = dir.openDir(io, path, .{ .iterate = true }) catch {
        dir.deleteFile(io, path) catch {};
        return;
    };
    defer nested.close(io);
    var iterator = nested.iterate();
    while (iterator.next(io) catch null) |entry| {
        if (entry.kind == .directory) {
            removeAll(io, nested, entry.name);
        } else {
            nested.deleteFile(io, entry.name) catch {};
        }
    }
    dir.deleteDir(io, path) catch {};
}

fn cleanup(io: Io, root: Root) void {
    const dir: Io.Dir = .{ .handle = root.fd };
    removeAll(io, dir, "dest");
    var iterator = dir.iterate();
    while (iterator.next(io) catch null) |entry| {
        if (std.mem.startsWith(u8, entry.name, ".xsh-extract-")) removeAll(io, dir, entry.name);
    }
}

fn extractInto(io: Io, alloc: std.mem.Allocator, root: Root, bytes: []const u8, limits: extract.budget.Limits, cancellation: ?*const rootfs.transfer.Cancellation) !extract.Report {
    var budget = extract.budget.Budget.init(limits, cancellation);
    return extract.extract(io, alloc, .{
        .root = root,
        .destination = "dest",
        .archive = bytes,
        .compression = .gzip,
        .budget = &budget,
    });
}

const FreshArchive = enum { gzip, hardlink };

/// Fail each allocation of a fresh extraction, including the bookkeeping for
/// newly created ancestor directories. Fixture setup uses the test allocator.
fn sweepFreshAllocation(gpa: std.mem.Allocator, archive_bytes: []const u8, kind: FreshArchive) !void {
    var h = try testRoot();
    defer h.deinit();
    const io = testing.io;
    var budget: extract.budget.Budget = .init(.{}, null);
    const report = extract.extract(io, gpa, .{
        .root = h.root,
        .destination = "new/inner/dest",
        .archive = archive_bytes,
        .compression = if (kind == .gzip) .gzip else .plain,
        .policy = .{ .strip_components = if (kind == .hardlink) 1 else 0 },
        .budget = &budget,
    }) catch |err| {
        try testing.expectEqual(error.OutOfMemory, err);
        try testing.expectEqual(@as(u64, 0), budget.workspace_bytes);
        const dir: Io.Dir = .{ .handle = h.root.fd };
        var iterator = dir.iterate();
        try testing.expectEqual(null, try iterator.next(io));
        return err;
    };

    try testing.expectEqual(@as(u64, 0), budget.workspace_bytes);
    switch (kind) {
        .gzip => {
            try testing.expectEqual(@as(u64, 2), report.files);
            const first = try h.root.readAlloc(io, testing.allocator, "new/inner/dest/dir/a.txt", 4096);
            defer testing.allocator.free(first);
            const other = try h.root.readAlloc(io, testing.allocator, "new/inner/dest/dir/other.txt", 4096);
            defer testing.allocator.free(other);
            var link: [512]u8 = undefined;
            try testing.expectEqualStrings(first_content, first);
            try testing.expectEqualStrings(other_content, other);
            try testing.expectEqualStrings("dir/a.txt", try h.root.readLink(io, "new/inner/dest/link", &link));
        },
        .hardlink => {
            try testing.expectEqual(@as(u64, 1), report.files);
            for ([_][]const u8{ "new/inner/dest/source.txt", "new/inner/dest/copy.txt" }) |path| {
                const content = try h.root.readAlloc(io, testing.allocator, path, 4096);
                defer testing.allocator.free(content);
                try testing.expectEqualStrings("shared\n", content);
            }
            const source = try rootfs.transfer.observeEntry(h.root, io, "new/inner/dest/source.txt");
            const copy = try rootfs.transfer.observeEntry(h.root, io, "new/inner/dest/copy.txt");
            try testing.expectEqual(source.identity.inode, copy.identity.inode);
        },
    }
    const dir: Io.Dir = .{ .handle = h.root.fd };
    var walker = try dir.walk(testing.allocator);
    defer walker.deinit();
    while (try walker.next(io)) |entry| {
        try testing.expect(!std.mem.startsWith(u8, std.fs.path.basename(entry.path), ".xsh-extract-"));
    }
}

test "every allocation failure rolls back a fresh nested extraction" {
    const archive_bytes = try readFixture(testing.allocator, testing.io, archive_fixture);
    defer testing.allocator.free(archive_bytes);
    try testing.checkAllAllocationFailures(testing.allocator, sweepFreshAllocation, .{ archive_bytes, FreshArchive.gzip });
    const hardlink_bytes = try readFixture(testing.allocator, testing.io, hardlink_fixture);
    defer testing.allocator.free(hardlink_bytes);
    try testing.checkAllAllocationFailures(testing.allocator, sweepFreshAllocation, .{ hardlink_bytes, FreshArchive.hardlink });
}

test "entry, output, entry-output and index budgets fail closed" {
    var h = try testRoot();
    defer h.deinit();
    const plain = try readFixture(testing.allocator, testing.io, many_fixture);
    defer testing.allocator.free(plain);

    for ([_]extract.budget.Limits{
        .{ .entries = 3 },
        .{ .total_output = 10 },
        .{ .index_bytes = 1 },
        .{ .entry_output = 0 },
    }) |limits| {
        cleanup(testing.io, h.root);
        try testing.expectError(error.LimitExceeded, blk: {
            var budget = extract.budget.Budget.init(limits, null);
            break :blk extract.extract(testing.io, testing.allocator, .{
                .root = h.root,
                .destination = "dest",
                .archive = plain,
                .budget = &budget,
            });
        });
        try testing.expect(!h.root.exists(testing.io, "dest"));
        cleanup(testing.io, h.root);
    }
}

const CancelState = struct {
    countdown: usize,
    cancellation: rootfs.transfer.Cancellation = .{},

    fn hook(b: *extract.budget.Budget) void {
        const state: *CancelState = @ptrCast(@alignCast(b.hook_context.?));
        if (state.countdown == 0) return;
        state.countdown -= 1;
        if (state.countdown == 0) state.cancellation.cancel();
    }
};

test "cancellation before and during extraction publishes nothing" {
    var h = try testRoot();
    defer h.deinit();
    const archive_bytes = try readFixture(testing.allocator, testing.io, archive_fixture);
    defer testing.allocator.free(archive_bytes);

    var early: rootfs.transfer.Cancellation = .{};
    early.cancel();
    try testing.expectError(error.Canceled, extractInto(testing.io, testing.allocator, h.root, archive_bytes, .{}, &early));
    try testing.expect(!h.root.exists(testing.io, "dest"));

    for ([_]usize{ 1, 2, 4, 8, 24 }) |at| {
        cleanup(testing.io, h.root);
        var state = CancelState{ .countdown = at };
        var budget = extract.budget.Budget.init(.{}, &state.cancellation);
        budget.hook = CancelState.hook;
        budget.hook_context = &state;
        const result = extract.extract(testing.io, testing.allocator, .{
            .root = h.root,
            .destination = "dest",
            .archive = archive_bytes,
            .compression = .gzip,
            .budget = &budget,
        });
        if (result) |_| {
            try testing.expect(h.root.exists(testing.io, "dest"));
        } else |err| {
            try testing.expect(err == error.Canceled);
            try testing.expect(!h.root.exists(testing.io, "dest"));
        }
        cleanup(testing.io, h.root);
    }
}

const Save = struct {
    root: Root,
    io: Io,
    bytes: []const u8,
    alloc: std.mem.Allocator = undefined,
    published_ok: bool = false,

    pub fn setUp(s: *Save, fio: *shakedown.FaultIo) !void {
        s.alloc = try fio.allocator(testing.allocator);
        cleanup(s.io, s.root);
    }

    pub fn run(s: *Save, io: Io) !void {
        var budget = extract.budget.Budget.init(.{}, null);
        _ = extract.extract(io, s.alloc, .{
            .root = s.root,
            .destination = "dest",
            .archive = s.bytes,
            .compression = .gzip,
            .budget = &budget,
        }) catch {};
    }

    fn complete(s: *Save) bool {
        const root = s.root;
        const io = s.io;
        if (!root.exists(io, "dest")) return false;
        const a = root.readAlloc(io, testing.allocator, "dest/dir/a.txt", 4096) catch return false;
        defer testing.allocator.free(a);
        const other = root.readAlloc(io, testing.allocator, "dest/dir/other.txt", 4096) catch return false;
        defer testing.allocator.free(other);
        var buffer: [512]u8 = undefined;
        const target = root.readLink(io, "dest/link", &buffer) catch return false;
        return std.mem.eql(u8, a, first_content) and
            std.mem.eql(u8, other, other_content) and
            std.mem.eql(u8, target, "dir/a.txt");
    }

    fn noStaging(s: *Save) !void {
        var dir: Io.Dir = .{ .handle = s.root.fd };
        var iterator = dir.iterate();
        while (try iterator.next(s.io)) |entry| {
            if (std.mem.startsWith(u8, entry.name, ".xsh-extract-")) return error.StagingLeftBehind;
        }
    }

    pub fn check(s: *Save, io: Io, result: anyerror!void, injected: ?shakedown.Injected) !void {
        _ = io;
        result catch {};
        if (injected == null) {
            if (!s.complete()) return error.CleanRunIncomplete;
        } else if (s.root.exists(s.io, "dest") and !s.complete()) {
            return error.PartialPublication;
        }
        try s.noStaging();
    }

    pub fn tearDown(s: *Save) void {
        cleanup(s.io, s.root);
    }
};

test "a fault at every staging and publication site leaves old or new state" {
    const rt = try zio.Runtime.init(testing.allocator, .{});
    defer rt.deinit();
    const io = rt.io();

    var h = try testRoot();
    defer h.deinit();
    const archive_bytes = try readFixture(testing.allocator, io, archive_fixture);
    defer testing.allocator.free(archive_bytes);
    var save: Save = .{ .root = h.root, .io = io, .bytes = archive_bytes };

    const seed: u64 = 0xb056;
    var diagnostics: shakedown.EveryFaultReport = .{};
    var report = shakedown.everyFault(testing.allocator, io, &save, .{
        .random_seed = seed,
        .lost_answers = &.{@as(anyerror, error.InputOutput)},
        .diagnostics = &diagnostics,
    }) catch |err| {
        if (diagnostics.failure) |failure| {
            std.debug.print("everyFault failure: {s} at step {d}, trace:\n{s}\n", .{
                @errorName(failure.err),
                if (failure.injected) |injected| injected.step else 0,
                failure.trace,
            });
        }
        diagnostics.deinit();
        return err;
    };
    defer report.deinit();

    try testing.expect(report.steps > 0);
    try testing.expect(report.sites.len > 0);
    try testing.expectEqual(seed, report.seed);
    try testing.expectEqual(report.runs, report.sites.len + 1);

    var saw_create_dir = false;
    var saw_write = false;
    var saw_rename = false;
    for (report.sites) |site| {
        switch (site.call) {
            .dirCreateDir => saw_create_dir = true,
            .fileWritePositional => saw_write = true,
            .dirRenamePreserve => saw_rename = true,
            else => {},
        }
    }
    try testing.expect(saw_create_dir and saw_write and saw_rename);
}

test {
    _ = zio;
    _ = shakedown;
}
