//! What `patches/` changes in the simulator, and two limits it leaves.
//!
//! Each task here works on a file of its own, or reads one that stays in place
//! the whole time. A real filesystem never fails either.
const std = @import("std");
const Dir = std.Io.Dir;
const Io = std.Io;
const testing = std.testing;
const patched = @import("marionette");
const unpatched = @import("marionette_unpatched");

const seeds = 200;

fn create(io: Io, name: []const u8) anyerror!void {
    const file = try Dir.cwd().createFile(io, name, .{ .exclusive = true });
    file.close(io);
}

fn createTwo(io: Io) anyerror!void {
    var a = try io.concurrent(create, .{ io, "a" });
    var b = try io.concurrent(create, .{ io, "b" });
    const first = a.await(io);
    try b.await(io);
    try first;
}

/// The inode a listing gives must be the one `stat` gives.
fn listed(io: Io) anyerror!void {
    for (0..12) |_| {
        const dir = try Dir.cwd().openDir(io, ".", .{ .iterate = true });
        defer dir.close(io);
        var entries = dir.iterate();
        const inode = if (try entries.next(io)) |entry| entry.inode else continue;
        const stat = try Dir.cwd().statFile(io, "a", .{});
        if (stat.inode != inode) return error.ListedInodeDiffers;
    }
}

fn createAndList(io: Io) anyerror!void {
    var a = try io.concurrent(create, .{ io, "a" });
    var b = try io.concurrent(listed, .{io});
    const first = a.await(io);
    try b.await(io);
    try first;
}

fn bindAndConnect(io: Io) anyerror!void {
    const address = try Io.net.UnixAddress.init("a");
    var listener = try address.listen(io, .{});
    defer listener.deinit(io);
    const stream = try address.connect(io);
    stream.close(io);
}

fn createSome(io: Io) anyerror!void {
    for ([_][]const u8{ "b", "c", "d" }) |name| try create(io, name);
}

fn bindBesideCreates(io: Io) anyerror!void {
    var a = try io.concurrent(bindAndConnect, .{io});
    var b = try io.concurrent(createSome, .{io});
    const first = a.await(io);
    try b.await(io);
    try first;
}

fn bindOnly(io: Io) anyerror!void {
    const address = try Io.net.UnixAddress.init("a");
    var listener = try address.listen(io, .{});
    listener.deinit(io);
}

fn bindAndList(io: Io) anyerror!void {
    var a = try io.concurrent(bindOnly, .{io});
    var b = try io.concurrent(listed, .{io});
    const first = a.await(io);
    try b.await(io);
    try first;
}

fn readWhole(io: Io) anyerror!void {
    const file = try Dir.cwd().openFile(io, "live", .{});
    defer file.close(io);
    var half: [16]u8 = undefined;
    for (0..2) |i| {
        if (try file.readPositionalAll(io, &half, i * half.len) != half.len) return error.ShortRead;
    }
}

fn replace(io: Io) anyerror!void {
    try Dir.cwd().rename("next", Dir.cwd(), "live", io);
}

fn remove(io: Io) anyerror!void {
    try Dir.cwd().deleteFile(io, "live");
}

fn readWhileReplacing(io: Io) anyerror!void {
    try readWhile(io, replace);
}

/// A reader that comes too late finds no file, which is right.
fn readWhileDeleting(io: Io) anyerror!void {
    readWhile(io, remove) catch |err| if (err != error.FileNotFound) return err;
}

fn readWhile(io: Io, comptime change: fn (Io) anyerror!void) anyerror!void {
    for ([_][]const u8{ "live", "next" }) |name| {
        const file = try Dir.cwd().createFile(io, name, .{});
        defer file.close(io);
        try file.writePositionalAll(io, "0123456789abcdef0123456789abcdef", 0);
    }
    var reader = try io.concurrent(readWhole, .{io});
    var writer = try io.concurrent(change, .{io});
    const read = reader.await(io);
    try writer.await(io);
    try read;
}

