//! archive.list for XSH at the compatibility target: TAR and CPIO read
//! forward from a file or bytes, ZIP through its central directory, with
//! the budgets, member filters and ArchiveError failures of crates/xsh-archive.
const std = @import("std");
const archive = @import("archive");
const host_stat = @import("host_stat.zig");
const zip = archive.zip;

pub const Format = enum { tar, zip, cpio };

pub const Compression = enum { auto, plain, gzip, bzip2, xz, lzma, zstd };

pub const Codec = enum { gzip, bzip2, xz, lzma, zstd };

pub const ErrorKind = archive_codec.ErrorKind;

pub const Kind = enum { File, Directory, Symlink, Hardlink, Fifo, CharDevice, BlockDevice, Other };

pub const Limits = struct {
    total_output: u64 = 256 << 30,
    entry_output: u64 = 64 << 30,
    entries: u64 = 4_194_304,
    index_bytes: u64 = 256 << 20,
    /// Polled between reads; a true result fails the operation as Canceled.
    canceled: archive_codec.Cancellation = .{ .poll = never },
    regular_file_only: bool = false,

    fn never() bool {
        return false;
    }
};

pub const Source = union(enum) {
    path: [:0]const u8,
    bytes: []const u8,
    /// A borrowed, non-seekable reader.
    stream: *std.Io.Reader,
};

/// An ArchiveError. A host failure has an errno and an empty message; the
/// caller renders the host's text for it.
pub const Failure = struct {
    kind: ErrorKind = .Io,
    message: []const u8 = "",
    errno: ?std.posix.E = null,
    entry: ?[]const u8 = null,
    offset: ?u64 = null,
};

pub const Meta = struct {
    name: []const u8,
    kind: Kind,
    size: ?u64 = null,
    mode: ?u32 = null,
    modified: ?i64 = null,
    uid: ?u32 = null,
    gid: ?u32 = null,
    link: ?[]const u8 = null,
    device: ?[2]u32 = null,
    link_count: ?u32 = null,
};

pub const Error = error{ OutOfMemory, Failed };

const block = 512;
const max_extension: u64 = 1 << 20;
/// A pair takes at least four bytes of a sparse map.
const max_extents: usize = max_extension / 4;
const cpio_header = 110;
const max_cpio_name: u64 = 1 << 16;
const max_link: u64 = 1 << 16;
const sniff_len = 64;

