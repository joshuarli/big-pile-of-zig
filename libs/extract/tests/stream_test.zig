//! Reader-fed extraction: incremental staging, bounded retention, late
//! failures and workspace accounting.
//!
//! `Gated` serves an archive in short reads and withholds the bytes at each
//! gate until the entry before it is fully staged, so an implementation that
//! buffered the archive ahead of its writes fails these tests rather than
//! passing them.
const std = @import("std");
const archive = @import("archive");
const compress = @import("compress");
const extract = @import("extract");
const rootfs = @import("rootfs");
const testing = std.testing;
const Io = std.Io;
const Root = rootfs.Root;

const Holder = struct {
    tmp: std.testing.TmpDir,
    root: Root,

    fn deinit(h: *Holder) void {
        h.root.close();
        h.tmp.cleanup();
    }
};

fn testRoot() !Holder {
    var tmp = std.testing.tmpDir(.{});
    const relative = try std.fs.path.join(testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer testing.allocator.free(relative);
    const resolved = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, relative, testing.allocator);
    defer testing.allocator.free(resolved);
    return .{ .tmp = tmp, .root = try Root.open(resolved) };
}

/// The staging directory of the extraction in progress beneath `dir`.
fn stageDir(io: Io, dir: Io.Dir) !?Io.Dir {
    var iterator = dir.iterate();
    while (try iterator.next(io)) |entry| {
        if (std.mem.startsWith(u8, entry.name, ".xsh-extract-")) return try dir.openDir(io, entry.name, .{});
    }
    return null;
}

fn stagedSize(io: Io, dir: Io.Dir, name: []const u8) !?u64 {
    var stage = (try stageDir(io, dir)) orelse return null;
    defer stage.close(io);
    const info = stage.statFile(io, name, .{}) catch |err| switch (err) {
        error.FileNotFound => return null,
        else => return err,
    };
    return info.size;
}

fn hasStage(io: Io, dir: Io.Dir) !bool {
    var stage = (try stageDir(io, dir)) orelse return false;
    stage.close(io);
    return true;
}

const Member = struct { name: []const u8, bytes: []const u8 };

/// Before any byte at `offset` is served, `name` must be staged with `size`
/// bytes.
const Gate = struct { offset: usize, name: []const u8, size: u64 };

/// While serving bytes of `name`'s body, at most `slack` delivered bytes may
/// be absent from its staged file.
const Track = struct { name: []const u8, body: usize, len: usize, slack: usize };

const Gated = struct {
    interface: Io.Reader,
    io: Io,
    dir: Io.Dir,
    bytes: []const u8,
    gates: []const Gate,
    track: ?Track = null,
    fail_at: ?usize = null,
    cancel_after_gate: ?*rootfs.transfer.Cancellation = null,
    position: usize = 0,
    next_gate: usize = 0,
    calls: usize = 0,
    premature: ?[]const u8 = null,
    widest_gap: usize = 0,

    const short_reads = [_]usize{ 1, 7, 512, 4093, 61, 3 };

    fn init(io: Io, dir: Io.Dir, bytes: []const u8, gates: []const Gate) Gated {
        return .{
            .interface = .{ .vtable = &.{ .stream = stream }, .buffer = &.{}, .seek = 0, .end = 0 },
            .io = io,
            .dir = dir,
            .bytes = bytes,
            .gates = gates,
        };
    }

    fn stream(reader: *Io.Reader, writer: *Io.Writer, limit: Io.Limit) Io.Reader.StreamError!usize {
        const self: *Gated = @fieldParentPtr("interface", reader);
        return self.serve(writer, limit) catch |err| switch (err) {
            error.EndOfStream => error.EndOfStream,
            error.WriteFailed => error.WriteFailed,
            else => error.ReadFailed,
        };
    }

    fn serve(self: *Gated, writer: *Io.Writer, limit: Io.Limit) !usize {
        if (self.position == self.bytes.len) return error.EndOfStream;
        if (self.fail_at) |at| if (self.position >= at) return error.SourceFailed;
        while (self.next_gate < self.gates.len and self.gates[self.next_gate].offset == self.position) {
            const gate = self.gates[self.next_gate];
            const size = try stagedSize(self.io, self.dir, gate.name);
            if (size != gate.size) {
                self.premature = gate.name;
                return error.Premature;
            }
            self.next_gate += 1;
            if (self.cancel_after_gate) |cancellation| cancellation.cancel();
        }
        if (self.track) |track| {
            if (self.position > track.body and self.position <= track.body + track.len and self.calls % 16 == 0) {
                const staged = (try stagedSize(self.io, self.dir, track.name)) orelse 0;
                const gap = self.position - track.body - @as(usize, @intCast(staged));
                self.widest_gap = @max(self.widest_gap, gap);
                if (gap > track.slack) {
                    self.premature = track.name;
                    return error.Premature;
                }
            }
        }
        var end = @min(self.bytes.len, self.position + short_reads[self.calls % short_reads.len]);
        if (self.next_gate < self.gates.len) end = @min(end, self.gates[self.next_gate].offset);
        if (self.fail_at) |at| end = @min(end, at);
        self.calls += 1;
        const n = try writer.write(limit.sliceConst(self.bytes[self.position..end]));
        self.position += n;
        return n;
    }
};

