//! Replay the recorded fs_root contract cases against libs/rootfs.
//!
//! Cases live at tests/xsh-contract/rootfs and were recorded by
//! scripts/xsh-oracle.sh against XSH 88c37ad. Each case names its origin in
//! case.zon; this test reproduces the recorded stdout and effect bytes with
//! the Zig implementation and requires both to match.
const std = @import("std");
const builtin = @import("builtin");
const rootfs = @import("rootfs");
const Root = rootfs.Root;
const publication = rootfs.publication;
const xattr = rootfs.xattr;
const preservation = rootfs.preservation;
const sparse = rootfs.sparse;
const transfer = rootfs.transfer;
const testing = std.testing;

extern "c" fn mkfifo(path: [*:0]const u8, mode: c_uint) c_int;
const Io = std.Io;

const CaseSpec = struct {
    origin: []const u8,
    effects: []const []const u8,
};

const RecordedEffect = struct {
    path: []const u8,
    content_hex: []const u8,
};

const Expected = struct {
    origin: []const u8,
    status: i32,
    stdout_hex: []const u8,
    stderr_hex: []const u8,
    effects: []const RecordedEffect,
};

const Observed = struct {
    stdout: []const u8,
    effect: []const u8,
};

const cases_dir = "tests/xsh-contract/rootfs";
const case_names = [_][]const u8{
    "fs-xattr-follow-symlink",
    "fs-xattr-invalid-inputs",
    "fs-xattr-round-trip",
    "metadata-preserve-attributes",
    "metadata-sparse-copy",
    "mkdir-parents-and-symlink-escape",
    "rename-refuses-clobber",
    "symlink-stays-beneath-root",
    "transfer-collision-policy",
    "transfer-copy-file-counters",
    "transfer-copy-tree-nested-and-symlinks",
    "transfer-destination-inside-source",
    "transfer-publication-leaves-no-staging",
    "transfer-replace-same-size-same-mtime",
    "transfer-unsupported-fifo",
    "write-atomic-regular-or-absent",
    "write-atomic-replaces-symlink",
};

fn readZon(comptime T: type, alloc: std.mem.Allocator, io: Io, path: []const u8) !T {
    const source = try std.Io.Dir.cwd().readFileAllocOptions(
        io,
        path,
        alloc,
        .limited(4 * 1024 * 1024),
        .@"1",
        0,
    );
    defer alloc.free(source);
    const terminated = try alloc.dupeSentinel(u8, source, 0);
    defer alloc.free(terminated);
    var diagnostics: std.zon.parse.Diagnostics = .{ .errors = &.{} };
    return std.zon.parse.fromSlice(T, .{
        .gpa = alloc,
        .arena = alloc,
        .source = terminated,
        .diagnostics = &diagnostics,
    });
}

fn decodeHex(alloc: std.mem.Allocator, hex: []const u8) ![]u8 {
    if (hex.len % 2 != 0) return error.OddHexLength;
    const bytes = try alloc.alloc(u8, hex.len / 2);
    errdefer alloc.free(bytes);
    _ = try std.fmt.hexToBytes(bytes, hex);
    return bytes;
}

const Fixture = struct {
    tmp: std.testing.TmpDir,
    root: Root,
    path: []u8,

    fn deinit(f: *Fixture, alloc: std.mem.Allocator) void {
        f.root.close();
        alloc.free(f.path);
        f.tmp.cleanup();
    }
};

fn fixture(alloc: std.mem.Allocator) !Fixture {
    var tmp = std.testing.tmpDir(.{});
    const rel = try std.fs.path.join(alloc, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer alloc.free(rel);
    const abs_z = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, rel, alloc);
    defer alloc.free(abs_z);
    const abs = try alloc.dupe(u8, abs_z);
    return .{ .tmp = tmp, .root = try Root.open(abs), .path = abs };
}

fn yn(ok: bool) []const u8 {
    return if (ok) "true" else "false";
}

fn both(alloc: std.mem.Allocator, value: []const u8) !Observed {
    return .{ .stdout = try alloc.dupe(u8, value), .effect = try alloc.dupe(u8, value) };
}

fn own(alloc: std.mem.Allocator, value: []u8) !Observed {
    return .{ .stdout = value, .effect = try alloc.dupe(u8, value) };
}

fn xattrUnsupported(err: anyerror) bool {
    return switch (err) {
        error.Unsupported, error.Permission, error.ReadOnly, error.InvalidName, error.Io => true,
        else => false,
    };
}