/// One listing. After error.Failed from open or next, failure holds the
/// error and the listing yields nothing more; deinit it either way.
/// Metadata from next borrows from the listing until the next call.
pub const Listing = struct {
    gpa: std.mem.Allocator,
    format: Format,
    limits: Limits,
    filters: []const []const []const u8 = &.{},
    filter_arena: std.heap.ArenaAllocator,
    text: std.ArrayList(u8) = .empty,
    failure: Failure = .{},
    output: u64 = 0,
    index: u64 = 0,
    entries: u64 = 0,
    finished: bool = false,
    name: std.ArrayList(u8) = .empty,
    link: std.ArrayList(u8) = .empty,
    long_name: std.ArrayList(u8) = .empty,
    long_link: std.ArrayList(u8) = .empty,
    pax: std.ArrayList(u8) = .empty,
    input: Input = .{},
    decoder: ?archive_codec.StreamDecoder = null,
    compressed_file: ?*archive_codec.FileInput = null,
    compressed_bytes: std.Io.Reader = undefined,
    zip_reader: std.Io.File.Reader = undefined,
    zip_buffer: [8192]u8 = undefined,
    zip_diagnostic: archive.Diagnostic = .{},
    remaining: u64 = 0,
    padding: u64 = 0,
    ended: bool = false,
    zip: ?ZipState = null,
    zip_body: ?*ZipBody = null,
    cpio_check: ?CpioCheck = null,
    /// Members' bodies are read, not only listed: a sparse member keeps its extents, and its
    /// stored size is held to the entry limit until the body expands it.
    bodies: bool = false,
    sparse: ?Sparse = null,

    /// The body of a GNU sparse member: the data between its holes.
    const Sparse = struct {
        logical: u64,
        /// The data the map has placed so far.
        data: u64 = 0,
        end: u64 = 0,
        extents: std.ArrayList(Extent) = .empty,
        charged: u64 = 0,
    };

    const Extent = struct { start: u64, end: u64 };

    const ZipBody = struct {
        contents: zip.Archive.Contents,
        buffer: [4096]u8,
        declared: u64,
        delivered: u64 = 0,
        expected: u32,
    };

    const CpioCheck = struct { expected: u32, sum: u32 = 0 };

    const ZipState = struct {
        archive: zip.Archive,
        iterator: zip.Archive.Iterator,
    };

    pub fn deinit(self: *Listing) void {
        self.closeZipBody();
        self.dropSparse();
        if (self.decoder) |*decoder| decoder.deinit();
        if (self.compressed_file) |file| self.gpa.destroy(file);
        if (self.zip) |*state| state.archive.deinit();
        self.input.close();
        self.input.pending.deinit(self.gpa);
        if (self.input.owned) self.gpa.free(self.input.memory);
        self.filter_arena.deinit();
        self.text.deinit(self.gpa);
        self.name.deinit(self.gpa);
        self.link.deinit(self.gpa);
        self.long_name.deinit(self.gpa);
        self.long_link.deinit(self.gpa);
        self.pax.deinit(self.gpa);
        self.* = undefined;
    }

    pub fn open(self: *Listing, gpa: std.mem.Allocator, io: std.Io, source: Source, format: Format, compression: Compression, members: []const []const u8, limits: Limits) Error!void {
        self.* = .{ .gpa = gpa, .format = format, .limits = limits, .filter_arena = .init(gpa) };
        const filters = try self.filter_arena.allocator().alloc([]const []const u8, members.len);
        for (members, filters) |member, *filter| filter.* = try self.normalize(self.filter_arena.allocator(), member);
        self.filters = filters;
        var name: ?[]const u8 = null;
        switch (source) {
            .bytes => |bytes| self.input = .{ .memory = try gpa.dupe(u8, bytes), .owned = true },
            .stream => |reader| self.input = .{ .reader = reader, .seekable = false },
            .path => |path| {
                name = path;
                const fd = while (true) {
                    if (limits.canceled.requested()) return self.failText(.Canceled, null, "operation canceled", .{});
                    const opened = std.c.open(path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true, .NONBLOCK = limits.regular_file_only }, @as(c_uint, 0));
                    const code = std.posix.errno(opened);
                    if (code == .INTR) continue;
                    if (code != .SUCCESS) return self.fail(.{ .kind = .Open, .errno = code });
                    break opened;
                };
                self.input = .{ .fd = fd };
                const stat = switch (host_stat.descriptor(fd)) {
                    .stat => |stat| stat,
                    .errno => |code| return self.fail(.{ .kind = .Open, .errno = code }),
                };
                const type_bits = stat.mode & std.posix.S.IFMT;
                if (limits.regular_file_only and type_bits != std.posix.S.IFREG) return self.failText(.Unsupported, null, "parallel archive extraction requires a regular file", .{});
                self.input.seekable = !(type_bits == std.posix.S.IFIFO or type_bits == std.posix.S.IFSOCK or type_bits == std.posix.S.IFCHR);
            },
        }
        switch (format) {
            .zip => return self.openZip(io, compression),
            .tar, .cpio => {
                var sniff: [sniff_len]u8 = undefined;
                const prefix = if (self.input.reader) |reader| prefix: {
                    reader.fill(sniff_len) catch |err| switch (err) {
                        error.EndOfStream => {},
                        error.ReadFailed => return self.failText(.Io, null, "reading archive input failed", .{}),
                    };
                    const buffered = reader.buffered();
                    break :prefix buffered[0..@min(sniff_len, buffered.len)];
                } else sniff[0..try self.input.fill(self, &sniff)];
                if (resolve(compression, prefix, name)) |codec| {
                    const raw = self.input.reader orelse if (self.input.fd) |fd| raw: {
                        const file = try gpa.create(archive_codec.FileInput);
                        self.compressed_file = file;
                        file.init(fd, prefix, limits.canceled);
                        break :raw &file.reader;
                    } else raw: {
                        self.compressed_bytes = .fixed(self.input.memory);
                        break :raw &self.compressed_bytes;
                    };
                    const format_codec: archive_codec.Compression = switch (codec) {
                        .gzip => .Gzip,
                        .xz => .Xz,
                        .lzma => .Lzma,
                        .zstd => .Zstd,
                        .bzip2 => .Bzip2,
                    };
                    self.decoder = switch (try archive_codec.StreamDecoder.open(gpa, raw, format_codec)) {
                        .ok => |decoder| decoder,
                        .failed => |failure| return self.decodeFailure(failure),
                    };
                } else if (self.input.reader == null) try self.input.unread(gpa, prefix);
            },
        }
    }

    fn decodeFailure(self: *Listing, failure: archive_codec.Failure) Error {
        defer failure.deinit(self.gpa);
        if (self.compressed_file) |file| if (file.failure) |cause| {
            if (file.errno) |code| return self.fail(.{ .kind = .Io, .errno = code });
            return self.failText(cause.kind, null, "{s}", .{cause.message});
        };
        return self.failText(failure.kind, null, "{s}", .{failure.message});
    }

    /// Reads the body of the entry next returned last; 0 at its end.
    pub fn readBody(self: *Listing, out: []u8) Error!usize {
        if (self.format == .zip) return self.readZipBody(out);
        if (self.remaining == 0 or out.len == 0) return 0;
        const want: usize = @intCast(@min(out.len, self.remaining));
        const count = try self.metered(out[0..want]);
        if (count == 0) return self.failText(.Truncated, null, "archive ended inside an entry body", .{});
        self.remaining -= count;
        if (self.cpio_check) |*check| {
            for (out[0..count]) |byte| check.sum +%= byte;
            if (self.remaining == 0) {
                defer self.cpio_check = null;
                if (check.sum != check.expected) return self.failText(.Corrupt, null, "cpio checksum mismatch", .{});
            }
        }
        return count;
    }

    /// The extents of the sparse member's stored data, once its logical size and holes are
    /// admitted; null when the member is not sparse. `readBody` reads that data in order.
    pub fn openSparse(self: *Listing) Error!?[]const Extent {
        const sparse = if (self.sparse) |*sparse| sparse else return null;
        try self.declareEntrySize(sparse.logical);
        if (std.math.cast(i64, sparse.logical) == null) return self.failText(.Limit, null, "sparse file size exceeds the host file offset range", .{});
        // Reading meters only the stored bytes.
        self.output +|= sparse.logical - self.remaining;
        if (self.output > self.limits.total_output) return self.failText(.Limit, null, "decoded output exceeds {d} bytes", .{self.limits.total_output});
        return sparse.extents.items;
    }

    fn dropSparse(self: *Listing) void {
        const sparse = if (self.sparse) |*sparse| sparse else return;
        sparse.extents.deinit(self.gpa);
        self.index -= sparse.charged;
        self.sparse = null;
    }

    fn readZipBody(self: *Listing, out: []u8) Error!usize {
        const body = self.zip_body orelse return 0;
        if (out.len == 0) return 0;
        if (self.limits.canceled.requested()) return self.failText(.Canceled, null, "operation canceled", .{});
        const count = body.contents.reader().readSliceShort(out) catch {
            const failure = body.contents.err() orelse return error.OutOfMemory;
            return switch (failure) {
                error.CrcMismatch => self.failText(.Corrupt, null, "Invalid checksum: expected 0x{x:0>8}, got 0x{x:0>8}", .{ body.expected, body.contents.checked.crc.final() }),
                error.Truncated => self.failText(.Truncated, null, "zip entry ended early", .{}),
                else => self.failText(.Corrupt, null, "zip entry is corrupt: {s}", .{@errorName(failure)}),
            };
        };
        if (count == 0) {
            self.closeZipBody();
            return 0;
        }
        body.delivered += count;
        if (body.delivered > body.declared) return self.failText(.Corrupt, null, "zip entry is larger than its declared size", .{});
        self.output +|= count;
        if (self.output > self.limits.total_output) return self.failText(.Limit, null, "decoded output exceeds {d} bytes", .{self.limits.total_output});
        return count;
    }

    fn closeZipBody(self: *Listing) void {
        const body = self.zip_body orelse return;
        body.contents.deinit();
        self.gpa.destroy(body);
        self.zip_body = null;
    }

    fn openZipBody(self: *Listing, record: zip.Record) Error!void {
        const body = try self.gpa.create(ZipBody);
        errdefer self.gpa.destroy(body);
        body.* = .{ .contents = undefined, .buffer = undefined, .declared = record.entry.size, .expected = record.crc };
        self.zip.?.archive.contents(&body.contents, record, &body.buffer, .{}) catch |err| return switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            error.UnsupportedMethod => self.failText(.Unsupported, null, "zip compression method {d}", .{@backingInt(record.method)}),
            else => self.failText(.Corrupt, null, "zip entry could not be read: {s}", .{@errorName(err)}),
        };
        self.zip_body = body;
    }

    fn openZip(self: *Listing, io: std.Io, compression: Compression) Error!void {
        if (compression != .auto and compression != .plain) return self.failText(.Unsupported, null, "zip compresses its entries itself and cannot sit behind another compression", .{});
        if (!self.input.seekable) return self.failText(.NeedsSeek, null, "zip needs a seekable input; a pipe or byte stream cannot be read as zip", .{});
        if (self.limits.canceled.requested()) return self.failText(.Canceled, null, "operation canceled", .{});
        const source: zip.Archive.Source = if (self.input.fd) |fd| file: {
            const file: std.Io.File = .{ .handle = fd, .flags = .{ .nonblocking = false } };
            self.zip_reader = file.reader(io, &self.zip_buffer);
            break :file .{ .file = &self.zip_reader };
        } else .{ .memory = self.input.memory };
        const opened = zip.Archive.open(self.gpa, source, .{
            .limits = .{ .header = std.math.maxInt(u64), .directory = self.limits.index_bytes, .entries = self.limits.entries },
            .diagnostic = &self.zip_diagnostic,
        }) catch |err| {
            return switch (err) {
                error.OutOfMemory => error.OutOfMemory,
                error.LimitExceeded => if (self.zip_diagnostic.reason == .entries_limit)
                    self.failText(.Limit, null, "archive has more than {d} entries", .{self.limits.entries})
                else
                    self.failText(.Limit, null, "entry metadata exceeds {d} bytes", .{self.limits.index_bytes}),
                error.Truncated => self.failText(.Corrupt, null, "zip central directory: Unexpected end of file", .{}),
                else => if (self.zip_diagnostic.reason == .trailer)
                    self.failText(.Corrupt, null, "zip central directory: Missing end of central directory", .{})
                else
                    self.failText(.Corrupt, null, "zip central directory: Invalid end of central directory", .{}),
            };
        };
        self.zip = .{ .archive = opened, .iterator = undefined };
        const state = &self.zip.?;
        state.iterator = state.archive.iterate();
        var it = state.archive.iterate();
        var count: u64 = 0;
        while (it.next()) |record| {
            if (self.limits.canceled.requested()) return self.failText(.Canceled, null, "operation canceled", .{});
            try self.countEntry();
            const meta = try self.zipMeta(record);
            try self.chargeIndex(96 + meta.name.len + 48);
            count += 1;
        }
        if (count != state.archive.len()) return self.failText(.Corrupt, null, "zip central directory entry count does not match its header", .{});
    }

    fn zipMeta(self: *Listing, record: zip.Record) Error!Meta {
        const name = record.raw_name;
        if (name.len == 0) return self.failText(.Corrupt, null, "zip member has an empty name", .{});
        const host: u16 = if (record.made_by) |made| made >> 8 else 0;
        const unix = host == 3 or host == 7;
        const dir = name[name.len - 1] == '/';
        var kind: Kind = .File;
        var mode: ?u32 = null;
        if (unix) {
            const raw = record.external >> 16;
            var bits: u32 = raw & 0o777;
            bits |= switch (raw & 0o170000) {
                0o060000, 0o020000, 0o040000, 0o010000, 0o120000, 0o140000 => raw & 0o170000,
                else => 0o100000,
            };
            bits |= raw & 0o7000;
            if (dir) bits |= 0o040000;
            kind = switch (bits & 0o170000) {
                0o040000 => .Directory,
                0o120000 => .Symlink,
                0o020000 => .CharDevice,
                0o060000 => .BlockDevice,
                0o010000 => .Fifo,
                0o100000, 0 => .File,
                else => .Other,
            };
            mode = bits & 0o7777;
        } else if (dir) kind = .Directory;
        return .{ .name = name, .kind = kind, .size = record.entry.size, .mode = mode, .modified = zipModified(record.extra) };
    }

    fn zipModified(extra: []const u8) ?i64 {
        var last: ?i64 = null;
        var at: usize = 0;
        while (extra.len - at >= 4) {
            const id = std.mem.readInt(u16, extra[at..][0..2], .little);
            const len = std.mem.readInt(u16, extra[at + 2 ..][0..2], .little);
            at += 4;
            if (len > extra.len - at) break;
            const data = extra[at..][0..len];
            at += len;
            switch (id) {
                0x000a => if (data.len >= 32 and std.mem.readInt(u16, data[4..6], .little) == 1 and std.mem.readInt(u16, data[6..8], .little) >= 24) {
                    const ticks = std.mem.readInt(u64, data[8..16], .little);
                    last = @as(i64, @intCast(ticks / 10_000_000)) - 11_644_473_600;
                },
                0x5455 => if (data.len >= 5 and data[0] & 1 != 0) {
                    last = std.mem.readInt(i32, data[1..5], .little);
                },
                0x5855 => if (data.len >= 8) {
                    last = std.mem.readInt(i32, data[4..8], .little);
                },
                else => {},
            }
        }
        return last;
    }

    pub fn next(self: *Listing) Error!?Meta {
        if (self.finished) return null;
        while (true) {
            const meta = (try self.nextEntry()) orelse {
                self.finished = true;
                return null;
            };
            if (try self.selected(meta.name)) return meta;
        }
    }

    fn selected(self: *Listing, name: []const u8) Error!bool {
        if (self.filters.len == 0) return true;
        var scratch = std.heap.ArenaAllocator.init(self.gpa);
        defer scratch.deinit();
        const components = try self.normalize(scratch.allocator(), name);
        for (self.filters) |filter| {
            if (filter.len > components.len) continue;
            for (filter, components[0..filter.len]) |want, have| {
                if (!std.mem.eql(u8, want, have)) break;
            } else return true;
        }
        return false;
    }

    fn normalize(self: *Listing, arena: std.mem.Allocator, name: []const u8) Error![]const []const u8 {
        if (name.len != 0 and name[0] == '/') return self.failText(.Unsafe, name, "member name is absolute", .{});
        var parts: std.ArrayList([]const u8) = .empty;
        var it = std.mem.splitScalar(u8, name, '/');
        while (it.next()) |part| {
            if (part.len == 0 or std.mem.eql(u8, part, ".")) continue;
            if (std.mem.eql(u8, part, "..")) return self.failText(.Unsafe, name, "member name contains \x60..\x60", .{});
            if (std.mem.indexOfScalar(u8, part, 0) != null) return self.failText(.Unsafe, name, "member name contains a NUL byte", .{});
            try parts.append(arena, part);
        }
        return parts.items;
    }

    fn nextEntry(self: *Listing) Error!?Meta {
        return switch (self.format) {
            .tar => self.nextTar(),
            .cpio => self.nextCpio(),
            .zip => self.nextZip(),
        };
    }

    fn nextZip(self: *Listing) Error!?Meta {
        self.closeZipBody();
        const state = &self.zip.?;
        const record = state.iterator.next() orelse return null;
        const meta = try self.zipMeta(record);
        try self.declareEntrySize(meta.size.?);
        if (meta.kind == .File) try self.openZipBody(record);
        if (meta.kind == .Symlink) {
            if (meta.size.? > max_link) return self.failText(.Limit, meta.name, "zip symlink target is too long", .{});
            const linked = try self.zipLink(record, meta);
            return linked;
        }
        return meta;
    }

    fn zipLink(self: *Listing, record: zip.Record, meta: Meta) Error!Meta {
        var contents: zip.Archive.Contents = undefined;
        var buffer: [4096]u8 = undefined;
        self.zip.?.archive.contents(&contents, record, &buffer, .{}) catch |err| return switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => self.failText(.Corrupt, meta.name, "zip entry could not be read: {s}", .{@errorName(err)}),
        };
        defer contents.deinit();
        self.link.clearRetainingCapacity();
        var sink: std.Io.Writer.Allocating = .init(self.gpa);
        defer sink.deinit();
        _ = contents.reader().streamRemaining(&sink.writer) catch {
            if (contents.err()) |failure| return self.failText(.Corrupt, meta.name, "zip entry is corrupt: {s}", .{@errorName(failure)});
            return error.OutOfMemory;
        };
        self.output +|= sink.written().len;
        if (self.output > self.limits.total_output) return self.failText(.Limit, null, "decoded output exceeds {d} bytes", .{self.limits.total_output});
        try self.link.appendSlice(self.gpa, sink.written());
        try self.chargeIndex(self.link.items.len);
        var linked = meta;
        linked.link = self.link.items;
        return linked;
    }

    fn skipBody(self: *Listing) Error!void {
        const count = self.remaining + self.padding;
        self.remaining = 0;
        self.padding = 0;
        try self.discard(count);
    }

    fn discard(self: *Listing, count: u64) Error!void {
        var left = count;
        var scratch: [8192]u8 = undefined;
        while (left > 0) {
            const want: usize = @intCast(@min(left, scratch.len));
            const got = try self.readUpTo(scratch[0..want]);
            if (got == 0) return self.failText(.Truncated, null, "archive ended inside an entry body", .{});
            left -= got;
        }
    }

    fn readUpTo(self: *Listing, out: []u8) Error!usize {
        var filled: usize = 0;
        while (filled < out.len) {
            const count = try self.metered(out[filled..]);
            if (count == 0) break;
            filled += count;
        }
        return filled;
    }

    fn metered(self: *Listing, out: []u8) Error!usize {
        const allowance = (self.limits.total_output -| self.output) +| 1;
        const want: usize = @intCast(@min(out.len, allowance));
        if (self.limits.canceled.requested()) return self.failText(.Canceled, null, "operation canceled", .{});
        const count = if (self.decoder) |*decoder| switch (try decoder.read(out[0..want], self.limits.canceled)) {
            .ok => |count| count,
            .failed => |failure| return self.decodeFailure(failure),
        } else try self.input.read(self, out[0..want]);
        self.output +|= count;
        self.input.position += count;
        if (self.output > self.limits.total_output) return self.failText(.Limit, null, "decoded output exceeds {d} bytes", .{self.limits.total_output});
        return count;
    }

    fn readExact(self: *Listing, out: []u8, what: []const u8) Error!void {
        if (try self.readUpTo(out) != out.len) return self.failText(.Truncated, null, "archive ended inside {s}", .{what});
    }

    fn countEntry(self: *Listing) Error!void {
        self.entries += 1;
        if (self.entries > self.limits.entries) return self.failText(.Limit, null, "archive has more than {d} entries", .{self.limits.entries});
    }

    fn chargeIndex(self: *Listing, bytes: u64) Error!void {
        self.index +|= bytes;
        if (self.index > self.limits.index_bytes) return self.failText(.Limit, null, "entry metadata exceeds {d} bytes", .{self.limits.index_bytes});
    }

    fn declareEntrySize(self: *Listing, size: u64) Error!void {
        if (size > self.limits.entry_output) return self.failText(.Limit, null, "entry declares {d} bytes, over the {d} byte entry limit", .{ size, self.limits.entry_output });
    }

    fn indexBytes(meta: Meta) u64 {
        return 96 + meta.name.len + (if (meta.link) |link| link.len else 0);
    }

    fn nextTar(self: *Listing) Error!?Meta {
        self.dropSparse();
        try self.skipBody();
        if (self.ended) return null;
        const meta = (try self.tarMeta()) orelse {
            self.ended = true;
            return null;
        };
        try self.countEntry();
        try self.chargeIndex(indexBytes(meta));
        const size = meta.size orelse 0;
        if (!self.bodies or self.sparse == null) try self.declareEntrySize(size);
        self.remaining = if (self.sparse) |sparse| sparse.data else size;
        self.padding = tarPadding(self.remaining);
        return meta;
    }

    fn tarPadding(size: u64) u64 {
        return (block - size % block) % block;
    }

    fn readExtension(self: *Listing, size: u64, what: []const u8, into: *std.ArrayList(u8)) Error!void {
        if (size > max_extension) return self.failText(.Limit, null, "{s} declares {d} bytes, over the {d} byte header limit", .{ what, size, max_extension });
        try self.chargeIndex(size);
        into.clearRetainingCapacity();
        try into.resize(self.gpa, @intCast(size));
        try self.readExact(into.items, what);
        try self.discard(tarPadding(size));
    }

    fn finishTrailer(self: *Listing, what: []const u8) Error!void {
        var scratch: [8192]u8 = undefined;
        while (true) {
            const count = try self.readUpTo(&scratch);
            if (count == 0) return;
            for (scratch[0..count]) |byte| if (byte != 0) return self.failOffset(.Corrupt, self.input.position, "{s}", .{what});
        }
    }

    const Pax = struct {
        path: ?[]const u8 = null,
        link: ?[]const u8 = null,
        size: ?u64 = null,
        uid: ?u64 = null,
        gid: ?u64 = null,
        mtime: ?i64 = null,
        sparse: ?PaxSparse = null,
    };

    const PaxSparse = struct {
        major_one: bool = false,
        minor_zero: bool = false,
        name: ?[]const u8 = null,
        real_size: ?[]const u8 = null,
    };

    fn tarMeta(self: *Listing) Error!?Meta {
        var has_long_name = false;
        var has_long_link = false;
        var has_pax = false;
        var header: [block]u8 = undefined;
        while (true) {
            const filled = try self.readUpTo(&header);
            if (filled == 0) return self.failOffset(.Truncated, self.input.position, "archive has no end-of-archive blocks", .{});
            if (filled < block) return self.failOffset(.Truncated, self.input.position, "archive ended inside a header", .{});
            if (std.mem.allEqual(u8, &header, 0)) {
                if (has_long_name or has_long_link or has_pax) return self.failText(.Corrupt, null, "extension header has no member to describe", .{});
                try self.finishTrailer("data follows the end-of-archive blocks");
                return null;
            }
            const offset = self.input.position - block;
            try self.verifyChecksum(&header, offset);
            const size = numField(header[124..136]) catch |err| return self.fieldFailure(&header, err, "size", offset);
            switch (header[156]) {
                'L' => {
                    try self.readExtension(size, "a GNU long name", if (has_long_name) &self.link else &self.long_name);
                    if (has_long_name) return self.failText(.Corrupt, null, "two long names describe one member", .{});
                    has_long_name = true;
                    continue;
                },
                'K' => {
                    try self.readExtension(size, "a GNU long link", if (has_long_link) &self.link else &self.long_link);
                    if (has_long_link) return self.failText(.Corrupt, null, "two long links describe one member", .{});
                    has_long_link = true;
                    continue;
                },
                'x' => {
                    try self.readExtension(size, "a pax header", &self.link);
                    _ = try self.parsePax(self.link.items);
                    if (has_pax) return self.failText(.Corrupt, null, "two pax headers describe one member", .{});
                    self.pax.clearRetainingCapacity();
                    try self.pax.appendSlice(self.gpa, self.link.items);
                    has_pax = true;
                    continue;
                },
                'g' => {
                    try self.discard(size + tarPadding(size));
                    continue;
                },
                else => {},
            }
            var pax: Pax = if (has_pax) try self.parsePax(self.pax.items) else .{};
            self.readSparse(&header, pax.size orelse size, &pax) catch |err| {
                if (err == error.Failed) self.failure.offset = offset;
                return err;
            };
            const entry = try self.tarEntry(&header, size, if (has_long_name) untilNul(self.long_name.items) else null, if (has_long_link) untilNul(self.long_link.items) else null, pax, offset);
            return entry;
        }
    }

    /// Reads the map of a sparse member, which precedes its data. Even a skipped member needs a
    /// valid one, since the map says where the next header is.
    fn readSparse(self: *Listing, header: *const [block]u8, stored: u64, pax: *Pax) Error!void {
        if (header[156] == 'S') {
            if (self.bodies) try self.declareEntrySize(stored);
            return self.readOldSparse(header, stored);
        }
        const sparse = pax.sparse orelse return;
        if (!sparse.major_one or !sparse.minor_zero) return self.failText(.Unsupported, null, "only GNU sparse PAX 1.0 tar metadata is supported", .{});
        if (header[156] != 0 and header[156] != '0') return self.failText(.Corrupt, null, "GNU sparse PAX 1.0 member is not a file", .{});
        const name = sparse.name orelse return self.failText(.Corrupt, null, "GNU sparse PAX 1.0 header is missing its original name", .{});
        const real_size = sparse.real_size orelse return self.failText(.Corrupt, null, "GNU sparse PAX 1.0 header is missing its logical size", .{});
        self.sparse = .{ .logical = try self.paxUnsigned(real_size, "GNU sparse logical size") };
        if (self.bodies) try self.declareEntrySize(stored);
        try self.readPaxSparseMap(stored);
        pax.path = name;
    }

    /// The sparse table of an old GNU header, or of an extension block: 24-byte pairs of an
    /// offset and a length, a flag after them when an extension block follows.
    fn readOldSparse(self: *Listing, header: *const [block]u8, stored: u64) Error!void {
        if (!isGnu(header)) return self.failText(.Corrupt, null, "old GNU sparse member is missing its GNU header", .{});
        const logical = octal(header[483..495]) catch |err| {
            const message = try self.fieldMessage(header, err, "real_size");
            return self.failText(.Corrupt, null, "{s}", .{message});
        };
        self.sparse = .{ .logical = logical };
        try self.addOldExtents(header[386..482]);
        var extended = header[482] == 1;
        var map_bytes: u64 = 0;
        while (extended) {
            map_bytes += block;
            try self.chargeSparseMap(map_bytes);
            var extension: [block]u8 = undefined;
            try self.readExact(&extension, "an old GNU sparse extension");
            try self.addOldExtents(extension[0..504]);
            extended = extension[504] == 1;
        }
        try self.finishSparseMap(stored);
    }

    fn addOldExtents(self: *Listing, table: []const u8) Error!void {
        var at: usize = 0;
        while (at < table.len) : (at += 24) {
            const offset = table[at..][0..12];
            const length = table[at + 12 ..][0..12];
            if (offset[0] == 0 or length[0] == 0) continue;
            const bytes = octal(length) catch |err| return self.sparseFieldFailure(length, err, "length");
            if (bytes != 0 and self.sparse.?.data % block != 0) return self.failText(.Corrupt, null, "old GNU sparse tar extent is not block-aligned", .{});
            try self.addExtent(octal(offset) catch |err| return self.sparseFieldFailure(offset, err, "offset"), bytes);
        }
    }

    fn sparseFieldFailure(self: *Listing, field: []const u8, err: FieldError, comptime name: []const u8) Error {
        var raw: std.ArrayList(u8) = .empty;
        defer raw.deinit(self.gpa);
        try appendLossy(self.gpa, &raw, untilNul(field));
        return self.failText(.Corrupt, null, "{s}{s} when getting " ++ name ++ " from sparse header", .{ switch (err) {
            error.NotUtf8 => "numeric field did not have utf-8 text: ",
            error.NotNumber => "numeric field was not a number: ",
        }, raw.items });
    }

    /// The map of a PAX 1.0 sparse member: decimal lines at the start of the stored data, a count
    /// and then an offset and a length for each extent, padded to a block.
    fn readPaxSparseMap(self: *Listing, stored: u64) Error!void {
        var map_bytes: u64 = 0;
        var left: ?u64 = null;
        var start: ?u64 = null;
        var number: ?u64 = null;
        while (true) {
            map_bytes += block;
            if (map_bytes > stored) return self.failText(.Corrupt, null, "GNU sparse PAX 1.0 map exceeds the stored member size", .{});
            try self.chargeSparseMap(map_bytes);
            var chunk: [block]u8 = undefined;
            try self.readExact(&chunk, "a GNU sparse PAX 1.0 map");
            for (chunk, 0..) |byte, index| {
                if (left == 0) {
                    if (!std.mem.allEqual(u8, chunk[index..], 0)) return self.failText(.Corrupt, null, "nonzero padding after GNU sparse PAX 1.0 map", .{});
                    break;
                }
                switch (byte) {
                    '\n' => {
                        const value = number orelse return self.failText(.Corrupt, null, "empty number in GNU sparse PAX 1.0 map", .{});
                        number = null;
                        if (left == null) {
                            left = value;
                        } else if (start) |from| {
                            try self.addExtent(from, value);
                            start = null;
                            left.? -= 1;
                        } else start = value;
                    },
                    '0'...'9' => {
                        const shifted = std.math.mul(u64, number orelse 0, 10) catch return self.sparseNumberOverflow();
                        number = std.math.add(u64, shifted, byte - '0') catch return self.sparseNumberOverflow();
                    },
                    else => return self.failText(.Corrupt, null, "invalid number in GNU sparse PAX 1.0 map", .{}),
                }
            }
            if (left == 0) return self.finishSparseMap(stored - map_bytes);
        }
    }

    fn sparseNumberOverflow(self: *Listing) Error {
        return self.failText(.Corrupt, null, "number overflows in GNU sparse PAX 1.0 map", .{});
    }

    fn chargeSparseMap(self: *Listing, map_bytes: u64) Error!void {
        if (self.limits.canceled.requested()) return self.failText(.Canceled, null, "operation canceled", .{});
        if (map_bytes > max_extension) return self.failText(.Limit, null, "GNU sparse tar map exceeds the header limit", .{});
        try self.chargeIndex(block);
    }

    fn addExtent(self: *Listing, start: u64, length: u64) Error!void {
        const sparse = &self.sparse.?;
        if (start < sparse.end) return self.failText(.Corrupt, null, "GNU sparse tar extents overlap or are out of order", .{});
        const end = std.math.add(u64, start, length) catch std.math.maxInt(u64);
        if (end > sparse.logical or end - start != length) return self.failText(.Corrupt, null, "GNU sparse tar extent exceeds the logical size", .{});
        sparse.end = end;
        sparse.data = std.math.add(u64, sparse.data, length) catch return self.failText(.Corrupt, null, "GNU sparse tar extent sizes overflow", .{});
        if (length == 0 or !self.bodies) return;
        const extents = &sparse.extents;
        if (extents.items.len >= max_extents) return self.failText(.Limit, null, "GNU sparse tar map has too many extents", .{});
        if (extents.items.len == extents.capacity) {
            const capacity = std.math.clamp(extents.capacity * 2, 4, max_extents);
            const bytes = capacity * @sizeOf(Extent);
            // Both tables exist while the larger one is filled.
            try self.chargeIndex(bytes);
            const before = sparse.charged;
            sparse.charged += bytes;
            try extents.ensureTotalCapacityPrecise(self.gpa, capacity);
            self.index -= before;
            sparse.charged -= before;
        }
        extents.appendAssumeCapacity(.{ .start = start, .end = end });
    }

    fn finishSparseMap(self: *Listing, stored: u64) Error!void {
        if (self.sparse.?.data != stored) return self.failText(.Corrupt, null, "GNU sparse tar extents do not match the stored member size", .{});
    }

    fn untilNul(bytes: []const u8) []const u8 {
        return bytes[0 .. std.mem.indexOfScalar(u8, bytes, 0) orelse bytes.len];
    }

    fn parsePax(self: *Listing, body: []const u8) Error!Pax {
        var pax: Pax = .{};
        var lines = std.mem.splitScalar(u8, body, '\n');
        while (lines.next()) |line| {
            if (line.len == 0) break;
            const malformed = "pax header: malformed pax extension";
            const space = std.mem.indexOfScalar(u8, line, ' ') orelse return self.failText(.Io, null, malformed, .{});
            const reported = std.fmt.parseInt(usize, line[0..space], 10) catch return self.failText(.Io, null, malformed, .{});
            if (line[0] == '+' or line.len + 1 != reported) return self.failText(.Io, null, malformed, .{});
            const record = line[space + 1 ..];
            const equals = std.mem.indexOfScalar(u8, record, '=') orelse return self.failText(.Io, null, malformed, .{});
            const key = record[0..equals];
            const value = record[equals + 1 ..];
            if (!std.unicode.utf8ValidateSlice(key)) continue;
            if (std.mem.eql(u8, key, "path")) {
                pax.path = value;
            } else if (std.mem.eql(u8, key, "linkpath")) {
                pax.link = value;
            } else if (std.mem.eql(u8, key, "size")) {
                pax.size = try self.paxUnsigned(value, "size");
            } else if (std.mem.eql(u8, key, "uid")) {
                pax.uid = try self.paxUnsigned(value, "uid");
            } else if (std.mem.eql(u8, key, "gid")) {
                pax.gid = try self.paxUnsigned(value, "gid");
            } else if (std.mem.eql(u8, key, "mtime")) {
                const whole = value[0 .. std.mem.indexOfScalar(u8, value, '.') orelse value.len];
                if (!std.unicode.utf8ValidateSlice(value)) return self.failText(.Corrupt, null, "pax mtime is not a number", .{});
                pax.mtime = std.fmt.parseInt(i64, whole, 10) catch return self.failText(.Corrupt, null, "pax mtime is not a number", .{});
            } else if (std.mem.startsWith(u8, key, "GNU.sparse.")) {
                if (pax.sparse == null) pax.sparse = .{};
                const sparse = &pax.sparse.?;
                const field = key["GNU.sparse.".len..];
                if (std.mem.eql(u8, field, "major")) {
                    sparse.major_one = std.mem.eql(u8, value, "1");
                } else if (std.mem.eql(u8, field, "minor")) {
                    sparse.minor_zero = std.mem.eql(u8, value, "0");
                } else if (std.mem.eql(u8, field, "name")) {
                    sparse.name = value;
                } else if (std.mem.eql(u8, field, "realsize")) sparse.real_size = value;
            }
        }
        return pax;
    }

    fn paxUnsigned(self: *Listing, value: []const u8, what: []const u8) Error!u64 {
        const digits = std.mem.indexOfAny(u8, value, "_-") == null;
        return (if (digits) std.fmt.parseInt(u64, value, 10) else error.InvalidCharacter) catch self.failText(.Corrupt, null, "pax {s} is not a number", .{what});
    }

    fn verifyChecksum(self: *Listing, header: *const [block]u8, offset: u64) Error!void {
        const stored = octal(header[148..156]) catch |err| {
            const message = try self.fieldMessage(header, err, "cksum");
            return self.failOffset(.Io, offset, "header checksum field: {s}", .{message});
        };
        var computed: u64 = 8 * 32;
        for (header[0..148]) |byte| computed += byte;
        for (header[156..]) |byte| computed += byte;
        if (@as(u32, @truncate(stored)) != computed) return self.failOffset(.Corrupt, offset, "header checksum mismatch", .{});
    }

    const FieldError = error{ NotUtf8, NotNumber };

    fn octal(field: []const u8) FieldError!u64 {
        const text = untilNul(field);
        if (!std.unicode.utf8ValidateSlice(text)) return error.NotUtf8;
        const trimmed = std.mem.trim(u8, text, " \t\n\r\x0b\x0c");
        const digits = if (trimmed.len != 0 and trimmed[0] == '+') trimmed[1..] else trimmed;
        if (digits.len == 0) return error.NotNumber;
        for (digits) |byte| if (byte < '0' or byte > '7') return error.NotNumber;
        return std.fmt.parseInt(u64, digits, 8) catch error.NotNumber;
    }

    fn numField(field: []const u8) FieldError!u64 {
        if (field[0] & 0x80 == 0) return octal(field);
        var value: u64 = 0;
        var skip: usize = 1;
        if (field.len == 8) {
            value = field[0] ^ 0x80;
        } else skip = field.len - 8;
        for (field[skip..]) |byte| value = (value << 8) | byte;
        return value;
    }

    fn isUstar(header: *const [block]u8) bool {
        return std.mem.eql(u8, header[257..263], "ustar\x00") and std.mem.eql(u8, header[263..265], "00");
    }

    fn isGnu(header: *const [block]u8) bool {
        return std.mem.eql(u8, header[257..263], "ustar ") and std.mem.eql(u8, header[263..265], " \x00");
    }

    fn headerPath(self: *Listing, header: *const [block]u8) Error![]const u8 {
        self.name.clearRetainingCapacity();
        if (isUstar(header) and (header[345] != 0 or std.mem.indexOfScalar(u8, header[0..100], '\\') != null)) {
            const prefix = untilNul(header[345..500]);
            if (prefix.len != 0) {
                try self.name.appendSlice(self.gpa, prefix);
                try self.name.append(self.gpa, '/');
            }
        }
        try self.name.appendSlice(self.gpa, untilNul(header[0..100]));
        return self.name.items;
    }

    fn fieldMessage(self: *Listing, header: *const [block]u8, err: FieldError, comptime field: []const u8) Error![]const u8 {
        const range: [2]usize = comptime if (std.mem.eql(u8, field, "cksum")) .{ 148, 156 } else if (std.mem.eql(u8, field, "size")) .{ 124, 136 } else if (std.mem.eql(u8, field, "mode")) .{ 100, 108 } else if (std.mem.eql(u8, field, "uid")) .{ 108, 116 } else if (std.mem.eql(u8, field, "gid")) .{ 116, 124 } else if (std.mem.eql(u8, field, "mtime")) .{ 136, 148 } else if (std.mem.eql(u8, field, "real_size")) .{ 483, 495 } else if (std.mem.eql(u8, field, "device_major")) .{ 329, 337 } else .{ 337, 345 };
        const raw = untilNul(header[range[0]..range[1]]);
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(self.gpa);
        switch (err) {
            error.NotUtf8 => {
                try out.appendSlice(self.gpa, "numeric field did not have utf-8 text: ");
                try appendLossy(self.gpa, &out, raw);
            },
            error.NotNumber => {
                try out.appendSlice(self.gpa, "numeric field was not a number: ");
                try out.appendSlice(self.gpa, raw);
            },
        }
        try out.appendSlice(self.gpa, " when getting " ++ field ++ " for ");
        try appendLossy(self.gpa, &out, try self.headerPath(header));
        self.link.clearRetainingCapacity();
        try self.link.appendSlice(self.gpa, out.items);
        return self.link.items;
    }

    fn appendLossy(gpa: std.mem.Allocator, out: *std.ArrayList(u8), bytes: []const u8) error{OutOfMemory}!void {
        var at: usize = 0;
        while (at < bytes.len) {
            const len = std.unicode.utf8ByteSequenceLength(bytes[at]) catch 1;
            if (at + len > bytes.len or !std.unicode.utf8ValidateSlice(bytes[at..][0..len])) {
                try out.appendSlice(gpa, "\u{FFFD}");
                at += 1;
                continue;
            }
            try out.appendSlice(gpa, bytes[at..][0..len]);
            at += len;
        }
    }

    fn fieldFailure(self: *Listing, header: *const [block]u8, err: FieldError, comptime field: []const u8, offset: u64) Error {
        const message = try self.fieldMessage(header, err, field);
        return self.failOffset(.Corrupt, offset, "{s}", .{message});
    }

    fn optionalField(self: *Listing, header: *const [block]u8, comptime start: usize, comptime end: usize, comptime numeric: bool, comptime field: []const u8, offset: u64) Error!?u64 {
        const raw = header[start..end];
        const parsed = if (numeric) numField(raw) else octal(raw);
        return parsed catch |err| {
            for (raw) |byte| {
                if (byte != 0 and byte != ' ') return self.fieldFailure(header, err, field, offset);
            }
            return null;
        };
    }

    fn tarEntry(self: *Listing, header: *const [block]u8, header_size: u64, long_name: ?[]const u8, long_link: ?[]const u8, pax: Pax, offset: u64) Error!Meta {
        var name: []const u8 = undefined;
        if (pax.path orelse long_name) |chosen| {
            self.name.clearRetainingCapacity();
            try self.name.appendSlice(self.gpa, chosen);
            name = self.name.items;
        } else name = try self.headerPath(header);
        if (name.len == 0) return self.failOffset(.Corrupt, offset, "member has an empty name", .{});
        const kind: Kind = if (self.sparse != null) .File else switch (header[156]) {
            '5' => .Directory,
            0, '0', '7' => if (name[name.len - 1] == '/') .Directory else .File,
            '2' => .Symlink,
            '1' => .Hardlink,
            '6' => .Fifo,
            '3' => .CharDevice,
            '4' => .BlockDevice,
            else => .Other,
        };
        var meta: Meta = .{ .name = name, .kind = kind, .size = if (self.sparse) |sparse| sparse.logical else pax.size orelse header_size };
        if (try self.optionalField(header, 100, 108, false, "mode", offset)) |mode| meta.mode = @truncate(mode);
        meta.modified = if (pax.mtime) |seconds| seconds else if (try self.optionalField(header, 136, 148, true, "mtime", offset)) |seconds| std.math.cast(i64, seconds) orelse std.math.maxInt(i64) else null;
        meta.uid = if (pax.uid) |uid| std.math.cast(u32, uid) else if (try self.optionalField(header, 108, 116, true, "uid", offset)) |uid| std.math.cast(u32, uid) else null;
        meta.gid = if (pax.gid) |gid| std.math.cast(u32, gid) else if (try self.optionalField(header, 116, 124, true, "gid", offset)) |gid| std.math.cast(u32, gid) else null;
        if (kind == .Symlink or kind == .Hardlink) {
            const stored: ?[]const u8 = if (header[157] != 0) untilNul(header[157..257]) else null;
            if (pax.link orelse long_link orelse stored) |target| {
                self.link.clearRetainingCapacity();
                try self.link.appendSlice(self.gpa, target);
                meta.link = self.link.items;
            }
        }
        if ((kind == .CharDevice or kind == .BlockDevice) and (isUstar(header) or isGnu(header))) {
            const major = octal(header[329..337]) catch |err| return self.fieldFailure(header, err, "device_major", offset);
            const minor = octal(header[337..345]) catch |err| return self.fieldFailure(header, err, "device_minor", offset);
            meta.device = .{ @truncate(major), @truncate(minor) };
        }
        return meta;
    }

    fn nextCpio(self: *Listing) Error!?Meta {
        try self.skipBody();
        self.cpio_check = null;
        if (self.ended) return null;
        const header_offset = self.input.position;
        var header: [cpio_header]u8 = undefined;
        const filled = try self.readUpTo(&header);
        if (filled == 0) return self.failOffset(.Truncated, header_offset, "cpio archive has no trailer", .{});
        if (filled < cpio_header) return self.failOffset(.Truncated, header_offset, "cpio archive ended inside a header", .{});
        const checked = if (std.mem.eql(u8, header[0..6], "070701")) false else if (std.mem.eql(u8, header[0..6], "070702")) true else return self.failOffset(.Unsupported, header_offset, "cpio magic is not newc (070701 or 070702)", .{});
        var fields: [13]u32 = undefined;
        for (&fields, 0..) |*field, index| {
            const text = header[6 + index * 8 ..][0..8];
            const digits = if (text[0] == '+') text[1..] else text;
            field.* = std.fmt.parseInt(u32, digits, 16) catch return self.failOffset(.Corrupt, header_offset, "cpio header field is not hexadecimal", .{});
        }
        const mode = fields[1];
        const name_size: u64 = fields[11];
        if (name_size == 0) return self.failOffset(.Corrupt, header_offset, "cpio entry has no name", .{});
        if (name_size > max_cpio_name) return self.failText(.Limit, null, "cpio name declares {d} bytes, over the {d} byte limit", .{ name_size, max_cpio_name });
        try self.chargeIndex(name_size);
        self.name.clearRetainingCapacity();
        try self.name.resize(self.gpa, @intCast(name_size));
        try self.readExact(self.name.items, "a cpio name");
        const name = self.name.items[0 .. self.name.items.len - 1];
        if (self.name.items[self.name.items.len - 1] != 0 or std.mem.indexOfScalar(u8, name, 0) != null) return self.failOffset(.Corrupt, header_offset, "cpio name is not NUL terminated", .{});
        try self.discard(align4(cpio_header + name_size) - (cpio_header + name_size));
        if (std.mem.eql(u8, name, "TRAILER!!!")) {
            self.ended = true;
            try self.finishTrailer("data follows the cpio trailer");
            return null;
        }
        const kind: Kind = switch (mode & 0o170000) {
            0o100000 => .File,
            0o040000 => .Directory,
            0o120000 => .Symlink,
            0o020000 => .CharDevice,
            0o060000 => .BlockDevice,
            0o010000 => .Fifo,
            else => .Other,
        };
        const size: u64 = fields[6];
        var meta: Meta = .{ .name = name, .kind = kind, .mode = mode & 0o7777, .modified = fields[5], .uid = fields[2], .gid = fields[3], .size = size, .link_count = fields[4] };
        if (kind == .CharDevice or kind == .BlockDevice) meta.device = .{ fields[9], fields[10] };
        try self.countEntry();
        try self.declareEntrySize(size);
        if (kind == .Symlink) {
            if (size > max_link) return self.failText(.Limit, name, "cpio symlink target is too long", .{});
            try self.chargeIndex(size);
            self.link.clearRetainingCapacity();
            try self.link.resize(self.gpa, @intCast(size));
            try self.readExact(self.link.items, "a cpio symlink target");
            try self.discard(align4(size) - size);
            if (checked) {
                var sum: u32 = 0;
                for (self.link.items) |byte| sum +%= byte;
                if (sum != fields[12]) return self.failText(.Corrupt, name, "cpio checksum mismatch", .{});
            }
            meta.link = self.link.items;
            try self.chargeIndex(indexBytes(meta));
            return meta;
        }
        try self.chargeIndex(indexBytes(meta));
        self.remaining = size;
        self.padding = align4(size) - size;
        if (checked and size > 0) self.cpio_check = .{ .expected = fields[12] };
        return meta;
    }

    fn align4(length: u64) u64 {
        return (length + 3) & ~@as(u64, 3);
    }

    fn fail(self: *Listing, failure: Failure) Error {
        self.failure = failure;
        self.finished = true;
        return error.Failed;
    }

    fn failText(self: *Listing, kind: ErrorKind, entry: ?[]const u8, comptime format: []const u8, args: anytype) Error {
        return self.failAt(kind, entry, null, format, args);
    }

    fn failOffset(self: *Listing, kind: ErrorKind, offset: u64, comptime format: []const u8, args: anytype) Error {
        return self.failAt(kind, null, offset, format, args);
    }

    fn failAt(self: *Listing, kind: ErrorKind, entry: ?[]const u8, offset: ?u64, comptime format: []const u8, args: anytype) Error {
        var message: std.ArrayList(u8) = .empty;
        defer message.deinit(self.gpa);
        try message.print(self.gpa, format, args);
        const entry_start = message.items.len;
        if (entry) |bytes| try message.appendSlice(self.gpa, bytes);
        self.text.clearRetainingCapacity();
        try self.text.appendSlice(self.gpa, message.items);
        return self.fail(.{
            .kind = kind,
            .message = self.text.items[0..entry_start],
            .entry = if (entry != null) self.text.items[entry_start..] else null,
            .offset = offset,
        });
    }
};