fn makeTar(gpa: std.mem.Allocator, members: []const Member, records: @FieldType(archive.tar.Writer.Header, "records")) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(gpa);
    errdefer out.deinit();
    var writer: archive.tar.Writer = .init(&out.writer, &.{}, .{});
    for (members) |member| {
        try writer.add(.{
            .entry = .{ .name = member.name, .size = member.bytes.len, .mode = 0o644 },
            .records = records,
        }, member.bytes);
    }
    try writer.finish();
    return out.toOwnedSlice();
}

fn gzipPack(gpa: std.mem.Allocator, source: []const u8) ![]u8 {
    const encoded = try gpa.alloc(u8, compress.gzip.encode.maxCompressedLength(source.len));
    errdefer gpa.free(encoded);
    const len = try compress.gzip.encode.compress(source, encoded, .{});
    return gpa.realloc(encoded, len);
}

/// Header offsets of each member in a ustar archive without extension
/// headers.
fn headerOffsets(members: []const Member, offsets: []usize) void {
    var at: usize = 0;
    for (members, offsets) |member, *offset| {
        offset.* = at;
        at += 512 + std.mem.alignForward(usize, member.bytes.len, 512);
    }
}

fn bulk(gpa: std.mem.Allocator, len: usize) ![]u8 {
    const bytes = try gpa.alloc(u8, len);
    for (bytes, 0..) |*byte, index| byte.* = @truncate(index *% 131 +% index / 509);
    return bytes;
}

fn expectFile(io: Io, dir: Io.Dir, path: []const u8, want: []const u8) !void {
    const got = try dir.readFileAlloc(io, path, testing.allocator, .limited(4 << 20));
    defer testing.allocator.free(got);
    try testing.expectEqualSlices(u8, want, got);
}

test "a reader source stages every entry before later archive bytes are read" {
    const io = testing.io;
    var holder = try testRoot();
    defer holder.deinit();
    const dir: Io.Dir = .{ .handle = holder.root.fd };

    const big = try bulk(testing.allocator, 1 << 20);
    defer testing.allocator.free(big);
    const members = [_]Member{
        .{ .name = "first", .bytes = "alpha\n" },
        .{ .name = "big", .bytes = big },
        .{ .name = "last", .bytes = "omega\n" },
    };
    const tar = try makeTar(testing.allocator, &members, &.{});
    defer testing.allocator.free(tar);
    var offsets: [members.len]usize = undefined;
    headerOffsets(&members, &offsets);
    const gates = [_]Gate{
        .{ .offset = offsets[1], .name = "first", .size = 6 },
        .{ .offset = offsets[2], .name = "big", .size = big.len },
    };

    var source: Gated = .init(io, dir, tar, &gates);
    const slack = 2 * 64 * 1024 + 512;
    source.track = .{ .name = "big", .body = offsets[1] + 512, .len = big.len, .slack = slack };
    var budget = extract.budget.Budget.init(.{}, null);
    const report = try extract.extractFrom(io, testing.allocator, .{
        .root = holder.root,
        .destination = "dest",
        .budget = &budget,
    }, &source.interface);

    try testing.expectEqual(@as(?[]const u8, null), source.premature);
    try testing.expectEqual(gates.len, source.next_gate);
    try testing.expect(source.widest_gap <= slack);
    try testing.expect(source.calls > tar.len / 4093);
    try testing.expectEqual(@as(u64, 3), report.files);
    try testing.expectEqual(@as(u64, 0), budget.workspace_bytes);
    try expectFile(io, dir, "dest/first", "alpha\n");
    try expectFile(io, dir, "dest/big", big);
    try expectFile(io, dir, "dest/last", "omega\n");
    try testing.expect(!try hasStage(io, dir));
}

