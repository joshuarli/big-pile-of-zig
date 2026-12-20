//! Confinement and descriptor-relative operation acceptance on real files.
const std = @import("std");
const builtin = @import("builtin");
const rootfs = @import("rootfs");
const Root = rootfs.Root;
const testing = std.testing;
const Io = std.Io;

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

fn realPath(alloc: std.mem.Allocator, tmp: *std.testing.TmpDir) ![]u8 {
    const rel = try std.fs.path.join(alloc, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer alloc.free(rel);
    const resolved = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, rel, alloc);
    defer alloc.free(resolved);
    return alloc.dupe(u8, resolved);
}

fn fixture(alloc: std.mem.Allocator) !Fixture {
    var tmp = std.testing.tmpDir(.{});
    const abs = try realPath(alloc, &tmp);
    return .{ .tmp = tmp, .root = try Root.open(abs), .path = abs };
}

fn isRefusal(err: anyerror) bool {
    return switch (err) {
        error.AccessDenied, error.BadPathName, error.FileNotFound, error.NotDir, error.SymLinkLoop => true,
        else => false,
    };
}

fn openRefused(root: Root, path: []const u8) bool {
    var file = root.openFile(path) catch |err| return isRefusal(err);
    file.close(testing.io);
    return false;
}

fn content(alloc: std.mem.Allocator, root: Root, io: Io, path: []const u8) ![]u8 {
    return root.readAlloc(io, alloc, path, 4096);
}

fn sleepMs(ms: i64) void {
    var request: std.posix.timespec = .{ .sec = @divTrunc(ms, 1000), .nsec = @rem(ms, 1000) * 1_000_000 };
    _ = std.posix.system.nanosleep(&request, null);
}

fn pause() void {
    var request: std.posix.timespec = .{ .sec = 0, .nsec = 1_000_000 };
    _ = std.posix.system.nanosleep(&request, null);
}

test "a planted symlink cannot open, stat or mutate a path outside the root" {
    const alloc = testing.allocator;
    var inside = try fixture(alloc);
    defer inside.deinit(alloc);
    var outside = std.testing.tmpDir(.{});
    defer outside.cleanup();
    const outside_abs = try realPath(alloc, &outside);
    defer alloc.free(outside_abs);

    try outside.dir.writeFile(testing.io, .{ .sub_path = "secret.txt", .data = "SECRET" });

    try inside.root.symLink(testing.io, outside_abs, "escape");
    try std.testing.expect(openRefused(inside.root, "escape/secret.txt"));
    switch (rootfs.confine.openObservation(inside.root.fd, "escape/secret.txt", .read)) {
        .errno => {},
        .fd => |fd| {
            _ = std.posix.system.close(fd);
            return error.TestUnexpectedResult;
        },
        .invalid_path => return error.TestUnexpectedResult,
    }
    try std.testing.expectEqual(rootfs.confine.ObservationOpen{ .errno = .NOENT }, rootfs.confine.openObservation(inside.root.fd, "missing", .read));
    try std.testing.expectEqual(rootfs.confine.ObservationOpen.invalid_path, rootfs.confine.openObservation(inside.root.fd, outside_abs, .read));
    switch (rootfs.confine.openObservation(inside.root.fd, "escape", .directory)) {
        .errno => {},
        .fd => |fd| {
            _ = std.posix.system.close(fd);
            return error.TestUnexpectedResult;
        },
        .invalid_path => return error.TestUnexpectedResult,
    }
    const stat_refused = blk: {
        _ = inside.root.stat(testing.io, "escape/secret.txt") catch |err| break :blk isRefusal(err);
        break :blk false;
    };
    try std.testing.expect(stat_refused);

    var buf: [1024]u8 = undefined;
    const target = try inside.root.readLink(testing.io, "escape", &buf);
    try std.testing.expectEqualStrings(outside_abs, target);

    const mkdir_refused = blk: {
        _ = inside.root.mkdir(testing.io, "escape/new", false, 0o700) catch |err| break :blk isRefusal(err);
        break :blk false;
    };
    try std.testing.expect(mkdir_refused);
}

test "a strict observation read refuses a symlink in any component" {
    const alloc = testing.allocator;
    var inside = try fixture(alloc);
    defer inside.deinit(alloc);
    try inside.root.mkdir(testing.io, "dir", false, 0o700);
    try inside.root.write(testing.io, "dir/file", "x", 0o600);
    try inside.root.symLink(testing.io, "dir", "via");
    try inside.root.symLink(testing.io, "dir/file", "leaf");
    switch (rootfs.confine.openObservation(inside.root.fd, "dir/file", .read_no_symlinks)) {
        .fd => |fd| _ = std.posix.system.close(fd),
        else => return error.TestUnexpectedResult,
    }
    try std.testing.expectEqual(rootfs.confine.ObservationOpen{ .errno = .LOOP }, rootfs.confine.openObservation(inside.root.fd, "via/file", .read_no_symlinks));
    try std.testing.expectEqual(rootfs.confine.ObservationOpen{ .errno = .LOOP }, rootfs.confine.openObservation(inside.root.fd, "leaf", .read_no_symlinks));
    try std.testing.expectEqual(rootfs.confine.ObservationOpen{ .errno = .LOOP }, rootfs.confine.openObservation(inside.root.fd, "via", .directory_no_symlinks));
    try std.testing.expectEqual(rootfs.confine.ObservationOpen{ .errno = .NOTDIR }, rootfs.confine.openObservation(inside.root.fd, "dir/file", .directory_no_symlinks));
    switch (rootfs.confine.openObservation(inside.root.fd, "dir", .directory_no_symlinks)) {
        .fd => |fd| _ = std.posix.system.close(fd),
        else => return error.TestUnexpectedResult,
    }
    switch (rootfs.confine.openObservation(inside.root.fd, "via/file", .read)) {
        .fd => |fd| _ = std.posix.system.close(fd),
        else => return error.TestUnexpectedResult,
    }
}