const Input = struct {
    fd: ?c_int = null,
    reader: ?*std.Io.Reader = null,
    memory: []const u8 = &.{},
    owned: bool = false,
    at: usize = 0,
    seekable: bool = true,
    pending: std.ArrayList(u8) = .empty,
    pending_at: usize = 0,
    position: u64 = 0,

    fn close(input: *Input) void {
        if (input.fd) |fd| _ = std.c.close(fd);
        input.fd = null;
    }

    fn rawRead(input: *Input, listing: *Listing, out: []u8) Error!usize {
        if (input.reader) |reader| {
            return reader.readSliceShort(out) catch return listing.failText(.Io, null, "reading archive input failed", .{});
        }
        if (input.fd) |fd| {
            while (true) {
                if (listing.limits.canceled.requested()) return listing.failText(.Canceled, null, "operation canceled", .{});
                const count = std.c.read(fd, out.ptr, out.len);
                const code = std.posix.errno(count);
                if (code == .INTR) continue;
                if (code != .SUCCESS) return listing.fail(.{ .kind = .Io, .errno = code });
                return @intCast(count);
            }
        }
        const count = @min(out.len, input.memory.len - input.at);
        @memcpy(out[0..count], input.memory[input.at..][0..count]);
        input.at += count;
        return count;
    }

    fn fill(input: *Input, listing: *Listing, out: []u8) Error!usize {
        var filled: usize = 0;
        while (filled < out.len) {
            const count = try input.rawRead(listing, out[filled..]);
            if (count == 0) break;
            filled += count;
        }
        return filled;
    }

    fn unread(input: *Input, gpa: std.mem.Allocator, bytes: []const u8) error{OutOfMemory}!void {
        if (input.fd == null) {
            input.at -= bytes.len;
            return;
        }
        try input.pending.appendSlice(gpa, bytes);
    }

    fn read(input: *Input, listing: *Listing, out: []u8) Error!usize {
        if (out.len == 0) return 0;
        if (input.pending_at < input.pending.items.len) {
            const count = @min(out.len, input.pending.items.len - input.pending_at);
            @memcpy(out[0..count], input.pending.items[input.pending_at..][0..count]);
            input.pending_at += count;
            return count;
        }
        return input.rawRead(listing, out);
    }
};