test "a corrupt gzip trailer after earlier entries were staged publishes nothing" {
    const io = testing.io;
    var holder = try testRoot();
    defer holder.deinit();
    const dir: Io.Dir = .{ .handle = holder.root.fd };

    const noise = try testing.allocator.alloc(u8, 256 * 1024);
    defer testing.allocator.free(noise);
    var prng: std.Random.DefaultPrng = .init(0x5eed);
    prng.random().bytes(noise);
    const members = [_]Member{
        .{ .name = "one", .bytes = "1111\n" },
        .{ .name = "two", .bytes = "2222\n" },
        .{ .name = "three", .bytes = noise },
    };
    const tar = try makeTar(testing.allocator, &members, &.{});
    defer testing.allocator.free(tar);
    const packed_bytes = try gzipPack(testing.allocator, tar);
    defer testing.allocator.free(packed_bytes);
    packed_bytes[packed_bytes.len - 8] ^= 0x01;

    const gates = [_]Gate{
        .{ .offset = packed_bytes.len - 8, .name = "one", .size = 5 },
        .{ .offset = packed_bytes.len - 8, .name = "two", .size = 5 },
    };
    var source: Gated = .init(io, dir, packed_bytes, &gates);
    var budget = extract.budget.Budget.init(.{}, null);
    try testing.expectError(error.Corrupt, extract.extractFrom(io, testing.allocator, .{
        .root = holder.root,
        .destination = "dest",
        .compression = .gzip,
        .budget = &budget,
    }, &source.interface));
    try testing.expectEqual(@as(?[]const u8, null), source.premature);
    try testing.expectEqual(gates.len, source.next_gate);
    try testing.expectError(error.FileNotFound, dir.statFile(io, "dest", .{}));
    try testing.expect(!try hasStage(io, dir));
    try testing.expectEqual(@as(u64, 0), budget.workspace_bytes);
}

test "a source failure after staged entries leaves an existing destination untouched" {
    const io = testing.io;
    var holder = try testRoot();
    defer holder.deinit();
    const dir: Io.Dir = .{ .handle = holder.root.fd };
    try dir.createDir(io, "dest", .default_dir);
    try dir.writeFile(io, .{ .sub_path = "dest/old", .data = "kept\n" });

    const members = [_]Member{
        .{ .name = "old", .bytes = "replaced\n" },
        .{ .name = "new", .bytes = "added\n" },
        .{ .name = "late", .bytes = "never\n" },
    };
    const tar = try makeTar(testing.allocator, &members, &.{});
    defer testing.allocator.free(tar);
    var offsets: [members.len]usize = undefined;
    headerOffsets(&members, &offsets);
    const gates = [_]Gate{.{ .offset = offsets[2], .name = "new", .size = 6 }};

    var source: Gated = .init(io, try dir.openDir(io, "dest", .{ .iterate = true }), tar, &gates);
    defer source.dir.close(io);
    source.fail_at = offsets[2] + 100;
    var budget = extract.budget.Budget.init(.{}, null);
    try testing.expectError(error.IoFailed, extract.extractFrom(io, testing.allocator, .{
        .root = holder.root,
        .destination = "dest",
        .policy = .{ .collision = .replace },
        .budget = &budget,
    }, &source.interface));
    try testing.expectEqual(gates.len, source.next_gate);
    try expectFile(io, dir, "dest/old", "kept\n");
    try testing.expectError(error.FileNotFound, dir.statFile(io, "dest/new", .{}));
    try testing.expect(!try hasStage(io, source.dir));
}

test "a gzip source failure after staged entries is an I/O failure, not corruption" {
    const io = testing.io;
    var holder = try testRoot();
    defer holder.deinit();
    const dir: Io.Dir = .{ .handle = holder.root.fd };

    const noise = try testing.allocator.alloc(u8, 256 * 1024);
    defer testing.allocator.free(noise);
    var prng: std.Random.DefaultPrng = .init(0xfa11);
    prng.random().bytes(noise);
    const members = [_]Member{
        .{ .name = "one", .bytes = "1111\n" },
        .{ .name = "two", .bytes = noise },
    };
    const tar = try makeTar(testing.allocator, &members, &.{});
    defer testing.allocator.free(tar);
    const packed_bytes = try gzipPack(testing.allocator, tar);
    defer testing.allocator.free(packed_bytes);

    const gates = [_]Gate{.{ .offset = packed_bytes.len / 2, .name = "one", .size = 5 }};
    var source: Gated = .init(io, dir, packed_bytes, &gates);
    source.fail_at = packed_bytes.len / 2 + 1000;
    var budget = extract.budget.Budget.init(.{}, null);
    try testing.expectError(error.IoFailed, extract.extractFrom(io, testing.allocator, .{
        .root = holder.root,
        .destination = "dest",
        .compression = .gzip,
        .budget = &budget,
    }, &source.interface));
    try testing.expectEqual(gates.len, source.next_gate);
    try testing.expectError(error.FileNotFound, dir.statFile(io, "dest", .{}));
    try testing.expect(!try hasStage(io, dir));
}

