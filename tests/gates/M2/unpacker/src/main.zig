const std = @import("std");
const Io = std.Io;

const archive = @import("archive");
const compress = @import("compress");
const extract = @import("extract");
const rootfs = @import("rootfs");
const zio = @import("zio");

pub const std_options: std.Options = .{ .log_level = .err };

const success_line =
    "gate M2: PASS; exported gzip zstd xz and bzip2 decompression archive listing and verified rooted extraction\n";

const directory_name = "pkg";
const manifest_name = "pkg/manifest.txt";
const data_name = "pkg/data.bin";
const link_name = "pkg/latest";
const link_target = "manifest.txt";
const manifest_bytes = "name=bpoz-gate\nversion=2\n";
const data_bytes = "packed payload \x00\xff with bytes\n";
const entry_count: u64 = 4;
const file_count: u64 = 2;

const Codec = enum { gzip, zstd, xz, bzip2 };

const Decoded = struct {
    encoded: []u8,
    plain: []u8,

    fn deinit(self: *Decoded, allocator: std.mem.Allocator) void {
        allocator.free(self.encoded);
        allocator.free(self.plain);
        self.* = undefined;
    }
};

fn expectStrings(want: []const u8, got: []const u8) !void {
    if (!std.mem.eql(u8, want, got)) return error.Mismatch;
}

fn makeTar(allocator: std.mem.Allocator) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();
    var writer: archive.tar.Writer = .init(&out.writer, &.{}, .{});
    try writer.add(.{ .entry = .{ .name = directory_name, .kind = .directory, .mode = 0o755 } }, "");
    try writer.add(.{ .entry = .{ .name = manifest_name, .size = manifest_bytes.len, .mode = 0o644 } }, manifest_bytes);
    try writer.add(.{ .entry = .{ .name = data_name, .size = data_bytes.len, .mode = 0o600 } }, data_bytes);
    try writer.add(.{ .entry = .{ .kind = .symlink, .name = link_name, .link = link_target, .mode = 0o777 } }, "");
    try writer.finish();
    return out.toOwnedSlice();
}

fn listTar(allocator: std.mem.Allocator, bytes: []const u8) !void {
    var input: Io.Reader = .fixed(bytes);
    var reader: archive.tar.Reader = .init(allocator, &input, &.{}, .{});
    defer reader.deinit();
    var seen: usize = 0;
    while (try reader.next()) |entry| {
        switch (seen) {
            0 => try expectStrings(directory_name, entry.name),
            1 => {
                try expectStrings(manifest_name, entry.name);
                var buffer: [128]u8 = undefined;
                var out: Io.Writer = .fixed(&buffer);
                _ = try reader.contents().streamRemaining(&out);
                try expectStrings(manifest_bytes, out.buffered());
            },
            2 => {
                try expectStrings(data_name, entry.name);
                var buffer: [128]u8 = undefined;
                var out: Io.Writer = .fixed(&buffer);
                _ = try reader.contents().streamRemaining(&out);
                try expectStrings(data_bytes, out.buffered());
            },
            3 => {
                try expectStrings(link_name, entry.name);
                try expectStrings(link_target, entry.link);
            },
            else => return error.UnexpectedEntry,
        }
        seen += 1;
    }
    if (seen != entry_count) return error.EntryCountMismatch;
}

fn listRejectsCorruptTrailer(allocator: std.mem.Allocator, tar: []const u8) !void {
    const corrupt = try allocator.dupe(u8, tar);
    defer allocator.free(corrupt);
    corrupt[corrupt.len - 1] = 'X';
    var input: Io.Reader = .fixed(corrupt);
    var reader: archive.tar.Reader = .init(allocator, &input, &.{}, .{});
    defer reader.deinit();
    while (reader.next() catch |err| switch (err) {
        error.Invalid => return,
        else => return err,
    }) |_| {}
    return error.CorruptTrailerAccepted;
}

fn gzipPack(allocator: std.mem.Allocator, source: []const u8) ![]u8 {
    const encoded = try allocator.alloc(u8, compress.gzip.encode.maxCompressedLength(source.len));
    errdefer allocator.free(encoded);
    const encoded_len = try compress.gzip.encode.compress(source, encoded, .{});
    return allocator.realloc(encoded, encoded_len);
}