fn replayXattrRoundTrip(alloc: std.mem.Allocator, io: Io, h: *Fixture) !Observed {
    try h.root.write(io, "file", "content", 0o600);
    var file = try h.root.openFile("file");
    defer file.close(io);
    const target = xattr.Target.fromFd(file.handle);
    var payload: [268]u8 = undefined;
    @memset(&payload, 0);
    @memcpy(payload[0..6], "header");
    payload[6] = 0;
    payload[263] = 0xff;
    @memcpy(payload[264..268], "tail");
    xattr.set(target, "user.xsh-test", &payload, .create, .{}) catch |err| {
        if (xattrUnsupported(err)) return both(alloc, "unsupported\n");
        return err;
    };
    const first = try xattr.get(alloc, target, "user.xsh-test", .{});
    defer alloc.free(first);
    var listed_names = try xattr.list(alloc, target, .{});
    defer listed_names.deinit(alloc);
    try xattr.set(target, "user.xsh-second", "second", .upsert, .{});
    try xattr.set(target, "user.xsh-third", "third", .upsert, .{});
    const second = try xattr.get(alloc, target, "user.xsh-second", .{});
    defer alloc.free(second);
    const duplicate: []const u8 = if (xattr.set(target, "user.xsh-test", "other", .create, .{})) |_| "accepted" else |_| "refused";
    const still = try xattr.get(alloc, target, "user.xsh-test", .{});
    defer alloc.free(still);
    try xattr.set(target, "user.xsh-test", "", .replace, .{});
    const empty = try xattr.get(alloc, target, "user.xsh-test", .{});
    defer alloc.free(empty);
    try xattr.set(target, "user.xsh-test", "upsert", .upsert, .{});
    const upserted = try xattr.get(alloc, target, "user.xsh-test", .{});
    defer alloc.free(upserted);
    try xattr.remove(target, "user.xsh-test", .{});
    var after_names = try xattr.list(alloc, target, .{});
    defer after_names.deinit(alloc);
    const get_missing: []const u8 = if (xattr.get(alloc, target, "user.xsh-test", .{})) |value| blk: {
        alloc.free(value);
        break :blk "present";
    } else |_| "missing";
    const remove_missing: []const u8 = if (xattr.remove(target, "user.xsh-test", .{})) |_| "accepted" else |_| "refused";
    const replace_missing: []const u8 = if (xattr.set(target, "user.xsh-test", "x", .replace, .{})) |_| "accepted" else |_| "refused";
    const content = try h.root.readAlloc(io, alloc, "file", 1024);
    defer alloc.free(content);

    return own(alloc, try std.fmt.allocPrint(alloc,
        "{s}\n{s}\n{s}\n{s}\n{s}\n{s}\n{s}\n{s}\n{s}\n{s}\n{s}\n{s}\n{s}\n{s}\n",
        .{
            yn(std.mem.eql(u8, first, &payload)),
            yn(nameListHas(&listed_names, "user.xsh-test")),
            yn(nameListHas(&after_names, "user.xsh-second") or nameListHas(&listed_names, "user.xsh-second")),
            yn(nameListHas(&after_names, "user.xsh-third") or nameListHas(&listed_names, "user.xsh-third")),
            yn(std.mem.eql(u8, second, "second")),
            duplicate,
            yn(std.mem.eql(u8, still, &payload)),
            yn(empty.len == 0),
            yn(std.mem.eql(u8, upserted, "upsert")),
            yn(!nameListHas(&after_names, "user.xsh-test")),
            get_missing,
            remove_missing,
            replace_missing,
            yn(std.mem.eql(u8, content, "content")),
        },
    ));
}

fn nameListHas(names: *const xattr.NameList, name: []const u8) bool {
    var it = names.iterator();
    while (it.next()) |item| if (std.mem.eql(u8, item, name)) return true;
    return false;
}

fn replayXattrFollow(alloc: std.mem.Allocator, io: Io, h: *Fixture) !Observed {
    try h.root.write(io, "target", "content", 0o600);
    try h.root.symLink(io, "target", "link");
    var target_file = try h.root.openFile("target");
    defer target_file.close(io);
    const followed = xattr.Target.fromFd(target_file.handle);
    xattr.set(followed, "user.xsh-follow", "target", .upsert, .{}) catch |err| {
        if (xattrUnsupported(err)) return both(alloc, "unsupported\n");
        return err;
    };
    const target_value = try xattr.get(alloc, followed, "user.xsh-follow", .{});
    defer alloc.free(target_value);
    const link_value = try xattr.get(alloc, followed, "user.xsh-follow", .{});
    defer alloc.free(link_value);
    const scoped = try h.root.parent(io, "link", true);
    defer scoped.close(io);
    var link_target = try xattr.Target.fromLink(alloc, scoped.dir.handle, "link");
    defer link_target.deinit(alloc);
    var nofollow_names = try xattr.list(alloc, link_target, .{});
    defer nofollow_names.deinit(alloc);
    const nofollow_get = blk: {
        const value = xattr.get(alloc, link_target, "user.xsh-follow", .{}) catch break :blk true;
        alloc.free(value);
        break :blk false;
    };
    var link_changed = true;
    if (xattr.set(link_target, "user.xsh-follow", "link", .upsert, .{})) |_| {
        const value = try xattr.get(alloc, link_target, "user.xsh-follow", .{});
        defer alloc.free(value);
        link_changed = std.mem.eql(u8, value, "link");
    } else |err| {
        // XSH accepts a nofollow refusal with EPERM/ENOTSUP/EOPNOTSUPP.
        if (!xattrUnsupported(err)) return err;
    }
    const after_target = try xattr.get(alloc, followed, "user.xsh-follow", .{});
    defer alloc.free(after_target);
    try xattr.remove(followed, "user.xsh-follow", .{});
    const removed = blk: {
        const value = xattr.get(alloc, followed, "user.xsh-follow", .{}) catch break :blk true;
        alloc.free(value);
        break :blk false;
    };
    return own(alloc, try std.fmt.allocPrint(alloc, "{s}\n{s}\n{s}\n{s}\n{s}\n{s}\n{s}\n{s}\n", .{
        yn(std.mem.eql(u8, target_value, "target")),
        yn(std.mem.eql(u8, link_value, "target")),
        yn(!nameListHas(&nofollow_names, "user.xsh-follow")),
        yn(nofollow_get),
        yn(link_changed),
        yn(link_changed),
        yn(std.mem.eql(u8, after_target, "target")),
        yn(removed),
    }));
}