test "cancellation raised by the source after a staged entry publishes nothing" {
    const io = testing.io;
    var holder = try testRoot();
    defer holder.deinit();
    const dir: Io.Dir = .{ .handle = holder.root.fd };

    const members = [_]Member{
        .{ .name = "a", .bytes = "aaaa\n" },
        .{ .name = "b", .bytes = "bbbb\n" },
    };
    const tar = try makeTar(testing.allocator, &members, &.{});
    defer testing.allocator.free(tar);
    var offsets: [members.len]usize = undefined;
    headerOffsets(&members, &offsets);
    const gates = [_]Gate{.{ .offset = offsets[1], .name = "a", .size = 5 }};

    var cancellation: rootfs.transfer.Cancellation = .{};
    var source: Gated = .init(io, dir, tar, &gates);
    source.cancel_after_gate = &cancellation;
    var budget = extract.budget.Budget.init(.{}, &cancellation);
    try testing.expectError(error.Canceled, extract.extractFrom(io, testing.allocator, .{
        .root = holder.root,
        .destination = "dest",
        .budget = &budget,
    }, &source.interface));
    try testing.expectEqual(gates.len, source.next_gate);
    try testing.expectError(error.FileNotFound, dir.statFile(io, "dest", .{}));
    try testing.expect(!try hasStage(io, dir));
}

test "a workspace limit below the fixed scratch refuses before staging" {
    const io = testing.io;
    var holder = try testRoot();
    defer holder.deinit();
    const dir: Io.Dir = .{ .handle = holder.root.fd };
    const tar = try makeTar(testing.allocator, &.{.{ .name = "f", .bytes = "x" }}, &.{});
    defer testing.allocator.free(tar);

    for ([_]extract.Compression{ .plain, .gzip }) |compression| {
        var budget = extract.budget.Budget.init(.{ .workspace_bytes = extract.fixed_workspace - 1 }, null);
        try testing.expectError(error.LimitExceeded, extract.extract(io, testing.allocator, .{
            .root = holder.root,
            .destination = "dest",
            .archive = tar,
            .compression = compression,
            .budget = &budget,
        }));
        try testing.expect(!try hasStage(io, dir));
        try testing.expectEqual(@as(u64, 0), budget.workspace_bytes);
    }
    try testing.expect(extract.fixed_workspace < (extract.budget.Limits{}).workspace_bytes);
}

/// Counts the live bytes of one allocator for a single-threaded test.
const Ledger = struct {
    backing: std.mem.Allocator,
    live: usize = 0,
    peak: usize = 0,

    fn allocator(self: *Ledger) std.mem.Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };
    }

    fn note(self: *Ledger, old: usize, new: usize) void {
        self.live = self.live - old + new;
        self.peak = @max(self.peak, self.live);
    }

    fn alloc(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ret: usize) ?[*]u8 {
        const self: *Ledger = @ptrCast(@alignCast(ctx));
        const ptr = self.backing.rawAlloc(len, alignment, ret) orelse return null;
        self.note(0, len);
        return ptr;
    }

    fn resize(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret: usize) bool {
        const self: *Ledger = @ptrCast(@alignCast(ctx));
        if (!self.backing.rawResize(memory, alignment, new_len, ret)) return false;
        self.note(memory.len, new_len);
        return true;
    }

    fn remap(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret: usize) ?[*]u8 {
        const self: *Ledger = @ptrCast(@alignCast(ctx));
        const ptr = self.backing.rawRemap(memory, alignment, new_len, ret) orelse return null;
        self.note(memory.len, new_len);
        return ptr;
    }

    fn free(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret: usize) void {
        const self: *Ledger = @ptrCast(@alignCast(ctx));
        self.backing.rawFree(memory, alignment, ret);
        self.note(memory.len, 0);
    }
};

fn paxArchive(gpa: std.mem.Allocator, count: usize, comment: []const u8) ![]u8 {
    var names: std.ArrayList([]u8) = .empty;
    defer {
        for (names.items) |name| gpa.free(name);
        names.deinit(gpa);
    }
    const members = try gpa.alloc(Member, count);
    defer gpa.free(members);
    for (members, 0..) |*member, index| {
        const name = try std.fmt.allocPrint(gpa, "f{d:0>4}", .{index});
        try names.append(gpa, name);
        member.* = .{ .name = name, .bytes = "x" };
    }
    return makeTar(gpa, members, &.{.{ .key = "comment", .value = comment }});
}

