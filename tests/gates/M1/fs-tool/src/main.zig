//! M1 gate: a rooted copy of a tree, built only from exported packages.
//!
//! The tree carries raw-byte names, a symlink, a hardlink pair, an xattr and a
//! sparse file. A staged publication is interrupted at a journal boundary and
//! recovered; the destination holds complete bytes either way. The only line
//! printed on success is the one gate.sh asserts.

const std = @import("std");
const Io = std.Io;

const rootfs = @import("rootfs");
const zio = @import("zio");
const Root = rootfs.Root;
const transfer = rootfs.transfer;
const sparse = rootfs.sparse;
const xattr = rootfs.xattr;

pub const std_options: std.Options = .{ .log_level = .err };

const success_line = "gate M1: PASS; rooted copy with raw names links xattrs sparse files and recovery\n";
const payload = "ordinary bytes\x00\xff";
const raw_name = "raw\xff\n";
const attr_name = "user.bpoz.gate";
const attr_value = "m1-value";
const sparse_size: u64 = 1 << 20;

var inject_enabled = true;

fn authorize(at: transfer.Boundary) anyerror!void {
    if (inject_enabled and at == .before_publish) return error.Injected;
}

fn expectStrings(want: []const u8, got: []const u8) !void {
    if (!std.mem.eql(u8, want, got)) return error.Mismatch;
}

fn makeSource(io: Io, allocator: std.mem.Allocator, root: Root) !bool {
    try root.mkdir(io, "source", false, 0o755);
    try root.write(io, "source/file", payload, 0o640);

    var raw_supported = true;
    const raw_path = try std.Io.Dir.path.join(allocator, &.{ "source", raw_name });
    defer allocator.free(raw_path);
    root.write(io, raw_path, "raw bytes\x00\xff", 0o600) catch |err| switch (err) {
        error.BadPathName, error.Unexpected => raw_supported = false,
        else => return err,
    };

    try root.symLink(io, "file", "source/link");

    const original = try root.parent(io, "source/file", true);
    defer original.close(io);
    const alias = try root.parent(io, "source/alias", true);
    defer alias.close(io);
    try original.dir.hardLink(original.name, alias.dir, alias.name, io, .{});

    try root.mkdir(io, "source/nested", false, 0o750);
    try root.write(io, "source/nested/leaf", "nested bytes", 0o600);

    {
        var file = try root.createFile("source/sparse", true, 0o600);
        defer file.close(io);
        try file.writePositionalAll(io, "head", 0);
        try file.writePositionalAll(io, "tail", sparse_size - 4);
    }

    {
        var file = try root.openFile("source/file");
        defer file.close(io);
        try xattr.set(xattr.Target.fromFd(file.handle), attr_name, attr_value, .upsert, .{});
    }
    return raw_supported;
}

fn verifyTree(io: Io, allocator: std.mem.Allocator, root: Root, raw_supported: bool) !void {
    const copied = try root.readAlloc(io, allocator, "destination/file", 1 << 20);
    defer allocator.free(copied);
    try expectStrings(payload, copied);

    var link_buffer: [1024]u8 = undefined;
    const target = try root.readLink(io, "destination/link", &link_buffer);
    try expectStrings("file", target);

    const original = try transfer.observeEntry(root, io, "destination/file");
    const alias = try transfer.observeEntry(root, io, "destination/alias");
    if (original.identity.inode != alias.identity.inode or original.links != 2) return error.LinkMismatch;

    const leaf = try root.readAlloc(io, allocator, "destination/nested/leaf", 1 << 20);
    defer allocator.free(leaf);
    try expectStrings("nested bytes", leaf);

    if (raw_supported) {
        const raw_path = try std.Io.Dir.path.join(allocator, &.{ "destination", raw_name });
        defer allocator.free(raw_path);
        const raw = try root.readAlloc(io, allocator, raw_path, 1 << 20);
        defer allocator.free(raw);
        try expectStrings("raw bytes\x00\xff", raw);
    }

    {
        var file = try root.openFile("destination/file");
        defer file.close(io);
        const value = try xattr.get(allocator, xattr.Target.fromFd(file.handle), attr_name, .{});
        defer allocator.free(value);
        try expectStrings(attr_value, value);
    }

    {
        var source_file = try root.openFile("source/sparse");
        defer source_file.close(io);
        var dest_file = try root.openFile("destination/sparse");
        defer dest_file.close(io);
        const source_holes = try sparse.capture(allocator, source_file.handle, sparse_size);
        defer allocator.free(@constCast(source_holes));
        const dest_holes = try sparse.capture(allocator, dest_file.handle, sparse_size);
        defer allocator.free(@constCast(dest_holes));
        if (source_holes.len != dest_holes.len) return error.SparseMismatch;
        for (source_holes, dest_holes) |left, right| {
            if (left.offset != right.offset or left.length != right.length) return error.SparseMismatch;
        }
    }
}

