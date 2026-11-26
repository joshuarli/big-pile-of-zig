//! Acceptance for the tree transfer engine: copy accounting, hardlinks,
//! symlinks, raw names, sparse data, bounded workers, collision policy,
//! staging, quarantine, recovery, and a fault at every journal site.
const std = @import("std");
const zio = @import("zio");
const shakedown = @import("shakedown");
const rootfs = @import("rootfs");
const Root = rootfs.Root;
const transfer = rootfs.transfer;
const preservation = rootfs.preservation;
const sparse = rootfs.sparse;
const Io = std.Io;
const testing = std.testing;

extern "c" fn mkfifo(path: [*:0]const u8, mode: c_uint) c_int;

const Holder = struct {
    tmp: std.testing.TmpDir,
    root: Root,
    path: []u8,

    fn init(allocator: std.mem.Allocator) !Holder {
        var tmp = std.testing.tmpDir(.{});
        const rel = try std.fs.path.join(allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path });
        defer allocator.free(rel);
        const resolved = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, rel, allocator);
        defer allocator.free(resolved);
        return .{ .tmp = tmp, .root = try Root.open(resolved), .path = try allocator.dupe(u8, resolved) };
    }

    fn deinit(self: *Holder, allocator: std.mem.Allocator) void {
        self.root.close();
        allocator.free(self.path);
        self.tmp.cleanup();
    }

    fn absolute(self: *const Holder, allocator: std.mem.Allocator, relative: []const u8) ![:0]u8 {
        const joined = try std.fs.path.join(allocator, &.{ self.path, relative });
        defer allocator.free(joined);
        const fixed = try std.posix.toPosixPath(joined);
        const length = std.mem.indexOfScalar(u8, &fixed, 0).?;
        return allocator.dupeSentinel(u8, fixed[0..length], 0);
    }
};

fn contents(allocator: std.mem.Allocator, io: Io, root: Root, path: []const u8) ![]u8 {
    return root.readAlloc(io, allocator, path, 1024 * 1024);
}

fn quarantineCount(allocator: std.mem.Allocator, io: Io, root: Root) !usize {
    _ = allocator;
    var dir: Io.Dir = .{ .handle = root.fd };
    var iterator = dir.iterate();
    var count: usize = 0;
    while (try iterator.next(io)) |entry| {
        if (std.mem.startsWith(u8, entry.name, transfer.quarantine_prefix)) count += 1;
    }
    return count;
}

fn transferOptions() transfer.EngineOptions {
    return .{ .jobs = 1 };
}

test "copyData counts logical streamed and hole bytes and refuses short or cancelled work" {
    const allocator = testing.allocator;
    const io = testing.io;
    var holder = try Holder.init(allocator);
    defer holder.deinit(allocator);

    try holder.root.write(io, "short", "five", 0o600);
    var source = try holder.root.openFile("short");
    defer source.close(io);
    var dest = try holder.root.createFile("dest", true, 0o600);
    defer dest.close(io);

    var cancel: transfer.Cancellation = .{};
    var scratch: [4]u8 = undefined;
    try testing.expectError(error.Unexpected, transfer.copyData(allocator, io, source.handle, dest.handle, 6, &scratch, &cancel));

    cancel.cancel();
    try testing.expectError(error.Canceled, transfer.copyData(allocator, io, source.handle, dest.handle, 4, &scratch, &cancel));
    try testing.expectEqual(transfer.CancelReason.user, cancel.reason().?);

    var output_cancel: transfer.Cancellation = .{};
    output_cancel.cancelForOutput();
    try testing.expectError(error.Canceled, transfer.copyData(allocator, io, source.handle, dest.handle, 4, &scratch, &output_cancel));
    cancel.cancel();
    try testing.expectEqual(transfer.CancelReason.user, cancel.reason().?);

    const size: u64 = 1024 * 1024;
    try holder.root.write(io, "sparse", "", 0o600);
    var writer = try holder.root.createFile("sparse", true, 0o600);
    try writer.writePositionalAll(io, "head", 0);
    try writer.writePositionalAll(io, "tail", size - 4);
    writer.close(io);
    var sparse_source = try holder.root.openFile("sparse");
    defer sparse_source.close(io);
    var sparse_dest = try holder.root.createFile("sparse-dest", true, 0o600);
    defer sparse_dest.close(io);
    var chunk: [4096]u8 = undefined;
    var fresh: transfer.Cancellation = .{};
    const stats = try transfer.copyData(allocator, io, sparse_source.handle, sparse_dest.handle, size, &chunk, &fresh);
    try testing.expectEqual(size, stats.logical_bytes);
    try testing.expectEqual(size, stats.streamed_bytes + stats.hole_bytes);
    const source_bytes = try contents(allocator, io, holder.root, "sparse");
    defer allocator.free(source_bytes);
    const dest_bytes = try contents(allocator, io, holder.root, "sparse-dest");
    defer allocator.free(dest_bytes);
    try testing.expectEqualSlices(u8, source_bytes, dest_bytes);

    var progress: transfer.Progress = .{};
    progress.record(stats);
    progress.record(stats);
    try testing.expectEqual(size * 2, progress.logical_bytes);
    try testing.expectEqual(progress.logical_bytes, progress.streamed_bytes + progress.hole_bytes);

    const source_holes = try sparse.capture(allocator, sparse_source.handle, size);
    defer allocator.free(@constCast(source_holes));
    const dest_holes = try sparse.capture(allocator, sparse_dest.handle, size);
    defer allocator.free(@constCast(dest_holes));
    try testing.expectEqual(source_holes.len, dest_holes.len);
}