fn resolve(compression: Compression, peeked: []const u8, name: ?[]const u8) ?Codec {
    return switch (compression) {
        .plain => null,
        .gzip => .gzip,
        .bzip2 => .bzip2,
        .xz => .xz,
        .lzma => .lzma,
        .zstd => .zstd,
        .auto => detect(peeked) orelse if (name) |text| fromSuffix(text) else null,
    };
}

fn detect(header: []const u8) ?Codec {
    if (std.mem.startsWith(u8, header, &.{ 0x1f, 0x8b })) return .gzip;
    if (std.mem.startsWith(u8, header, "BZh")) return .bzip2;
    if (std.mem.startsWith(u8, header, &.{ 0xfd, '7', 'z', 'X', 'Z', 0 })) return .xz;
    if (std.mem.startsWith(u8, header, &.{ 0x28, 0xb5, 0x2f, 0xfd })) return .zstd;
    if (header.len >= 4 and header[0] >= 0x50 and header[0] <= 0x5f and std.mem.eql(u8, header[1..4], &.{ 0x2a, 0x4d, 0x18 })) return .zstd;
    return null;
}

fn fromSuffix(name: []const u8) ?Codec {
    const suffixes = [_]struct { []const u8, Codec }{
        .{ ".gz", .gzip },    .{ ".tgz", .gzip }, .{ ".bz2", .bzip2 }, .{ ".tbz", .bzip2 },
        .{ ".tbz2", .bzip2 }, .{ ".xz", .xz },    .{ ".txz", .xz },    .{ ".lzma", .lzma },
        .{ ".tlz", .lzma },   .{ ".zst", .zstd }, .{ ".tzst", .zstd },
    };
    for (suffixes) |entry| if (std.mem.endsWith(u8, name, entry[0])) return entry[1];
    return null;
}

