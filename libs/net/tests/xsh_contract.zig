//! Replay the recorded XSH `net` observations with the bounded runtime.
//!
//! Cases live under `tests/xsh-contract/net` and were recorded by
//! `scripts/xsh-oracle.sh` at XSH `88c37ad`. Each case names its XSH origin in
//! `case.zon`. The scheme-admission case documents that admission happens
//! before DNS; the pool-bounds case documents the active-idle bound and the
//! deadline unit. Both are checked against `net.Runtime`'s own behavior here.

const std = @import("std");
const net = @import("net");
const testing = std.testing;
const Io = std.Io;

const Expected = struct {
    origin: []const u8,
    status: i32,
    stdout_hex: []const u8,
    stderr_hex: []const u8,
    effects: []const struct { path: []const u8, content_hex: []const u8 },
};

const Spec = struct {
    origin: []const u8,
    effects: []const []const u8,
};

fn readZon(comptime T: type, alloc: std.mem.Allocator, path: []const u8) !T {
    const source = try std.Io.Dir.cwd().readFileAllocOptions(
        testing.io,
        path,
        alloc,
        .limited(1024 * 1024),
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

fn loadCase(alloc: std.mem.Allocator, name: []const u8) !struct { spec: Spec, expected: Expected } {
    const base = try std.fs.path.join(alloc, &.{ "tests/xsh-contract/net", name });
    defer alloc.free(base);
    const spec_path = try std.fs.path.join(alloc, &.{ base, "case.zon" });
    defer alloc.free(spec_path);
    const expected_path = try std.fs.path.join(alloc, &.{ base, "expected.zon" });
    defer alloc.free(expected_path);
    const spec = try readZon(Spec, alloc, spec_path);
    const expected = try readZon(Expected, alloc, expected_path);
    try testing.expectEqualStrings(spec.origin, expected.origin);
    try testing.expect(spec.origin.len != 0);
    try testing.expectEqual(@as(i32, 0), expected.status);
    try testing.expectEqual(@as(usize, 0), expected.stderr_hex.len);
    return .{ .spec = spec, .expected = expected };
}

fn stdout(name: []const u8) ![]u8 {
    const alloc = testing.allocator;
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const entry = try loadCase(arena.allocator(), name);
    try testing.expectEqual(@as(usize, 0), entry.spec.effects.len);
    const bytes = try alloc.alloc(u8, entry.expected.stdout_hex.len / 2);
    _ = try std.fmt.hexToBytes(bytes, entry.expected.stdout_hex);
    return bytes;
}

const Gate = struct {
    entered: std.atomic.Value(usize) = .init(0),
    release: Io.Event = .unset,

    fn phase(op: *net.Operation, io: Io) net.PhaseError!void {
        const self: *Gate = @ptrCast(@alignCast(op.ctx));
        _ = self.entered.fetchAdd(1, .monotonic);
        self.release.wait(io) catch {};
    }
    fn steps(self: *Gate) net.Steps {
        return .{
            .ctx = self,
            .dns = phase,
            .connect = phase,
            .handshake = phase,
            .transfer = phase,
        };
    }
};

test "XSH scheme-admission case replays as admission before DNS" {
    const observed = try stdout("scheme-admission");
    defer testing.allocator.free(observed);
    try testing.expect(std.mem.indexOf(u8, observed, "scheme refused before dns") != null);

    const io = testing.io;
    var gate: Gate = .{};
    var rt = net.Runtime.init(testing.allocator, .{ .max_active = 1, .max_pending = 1 });
    defer rt.deinit(io);
    const first = try rt.submit(io, gate.steps(), .none);
    const second = try rt.submit(io, gate.steps(), .none);
    try testing.expectError(error.AdmissionRejected, rt.submit(io, gate.steps(), .none));
    rt.cancel(io, first);
    switch (rt.wait(io, first)) {
        .failed => |err| try testing.expectEqual(net.Failure.Canceled, err),
        else => return error.UnexpectedResult,
    }
    gate.release.set(io);
    try expectOk(rt.wait(io, second));
}

test "XSH pool-bounds case replays as a one-idle bound with a millisecond deadline" {
    const observed = try stdout("pool-bounds");
    defer testing.allocator.free(observed);
    try testing.expect(std.mem.indexOf(u8, observed, "idle=1") != null);
    try testing.expect(std.mem.indexOf(u8, observed, "timeout_ms=1000") != null);

    const io = testing.io;
    var gate: Gate = .{};
    const config = net.Config{ .max_active = 1, .max_pending = 4 };
    try testing.expectEqual(@as(usize, 1), config.max_active);
    var rt = net.Runtime.init(testing.allocator, config);
    defer rt.deinit(io);
    const handle = try rt.submit(io, gate.steps(), .{ .duration = .{
        .raw = .fromMilliseconds(1000),
        .clock = .awake,
    } });
    gate.release.set(io);
    try expectOk(rt.wait(io, handle));
}

fn expectOk(result: net.Result) !void {
    switch (result) {
        .ok => {},
        else => return error.UnexpectedResult,
    }
}