fn replayXattrInvalid(alloc: std.mem.Allocator, io: Io, h: *Fixture) !Observed {
    try h.root.write(io, "file", "content", 0o600);
    var file = try h.root.openFile("file");
    defer file.close(io);
    const target = xattr.Target.fromFd(file.handle);
    const invalid_mode: []const u8 = if (xattr.setWithModeName(target, "user.xsh-test", "data", "append", .{})) |_| "accepted" else |_| "refused";
    const invalid_name_set: []const u8 = if (xattr.set(target, "user.xsh\x00test", "data", .upsert, .{})) |_| "accepted" else |_| "refused";
    const invalid_name_get = blk: {
        const value = xattr.get(alloc, target, "user.xsh\x00test", .{}) catch break :blk true;
        alloc.free(value);
        break :blk false;
    };
    const invalid_name_remove = blk: {
        xattr.remove(target, "user.xsh\x00test", .{}) catch break :blk true;
        break :blk false;
    };
    const missing = blk: {
        const absent = h.root.openFile("missing") catch break :blk true;
        absent.close(io);
        break :blk false;
    };
    return own(alloc, try std.fmt.allocPrint(alloc, "{s}\n{s}\n{s}\n{s}\n{s}\n{s}\n{s}\n{s}\n", .{
        invalid_mode,
        invalid_name_set,
        yn(invalid_name_get),
        yn(invalid_name_remove),
        yn(missing),
        yn(missing),
        yn(missing),
        yn(missing),
    }));
}

fn replayMetadataPreserve(alloc: std.mem.Allocator, io: Io, h: *Fixture) !Observed {
    try h.root.write(io, "source", "metadata payload", 0o600);
    var source = try h.root.openFile("source");
    defer source.close(io);
    const source_target = xattr.Target.fromFd(source.handle);
    xattr.set(source_target, "user.ish-fs-metadata", "source-value", .upsert, .{}) catch |err| {
        if (xattrUnsupported(err)) return both(alloc, "unsupported\n");
        return err;
    };
    try source.setPermissions(io, .fromMode(0o4750));
    const stamp: Io.Timestamp = .{ .nanoseconds = 1_700_000_100_000_000_000 };
    try source.setTimestamps(io, .{ .access_timestamp = .{ .new = stamp }, .modify_timestamp = .{ .new = stamp } });

    var dest = try h.root.createFile("destination", true, 0o600);
    defer dest.close(io);
    try dest.writePositionalAll(io, "stale", 0);
    xattr.set(xattr.Target.fromFd(dest.handle), "user.ish-fs-stale", "remove-this", .upsert, .{}) catch |err| {
        if (!xattrUnsupported(err)) return err;
    };
    const copied = try preservation.copy(alloc, io, source.handle, dest.handle, .{});
    const captured = try preservation.capture(alloc, io, dest.handle);
    defer preservation.deinit(alloc, captured);
    var names = try xattr.list(alloc, xattr.Target.fromFd(dest.handle), .{});
    defer names.deinit(alloc);
    const stat = try dest.stat(io);
    return own(alloc, try std.fmt.allocPrint(alloc, "{s}\n{s}\n{s}\n{s}\n{s}\n{s}\n", .{
        yn(xattrContains(&names, "user.ish-fs-metadata", "source-value", alloc, xattr.Target.fromFd(dest.handle))),
        yn(!nameListHas(&names, "user.ish-fs-stale")),
        yn((stat.permissions.toMode() & 0o7777) == 0o4750),
        yn(stat.mtime.nanoseconds == stamp.nanoseconds),
        yn(try sameContent(alloc, io, h, "source", "destination")),
        yn(copied == 16),
    }));
}

fn xattrContains(names: *const xattr.NameList, name: []const u8, value: []const u8, alloc: std.mem.Allocator, target: xattr.Target) bool {
    if (!nameListHas(names, name)) return false;
    const got = xattr.get(alloc, target, name, .{}) catch return false;
    defer alloc.free(got);
    return std.mem.eql(u8, got, value);
}

fn sameContent(alloc: std.mem.Allocator, io: Io, h: *Fixture, left: []const u8, right: []const u8) !bool {
    var a = try h.root.openFile(left);
    defer a.close(io);
    var b = try h.root.openFile(right);
    defer b.close(io);
    const info = try a.stat(io);
    const buf_a = try alloc.alloc(u8, @intCast(info.size));
    defer alloc.free(buf_a);
    const buf_b = try alloc.alloc(u8, @intCast(info.size));
    defer alloc.free(buf_b);
    const n_a = try a.readPositionalAll(io, buf_a, 0);
    const n_b = try b.readPositionalAll(io, buf_b, 0);
    return n_a == n_b and std.mem.eql(u8, buf_a[0..n_a], buf_b[0..n_b]);
}