fn roundTrip(allocator: std.mem.Allocator, codec: Codec, source: []const u8) !Decoded {
    switch (codec) {
        .gzip => {
            const encoded = try gzipPack(allocator, source);
            errdefer allocator.free(encoded);
            const plain = try allocator.alloc(u8, source.len);
            errdefer allocator.free(plain);
            const decoded = try compress.gzip.decode.decompress(encoded, plain);
            if (decoded != source.len) return error.LengthMismatch;
            try expectStrings(source, plain);
            return .{ .encoded = encoded, .plain = plain };
        },
        .zstd => {
            var encoded = try allocator.alloc(u8, compress.zstd.encode.maxCompressedLength(source.len));
            errdefer allocator.free(encoded);
            const encoded_len = try compress.zstd.encode.compress(source, encoded, .{});
            encoded = try allocator.realloc(encoded, encoded_len);
            const plain = try allocator.alloc(u8, source.len);
            errdefer allocator.free(plain);
            const decoded = try compress.zstd.decode.decompress(encoded, plain, null);
            if (decoded != source.len) return error.LengthMismatch;
            try expectStrings(source, plain);
            return .{ .encoded = encoded, .plain = plain };
        },
        .xz => {
            var encoder = try compress.xz.Compressor.init(allocator, .{});
            defer encoder.deinit();
            var encoded = try allocator.alloc(u8, compress.xz.Compressor.bound(.{}, source.len));
            errdefer allocator.free(encoded);
            const encoded_len = try encoder.compress(source, encoded);
            encoded = try allocator.realloc(encoded, encoded_len);
            const plain = try allocator.alloc(u8, source.len);
            errdefer allocator.free(plain);
            var decoder: compress.xz.Decompressor = .init;
            const result = try decoder.decompress(encoded, plain, .{});
            if (result.out_len != source.len) return error.LengthMismatch;
            try expectStrings(source, plain);
            return .{ .encoded = encoded, .plain = plain };
        },
        .bzip2 => {
            const encoded = try compress.bzip2.encode.compress(allocator, source, .{ .level = 6 });
            errdefer allocator.free(encoded);
            const plain = try compress.bzip2.decode.decompress(allocator, encoded, .{});
            errdefer allocator.free(plain);
            try expectStrings(source, plain);
            return .{ .encoded = encoded, .plain = plain };
        },
    }
}

fn decodeGzipRejected(allocator: std.mem.Allocator, source: []const u8, plain_len: usize) !void {
    const plain = try allocator.alloc(u8, plain_len);
    defer allocator.free(plain);
    _ = try compress.gzip.decode.decompress(source, plain);
}

fn decodeZstdRejected(allocator: std.mem.Allocator, source: []const u8, plain_len: usize) !void {
    const plain = try allocator.alloc(u8, plain_len);
    defer allocator.free(plain);
    _ = try compress.zstd.decode.decompress(source, plain, null);
}

fn decodeXzRejected(allocator: std.mem.Allocator, source: []const u8, plain_len: usize) !void {
    const plain = try allocator.alloc(u8, plain_len);
    defer allocator.free(plain);
    var decoder: compress.xz.Decompressor = .init;
    _ = try decoder.decompress(source, plain, .{});
}

fn decodeBzip2Rejected(allocator: std.mem.Allocator, source: []const u8) !void {
    const plain = try compress.bzip2.decode.decompress(allocator, source, .{});
    defer allocator.free(plain);
}

fn expectCorruptTrailerRejected(allocator: std.mem.Allocator, codec: Codec, encoded: []const u8, plain_len: usize) !void {
    const corrupt = try allocator.dupe(u8, encoded);
    defer allocator.free(corrupt);
    const trailer_offset: usize = if (codec == .bzip2) 10 else 1;
    corrupt[corrupt.len - trailer_offset] ^= 0x01;
    const outcome: anyerror!void = switch (codec) {
        .gzip => decodeGzipRejected(allocator, corrupt, plain_len),
        .zstd => decodeZstdRejected(allocator, corrupt, plain_len),
        .xz => decodeXzRejected(allocator, corrupt, plain_len),
        .bzip2 => decodeBzip2Rejected(allocator, corrupt),
    };
    outcome catch return;
    return error.CorruptTrailerAccepted;
}

fn extractInto(
    io: Io,
    allocator: std.mem.Allocator,
    root: rootfs.Root,
    destination: []const u8,
    bytes: []const u8,
    compression: extract.Compression,
    limits: extract.budget.Limits,
    cancellation: ?*const rootfs.transfer.Cancellation,
) !extract.Report {
    var budget = extract.budget.Budget.init(limits, cancellation);
    return extract.extract(io, allocator, .{
        .root = root,
        .destination = destination,
        .archive = bytes,
        .compression = compression,
        .budget = &budget,
    });
}