const Counts = struct { failed: usize = 0, named: usize = 0 };

/// Run `scenario` under 200 seeds with varied disk latency, and count the
/// failures and those with the error `name`.
fn sweep(comptime mar: type, comptime scenario: fn (Io) anyerror!void, name: []const u8) !Counts {
    const App = struct {
        const Case = mar.SimCase(@This());

        fn init(_: mar.Sim) @This() {
            return .{};
        }
        fn run(case: *Case) !void {
            try scenario(case.env().io());
        }
        const Harness = mar.Harness(.{
            .init = init,
            .scenario = run,
            .simulate = mar.World.SimulateOptions{ .disk = .{
                .sector_size = 16,
                .latency_jitter_ns = 100 * mar.default_tick_ns,
            } },
        });
    };
    var counts: Counts = .{};
    for (0..seeds) |seed| {
        var report = try App.Harness.run(testing.allocator, .{ .seed = seed });
        defer report.deinit();
        if (report != .failed) continue;
        counts.failed += 1;
        const actual = report.failed.error_name orelse "";
        if (std.mem.eql(u8, actual, name)) counts.named += 1;
    }
    return counts;
}

fn expectOnlyUnpatchedFails(comptime scenario: fn (Io) anyerror!void, name: []const u8, expected: Counts) !void {
    try testing.expectEqual(expected, try sweep(unpatched, scenario, name));
    try testing.expectEqual(Counts{}, try sweep(patched, scenario, name));
}

test "patch 0001: two tasks can each create a file of their own" {
    try expectOnlyUnpatchedFails(createTwo, "FileNotFound", .{ .failed = 10, .named = 10 });
}

test "patch 0001: a listing gives a new file's real inode" {
    try expectOnlyUnpatchedFails(createAndList, "ListedInodeDiffers", .{ .failed = 87, .named = 87 });
}

test "patch 0001: a Unix socket can be bound beside tasks that create files" {
    // The others are the creating task's `FileNotFound`.
    try expectOnlyUnpatchedFails(bindBesideCreates, "ConnectionRefused", .{ .failed = 57, .named = 25 });
}

test "patch 0001: a listing gives a new socket's real inode" {
    try expectOnlyUnpatchedFails(bindAndList, "ListedInodeDiffers", .{ .failed = 87, .named = 87 });
}

// The next two tests hold behavior that no real filesystem has. When one of
// them fails after an update, upstream fixed it: delete the test and its entry
// in the README.

test "limit: replacing or deleting a file closes the handles that are open on it" {
    inline for (.{ readWhileReplacing, readWhileDeleting }) |scenario| {
        const counts = try sweep(patched, scenario, "NotOpenForReading");
        try testing.expect(counts.named != 0);
        try testing.expectEqual(counts.failed, counts.named);
    }
}

test "limit: deleting entries during a listing hides others from it" {
    var world = try patched.World.init(testing.allocator, .{ .seed = 1 });
    defer world.deinit();
    const sim = try world.simulate(.{});
    try testing.expectEqual(20, try leftAfterDeletingListed(sim.env.io(), Dir.cwd()));

    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try testing.expectEqual(0, try leftAfterDeletingListed(testing.io, tmp.dir));
}

/// Create 40 files, delete each one a listing gives, and count the rest.
fn leftAfterDeletingListed(io: Io, root: Dir) !usize {
    var name: [8]u8 = undefined;
    for (0..40) |i| {
        const file = try root.createFile(io, try std.fmt.bufPrint(&name, "f{d}", .{i}), .{});
        file.close(io);
    }
    const dir = try root.openDir(io, ".", .{ .iterate = true });
    defer dir.close(io);
    var entries = dir.iterate();
    while (try entries.next(io)) |entry| try root.deleteFile(io, entry.name);

    const rest = try root.openDir(io, ".", .{ .iterate = true });
    defer rest.close(io);
    entries = rest.iterate();
    var left: usize = 0;
    while (try entries.next(io)) |_| left += 1;
    return left;
}