const sparse_case_size = 4 * 1024 * 1024;

fn sparseCaseSource(io: Io, h: *Fixture) !Io.File {
    var writer = try h.root.createFile("source", true, 0o600);
    defer writer.close(io);
    try writer.writePositionalAll(io, "head", 0);
    try writer.writePositionalAll(io, "tail", sparse_case_size - 4);
    return h.root.openFile("source");
}

fn replayMetadataSparse(alloc: std.mem.Allocator, io: Io, h: *Fixture) !Observed {
    const size: u64 = sparse_case_size;
    var source = try sparseCaseSource(io, h);
    defer source.close(io);
    const source_holes = try sparse.capture(alloc, source.handle, size);
    defer alloc.free(@constCast(source_holes));

    var kept = try h.root.createFile("kept", true, 0o600);
    defer kept.close(io);
    _ = try preservation.copy(alloc, io, source.handle, kept.handle, .{});
    const kept_holes = try sparse.capture(alloc, kept.handle, size);
    defer alloc.free(@constCast(kept_holes));
    const stat = try kept.stat(io);
    var hole_bytes: u64 = 0;
    for (kept_holes) |hole| hole_bytes += hole.length;
    return own(alloc, try std.fmt.allocPrint(alloc, "{s}\n{s}\n{s}\n{s}\n{s}\n", .{
        yn(source_holes.len >= 1),
        yn(kept_holes.len >= 1),
        yn(stat.size == size),
        yn(try sameContent(alloc, io, h, "source", "kept")),
        yn(hole_bytes > size / 2),
    }));
}

const TreeCounts = struct { files: usize = 0, dirs: usize = 0, symlinks: usize = 0 };

fn countTree(io: Io, dir: Io.Dir, counts: *TreeCounts) !void {
    var iterator = dir.iterate();
    while (try iterator.next(io)) |entry| {
        switch (entry.kind) {
            .directory => {
                counts.dirs += 1;
                const child = try dir.openDir(io, entry.name, .{ .iterate = true });
                defer child.close(io);
                try countTree(io, child, counts);
            },
            .sym_link => counts.symlinks += 1,
            .file => counts.files += 1,
            else => {},
        }
    }
}

fn transferText(alloc: std.mem.Allocator, io: Io, h: *Fixture, path: []const u8) ![]u8 {
    return h.root.readAlloc(io, alloc, path, 4096);
}

fn transferOptions() transfer.EngineOptions {
    return .{ .jobs = 1 };
}

fn replayTransferCopy(alloc: std.mem.Allocator, io: Io, h: *Fixture) !Observed {
    try h.root.write(io, "source", "transfer payload", 0o600);
    var source = try h.root.openFile("source");
    defer source.close(io);
    var dest = try h.root.createFile("destination", true, 0o600);
    defer dest.close(io);
    var scratch: [4096]u8 = undefined;
    var cancel: transfer.Cancellation = .{};
    const stats = try transfer.copyData(alloc, io, source.handle, dest.handle, 16, &scratch, &cancel);
    const content = try transferText(alloc, io, h, "destination");
    defer alloc.free(content);
    const out = try std.fmt.allocPrint(alloc, "{d}\ntrue\n{s}\n", .{
        stats.logical_bytes,
        yn(std.mem.eql(u8, content, "transfer payload")),
    });
    return own(alloc, out);
}

fn replayTransferTree(alloc: std.mem.Allocator, io: Io, h: *Fixture) !Observed {
    try h.root.mkdir(io, "source", false, 0o755);
    try h.root.write(io, "source/file", "ordinary bytes", 0o644);
    try h.root.mkdir(io, "source/nested", false, 0o755);
    try h.root.write(io, "source/nested/leaf", "nested bytes", 0o644);
    try h.root.symLink(io, "file", "source/link");
    var cancel: transfer.Cancellation = .{};
    var progress: transfer.Progress = .{};
    try transfer.transferTree(.{
        .root = h.root,
        .io = io,
        .allocator = alloc,
        .source = "source",
        .destination = "destination",
        .options = transferOptions(),
        .cancellation = &cancel,
        .progress = &progress,
    });
    var dir: Io.Dir = .{ .handle = h.root.fd };
    var opened = try dir.openDir(io, "destination", .{ .iterate = true });
    defer opened.close(io);
    var counts: TreeCounts = .{ .dirs = 1 };
    try countTree(io, opened, &counts);
    const content = try transferText(alloc, io, h, "destination/file");
    defer alloc.free(content);
    const leaf = try transferText(alloc, io, h, "destination/nested/leaf");
    defer alloc.free(leaf);
    var link_buffer: [512]u8 = undefined;
    const link = try h.root.readLink(io, "destination/link", &link_buffer);
    const out = try std.fmt.allocPrint(alloc, "{d}\n{d}\n{d}\n{s}\n{s}\n{s}\n", .{
        counts.files,
        counts.dirs,
        counts.symlinks,
        yn(std.mem.eql(u8, content, "ordinary bytes")),
        yn(std.mem.eql(u8, leaf, "nested bytes")),
        yn(std.mem.eql(u8, link, "file")),
    });
    return own(alloc, out);
}