fn clearDestination(io: Io, root: rootfs.Root, destination: []const u8) !void {
    const dir: Io.Dir = .{ .handle = root.fd };
    try dir.deleteTree(io, destination);
}

fn pathIn(allocator: std.mem.Allocator, destination: []const u8, name: []const u8) ![]u8 {
    return std.fs.path.join(allocator, &.{ destination, name });
}

fn verifyExtracted(io: Io, allocator: std.mem.Allocator, root: rootfs.Root, destination: []const u8) !void {
    const manifest_path = try pathIn(allocator, destination, manifest_name);
    defer allocator.free(manifest_path);
    const manifest = try root.readAlloc(io, allocator, manifest_path, 4096);
    defer allocator.free(manifest);
    try expectStrings(manifest_bytes, manifest);

    const data_path = try pathIn(allocator, destination, data_name);
    defer allocator.free(data_path);
    const data = try root.readAlloc(io, allocator, data_path, 4096);
    defer allocator.free(data);
    try expectStrings(data_bytes, data);

    const link_path = try pathIn(allocator, destination, link_name);
    defer allocator.free(link_path);
    var buffer: [512]u8 = undefined;
    const target = try root.readLink(io, link_path, &buffer);
    try expectStrings(link_target, target);
}

fn expectNoStaging(io: Io, root: rootfs.Root) !void {
    var dir: Io.Dir = .{ .handle = root.fd };
    var iterator = dir.iterate();
    while (try iterator.next(io)) |entry| {
        if (std.mem.startsWith(u8, entry.name, ".xsh-extract-")) return error.StagingLeftBehind;
    }
}

fn expectBudgetRefusal(io: Io, allocator: std.mem.Allocator, root: rootfs.Root, tar: []const u8) !void {
    const destination = "out-budget";
    try clearDestination(io, root, destination);
    _ = extractInto(io, allocator, root, destination, tar, .plain, .{ .entries = 1 }, null) catch |err| {
        if (err != error.LimitExceeded) return err;
        if (root.exists(io, destination)) return error.BudgetPublication;
        try expectNoStaging(io, root);
        return;
    };
    return error.BudgetIgnored;
}

fn expectCorruptArchiveRefusal(io: Io, allocator: std.mem.Allocator, root: rootfs.Root, tar: []const u8) !void {
    const corrupt_tar = try allocator.dupe(u8, tar);
    defer allocator.free(corrupt_tar);
    corrupt_tar[corrupt_tar.len - 1] = 'X';
    const wrapped = try gzipPack(allocator, corrupt_tar);
    defer allocator.free(wrapped);

    const destination = "out-trailer";
    try clearDestination(io, root, destination);
    _ = extractInto(io, allocator, root, destination, wrapped, .gzip, .{}, null) catch |err| {
        if (err != error.Corrupt) return err;
        if (root.exists(io, destination)) return error.CorruptPublication;
        try expectNoStaging(io, root);
        return;
    };
    return error.CorruptArchiveAccepted;
}

fn expectCorruptGzipRefusal(io: Io, allocator: std.mem.Allocator, root: rootfs.Root, tar: []const u8) !void {
    const encoded = try gzipPack(allocator, tar);
    defer allocator.free(encoded);
    encoded[encoded.len - 1] ^= 0x01;

    const destination = "out-checksum";
    try clearDestination(io, root, destination);
    _ = extractInto(io, allocator, root, destination, encoded, .gzip, .{}, null) catch |err| {
        if (err != error.Corrupt) return err;
        if (root.exists(io, destination)) return error.CorruptPublication;
        try expectNoStaging(io, root);
        return;
    };
    return error.CorruptGzipAccepted;
}

fn expectCanceled(io: Io, allocator: std.mem.Allocator, root: rootfs.Root, wrapped: []const u8) !void {
    var cancellation: rootfs.transfer.Cancellation = .{};
    cancellation.cancel();
    const destination = "out-canceled";
    try clearDestination(io, root, destination);
    _ = extractInto(io, allocator, root, destination, wrapped, .gzip, .{}, &cancellation) catch |err| {
        if (err != error.Canceled) return err;
        if (root.exists(io, destination)) return error.CanceledPublication;
        try expectNoStaging(io, root);
        return;
    };
    return error.CancellationIgnored;
}