test "transferTree preserves bytes symlinks hardlinks raw names and nested directories" {
    const allocator = testing.allocator;
    const io = testing.io;
    var holder = try Holder.init(allocator);
    defer holder.deinit(allocator);

    try holder.root.mkdir(io, "source", false, 0o755);
    const payload = "ordinary bytes\x00\xff";
    try holder.root.write(io, "source/file", payload, 0o640);
    const link_source = try holder.root.parent(io, "source/file", true);
    defer link_source.close(io);
    const alias_parent = try holder.root.parent(io, "source/alias", true);
    defer alias_parent.close(io);
    try link_source.dir.hardLink(link_source.name, alias_parent.dir, alias_parent.name, io, .{});
    try holder.root.symLink(io, "file", "source/link");
    try holder.root.mkdir(io, "source/nested", false, 0o750);
    try holder.root.write(io, "source/nested/leaf", "nested bytes", 0o600);

    var raw_supported = true;
    const raw_path = try std.fs.path.join(allocator, &.{ "source", "raw\xff\n" });
    defer allocator.free(raw_path);
    holder.root.write(io, raw_path, "raw bytes\x00\xff", 0o600) catch |err| switch (err) {
        error.BadPathName, error.Unexpected => raw_supported = false,
        else => return err,
    };
    if (raw_supported) {
        const raw_source = try holder.root.parent(io, raw_path, true);
        defer raw_source.close(io);
        const scoped = try holder.root.parent(io, "source/raw-alias", true);
        defer scoped.close(io);
        try raw_source.dir.hardLink(raw_source.name, scoped.dir, scoped.name, io, .{});
    }

    var progress: transfer.Progress = .{};
    var cancel: transfer.Cancellation = .{};
    try transfer.transferTree(.{
        .root = holder.root,
        .io = io,
        .allocator = allocator,
        .source = "source",
        .destination = "destination",
        .options = transferOptions(),
        .cancellation = &cancel,
        .progress = &progress,
    });

    const copied = try contents(allocator, io, holder.root, "destination/file");
    defer allocator.free(copied);
    try testing.expectEqualStrings(payload, copied);
    var link_buffer: [1024]u8 = undefined;
    const link_target = try holder.root.readLink(io, "destination/link", &link_buffer);
    try testing.expectEqualStrings("file", link_target);
    const original_obs = try transfer.observeEntry(holder.root, io, "destination/file");
    const alias_obs = try transfer.observeEntry(holder.root, io, "destination/alias");
    try testing.expectEqual(original_obs.identity.inode, alias_obs.identity.inode);
    try testing.expectEqual(@as(u64, 2), original_obs.links);
    const leaf = try contents(allocator, io, holder.root, "destination/nested/leaf");
    defer allocator.free(leaf);
    try testing.expectEqualStrings("nested bytes", leaf);
    if (raw_supported) {
        const raw_dest = try std.fs.path.join(allocator, &.{ "destination", "raw\xff\n" });
        defer allocator.free(raw_dest);
        const raw_bytes = try contents(allocator, io, holder.root, raw_dest);
        defer allocator.free(raw_bytes);
        try testing.expectEqualStrings("raw bytes\x00\xff", raw_bytes);
        const raw_alias = try transfer.observeEntry(holder.root, io, "destination/raw-alias");
        try testing.expectEqual((try transfer.observeEntry(holder.root, io, raw_dest)).identity.inode, raw_alias.identity.inode);
    }
    try testing.expectEqual(progress.discovered_files, progress.completed_files);
    try testing.expectEqual(@as(u64, 0), progress.failed_files);
    try testing.expectEqual(@as(u64, payload.len), progress.logical_bytes - "nested bytes".len - (if (raw_supported) @as(u64, "raw bytes\x00\xff".len) else 0));
}