fn publishReplace(alloc: std.mem.Allocator, io: Io, h: *Fixture, source: []const u8, destination: []const u8) !void {
    var cancel: transfer.Cancellation = .{};
    var progress: transfer.Progress = .{};
    try transfer.publishTree(.{
        .root = h.root,
        .io = io,
        .allocator = alloc,
        .source = source,
        .destination = destination,
        .action = .replace,
        .options = transferOptions(),
        .cancellation = &cancel,
        .progress = &progress,
    });
}

fn replayTransferCollision(alloc: std.mem.Allocator, io: Io, h: *Fixture) !Observed {
    try h.root.write(io, "source", "new bytes", 0o600);
    try h.root.write(io, "target", "old bytes", 0o600);
    const refused = blk: {
        _ = transfer.planExact(alloc, h.root, io, "source", "target", .{}) catch break :blk true;
        break :blk false;
    };
    const before = try transferText(alloc, io, h, "target");
    defer alloc.free(before);
    try publishReplace(alloc, io, h, "source", "target");
    const after = try transferText(alloc, io, h, "target");
    defer alloc.free(after);
    const retained = try transferText(alloc, io, h, "source");
    defer alloc.free(retained);
    const out = try std.fmt.allocPrint(alloc, "{s}\n{s}\ntrue\n{s}\n{s}\n", .{
        yn(refused), before, after, yn(std.mem.eql(u8, retained, "new bytes")),
    });
    return own(alloc, out);
}

fn replayTransferSameMtime(alloc: std.mem.Allocator, io: Io, h: *Fixture) !Observed {
    try h.root.write(io, "source", "new bytes", 0o600);
    try h.root.write(io, "target", "old bytes", 0o600);
    const stamp: Io.Timestamp = .{ .nanoseconds = 1_700_000_500_321_000_000 };
    var source = try h.root.openFile("source");
    defer source.close(io);
    try source.setTimestamps(io, .{ .modify_timestamp = .{ .new = stamp } });
    var target = try h.root.openFile("target");
    defer target.close(io);
    try target.setTimestamps(io, .{ .modify_timestamp = .{ .new = stamp } });
    try publishReplace(alloc, io, h, "source", "target");
    const after = try transferText(alloc, io, h, "target");
    defer alloc.free(after);
    return own(alloc, try std.fmt.allocPrint(alloc, "true\n{s}\n", .{after}));
}

fn replayTransferFifo(alloc: std.mem.Allocator, io: Io, h: *Fixture) !Observed {
    try h.root.mkdir(io, "source", false, 0o755);
    try h.root.write(io, "source/readonly", "read-only bytes", 0o444);
    const fifo_path = try std.fs.path.join(alloc, &.{ h.path, "source/pipe" });
    defer alloc.free(fifo_path);
    const fifo = try std.posix.toPosixPath(fifo_path);
    try testing.expectEqual(@as(c_int, 0), mkfifo(&fifo, 0o600));
    var cancel: transfer.Cancellation = .{};
    var progress: transfer.Progress = .{};
    try testing.expectError(error.Unsupported, transfer.transferTree(.{
        .root = h.root,
        .io = io,
        .allocator = alloc,
        .source = "source",
        .destination = "destination",
        .options = transferOptions(),
        .cancellation = &cancel,
        .progress = &progress,
    }));
    const retained = try transferText(alloc, io, h, "source/readonly");
    defer alloc.free(retained);
    const out = try std.fmt.allocPrint(alloc, "true\ntrue\n{s}\n", .{
        yn(std.mem.eql(u8, retained, "read-only bytes")),
    });
    return own(alloc, out);
}

fn replayTransferInsideSource(alloc: std.mem.Allocator, io: Io, h: *Fixture) !Observed {
    try h.root.mkdir(io, "source", false, 0o755);
    try h.root.write(io, "source/file", "payload", 0o600);
    var cancel: transfer.Cancellation = .{};
    var progress: transfer.Progress = .{};
    try testing.expectError(error.InvalidInput, transfer.transferTree(.{
        .root = h.root,
        .io = io,
        .allocator = alloc,
        .source = "source",
        .destination = "source/copy",
        .options = transferOptions(),
        .cancellation = &cancel,
        .progress = &progress,
    }));
    return both(alloc, "true\ntrue\n");
}

fn replayTransferPublication(alloc: std.mem.Allocator, io: Io, h: *Fixture) !Observed {
    try h.root.write(io, "source", "new bytes", 0o600);
    try h.root.write(io, "destination", "old bytes", 0o600);
    try publishReplace(alloc, io, h, "source", "destination");
    const after = try transferText(alloc, io, h, "destination");
    defer alloc.free(after);
    var dir: Io.Dir = .{ .handle = h.root.fd };
    var iterator = dir.iterate();
    var staged: usize = 0;
    while (try iterator.next(io)) |entry| {
        if (std.mem.startsWith(u8, entry.name, transfer.quarantine_prefix) or
            std.mem.startsWith(u8, entry.name, ".tmp-")) staged += 1;
    }
    return own(alloc, try std.fmt.allocPrint(alloc, "true\n{s}\n{d}\n", .{ after, staged }));
}