const CancelAtCheckpoint = struct {
    remaining: usize,
    cancellation: rootfs.transfer.Cancellation = .{},

    fn hook(budget: *extract.budget.Budget) void {
        const self: *CancelAtCheckpoint = @ptrCast(@alignCast(budget.hook_context.?));
        if (self.remaining == 0) return;
        self.remaining -= 1;
        if (self.remaining == 0) self.cancellation.cancel();
    }
};

fn expectCanceledDuringExtraction(io: Io, allocator: std.mem.Allocator, root: rootfs.Root, wrapped: []const u8) !void {
    const destination = "out-mid-cancel";
    for ([_]usize{ 1, 3, 8 }) |at| {
        try clearDestination(io, root, destination);
        var state = CancelAtCheckpoint{ .remaining = at };
        var budget = extract.budget.Budget.init(.{}, &state.cancellation);
        budget.hook = CancelAtCheckpoint.hook;
        budget.hook_context = &state;
        const result = extract.extract(io, allocator, .{
            .root = root,
            .destination = destination,
            .archive = wrapped,
            .compression = .gzip,
            .budget = &budget,
        });
        if (result) |_| {
            try verifyExtracted(io, allocator, root, destination);
        } else |err| {
            if (err != error.Canceled) return err;
            if (root.exists(io, destination)) return error.CanceledPublication;
        }
        try expectNoStaging(io, root);
    }
}

/// Serves an archive in short reads from an unbuffered reader. Before any
/// byte at `gate` it requires `gate_name` to be staged with `gate_size` bytes,
/// so extraction that buffered ahead of its writes is caught, not passed.
const Trickle = struct {
    iface: Io.Reader,
    io: Io,
    root: rootfs.Root,
    bytes: []const u8,
    gate: ?usize,
    gate_name: []const u8 = manifest_name,
    gate_size: u64 = manifest_bytes.len,
    position: usize = 0,
    calls: usize = 0,
    gate_passed: bool = false,
    premature: bool = false,

    fn init(self: *Trickle, io: Io, root: rootfs.Root, bytes: []const u8, gate: ?usize) void {
        self.* = .{
            .iface = .{ .vtable = &.{ .stream = stream }, .buffer = &.{}, .seek = 0, .end = 0 },
            .io = io,
            .root = root,
            .bytes = bytes,
            .gate = gate,
        };
    }

    fn staged(self: *Trickle) bool {
        var dir: Io.Dir = .{ .handle = self.root.fd };
        var iterator = dir.iterate();
        while (iterator.next(self.io) catch return false) |entry| {
            if (!std.mem.startsWith(u8, entry.name, ".xsh-extract-")) continue;
            var stage = dir.openDir(self.io, entry.name, .{}) catch return false;
            defer stage.close(self.io);
            const info = stage.statFile(self.io, self.gate_name, .{}) catch return false;
            return info.size == self.gate_size;
        }
        return false;
    }

    fn stream(reader: *Io.Reader, writer: *Io.Writer, limit: Io.Limit) Io.Reader.StreamError!usize {
        const self: *Trickle = @fieldParentPtr("iface", reader);
        if (self.position == self.bytes.len) return error.EndOfStream;
        if (self.gate) |gate| if (self.position == gate and !self.gate_passed) {
            if (!self.staged()) {
                self.premature = true;
                return error.ReadFailed;
            }
            self.gate_passed = true;
        };
        const sizes = [_]usize{ 1, 509, 3, 4093, 61 };
        var end = @min(self.bytes.len, self.position + sizes[self.calls % sizes.len]);
        if (self.gate) |gate| if (self.position < gate) {
            end = @min(end, gate);
        };
        self.calls += 1;
        const n = try writer.write(limit.sliceConst(self.bytes[self.position..end]));
        self.position += n;
        return n;
    }
};