test "transferTree refuses unsupported objects and a destination inside the source before mutation" {
    const allocator = testing.allocator;
    const io = testing.io;
    var holder = try Holder.init(allocator);
    defer holder.deinit(allocator);
    try holder.root.mkdir(io, "source", false, 0o755);
    try holder.root.write(io, "source/readonly", "read-only bytes", 0o444);
    const fifo = try holder.absolute(allocator, "source/pipe");
    defer allocator.free(fifo);
    try testing.expectEqual(@as(c_int, 0), mkfifo(fifo, 0o600));

    var cancel: transfer.Cancellation = .{};
    var progress: transfer.Progress = .{};
    try testing.expectError(error.Unsupported, transfer.transferTree(.{
        .root = holder.root,
        .io = io,
        .allocator = allocator,
        .source = "source",
        .destination = "destination",
        .options = transferOptions(),
        .cancellation = &cancel,
        .progress = &progress,
    }));
    try testing.expect(!holder.root.exists(io, "destination"));
    const source_bytes = try contents(allocator, io, holder.root, "source/readonly");
    defer allocator.free(source_bytes);
    try testing.expectEqualStrings("read-only bytes", source_bytes);

    try testing.expectError(error.InvalidInput, transfer.planExact(allocator, holder.root, io, "source", "source/copy", .{}));
    try testing.expect(!holder.root.exists(io, "source/copy"));
}

test "worker budget bounds explicit and implicit parallelism" {
    try testing.expectError(error.InvalidInput, transfer.workerCount(.{ .jobs = transfer.max_jobs + 1 }));
    try testing.expectError(error.InvalidInput, transfer.workerCount(.{ .jobs = 0 }));
    try testing.expectError(error.SystemResources, transfer.workerCount(.{ .descriptors = transfer.min_descriptors - 1 }));
    try testing.expectError(error.InvalidInput, transfer.workerCount(.{ .descriptors = 44, .jobs = 3 }));
    try testing.expectEqual(@as(usize, 2), try transfer.workerCount(.{ .descriptors = 44, .jobs = 2 }));
    try testing.expectEqual(@as(usize, 2), try transfer.workerCount(.{ .descriptors = 44 }));
    try testing.expectEqual(@as(usize, transfer.max_jobs), try transfer.workerCount(.{}));

    const allocator = testing.allocator;
    const io = testing.io;
    var holder = try Holder.init(allocator);
    defer holder.deinit(allocator);
    try holder.root.mkdir(io, "source", false, 0o755);
    for (0..12) |index| {
        const path = try std.fmt.allocPrint(allocator, "source/file-{d:0>2}", .{index});
        defer allocator.free(path);
        try holder.root.write(io, path, "payload", 0o600);
    }
    var cancel: transfer.Cancellation = .{};
    var progress: transfer.Progress = .{};
    try transfer.transferTree(.{
        .root = holder.root,
        .io = io,
        .allocator = allocator,
        .source = "source",
        .destination = "destination",
        .options = .{ .jobs = 2, .descriptors = 44 },
        .cancellation = &cancel,
        .progress = &progress,
    });
    try testing.expectEqual(@as(u64, 13), progress.completed_files);
    for (0..12) |index| {
        const path = try std.fmt.allocPrint(allocator, "destination/file-{d:0>2}", .{index});
        defer allocator.free(path);
        const bytes = try contents(allocator, io, holder.root, path);
        defer allocator.free(bytes);
        try testing.expectEqualStrings("payload", bytes);
    }
}

test "mount identity and observations distinguish version drift from identity" {
    const allocator = testing.allocator;
    const io = testing.io;
    var holder = try Holder.init(allocator);
    defer holder.deinit(allocator);
    const first = try transfer.mountId(holder.root.fd);
    const second = try transfer.mountId(holder.root.fd);
    try testing.expectEqual(first.device, second.device);
    try testing.expectEqual(first.mount_id, second.mount_id);

    try holder.root.write(io, "file", "before", 0o600);
    const observed = try transfer.observeEntry(holder.root, io, "file");
    const again = try transfer.observeEntry(holder.root, io, "file");
    try testing.expect(observed.sameVersion(again));
    try testing.expect(observed.sameIdentity(again));
    var source = try holder.root.openFile("file");
    defer source.close(io);
    try source.setPermissions(io, .fromMode(0o640));
    const changed = try transfer.observeFd(io, source.handle);
    try testing.expect(!observed.sameVersion(changed));
    try testing.expect(observed.sameIdentity(changed));
    _ = preservation;
}