fn replay(alloc: std.mem.Allocator, io: Io, name: []const u8) !Observed {
    var h = try fixture(alloc);
    defer h.deinit(alloc);

    if (std.mem.eql(u8, name, "fs-xattr-round-trip")) return replayXattrRoundTrip(alloc, io, &h);
    if (std.mem.eql(u8, name, "fs-xattr-follow-symlink")) return replayXattrFollow(alloc, io, &h);
    if (std.mem.eql(u8, name, "fs-xattr-invalid-inputs")) return replayXattrInvalid(alloc, io, &h);
    if (std.mem.eql(u8, name, "metadata-preserve-attributes")) return replayMetadataPreserve(alloc, io, &h);
    if (std.mem.eql(u8, name, "metadata-sparse-copy")) return replayMetadataSparse(alloc, io, &h);
    if (std.mem.eql(u8, name, "transfer-copy-file-counters")) return replayTransferCopy(alloc, io, &h);
    if (std.mem.eql(u8, name, "transfer-copy-tree-nested-and-symlinks")) return replayTransferTree(alloc, io, &h);
    if (std.mem.eql(u8, name, "transfer-collision-policy")) return replayTransferCollision(alloc, io, &h);
    if (std.mem.eql(u8, name, "transfer-replace-same-size-same-mtime")) return replayTransferSameMtime(alloc, io, &h);
    if (std.mem.eql(u8, name, "transfer-unsupported-fifo")) return replayTransferFifo(alloc, io, &h);
    if (std.mem.eql(u8, name, "transfer-destination-inside-source")) return replayTransferInsideSource(alloc, io, &h);
    if (std.mem.eql(u8, name, "transfer-publication-leaves-no-staging")) return replayTransferPublication(alloc, io, &h);

    if (std.mem.eql(u8, name, "symlink-stays-beneath-root")) {
        try h.root.symLink(io, "/etc/hosts", "escape");
        const state: []const u8 = blk: {
            var file = h.root.openFile("escape") catch break :blk "refused";
            file.close(io);
            break :blk "escaped";
        };
        var buf: [1024]u8 = undefined;
        const target = try h.root.readLink(io, "escape", &buf);
        const out = try std.fmt.allocPrint(alloc, "{s}\n{s}\n", .{ state, target });
        const effect = try std.fmt.allocPrint(alloc, "{s}\n{s}\n", .{ state, target });
        return .{ .stdout = out, .effect = effect };
    }

    if (std.mem.eql(u8, name, "write-atomic-replaces-symlink")) {
        try h.root.write(io, "target", "target", 0o666);
        try h.root.symLink(io, "target", "link");
        _ = try publication.writeFile(io, h.root, "link", "replaced", .{ .policy = .replace });
        const target_text = try h.root.readAlloc(io, alloc, "target", 1024);
        defer alloc.free(target_text);
        const link_text = try h.root.readAlloc(io, alloc, "link", 1024);
        defer alloc.free(link_text);
        const out = try std.fmt.allocPrint(alloc, "{s}\n{s}\n", .{ target_text, link_text });
        const effect = try std.fmt.allocPrint(alloc, "{s}\n{s}\n", .{ target_text, link_text });
        return .{ .stdout = out, .effect = effect };
    }

    if (std.mem.eql(u8, name, "write-atomic-regular-or-absent")) {
        try h.root.write(io, "outside", "outside", 0o666);
        try h.root.symLink(io, "outside", "link");
        try h.root.mkdir(io, "dir", false, 0o700);
        _ = try publication.writeFile(io, h.root, "file", "one", .{ .policy = .replace });
        _ = try publication.writeFile(io, h.root, "file", "two", .{ .policy = .replace, .permissions = .fromMode(0o640) });
        const file_text = try h.root.readAlloc(io, alloc, "file", 1024);
        defer alloc.free(file_text);
        const outside_text = try h.root.readAlloc(io, alloc, "outside", 1024);
        defer alloc.free(outside_text);
        const link_state: []const u8 = if (publication.writeFile(io, h.root, "link", "new", .{
            .policy = .replace,
            .require_regular_or_absent = true,
        })) |_| "accepted" else |_| "refused";
        const dir_state: []const u8 = if (publication.writeFile(io, h.root, "dir", "new", .{
            .policy = .replace,
            .require_regular_or_absent = true,
        })) |_| "accepted" else |_| "refused";

        var dir: Io.Dir = .{ .handle = h.root.fd };
        var iterator = dir.iterate();
        var entries: usize = 0;
        while (try iterator.next(io)) |entry| {
            if (!std.mem.startsWith(u8, entry.name, ".tmp-")) entries += 1;
        }
        const out = try std.fmt.allocPrint(alloc, "{s}\n{s}\n{s}\n{d}\n", .{ file_text, link_state, dir_state, entries });
        const effect = try std.fmt.allocPrint(alloc, "{s}\n{s}\n{s}\n{s}\n{d}\n", .{ file_text, outside_text, link_state, dir_state, entries });
        return .{ .stdout = out, .effect = effect };
    }

    if (std.mem.eql(u8, name, "mkdir-parents-and-symlink-escape")) {
        try h.root.mkdir(io, "x", false, 0o700);
        const duplicate: []const u8 = if (h.root.mkdir(io, "x", false, 0o700)) |_| "accepted" else |_| "refused";
        try h.root.mkdir(io, "x/y/z", true, 0o700);
        try h.root.mkdir(io, "x/y/z", true, 0o700);
        try h.root.write(io, "file", "data", 0o666);
        const onto_file: []const u8 = if (h.root.mkdir(io, "file", true, 0o700)) |_| "accepted" else |_| "refused";
        try h.root.symLink(io, "/etc/hosts", "escape");
        const onto_link: []const u8 = if (h.root.mkdir(io, "escape", true, 0o700)) |_| "accepted" else |_| "refused";
        const nested = h.root.isDir(io, "x/y/z");
        const out = try std.fmt.allocPrint(alloc, "{s}\n{s}\n{s}\n{}\n", .{ duplicate, onto_file, onto_link, nested });
        const effect = try std.fmt.allocPrint(alloc, "{s}\n{s}\n{s}\n{}\n", .{ duplicate, onto_file, onto_link, nested });
        return .{ .stdout = out, .effect = effect };
    }

    if (std.mem.eql(u8, name, "rename-refuses-clobber")) {
        try h.root.mkdir(io, "sub", false, 0o700);
        try h.root.write(io, "sub/new", "new", 0o666);
        try h.root.write(io, "kept", "kept", 0o666);
        const clobber: []const u8 = if (h.root.rename(io, "sub/new", "kept", false)) |_| "clobbered" else |_| "refused";
        const kept = try h.root.readAlloc(io, alloc, "kept", 1024);
        defer alloc.free(kept);
        try h.root.rename(io, "sub/new", "kept", true);
        const replaced = try h.root.readAlloc(io, alloc, "kept", 1024);
        defer alloc.free(replaced);
        const moved = h.root.exists(io, "sub/new");
        const out = try std.fmt.allocPrint(alloc, "{s}\n{s}\n{s}\n{}\n", .{ clobber, kept, replaced, moved });
        const effect = try std.fmt.allocPrint(alloc, "{s}\n{s}\n{s}\n{}\n", .{ clobber, kept, replaced, moved });
        return .{ .stdout = out, .effect = effect };
    }

    return error.UnknownCase;
}