const Race = struct {
    dir: std.Io.Dir,
    outside: []const u8,
    stop: std.atomic.Value(bool) = .init(false),
    swaps: std.atomic.Value(u64) = .init(0),
    /// Opens the opener has finished. The swapper holds each state until two
    /// more finish: the first may have begun before the state changed, the
    /// second begins wholly inside it.
    opens: std.atomic.Value(u64) = .init(0),

    fn settle(ctx: *Race) void {
        const target = ctx.opens.load(.acquire) + 2;
        while (ctx.opens.load(.acquire) < target and !ctx.stop.load(.acquire)) {
            std.Thread.yield() catch {};
        }
    }

    fn swapper(ctx: *Race) void {
        while (!ctx.stop.load(.acquire)) {
            ctx.settle(); // `gate` is a directory
            ctx.dir.rename("gate", ctx.dir, "gate.real", testing.io) catch {
                pause();
                continue;
            };
            if (ctx.dir.symLink(testing.io, ctx.outside, "gate", .{})) {
                _ = ctx.swaps.fetchAdd(1, .monotonic);
                sleepMs(5);
                ctx.settle(); // `gate` is a symlink to the outside directory
            } else |_| {}
            ctx.dir.deleteFile(testing.io, "gate") catch {};
            ctx.dir.rename("gate.real", ctx.dir, "gate", testing.io) catch {};
        }
    }
};

/// One open of `gate/target` through the root. True when it opened the inside
/// file (and read INSIDE, never SECRET), false when the root refused it.
fn openGateTarget(alloc: std.mem.Allocator, root: Root) !bool {
    var file = root.openFile("gate/target") catch |err| switch (err) {
        error.AccessDenied, error.BadPathName, error.FileNotFound, error.NotDir, error.SymLinkLoop => return false,
        else => return err,
    };
    defer file.close(testing.io);
    var buffer: [64]u8 = undefined;
    var reader = file.reader(testing.io, &buffer);
    const bytes = try reader.interface.allocRemaining(alloc, .limited(64));
    defer alloc.free(bytes);
    try std.testing.expectEqualStrings("INSIDE", bytes);
    return true;
}

test "a symlink swap race cannot escape the root" {
    const alloc = testing.allocator;
    var inside = try fixture(alloc);
    defer inside.deinit(alloc);
    var outside = std.testing.tmpDir(.{});
    defer outside.cleanup();
    const outside_abs = try realPath(alloc, &outside);
    defer alloc.free(outside_abs);
    try outside.dir.writeFile(testing.io, .{ .sub_path = "target", .data = "SECRET" });

    try inside.root.mkdir(testing.io, "gate", false, 0o700);
    try inside.root.write(testing.io, "gate/target", "INSIDE", 0o600);

    var race = Race{ .dir = .{ .handle = inside.root.fd }, .outside = outside_abs };
    const thread = try std.Thread.spawn(.{}, Race.swapper, .{&race});
    defer {
        race.stop.store(true, .release);
        thread.join();
        race.dir.deleteFile(testing.io, "gate") catch {};
        race.dir.rename("gate.real", race.dir, "gate", testing.io) catch {};
    }

    // The swapper holds the directory and the symlink until the opener has
    // tried each, so both outcomes are observed whatever the scheduler does.
    // Keep going past the minimum until they have been, or fail at the deadline.
    sleepMs(50);
    const min_iterations = 800;
    const deadline_ns: i96 = 20 * std.time.ns_per_s;
    const started = std.Io.Timestamp.now(testing.io, .awake);
    var observed_inside: usize = 0;
    var refusals: usize = 0;
    var iteration: usize = 0;
    while (iteration < min_iterations or observed_inside == 0 or refusals == 0 or race.swaps.load(.monotonic) == 0) : (iteration += 1) {
        if (iteration >= min_iterations and std.Io.Timestamp.durationTo(started, std.Io.Timestamp.now(testing.io, .awake)).nanoseconds > deadline_ns) {
            std.debug.print(
                "symlink swap race: after {d} opens in {d}s the swapper completed {d} swaps; {d} opens read the inside file and {d} were refused, so both outcomes were not observed\n",
                .{ iteration, @divTrunc(deadline_ns, std.time.ns_per_s), race.swaps.load(.monotonic), observed_inside, refusals },
            );
            return error.TestUnexpectedResult;
        }
        if (try openGateTarget(alloc, inside.root)) observed_inside += 1 else refusals += 1;
        _ = race.opens.fetchAdd(1, .release);
    }
}