var injected_boundary: transfer.Boundary = .session_started;

fn boundaryAuthorize(at: transfer.Boundary) anyerror!void {
    if (at == injected_boundary) return error.Injected;
}

test "a failure at every staging and journal boundary leaves a complete or recoverable destination" {
    const allocator = testing.allocator;
    const io = testing.io;
    var seen_recovered = false;
    var seen_retained = false;
    var seen_complete = false;
    for (0..@typeInfo(transfer.Boundary).@"enum".field_names.len) |index| {
        const boundary: transfer.Boundary = @enumFromInt(index);
        var holder = try Holder.init(allocator);
        defer holder.deinit(allocator);
        try holder.root.write(io, "destination", "old bytes", 0o600);
        try holder.root.write(io, "source", "new bytes", 0o600);
        injected_boundary = boundary;
        var cancel: transfer.Cancellation = .{};
        var progress: transfer.Progress = .{};
        transfer.publishTree(.{
            .root = holder.root,
            .io = io,
            .allocator = allocator,
            .source = "source",
            .destination = "destination",
            .action = .replace,
            .options = transferOptions(),
            .cancellation = &cancel,
            .progress = &progress,
            .authorize = boundaryAuthorize,
        }) catch |err| {
            try testing.expectEqual(error.Injected, err);
        };
        const recovered = try transfer.recover(io, holder.root, allocator);
        const bytes = try contents(allocator, io, holder.root, "destination");
        defer allocator.free(bytes);
        const complete = std.mem.eql(u8, bytes, "old bytes") or std.mem.eql(u8, bytes, "new bytes");
        try testing.expect(complete);
        if (complete) seen_complete = true;
        if (recovered.recovered != 0) seen_recovered = true;
        if (recovered.retained != 0) seen_retained = true;
        try testing.expect(recovered.recovered != 0 or recovered.retained != 0 or complete);
        const second = try transfer.recover(io, holder.root, allocator);
        try testing.expectEqual(@as(usize, 0), second.recovered + second.retained);
    }
    try testing.expect(seen_complete);
    try testing.expect(seen_recovered);
    try testing.expect(!seen_retained or seen_recovered or seen_complete);
}

test "collision policies decide before mutation and replacement publishes a whole tree" {
    const allocator = testing.allocator;
    const io = testing.io;
    var holder = try Holder.init(allocator);
    defer holder.deinit(allocator);
    try holder.root.write(io, "source", "new bytes", 0o600);
    try holder.root.write(io, "target", "old bytes", 0o600);
    const source_obs = try transfer.observeEntry(holder.root, io, "source");
    const target_obs = try transfer.observeEntry(holder.root, io, "target");
    try testing.expectEqual(transfer.Action.replace, try transfer.decide(source_obs, .{ .existing = target_obs }, .{ .collision = .replace }));
    try testing.expectEqual(transfer.Action.skip, try transfer.decide(source_obs, .{ .existing = target_obs }, .{ .collision = .skip }));
    try testing.expectError(error.PathAlreadyExists, transfer.decide(source_obs, .{ .existing = target_obs }, .{}));
    try testing.expectEqual(transfer.Action.transfer, try transfer.decide(source_obs, .absent, .{}));
    try testing.expectEqual(transfer.Action.same_entry, try transfer.decide(source_obs, .same_entry, .{}));

    var plan = try transfer.planExact(allocator, holder.root, io, "source", "target", .{ .collision = .replace });
    defer plan.deinit(allocator);
    try testing.expectEqual(@as(usize, 1), plan.operands.len);
    try testing.expectEqual(transfer.Action.replace, plan.operands[0].action);

    var cancel: transfer.Cancellation = .{};
    var progress: transfer.Progress = .{};
    try transfer.publishTree(.{
        .root = holder.root,
        .io = io,
        .allocator = allocator,
        .source = "source",
        .destination = "target",
        .action = .replace,
        .expected_source = source_obs,
        .expected_destination = target_obs,
        .options = transferOptions(),
        .cancellation = &cancel,
        .progress = &progress,
    });
    const bytes = try contents(allocator, io, holder.root, "target");
    defer allocator.free(bytes);
    try testing.expectEqualStrings("new bytes", bytes);
    const retained = try contents(allocator, io, holder.root, "source");
    defer allocator.free(retained);
    try testing.expectEqualStrings("new bytes", retained);
    try testing.expectEqual(@as(usize, 0), try quarantineCount(allocator, io, holder.root));
}