fn interruptedPublication(io: Io, allocator: std.mem.Allocator, root: Root) !void {
    try root.write(io, "current", "old bytes", 0o600);
    try root.write(io, "incoming", "new bytes", 0o600);

    var cancel: transfer.Cancellation = .{};
    var progress: transfer.Progress = .{};
    transfer.publishTree(.{
        .root = root,
        .io = io,
        .allocator = allocator,
        .source = "incoming",
        .destination = "current",
        .action = .replace,
        .options = .{ .jobs = 1 },
        .cancellation = &cancel,
        .progress = &progress,
        .authorize = authorize,
    }) catch |err| {
        if (err != error.Injected) return err;
    };

    const recovered = try transfer.recover(io, root, allocator);
    const bytes = try root.readAlloc(io, allocator, "current", 4096);
    defer allocator.free(bytes);
    const kept_old = std.mem.eql(u8, bytes, "old bytes");
    const published_new = std.mem.eql(u8, bytes, "new bytes");
    if (!kept_old and !published_new) return error.TornDestination;
    if (!kept_old and recovered.recovered + recovered.retained == 0) return error.UnaccountedRecovery;
    const settled = try transfer.recover(io, root, allocator);
    if (settled.recovered + settled.retained != 0) return error.UnsettledRecovery;

    inject_enabled = false;
    try transfer.publishTree(.{
        .root = root,
        .io = io,
        .allocator = allocator,
        .source = "incoming",
        .destination = "current",
        .action = .replace,
        .options = .{ .jobs = 1 },
        .cancellation = &cancel,
        .progress = &progress,
        .authorize = authorize,
    });
    const final_bytes = try root.readAlloc(io, allocator, "current", 4096);
    defer allocator.free(final_bytes);
    try expectStrings("new bytes", final_bytes);
}

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    var runtime = try zio.Runtime.init(allocator, .{});
    defer runtime.deinit();
    const io = runtime.io();

    const cwd = std.Io.Dir.cwd();
    try cwd.deleteTree(io, "scratch");
    try cwd.createDirPath(io, "scratch");
    const scratch = try cwd.realPathFileAlloc(io, "scratch", allocator);
    defer allocator.free(scratch);
    var root = try Root.open(scratch);
    defer root.close();

    const raw_supported = try makeSource(io, allocator, root);

    var cancel: transfer.Cancellation = .{};
    var progress: transfer.Progress = .{};
    try transfer.transferTree(.{
        .root = root,
        .io = io,
        .allocator = allocator,
        .source = "source",
        .destination = "destination",
        .options = .{ .jobs = 1 },
        .cancellation = &cancel,
        .progress = &progress,
    });
    if (progress.failed_files != 0 or progress.completed_files != progress.discovered_files) return error.IncompleteCopy;

    try verifyTree(io, allocator, root, raw_supported);
    try interruptedPublication(io, allocator, root);

    std.debug.print("{s}", .{success_line});
}