test "rooted mkdir rename unlink and link operations" {
    const alloc = testing.allocator;
    var inside = try fixture(alloc);
    defer inside.deinit(alloc);

    try inside.root.mkdir(testing.io, "a/b/c", true, 0o700);
    try inside.root.mkdir(testing.io, "a/b/c", true, 0o700);
    try std.testing.expectError(error.PathAlreadyExists, inside.root.mkdir(testing.io, "a", false, 0o700));
    try inside.root.write(testing.io, "a/file", "old", 0o600);
    try inside.root.write(testing.io, "a/kept", "kept", 0o600);

    try std.testing.expectError(error.PathAlreadyExists, inside.root.rename(testing.io, "a/file", "a/kept", false));
    try inside.root.rename(testing.io, "a/file", "a/kept", true);
    const moved = try content(alloc, inside.root, testing.io, "a/kept");
    defer alloc.free(moved);
    try std.testing.expectEqualStrings("old", moved);

    try inside.root.symLink(testing.io, "a/kept", "link");
    var buf: [256]u8 = undefined;
    try std.testing.expectEqualStrings("a/kept", try inside.root.readLink(testing.io, "link", &buf));
    const through_link = try content(alloc, inside.root, testing.io, "link");
    defer alloc.free(through_link);
    try std.testing.expectEqualStrings("old", through_link);

    const info = try inside.root.statNoFollow(testing.io, "link");
    try std.testing.expectEqual(std.Io.File.Kind.sym_link, info.kind);

    try inside.root.unlink(testing.io, "link");
    try std.testing.expect(!inside.root.exists(testing.io, "link"));
    try inside.root.removeDir(testing.io, "a/b/c");
    try std.testing.expect(!inside.root.exists(testing.io, "a/b/c"));
}

test "Linux confined symlinks stay usable and escaping symlinks are refused" {
    if (builtin.os.tag != .linux) {
        std.debug.print(
            "SKIP: Linux openat2 RESOLVE_BENEATH confinement case; host is {s} (macOS uses O_RESOLVE_BENEATH in the planted-symlink case above)\n",
            .{@tagName(builtin.os.tag)},
        );
        return;
    }
    const alloc = testing.allocator;
    var base = std.testing.tmpDir(.{});
    defer base.cleanup();
    const base_abs = try realPath(alloc, &base);
    defer alloc.free(base_abs);
    try base.dir.createDir(testing.io, "root", .default_dir);
    try base.dir.createDir(testing.io, "outside", .default_dir);
    try base.dir.writeFile(testing.io, .{ .sub_path = "outside/secret.txt", .data = "SECRET" });

    const root_abs = try std.fs.path.join(alloc, &.{ base_abs, "root" });
    defer alloc.free(root_abs);
    var root = try Root.open(root_abs);
    defer root.close();

    try root.mkdir(testing.io, "real", false, 0o700);
    try root.write(testing.io, "real/file.txt", "INSIDE", 0o600);
    // A sibling symlink stays on the same mount, so RESOLVE_NO_XDEV alone
    // would follow it; only RESOLVE_BENEATH refuses the `..` escape.
    try root.symLink(testing.io, "../outside", "escape");
    try root.symLink(testing.io, "real", "ok");

    try std.testing.expect(openRefused(root, "escape/secret.txt"));
    const inside_read = try content(alloc, root, testing.io, "ok/file.txt");
    defer alloc.free(inside_read);
    try std.testing.expectEqualStrings("INSIDE", inside_read);

    const stat_refused = blk: {
        _ = root.stat(testing.io, "escape/secret.txt") catch |err| break :blk isRefusal(err);
        break :blk false;
    };
    try std.testing.expect(stat_refused);
    const inside_stat = try root.stat(testing.io, "ok/file.txt");
    try std.testing.expectEqual(@as(u64, 6), inside_stat.size);

    const write_refused = blk: {
        root.write(testing.io, "escape/written.txt", "PWN", 0o600) catch |err| break :blk isRefusal(err);
        break :blk false;
    };
    try std.testing.expect(write_refused);
    try std.testing.expectError(error.FileNotFound, base.dir.statFile(testing.io, "outside/written.txt", .{}));
    try root.write(testing.io, "ok/written.txt", "OK", 0o600);
    const inside_write = try content(alloc, root, testing.io, "ok/written.txt");
    defer alloc.free(inside_write);
    try std.testing.expectEqualStrings("OK", inside_write);

    const create_refused = blk: {
        var file = root.createFile("escape/created.txt", false, 0o600) catch |err| break :blk isRefusal(err);
        file.close(testing.io);
        break :blk false;
    };
    try std.testing.expect(create_refused);
    var created = try root.createFile("ok/created.txt", false, 0o600);
    defer created.close(testing.io);
    try std.testing.expect(root.exists(testing.io, "ok/created.txt"));
}