const types = @import("types.zig");
const archive_codec = @import("archive_codec.zig");

const builtin_module = std.math.maxInt(u32);

pub const format_enum = archive_codec.format_name;
pub const compression_enum = archive_codec.compression_name;
pub const kind_enum = "archive.EntryKind";

pub fn formatType(table: *types.Table, arena: std.mem.Allocator) error{OutOfMemory}!types.Type {
    return archive_codec.formatType(table, arena);
}

pub fn compressionType(table: *types.Table, arena: std.mem.Allocator) error{OutOfMemory}!types.Type {
    return archive_codec.compressionType(table, arena);
}

pub fn kindType(table: *types.Table, arena: std.mem.Allocator) error{OutOfMemory}!types.Type {
    return table.enumeration(arena, builtin_module, kind_enum, std.meta.fieldNames(Kind), null);
}

/// ArchiveEntry, with its fields in record order.
pub fn entryType(table: *types.Table, arena: std.mem.Allocator) error{OutOfMemory}!types.Type {
    const optional_uint = try table.optional(arena, .uint);
    return (try table.record(arena, &.{
        .{ .name = "device_major", .ty = optional_uint },
        .{ .name = "device_minor", .ty = optional_uint },
        .{ .name = "gid", .ty = optional_uint },
        .{ .name = "kind", .ty = try kindType(table, arena) },
        .{ .name = "link_name", .ty = try table.optional(arena, .path) },
        .{ .name = "mode", .ty = optional_uint },
        .{ .name = "modified", .ty = try table.optional(arena, .int) },
        .{ .name = "path", .ty = .path },
        .{ .name = "size", .ty = optional_uint },
        .{ .name = "uid", .ty = optional_uint },
    })).?;
}