fn peakFor(io: Io, holder: *Holder, tar: []const u8, limits: extract.budget.Limits) !usize {
    var ledger: Ledger = .{ .backing = testing.allocator };
    var budget = extract.budget.Budget.init(limits, null);
    _ = try extract.extract(io, ledger.allocator(), .{
        .root = holder.root,
        .destination = "dest",
        .archive = tar,
        .budget = &budget,
    });
    try testing.expectEqual(@as(usize, 0), ledger.live);
    try testing.expectEqual(@as(u64, 0), budget.workspace_bytes);
    const dir: Io.Dir = .{ .handle = holder.root.fd };
    var dest = try dir.openDir(io, "dest", .{ .iterate = true });
    var iterator = dest.iterate();
    while (try iterator.next(io)) |entry| try dest.deleteFile(io, entry.name);
    dest.close(io);
    try dir.deleteDir(io, "dest");
    return ledger.peak;
}

fn sweepStreamAllocation(gpa: std.mem.Allocator, gzip_bytes: []const u8, count: usize) !void {
    var holder = try testRoot();
    defer holder.deinit();
    const io = testing.io;
    const dir: Io.Dir = .{ .handle = holder.root.fd };
    var source = Gated.init(io, dir, gzip_bytes, &.{});
    var budget: extract.budget.Budget = .init(.{}, null);

    const report = extract.extractFrom(io, gpa, .{
        .root = holder.root,
        .destination = "dest",
        .compression = .gzip,
        .budget = &budget,
    }, &source.interface) catch |err| {
        try testing.expectEqual(error.OutOfMemory, err);
        try testing.expectEqual(@as(u64, 0), budget.workspace_bytes);
        var left = dir.iterate();
        try testing.expectEqual(null, try left.next(io));
        return err;
    };

    try testing.expectEqual(@as(u64, 0), budget.workspace_bytes);
    try testing.expectEqual(@as(u64, @intCast(count)), report.files);
    try testing.expect(!try hasStage(io, dir));
    var dest = try dir.openDir(io, "dest", .{ .iterate = true });
    defer dest.close(io);
    for (0..count) |index| {
        var name: [16]u8 = undefined;
        try expectFile(io, dest, try std.fmt.bufPrint(&name, "f{d:0>4}", .{index}), "x");
    }
    var entries = dest.iterate();
    var found: usize = 0;
    while (try entries.next(io)) |_| found += 1;
    try testing.expectEqual(count, found);
}

test "every allocation failure releases streamed TAR extension workspace" {
    const gpa = testing.allocator;
    const count: usize = 8;
    const comment = try gpa.alloc(u8, 4096);
    defer gpa.free(comment);
    @memset(comment, 'c');
    const tar = try paxArchive(gpa, count, comment);
    defer gpa.free(tar);
    const gzip_bytes = try gzipPack(gpa, tar);
    defer gpa.free(gzip_bytes);

    try testing.checkAllAllocationFailures(gpa, sweepStreamAllocation, .{ gzip_bytes, count });
}

test "TAR extension headers are released per entry and charged to the workspace while live" {
    const io = testing.io;
    var holder = try testRoot();
    defer holder.deinit();
    const comment = try testing.allocator.alloc(u8, 4096);
    defer testing.allocator.free(comment);
    @memset(comment, 'c');

    const few = try paxArchive(testing.allocator, 40, comment);
    defer testing.allocator.free(few);
    const many = try paxArchive(testing.allocator, 320, comment);
    defer testing.allocator.free(many);
    const peak_few = try peakFor(io, &holder, few, .{});
    const peak_many = try peakFor(io, &holder, many, .{});
    const per_entry = (peak_many -| peak_few) / (320 - 40);
    std.debug.print("extract peak live: 40 PAX entries {d} B, 320 entries {d} B, {d} B per entry\n", .{ peak_few, peak_many, per_entry });
    try testing.expect(per_entry < comment.len / 2);

    const dir: Io.Dir = .{ .handle = holder.root.fd };
    var budget = extract.budget.Budget.init(.{ .workspace_bytes = extract.fixed_workspace + 1024 }, null);
    try testing.expectError(error.LimitExceeded, extract.extract(io, testing.allocator, .{
        .root = holder.root,
        .destination = "dest",
        .archive = few,
        .budget = &budget,
    }));
    try testing.expectError(error.FileNotFound, dir.statFile(io, "dest", .{}));
    try testing.expect(!try hasStage(io, dir));
    try testing.expectEqual(@as(u64, 0), budget.workspace_bytes);
}
