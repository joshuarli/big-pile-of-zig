//! Acceptance: a staged publish over zio's real `std.Io` is swept through
//! every single fault, and no failure leaves a partial destination file.
const std = @import("std");
const zio = @import("zio");
const shakedown = @import("shakedown");
const Io = std.Io;

const payload = "the complete staged contents\n";

const Save = struct {
    dir: Io.Dir,
    base: Io,
    gpa: std.mem.Allocator = undefined,

    fn remove(s: *Save, name: []const u8) !void {
        s.dir.deleteFile(s.base, name) catch |err| switch (err) {
            error.FileNotFound => {},
            else => return err,
        };
    }

    pub fn setUp(s: *Save, fio: *shakedown.FaultIo) !void {
        try s.remove("dst.tmp");
        try s.remove("dst.txt");
        s.gpa = try fio.allocator(std.testing.allocator);
    }

    pub fn run(s: *Save, io: Io) !void {
        const bytes = try s.gpa.dupe(u8, payload);
        defer s.gpa.free(bytes);

        var open: ?Io.File = try s.dir.createFile(io, "dst.tmp", .{});
        errdefer if (open) |file| file.close(io);
        try open.?.writePositionalAll(io, bytes, 0);
        try open.?.sync(io);
        open.?.close(io);
        open = null;
        try s.dir.rename("dst.tmp", s.dir, "dst.txt", io);
    }

    fn complete(s: *Save, io: Io) !void {
        var buffer: [64]u8 = undefined;
        const got = try s.dir.readFile(io, "dst.txt", &buffer);
        try std.testing.expectEqualStrings(payload, got);
    }

    pub fn check(s: *Save, io: Io, result: anyerror!void, injected: ?shakedown.Injected) !void {
        _ = io;
        _ = injected;
        // Judge on the base Io: a check call through the faulted Io would
        // become a step no faulted run replays.
        _ = result catch {
            // A failed publish must leave either no destination or the whole
            // payload there: never a truncated or partially written file.
            _ = s.dir.statFile(s.base, "dst.txt", .{}) catch |err| switch (err) {
                error.FileNotFound => return,
                else => return err,
            };
            try s.complete(s.base);
            return;
        };
        try s.complete(s.base);
    }

    pub fn tearDown(s: *Save) void {
        s.remove("dst.tmp") catch {};
        s.remove("dst.txt") catch {};
    }
};

test "everyFault reports every injected site with its seed and no partial destination survives a fault" {
    const rt = try zio.Runtime.init(std.testing.allocator, .{});
    defer rt.deinit();
    const io = rt.io();

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var save: Save = .{ .dir = tmp.dir, .base = io };

    const seed: u64 = 0x5eed;
    var diagnostics: shakedown.EveryFaultReport = .{};
    var report = shakedown.everyFault(std.testing.allocator, io, &save, .{
        .random_seed = seed,
        .lost_answers = &.{@as(anyerror, error.InputOutput)},
        .diagnostics = &diagnostics,
    }) catch |err| {
        if (diagnostics.failure) |failure| {
            std.debug.print("everyFault failure: {s} at step {d}, difference {?}, trace:\n{s}\n", .{
                @errorName(failure.err),
                if (failure.injected) |injected| injected.step else 0,
                failure.difference,
                failure.trace,
            });
        }
        diagnostics.deinit();
        return err;
    };
    defer report.deinit();

    try std.testing.expect(report.steps > 0);
    try std.testing.expect(report.sites.len > 0);
    try std.testing.expectEqual(@as(u64, seed), report.seed);
    try std.testing.expectEqual(report.runs, report.sites.len + 1);

    var saw_create = false;
    var saw_write = false;
    var saw_sync = false;
    var saw_rename = false;
    for (report.sites) |site| {
        std.debug.print("seed 0x{x:0>16} step {d:>3} call {s} fault {s}\n", .{
            report.seed,
            site.step,
            @tagName(site.call),
            @tagName(std.meta.activeTag(site.fault)),
        });
        switch (site.call) {
            .dirCreateFile => saw_create = true,
            .fileWritePositional => saw_write = true,
            .fileSync => saw_sync = true,
            .dirRename => saw_rename = true,
            else => {},
        }
    }
    try std.testing.expect(saw_create and saw_write and saw_sync and saw_rename);
}

test {
    _ = @import("shakedown");
}