pub fn errorType(table: *types.Table, arena: std.mem.Allocator) error{OutOfMemory}!types.Type {
    return archive_codec.errorType(table, arena);
}

pub fn isEnum(view: anytype, ty: types.Type, name: []const u8) bool {
    const desc = view.desc(ty);
    return desc == .enumeration and std.mem.eql(u8, desc.enumeration.name, name);
}

pub fn isError(view: anytype, ty: types.Type) bool {
    const desc = view.desc(ty);
    return desc == .error_family and desc.error_family.module == null and std.mem.eql(u8, desc.error_family.name, "ArchiveError") and desc.error_family.variants.len == std.meta.fieldNames(ErrorKind).len;
}

pub fn matchesEntry(view: anytype, ty: types.Type) bool {
    const desc = view.desc(ty);
    if (desc != .record or desc.record.len != 10) return false;
    const expected = [_][]const u8{ "device_major", "device_minor", "gid", "kind", "link_name", "mode", "modified", "path", "size", "uid" };
    for (desc.record, expected) |field, name| {
        if (!std.mem.eql(u8, field.name, name)) return false;
    }
    return isEnum(view, desc.record[3].ty, kind_enum) and desc.record[7].ty == .path;
}

fn listAll(source: Source, format: Format, members: []const []const u8, limits: Limits, out: *std.ArrayList(u8)) !?Failure {
    const gpa = std.testing.allocator;
    var listing: Listing = undefined;
    defer listing.deinit();
    listing.open(gpa, std.testing.io, source, format, .auto, members, limits) catch |err| switch (err) {
        error.Failed => return try keptFailure(&listing, out),
        else => |other| return other,
    };
    while (listing.next() catch |err| switch (err) {
        error.Failed => return try keptFailure(&listing, out),
        else => |other| return other,
    }) |meta| try out.print(gpa, "{s}:{s}:{d};", .{ meta.name, @tagName(meta.kind), meta.size orelse 0 });
    return null;
}