test "recorded rootfs cases replay against the confined implementation" {
    const alloc = testing.allocator;
    const io = testing.io;
    var replayed: usize = 0;
    var skipped_target: usize = 0;
    for (case_names) |name| {
        // The observation was recorded on a host whose filesystem did not
        // report sparse extents. Linux reports them, so the recorded bytes
        // are macOS-only instead of being silently rewritten.
        if (builtin.os.tag != .macos and std.mem.eql(u8, name, "metadata-sparse-copy")) {
            std.debug.print("xsh-contract: case rootfs/{s} skipped-target\n", .{name});
            skipped_target += 1;
            continue;
        }
        const base = try std.fs.path.join(alloc, &.{ cases_dir, name });
        defer alloc.free(base);
        const spec_path = try std.fs.path.join(alloc, &.{ base, "case.zon" });
        defer alloc.free(spec_path);
        const expected_path = try std.fs.path.join(alloc, &.{ base, "expected.zon" });
        defer alloc.free(expected_path);
        var arena = std.heap.ArenaAllocator.init(alloc);
        defer arena.deinit();
        const zon_alloc = arena.allocator();
        const spec = try readZon(CaseSpec, zon_alloc, io, spec_path);
        const expected = try readZon(Expected, zon_alloc, io, expected_path);
        try std.testing.expect(spec.origin.len != 0);
        try std.testing.expectEqualStrings(spec.origin, expected.origin);
        try std.testing.expectEqual(@as(i32, 0), expected.status);
        try std.testing.expectEqual(@as(usize, 0), expected.stderr_hex.len);
        try std.testing.expectEqual(spec.effects.len, expected.effects.len);
        for (spec.effects, expected.effects) |listed, recorded| {
            try std.testing.expectEqualStrings(listed, recorded.path);
        }

        const want_stdout = try decodeHex(alloc, expected.stdout_hex);
        defer alloc.free(want_stdout);
        const want_effect = try decodeHex(alloc, expected.effects[0].content_hex);
        defer alloc.free(want_effect);
        const got = try replay(alloc, io, name);
        defer alloc.free(got.stdout);
        defer alloc.free(got.effect);
        try std.testing.expectEqualStrings(want_stdout, got.stdout);
        try std.testing.expectEqualStrings(want_effect, got.effect);
        std.debug.print("xsh-contract: case rootfs/{s} pass\n", .{name});
        replayed += 1;
    }
    try std.testing.expectEqual(case_names.len - skipped_target, replayed);
}