/// Reader-fed extraction from the exported `extract`: a plain TAR whose
/// later entries are withheld until the manifest is staged, the same TAR with
/// a corrupt trailer after entries were staged, and the gzip member from an
/// unbuffered short-read source.
fn streamedExtraction(io: Io, allocator: std.mem.Allocator, root: rootfs.Root, tar: []const u8, member: []const u8) !void {
    const data_header = 3 * 512;
    {
        try clearDestination(io, root, "out-streamed");
        var source: Trickle = undefined;
        source.init(io, root, tar, data_header);
        var budget = extract.budget.Budget.init(.{}, null);
        const report = try extract.extractFrom(io, allocator, .{
            .root = root,
            .destination = "out-streamed",
            .budget = &budget,
        }, &source.iface);
        if (source.premature or !source.gate_passed) return error.ExtractionNotIncremental;
        if (report.entries != entry_count or report.files != file_count) return error.ReportMismatch;
        try verifyExtracted(io, allocator, root, "out-streamed");
    }
    {
        const corrupt = try allocator.dupe(u8, tar);
        defer allocator.free(corrupt);
        corrupt[corrupt.len - 1] = 'X';
        try clearDestination(io, root, "out-streamed-corrupt");
        var source: Trickle = undefined;
        source.init(io, root, corrupt, data_header);
        var budget = extract.budget.Budget.init(.{}, null);
        if (extract.extractFrom(io, allocator, .{
            .root = root,
            .destination = "out-streamed-corrupt",
            .budget = &budget,
        }, &source.iface)) |_| return error.CorruptTrailerAccepted else |err| switch (err) {
            error.Corrupt => {},
            else => return err,
        }
        if (source.premature or !source.gate_passed) return error.ExtractionNotIncremental;
        if (root.exists(io, "out-streamed-corrupt")) return error.PartialPublication;
        try expectNoStaging(io, root);
    }
    {
        try clearDestination(io, root, "out-streamed-gzip");
        var source: Trickle = undefined;
        source.init(io, root, member, null);
        var budget = extract.budget.Budget.init(.{}, null);
        const report = try extract.extractFrom(io, allocator, .{
            .root = root,
            .destination = "out-streamed-gzip",
            .compression = .gzip,
            .budget = &budget,
        }, &source.iface);
        if (report.entries != entry_count or report.files != file_count) return error.ReportMismatch;
        if (source.calls < member.len / 4093) return error.SourceNotShortRead;
        if (budget.workspace_bytes != 0) return error.WorkspaceNotReleased;
        try verifyExtracted(io, allocator, root, "out-streamed-gzip");
    }
}

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    var runtime = try zio.Runtime.init(allocator, .{});
    defer runtime.deinit();
    const io = runtime.io();

    const cwd = Io.Dir.cwd();
    try cwd.deleteTree(io, "m2-scratch");
    try cwd.createDirPath(io, "m2-scratch");
    const scratch = try cwd.realPathFileAlloc(io, "m2-scratch", allocator);
    defer allocator.free(scratch);
    var root = try rootfs.Root.open(scratch);
    defer root.close();

    const tar = try makeTar(allocator);
    defer allocator.free(tar);
    try listTar(allocator, tar);
    try listRejectsCorruptTrailer(allocator, tar);

    var wrapped: ?[]u8 = null;
    defer if (wrapped) |bytes| allocator.free(bytes);
    for ([_]Codec{ .gzip, .zstd, .xz, .bzip2 }) |codec| {
        var decoded = try roundTrip(allocator, codec, tar);
        defer decoded.deinit(allocator);
        try expectCorruptTrailerRejected(allocator, codec, decoded.encoded, tar.len);

        const destination = try std.fmt.allocPrint(allocator, "out-{s}", .{@tagName(codec)});
        defer allocator.free(destination);
        try clearDestination(io, root, destination);
        const report = try extractInto(io, allocator, root, destination, decoded.plain, .plain, .{}, null);
        if (report.entries != entry_count or report.files != file_count) return error.ReportMismatch;
        try verifyExtracted(io, allocator, root, destination);

        if (codec == .gzip) {
            wrapped = try allocator.dupe(u8, decoded.encoded);
            try clearDestination(io, root, "out-member");
            const member_report = try extractInto(io, allocator, root, "out-member", decoded.encoded, .gzip, .{}, null);
            if (member_report.entries != entry_count or member_report.files != file_count) return error.ReportMismatch;
            try verifyExtracted(io, allocator, root, "out-member");
        }
    }
    const outer = wrapped orelse return error.MissingGzipMember;

    try expectBudgetRefusal(io, allocator, root, tar);
    try expectCorruptArchiveRefusal(io, allocator, root, tar);
    try expectCorruptGzipRefusal(io, allocator, root, tar);
    try expectCanceled(io, allocator, root, outer);
    try expectCanceledDuringExtraction(io, allocator, root, outer);
    try streamedExtraction(io, allocator, root, tar, outer);

    std.debug.print("{s}", .{success_line});
}