fn keptFailure(listing: *const Listing, out: *std.ArrayList(u8)) !Failure {
    out.clearRetainingCapacity();
    try out.appendSlice(std.testing.allocator, listing.failure.message);
    var failure = listing.failure;
    failure.message = out.items;
    failure.entry = null;
    return failure;
}

pub fn testTar(members: []const struct { []const u8, u8, []const u8 }, trailer: usize) ![]u8 {
    const gpa = std.testing.allocator;
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    for (members) |member| {
        var header: [block]u8 = @splat(0);
        @memcpy(header[0..member[0].len], member[0]);
        _ = try std.fmt.bufPrint(header[100..108], "{o:0>7}", .{0o644});
        _ = try std.fmt.bufPrint(header[124..136], "{o:0>11}", .{member[2].len});
        _ = try std.fmt.bufPrint(header[136..148], "{o:0>11}", .{0});
        header[156] = member[1];
        @memcpy(header[257..263], "ustar\x00");
        @memcpy(header[263..265], "00");
        @memset(header[148..156], ' ');
        var sum: u32 = 0;
        for (header) |byte| sum += byte;
        _ = try std.fmt.bufPrint(header[148..156], "{o:0>7}\x00", .{sum});
        try out.appendSlice(gpa, &header);
        try out.appendSlice(gpa, member[2]);
        try out.appendNTimes(gpa, 0, @intCast(Listing.tarPadding(member[2].len)));
    }
    try out.appendNTimes(gpa, 0, trailer);
    return out.toOwnedSlice(gpa);
}