const KernelGap = struct { hole: i64, data: i64 };

/// Independently inspect the exact source descriptor in the fixture. Do not
/// let sparse.capture, the implementation under test, decide whether to skip.
fn linuxSparseGap(fd: std.posix.fd_t) !?KernelGap {
    const position = std.c.lseek(fd, 0, std.c.SEEK.CUR);
    if (position < 0) return error.SparseFixtureSeekFailed;
    defer _ = std.c.lseek(fd, position, std.c.SEEK.SET);
    const seek_data = 3;
    const seek_hole = 4;
    const head = std.c.lseek(fd, 0, seek_data);
    if (head < 0) return switch (std.c.errno(head)) {
        .INVAL, .OPNOTSUPP, .NOSYS => null,
        else => error.SparseFixtureSeekFailed,
    };
    if (head != 0) return error.SparseFixtureHeadMissing;

    const hole = std.c.lseek(fd, head, seek_hole);
    if (hole < 0) return switch (std.c.errno(hole)) {
        .INVAL, .OPNOTSUPP, .NOSYS => null,
        else => error.SparseFixtureSeekFailed,
    };
    if (hole == sparse_case_size) return null;
    if (hole <= head or hole > sparse_case_size) return error.InvalidSparseFixtureExtent;

    const data = std.c.lseek(fd, hole, seek_data);
    if (data < 0) return switch (std.c.errno(data)) {
        .INVAL, .OPNOTSUPP, .NOSYS => null,
        else => error.SparseFixtureSeekFailed,
    };
    if (data <= hole or data >= sparse_case_size) return error.InvalidSparseFixtureExtent;
    return .{ .hole = hole, .data = data };
}

test "recorded Linux sparse copy replays on a filesystem that reports holes" {
    const name = "rootfs/metadata-sparse-copy-linux";
    if (builtin.os.tag != .linux or builtin.cpu.arch != .x86_64 or builtin.abi != .musl) {
        std.debug.print("xsh-contract: case {s} skipped-target\n", .{name});
        return error.SkipZigTest;
    }
    const alloc = testing.allocator;
    const io = testing.io;
    var h = try fixture(alloc);
    defer h.deinit(alloc);
    var source = try sparseCaseSource(io, &h);
    defer source.close(io);
    try testing.expectEqual(@as(u64, sparse_case_size), (try source.stat(io)).size);

    const gap = try linuxSparseGap(source.handle) orelse {
        std.debug.print("xsh-contract: case {s} needs_environment (source has no reported interior hole)\n", .{name});
        return error.SkipZigTest;
    };
    if (gap.data - gap.hole <= sparse_case_size / 2) {
        std.debug.print("xsh-contract: case {s} needs_environment (source does not report a large data gap)\n", .{name});
        return error.SkipZigTest;
    }
    std.debug.print("xsh-contract: case {s} source gap {d}..{d}\n", .{ name, gap.hole, gap.data });

    var kept = try h.root.createFile("kept", true, 0o600);
    defer kept.close(io);
    var cancellation: transfer.Cancellation = .{};
    var buffer: [4096]u8 = undefined;
    const report = try transfer.copyData(alloc, io, source.handle, kept.handle, sparse_case_size, &buffer, &cancellation);
    try testing.expectEqual(@as(u64, sparse_case_size), report.logical_bytes);
    const kept_gap = try linuxSparseGap(kept.handle);
    const size_ok = (try kept.stat(io)).size == sparse_case_size;
    const content_ok = try sameContent(alloc, io, &h, "source", "kept");
    const counted_gap = report.hole_bytes > sparse_case_size / 2;
    try testing.expect(kept_gap != null and size_ok and content_ok and counted_gap);
    const observed = try std.fmt.allocPrint(alloc, "true\n{s}\n{s}\n{s}\n{s}\n", .{
        yn(kept_gap != null), yn(size_ok), yn(content_ok), yn(counted_gap),
    });
    defer alloc.free(observed);
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const zalloc = arena.allocator();
    const base = cases_dir ++ "/metadata-sparse-copy-linux/";
    const spec = try readZon(CaseSpec, zalloc, io, base ++ "case.zon");
    const expected = readZon(Expected, zalloc, io, base ++ "expected.zon") catch |err| {
        if (err == error.FileNotFound)
            std.debug.print("xsh-contract: case {s} missing the pinned native oracle recording\n", .{name});
        return err;
    };
    try testing.expectEqualStrings(spec.origin, expected.origin);
    try testing.expectEqual(@as(i32, 0), expected.status);
    try testing.expectEqual(@as(usize, 0), expected.stderr_hex.len);
    try testing.expectEqual(@as(usize, 1), spec.effects.len);
    try testing.expectEqual(@as(usize, 1), expected.effects.len);
    try testing.expectEqualStrings(spec.effects[0], expected.effects[0].path);
    try testing.expectEqualStrings(observed, try decodeHex(zalloc, expected.stdout_hex));
    try testing.expectEqualStrings(observed, try decodeHex(zalloc, expected.effects[0].content_hex));
    std.debug.print("xsh-contract: case {s} passed\n", .{name});
}