test "cancellation before publication leaves the old destination and no staging artifacts" {
    const allocator = testing.allocator;
    const io = testing.io;
    var holder = try Holder.init(allocator);
    defer holder.deinit(allocator);
    try holder.root.write(io, "source", "new", 0o600);
    try holder.root.write(io, "destination", "old", 0o600);
    var cancel: transfer.Cancellation = .{};
    cancel.cancel();
    var progress: transfer.Progress = .{};
    try testing.expectError(error.Canceled, transfer.publishTree(.{
        .root = holder.root,
        .io = io,
        .allocator = allocator,
        .source = "source",
        .destination = "destination",
        .action = .replace,
        .options = transferOptions(),
        .cancellation = &cancel,
        .progress = &progress,
    }));
    const bytes = try contents(allocator, io, holder.root, "destination");
    defer allocator.free(bytes);
    try testing.expectEqualStrings("old", bytes);
    _ = try transfer.recover(io, holder.root, allocator);
    try testing.expectEqual(@as(usize, 0), try quarantineCount(allocator, io, holder.root));
}

const FaultSave = struct {
    root: Root,
    base: Io,
    allocator: std.mem.Allocator,

    fn cleanup(self: *FaultSave) void {
        self.root.unlink(self.base, "source") catch {};
        self.root.unlink(self.base, "destination") catch {};
        _ = transfer.discardJournals(self.base, self.root, testing.allocator) catch {};
    }

    pub fn setUp(self: *FaultSave, fio: *shakedown.FaultIo) !void {
        self.allocator = try fio.allocator(testing.allocator);
        self.cleanup();
        try self.root.write(self.base, "source", "new bytes", 0o600);
        try self.root.write(self.base, "destination", "old bytes", 0o600);
    }

    pub fn run(self: *FaultSave, io: Io) !void {
        var cancel: transfer.Cancellation = .{};
        var progress: transfer.Progress = .{};
        _ = transfer.publishTree(.{
            .root = self.root,
            .io = io,
            .allocator = self.allocator,
            .source = "source",
            .destination = "destination",
            .action = .replace,
            .options = transferOptions(),
            .cancellation = &cancel,
            .progress = &progress,
        }) catch {};
    }

    pub fn check(self: *FaultSave, io: Io, result: anyerror!void, injected: ?shakedown.Injected) !void {
        _ = io;
        _ = result catch {};
        const bytes = self.root.readAlloc(self.base, testing.allocator, "destination", 4096) catch |err| switch (err) {
            error.FileNotFound => return error.TornDestination,
            else => return err,
        };
        defer testing.allocator.free(bytes);
        const complete = std.mem.eql(u8, bytes, "old bytes") or std.mem.eql(u8, bytes, "new bytes");
        if (complete) {
            _ = try transfer.recover(self.base, self.root, testing.allocator);
            return;
        }
        std.debug.print("faulted run injected {?} left {s}\n", .{ injected, bytes });
        return error.TornDestination;
    }

    pub fn tearDown(self: *FaultSave) void {
        self.cleanup();
    }
};

test "every fault at every staging and journal site leaves a complete publication" {
    const allocator = testing.allocator;
    var runtime = try zio.Runtime.init(allocator, .{});
    defer runtime.deinit();
    const io = runtime.io();

    var holder = try Holder.init(allocator);
    defer holder.deinit(allocator);
    var save: FaultSave = .{ .root = holder.root, .base = io, .allocator = testing.allocator };
    var diagnostics: shakedown.EveryFaultReport = .{};
    var report = shakedown.everyFault(allocator, io, &save, .{
        .random_seed = 0x34fa,
        .lost_answers = &.{@as(anyerror, error.InputOutput)},
        .diagnostics = &diagnostics,
    }) catch |err| {
        if (diagnostics.failure) |failure| {
            std.debug.print("everyFault failure: {s} at {?}, trace:\n{s}\n", .{
                @errorName(failure.err), failure.injected, failure.trace,
            });
        }
        diagnostics.deinit();
        return err;
    };
    defer report.deinit();
    try testing.expect(report.steps > 0);
    try testing.expect(report.sites.len > 0);
    try testing.expectEqual(report.sites.len + 1, report.runs);
}

test {
    _ = zio;
    _ = shakedown;
}