test "archive list skips a pax global header" {
    const gpa = std.testing.allocator;
    const tar = try testTar(&.{ .{ "pax_global_header", 'g', "17 comment=hello\n" }, .{ "payload.txt", '0', "payload\n" } }, 1024);
    defer gpa.free(tar);
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    try std.testing.expectEqual(@as(?Failure, null), try listAll(.{ .bytes = tar }, .tar, &.{}, .{}, &out));
    try std.testing.expectEqualStrings("payload.txt:File:8;", out.items);
}

test "archive list reports a missing trailer and data after it" {
    const gpa = std.testing.allocator;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    const cut = try testTar(&.{.{ "a.txt", '0', "alpha\n" }}, 0);
    defer gpa.free(cut);
    const truncated = (try listAll(.{ .bytes = cut }, .tar, &.{}, .{}, &out)).?;
    try std.testing.expectEqual(ErrorKind.Truncated, truncated.kind);
    try std.testing.expectEqual(@as(?u64, 1024), truncated.offset);
    const whole = try testTar(&.{.{ "a.txt", '0', "alpha\n" }}, 1024);
    defer gpa.free(whole);
    const garbage = try std.mem.concat(gpa, u8, &.{ whole, "appended" });
    defer gpa.free(garbage);
    out.clearRetainingCapacity();
    const corrupt = (try listAll(.{ .bytes = garbage }, .tar, &.{}, .{}, &out)).?;
    try std.testing.expectEqual(ErrorKind.Corrupt, corrupt.kind);
    try std.testing.expectEqualStrings("data follows the end-of-archive blocks", corrupt.message);
}

test "archive list budgets and member filters" {
    const gpa = std.testing.allocator;
    const tar = try testTar(&.{ .{ "dir/", '5', "" }, .{ "dir/a", '0', "a" }, .{ "dir/b", '0', "b" } }, 1024);
    defer gpa.free(tar);
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    try std.testing.expectEqual(@as(?Failure, null), try listAll(.{ .bytes = tar }, .tar, &.{"./dir/b"}, .{}, &out));
    try std.testing.expectEqualStrings("dir/b:File:1;", out.items);
    out.clearRetainingCapacity();
    try std.testing.expectEqualStrings("archive has more than 2 entries", (try listAll(.{ .bytes = tar }, .tar, &.{}, .{ .entries = 2 }, &out)).?.message);
    out.clearRetainingCapacity();
    try std.testing.expectEqualStrings("decoded output exceeds 1024 bytes", (try listAll(.{ .bytes = tar }, .tar, &.{}, .{ .total_output = 1024 }, &out)).?.message);
    out.clearRetainingCapacity();
    try std.testing.expectEqual(ErrorKind.Unsafe, (try listAll(.{ .bytes = tar }, .tar, &.{"../x"}, .{}, &out)).?.kind);
    out.clearRetainingCapacity();
    const canceled = (try listAll(.{ .bytes = tar }, .tar, &.{}, .{ .canceled = .{ .poll = struct {
        fn always() bool {
            return true;
        }
    }.always } }, &out)).?;
    try std.testing.expectEqual(ErrorKind.Canceled, canceled.kind);
    try std.testing.expectEqualStrings("operation canceled", canceled.message);
}

test "archive list refuses what is not a zip" {
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(std.testing.allocator);
    const failure = (try listAll(.{ .bytes = "not a zip" }, .zip, &.{}, .{}, &out)).?;
    try std.testing.expectEqual(ErrorKind.Corrupt, failure.kind);
    try std.testing.expectEqualStrings("zip central directory: Missing end of central directory", failure.message);
}
