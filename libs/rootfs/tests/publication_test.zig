//! Acceptance: staged publication over zio's real `std.Io` survives a fault
//! at every site, and each policy honors an existing destination.
const std = @import("std");
const zio = @import("zio");
const shakedown = @import("shakedown");
const rootfs = @import("rootfs");
const Root = rootfs.Root;
const publication = rootfs.publication;
const Io = std.Io;
const testing = std.testing;

const payload = "the complete staged contents\n";
const previous = "old contents\n";
const name = "dst.txt";

const Save = struct {
    root: Root,
    base: Io,

    fn cleanup(s: *Save) void {
        var dir: Io.Dir = .{ .handle = s.root.fd };
        dir.deleteFile(s.base, name) catch {};
        var iterator = dir.iterate();
        while (iterator.next(s.base) catch null) |entry| {
            if (std.mem.startsWith(u8, entry.name, ".tmp-"))
                dir.deleteFile(s.base, entry.name) catch {};
        }
    }

    pub fn setUp(s: *Save, fio: *shakedown.FaultIo) !void {
        _ = fio;
        s.cleanup();
        try s.root.write(s.base, name, previous, 0o600);
    }

    pub fn run(s: *Save, io: Io) !void {
        _ = try publication.writeFile(io, s.root, name, payload, .{
            .policy = .replace,
            .permissions = .fromMode(0o600),
        });
    }

    pub fn check(s: *Save, io: Io, result: anyerror!void, injected: ?shakedown.Injected) !void {
        _ = io;
        _ = injected;
        _ = result catch {};
        const bytes = s.root.readAlloc(s.base, testing.allocator, name, 4096) catch |err| switch (err) {
            error.FileNotFound => return,
            else => return err,
        };
        defer testing.allocator.free(bytes);
        if (std.mem.eql(u8, bytes, previous) or std.mem.eql(u8, bytes, payload)) return;
        std.debug.print("torn destination: {s}\n", .{bytes});
        return error.TornDestination;
    }

    pub fn tearDown(s: *Save) void {
        s.cleanup();
    }
};

fn testRoot(alloc: std.mem.Allocator) !struct { root: Root, path: []u8, tmp: std.testing.TmpDir } {
    var tmp = std.testing.tmpDir(.{});
    const rel = try std.fs.path.join(alloc, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer alloc.free(rel);
    const resolved = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, rel, alloc);
    defer alloc.free(resolved);
    const abs = try alloc.dupe(u8, resolved);
    return .{ .root = try Root.open(abs), .path = abs, .tmp = tmp };
}

fn release(holder: anytype) void {
    holder.root.close();
    testing.allocator.free(holder.path);
    holder.tmp.cleanup();
}

test "every fault leaves the old or the new published file" {
    const rt = try zio.Runtime.init(testing.allocator, .{});
    defer rt.deinit();
    const io = rt.io();

    var holder = try testRoot(testing.allocator);
    defer release(&holder);
    var save: Save = .{ .root = holder.root, .base = io };

    const seed: u64 = 0xb029;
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

    var saw_create = false;
    var saw_write = false;
    var saw_sync = false;
    var saw_rename = false;
    for (report.sites) |site| {
        switch (site.call) {
            .dirCreateFile => saw_create = true,
            .fileWritePositional => saw_write = true,
            .fileSync => saw_sync = true,
            .dirRename => saw_rename = true,
            else => {},
        }
    }
    try testing.expect(saw_create and saw_write and saw_sync and saw_rename);
}

test "replace create and keep policies honor the existing name" {
    var holder = try testRoot(testing.allocator);
    defer release(&holder);
    const io = testing.io;

    const first = try publication.writeFile(io, holder.root, "policy.txt", "first", .{ .policy = .replace });
    try testing.expect(first.published);

    const kept = try publication.writeFile(io, holder.root, "policy.txt", "second", .{ .policy = .keep });
    try testing.expect(!kept.published);
    try testing.expect(kept.kept_existing);
    const after_keep = try holder.root.readAlloc(io, testing.allocator, "policy.txt", 64);
    defer testing.allocator.free(after_keep);
    try testing.expectEqualStrings("first", after_keep);

    try testing.expectError(error.PathAlreadyExists, publication.writeFile(io, holder.root, "policy.txt", "third", .{ .policy = .create }));
    const after_create = try holder.root.readAlloc(io, testing.allocator, "policy.txt", 64);
    defer testing.allocator.free(after_create);
    try testing.expectEqualStrings("first", after_create);

    try holder.root.symLink(io, "policy.txt", "link");
    try testing.expectError(error.InvalidTarget, publication.writeFile(io, holder.root, "link", "bad", .{
        .policy = .replace,
        .require_regular_or_absent = true,
    }));
    const through_link = try holder.root.readAlloc(io, testing.allocator, "link", 64);
    defer testing.allocator.free(through_link);
    try testing.expectEqualStrings("first", through_link);

    const created = try publication.writeFile(io, holder.root, "new.txt", "fresh", .{ .policy = .create });
    try testing.expect(created.published);
    const fresh = try holder.root.readAlloc(io, testing.allocator, "new.txt", 64);
    defer testing.allocator.free(fresh);
    try testing.expectEqualStrings("fresh", fresh);
}

test "a publication that cannot stage its file closes the parent directory" {
    var holder = try testRoot(testing.allocator);
    defer release(&holder);
    const before = std.c.dup(0);
    _ = std.c.close(before);
    try testing.expectError(error.NameTooLong, publication.writeFile(testing.io, holder.root, name, payload, .{
        .policy = .replace,
        .temp_prefix = &@as([250]u8, @splat('x')),
    }));
    const after = std.c.dup(0);
    _ = std.c.close(after);
    try testing.expectEqual(before, after);
}

test {
    _ = zio;
    _ = shakedown;
}
