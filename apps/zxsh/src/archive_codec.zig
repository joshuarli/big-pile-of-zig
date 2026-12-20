//! The archive module's single-file conversions over libs/compress:
//! archive.compress, archive.decompress and archive.decompress_bytes, with
//! XSH's format inference, level ranges, decoded-output budget and
//! publication through a temporary file and a rename.
const std = @import("std");
const codecs = @import("compress");
const types = @import("types.zig");

const Type = types.Type;
const Allocator = std.mem.Allocator;

const enum_module = std.math.maxInt(u32);

pub const compression_name = "archive.Compression";
pub const Compression = enum { Auto, Plain, Gzip, Bzip2, Xz, Lzma, Zstd };
pub const collision_name = "archive.Collision";
pub const Collision = enum { Refuse, Replace };
pub const format_name = "archive.Format";
pub const format_variants = [_][]const u8{ "Tar", "Zip", "Cpio" };

pub const ErrorKind = enum { Open, Io, Corrupt, Truncated, Unsupported, NeedsSeek, Unsafe, Collision, Limit, Canceled, Options };

const host_io_facets = [_][]const u8{ "NotFound", "PermissionDenied", "Timeout", "InvalidData", "HostIo" };

fn kindFacets(kind: ErrorKind) []const []const u8 {
    return switch (kind) {
        .Open, .Io => &host_io_facets,
        .Corrupt, .Truncated, .Unsafe => &.{"InvalidData"},
        .Limit => &.{"CaptureLimit"},
        .Canceled => &.{"Canceled"},
        .Unsupported, .NeedsSeek, .Collision, .Options => &.{},
    };
}


pub const default_bytes_limit: u64 = 256 << 20;
pub const default_file_limit: u64 = 256 << 30;

pub fn compressionType(table: *types.Table, arena: Allocator) error{OutOfMemory}!Type {
    return table.enumeration(arena, enum_module, compression_name, comptime std.meta.fieldNames(Compression), null);
}

pub fn collisionType(table: *types.Table, arena: Allocator) error{OutOfMemory}!Type {
    return table.enumeration(arena, enum_module, collision_name, comptime std.meta.fieldNames(Collision), null);
}

pub fn formatType(table: *types.Table, arena: Allocator) error{OutOfMemory}!Type {
    return table.enumeration(arena, enum_module, format_name, &format_variants, null);
}

/// ArchiveError: every variant carries message, format, entry and offset.
pub fn errorType(table: *types.Table, arena: Allocator) error{OutOfMemory}!Type {
    const fields = try arena.dupe(types.Field, &.{
        .{ .name = "message", .ty = .str },
        .{ .name = "format", .ty = try table.optional(arena, try formatType(table, arena)) },
        .{ .name = "entry", .ty = try table.optional(arena, .path) },
        .{ .name = "offset", .ty = try table.optional(arena, .uint) },
    });
    const kinds = comptime std.enums.values(ErrorKind);
    const variants = try arena.alloc(types.ErrorVariant, kinds.len);
    for (variants, kinds) |*variant, kind| variant.* = .{ .name = @tagName(kind), .fields = fields, .facets = kindFacets(kind) };
    return table.errorFamily(arena, .{ .module = null, .name = "ArchiveError", .variants = variants });
}

/// The type an annotation names when it is one of this module's.
pub fn namedType(table: *types.Table, arena: Allocator, name: []const u8) error{OutOfMemory}!?Type {
    if (std.mem.eql(u8, name, "ArchiveEntry")) {
        const entry = try @import("archive_list.zig").entryType(table, arena);
        return entry;
    }
    if (std.mem.eql(u8, name, "ArchiveError")) {
        const value = try errorType(table, arena);
        return value;
    }
    return null;
}

/// A module-qualified annotation such as archive.Compression.
pub fn moduleType(table: *types.Table, arena: Allocator, module: []const u8, name: []const u8) error{OutOfMemory}!?Type {
    if (!std.mem.eql(u8, module, "archive")) return null;
    const value = if (std.mem.eql(u8, name, "Compression"))
        try compressionType(table, arena)
    else if (std.mem.eql(u8, name, "Collision"))
        try collisionType(table, arena)
    else if (std.mem.eql(u8, name, "Format"))
        try formatType(table, arena)
    else if (std.mem.eql(u8, name, "EntryKind"))
        try @import("archive_list.zig").kindType(table, arena)
    else
        return @import("archive_extract.zig").moduleType(table, arena, name);
    return value;
}

pub fn isErrorFamily(view: anytype, ty: Type) bool {
    const desc = view.desc(ty);
    if (desc != .error_family) return false;
    const family = desc.error_family;
    const kinds = comptime std.enums.values(ErrorKind);
    if (family.module != null or !std.mem.eql(u8, family.name, "ArchiveError") or family.variants.len != kinds.len) return false;
    for (family.variants, kinds) |variant, kind| {
        const facets = kindFacets(kind);
        if (variant.implicit_message or !std.mem.eql(u8, variant.name, @tagName(kind)) or variant.facets.len != facets.len) return false;
        for (variant.facets, facets) |actual, expected| if (!std.mem.eql(u8, actual, expected)) return false;
        const fields = variant.fields;
        if (fields.len != 4 or fields[0].ty != .str) return false;
        for (fields, [_][]const u8{ "message", "format", "entry", "offset" }) |field, name| if (!std.mem.eql(u8, field.name, name)) return false;
        for (fields[1..]) |field| if (!view.isOptional(field.ty)) return false;
        if (!types.matchesHostEnum(view.desc(view.present(fields[1].ty)), format_name, &format_variants) or
            view.present(fields[2].ty) != .path or view.present(fields[3].ty) != .uint) return false;
    }
    return true;
}

/// A refused or failed conversion. With os set, the message is that host
/// error's description; an allocated message is owned by the caller's gpa.
pub const Failure = struct {
    kind: ErrorKind,
    message: []const u8 = "",
    owned: bool = false,
    os: ?anyerror = null,

    pub fn deinit(failure: Failure, gpa: Allocator) void {
        if (failure.owned) gpa.free(failure.message);
    }
};

pub fn Outcome(comptime T: type) type {
    return union(enum) { ok: T, failed: Failure };
}

const Codec = enum {
    gzip,
    bzip2,
    xz,
    lzma,
    zstd,

    fn levelRange(codec: Codec) [2]i64 {
        return switch (codec) {
            .gzip, .xz, .lzma => .{ 0, 9 },
            .bzip2 => .{ 1, 9 },
            .zstd => .{ -131072, 22 },
        };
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

    fn detect(header: []const u8) ?Codec {
        if (std.mem.startsWith(u8, header, &.{ 0x1f, 0x8b })) return .gzip;
        if (std.mem.startsWith(u8, header, "BZh")) return .bzip2;
        if (std.mem.startsWith(u8, header, &xz_magic)) return .xz;
        if (std.mem.startsWith(u8, header, &.{ 0x28, 0xb5, 0x2f, 0xfd })) return .zstd;
        if (header.len >= 4 and header[0] >= 0x50 and header[0] <= 0x5f and std.mem.eql(u8, header[1..4], &.{ 0x2a, 0x4d, 0x18 })) return .zstd;
        return null;
    }

    fn of(compression: Compression) ?Codec {
        return switch (compression) {
            .Auto, .Plain => null,
            .Gzip => .gzip,
            .Bzip2 => .bzip2,
            .Xz => .xz,
            .Lzma => .lzma,
            .Zstd => .zstd,
        };
    }
};

const xz_magic = [_]u8{ 0xfd, '7', 'z', 'X', 'Z', 0 };

fn refuse(message: []const u8) Failure {
    return .{ .kind = .Options, .message = message };
}

/// The last normal component of a path, as Rust's Path::file_name reads it.
fn finalName(path: []const u8) ?[]const u8 {
    var end = path.len;
    while (true) {
        while (end > 0 and path[end - 1] == '/') end -= 1;
        if (end == 0) return null;
        const start = if (std.mem.lastIndexOfScalar(u8, path[0..end], '/')) |slash| slash + 1 else 0;
        const leaf = path[start..end];
        if (std.mem.eql(u8, leaf, "..")) return null;
        if (!std.mem.eql(u8, leaf, ".")) return leaf;
        if (start == 0) return null;
        end = start;
    }
}

fn parentOf(path: []const u8) []const u8 {
    var end = path.len;
    while (end > 0 and path[end - 1] == '/') end -= 1;
    const slash = std.mem.lastIndexOfScalar(u8, path[0..end], '/') orelse return ".";
    if (slash == 0) return "/";
    return path[0..slash];
}

/// Compresses the file at source into dest.
pub fn compressFile(io: std.Io, gpa: Allocator, source: []const u8, dest: []const u8, compression: Compression, level: ?i64, collision: Collision, canceled: *const fn () bool) error{OutOfMemory}!Outcome(void) {
    const leaf = finalName(dest) orelse return .{ .failed = refuse("destination has no final name") };
    const codec = Codec.of(compression) orelse (if (compression == .Auto) Codec.fromSuffix(leaf) else null) orelse
        return .{ .failed = refuse("compression format required") };
    const wanted = level orelse 6;
    const range = codec.levelRange();
    if (wanted < range[0] or wanted > range[1]) {
        const message = try std.fmt.allocPrint(gpa, "{s} level must be between {d} and {d}", .{ @tagName(codec), range[0], range[1] });
        return .{ .failed = .{ .kind = .Options, .message = message, .owned = true } };
    }
    const input = switch (try readSource(gpa, source, canceled)) {
        .ok => |bytes| bytes,
        .failed => |failure| return .{ .failed = failure },
    };
    defer gpa.free(input);
    var pending = switch (Pending.open(io, dest, leaf)) {
        .ok => |value| value,
        .failed => |failure| return .{ .failed = failure },
    };
    const encoded = encode(gpa, codec, @intCast(wanted), input) catch |err| {
        pending.discard(io);
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return .{ .failed = .{ .kind = .Io, .message = "finishing compression: the encoder failed" } };
    };
    defer gpa.free(encoded);
    return pending.finish(io, encoded, collision);
}

/// Decodes the file at source into dest.
pub fn decompressFile(io: std.Io, gpa: Allocator, source: []const u8, dest: []const u8, compression: Compression, collision: Collision, canceled: *const fn () bool) error{OutOfMemory}!Outcome(void) {
    const fd = switch (try openSource(gpa, source, canceled)) {
        .ok => |fd| fd,
        .failed => |failure| return .{ .failed = failure },
    };
    defer _ = std.c.close(fd);
    var input: FileInput = undefined;
    input.init(fd, &.{}, .{ .poll = canceled });
    const prefix = switch (input.prefix(13)) {
        .ok => |prefix| prefix,
        .failed => |failure| return .{ .failed = failure },
    };
    const codec = resolveRead(compression, prefix, source) orelse return .{ .failed = refuse("compression format required") };
    const leaf = finalName(dest) orelse return .{ .failed = refuse("destination has no final name") };
    var pending = switch (Pending.open(io, dest, leaf)) {
        .ok => |value| value,
        .failed => |failure| return .{ .failed = failure },
    };
    defer pending.discard(io);
    var buffer: [16384]u8 = undefined;
    var output = pending.file.writerStreaming(io, &buffer);
    if (try decodeTo(gpa, codec, &input.reader, &output.interface, default_file_limit, canceled)) |failure| {
        if (input.failure) |cause| {
            failure.deinit(gpa);
            return .{ .failed = cause };
        }
        if (output.err) |cause| {
            failure.deinit(gpa);
            return .{ .failed = .{ .kind = .Io, .os = cause } };
        }
        return .{ .failed = failure };
    }
    output.interface.flush() catch return .{ .failed = .{ .kind = .Io, .os = output.err orelse error.WriteFailed } };
    if (canceled()) return .{ .failed = canceledFailure() };
    return pending.publish(io, collision);
}

pub fn decompressBytes(gpa: Allocator, source: []const u8, compression: Compression, limit: u64, canceled: *const fn () bool) error{OutOfMemory}!Outcome([]u8) {
    const fd = switch (try openSource(gpa, source, canceled)) {
        .ok => |fd| fd,
        .failed => |failure| return .{ .failed = failure },
    };
    defer _ = std.c.close(fd);
    var input: FileInput = undefined;
    input.init(fd, &.{}, .{ .poll = canceled });
    const prefix = switch (input.prefix(13)) {
        .ok => |prefix| prefix,
        .failed => |failure| return .{ .failed = failure },
    };
    const codec = resolveRead(compression, prefix, source) orelse return .{ .failed = refuse("compression format required") };
    var output: std.Io.Writer.Allocating = .init(gpa);
    defer output.deinit();
    if (try decodeTo(gpa, codec, &input.reader, &output.writer, limit, canceled)) |failure| {
        if (input.failure) |cause| {
            failure.deinit(gpa);
            return .{ .failed = cause };
        }
        if (failure.os) |cause| if (cause == error.WriteFailed) return error.OutOfMemory;
        return .{ .failed = failure };
    }
    return .{ .ok = try output.toOwnedSlice() };
}

fn canceledFailure() Failure {
    return .{ .kind = .Canceled, .message = "operation canceled" };
}

fn resolveRead(compression: Compression, input: []const u8, source: []const u8) ?Codec {
    if (compression != .Auto) return Codec.of(compression);
    return Codec.detect(input[0..@min(input.len, 13)]) orelse Codec.fromSuffix(source);
}

/// Reads with blocking reads: the source may be a FIFO, which std.Io's
/// readiness wait does not see reach end of file. canceled is polled
/// between reads.
fn openSource(gpa: Allocator, path: []const u8, canceled: *const fn () bool) error{OutOfMemory}!Outcome(std.posix.fd_t) {
    const path_z = try gpa.dupeSentinel(u8, path, 0);
    defer gpa.free(path_z);
    while (!canceled()) {
        const rc = std.c.open(path_z, .{ .ACCMODE = .RDONLY, .CLOEXEC = true });
        if (rc >= 0) return .{ .ok = rc };
        const code = std.posix.errno(rc);
        if (code != .INTR) return .{ .failed = .{ .kind = .Open, .os = errnoError(code) } };
    }
    return .{ .failed = canceledFailure() };
}

fn readSource(gpa: Allocator, path: []const u8, canceled: *const fn () bool) error{OutOfMemory}!Outcome([]u8) {
    const fd = switch (try openSource(gpa, path, canceled)) {
        .ok => |fd| fd,
        .failed => |failure| return .{ .failed = failure },
    };
    defer _ = std.c.close(fd);
    var bytes: std.ArrayList(u8) = .empty;
    errdefer bytes.deinit(gpa);
    while (true) {
        if (canceled()) {
            bytes.deinit(gpa);
            return .{ .failed = .{ .kind = .Canceled, .message = "operation canceled" } };
        }
        try bytes.ensureUnusedCapacity(gpa, 64 * 1024);
        const spare = bytes.unusedCapacitySlice();
        const rc = std.c.read(fd, spare.ptr, spare.len);
        const code = std.posix.errno(rc);
        if (code == .INTR) continue;
        if (code != .SUCCESS) {
            bytes.deinit(gpa);
            return .{ .failed = .{ .kind = .Io, .os = errnoError(code) } };
        }
        if (rc == 0) break;
        bytes.items.len += @intCast(rc);
    }
    return .{ .ok = try bytes.toOwnedSlice(gpa) };
}

pub const Cancellation = union(enum) {
    poll: *const fn () bool,
    scoped: struct { context: *anyopaque, check: *const fn (*anyopaque) bool },

    pub fn requested(self: Cancellation) bool {
        return switch (self) {
            .poll => |poll| poll(),
            .scoped => |scope| scope.check(scope.context),
        };
    }
};

pub const FileInput = struct {
    reader: std.Io.Reader,
    buffer: [16384]u8,
    fd: std.posix.fd_t,
    canceled: Cancellation,
    failure: ?Failure = null,
    errno: ?std.posix.E = null,

    pub fn init(self: *FileInput, fd: std.posix.fd_t, prefetched: []const u8, canceled: Cancellation) void {
        self.* = .{
            .reader = .{ .vtable = &.{ .stream = stream, .readVec = readVec }, .buffer = &self.buffer, .seek = 0, .end = prefetched.len },
            .buffer = undefined,
            .fd = fd,
            .canceled = canceled,
        };
        @memcpy(self.buffer[0..prefetched.len], prefetched);
    }

    fn prefix(self: *FileInput, len: usize) Outcome([]const u8) {
        self.reader.fill(len) catch |err| switch (err) {
            error.EndOfStream => {},
            error.ReadFailed => return .{ .failed = self.failure.? },
        };
        return .{ .ok = self.reader.buffered() };
    }

    fn readInto(self: *FileInput, out: []u8) std.Io.Reader.Error!usize {
        while (!self.canceled.requested()) {
            const rc = std.c.read(self.fd, out.ptr, out.len);
            const code = std.posix.errno(rc);
            if (code == .INTR) continue;
            if (code != .SUCCESS) {
                self.errno = code;
                self.failure = .{ .kind = .Io, .os = errnoError(code) };
                return error.ReadFailed;
            }
            if (rc == 0) return error.EndOfStream;
            return @intCast(rc);
        }
        self.failure = canceledFailure();
        return error.ReadFailed;
    }

    fn stream(reader: *std.Io.Reader, writer: *std.Io.Writer, limit: std.Io.Limit) std.Io.Reader.StreamError!usize {
        const self: *FileInput = @fieldParentPtr("reader", reader);
        if (limit == .nothing) return 0;
        const out = limit.slice(try writer.writableSliceGreedy(1));
        const count = try self.readInto(out);
        writer.advance(count);
        return count;
    }

    fn readVec(reader: *std.Io.Reader, all: [][]u8) std.Io.Reader.Error!usize {
        const self: *FileInput = @fieldParentPtr("reader", reader);
        for (all) |out| if (out.len != 0) return self.readInto(out);
        reader.end += try self.readInto(reader.buffer[reader.end..]);
        return 0;
    }
};

fn errnoError(code: std.posix.E) anyerror {
    return switch (code) {
        .NOENT => error.FileNotFound,
        .ACCES, .PERM => error.AccessDenied,
        .ISDIR => error.IsDir,
        .NOTDIR => error.NotDir,
        .LOOP => error.SymLinkLoop,
        .NAMETOOLONG => error.NameTooLong,
        .IO => error.InputOutput,
        else => error.Unexpected,
    };
}

var temp_counter: std.atomic.Value(u64) = .init(0);

/// An output staged under a temporary name beside its destination.
const Pending = struct {
    dir: std.Io.Dir,
    file: std.Io.File,
    leaf: []const u8,
    temp_buffer: [64]u8,
    temp_len: usize,

    fn temp(pending: *const Pending) []const u8 {
        return pending.temp_buffer[0..pending.temp_len];
    }

    fn open(io: std.Io, dest: []const u8, leaf: []const u8) Outcome(Pending) {
        const dir = std.Io.Dir.cwd().openDir(io, parentOf(dest), .{}) catch |err| return .{ .failed = .{ .kind = .Open, .os = err } };
        var pending: Pending = .{ .dir = dir, .file = undefined, .leaf = leaf, .temp_buffer = undefined, .temp_len = 0 };
        for (0..16) |_| {
            const name = std.fmt.bufPrint(&pending.temp_buffer, ".xsh-archive-out-{d}-{d}", .{ std.c.getpid(), temp_counter.fetchAdd(1, .monotonic) }) catch unreachable;
            pending.temp_len = name.len;
            pending.file = dir.createFile(io, name, .{ .exclusive = true, .truncate = true }) catch |err| switch (err) {
                error.PathAlreadyExists => continue,
                else => {
                    dir.close(io);
                    return .{ .failed = .{ .kind = .Open, .os = err } };
                },
            };
            return .{ .ok = pending };
        }
        dir.close(io);
        return .{ .failed = .{ .kind = .Io, .message = "could not create a unique temporary file" } };
    }

    fn discard(pending: *Pending, io: std.Io) void {
        pending.file.close(io);
        pending.removeTemp(io);
        pending.dir.close(io);
    }

    fn removeTemp(pending: *Pending, io: std.Io) void {
        if (pending.temp_len == 0) return;
        // ziglint-ignore: Z026 -- as in XSH, a temporary file it cannot remove is left behind and the original failure is reported
        pending.dir.deleteFile(io, pending.temp()) catch {};
    }

    fn finish(pending: *Pending, io: std.Io, bytes: []const u8, collision: Collision) Outcome(void) {
        defer pending.discard(io);
        pending.file.writeStreamingAll(io, bytes) catch |err| return .{ .failed = .{ .kind = .Io, .os = err } };
        return pending.publish(io, collision);
    }

    fn publish(pending: *Pending, io: std.Io, collision: Collision) Outcome(void) {
        const renamed = switch (collision) {
            .Replace => pending.dir.rename(pending.temp(), pending.dir, pending.leaf, io),
            .Refuse => pending.dir.renamePreserve(pending.temp(), pending.dir, pending.leaf, io),
        };
        renamed catch |err| {
            if (err == error.PathAlreadyExists) return .{ .failed = .{ .kind = .Collision, .message = "destination exists" } };
            return .{ .failed = .{ .kind = .Io, .os = err } };
        };
        pending.temp_len = 0;
        return .{ .ok = {} };
    }
};

/// A compressing writer over output for archive.create: gzip, xz and lzma
/// stream as they are written; bzip2 and zstd encode the whole input at
/// finish, as encode does.
pub const Encoder = struct {
    gpa: Allocator,
    output: *std.Io.Writer,
    state: State,

    const State = union(enum) {
        gzip: *Gzip,
        xz: *Resumable(codecs.xz.Compress),
        lzma: *Resumable(codecs.lzma.Compress),
        whole: *Whole,
    };

    const Gzip = struct {
        writer: codecs.gzip.Writer,
        buffer: codecs.gzip.Writer.Buffer,
        interface: std.Io.Writer,
        streaming: bool,

        fn drain(interface: *std.Io.Writer, data: []const []const u8, splat: usize) std.Io.Writer.Error!usize {
            const self: *Gzip = @alignCast(@fieldParentPtr("interface", interface));
            if (!self.streaming) {
                self.streaming = true;
                self.writer.writer.end = interface.end;
                interface.end = 0;
                interface.buffer = &.{};
            }
            return self.writer.writer.writeSplat(data, splat);
        }

        fn finish(self: *Gzip) std.Io.Writer.Error!void {
            if (self.streaming) return self.writer.finish();
            const input = self.interface.buffered();
            if (input.len == 0 or self.writer.options.level != .@"6") {
                self.writer.writer.end = input.len;
                return self.writer.finish();
            }

            const flate = codecs.flate.encode;
            var bits: flate.BitWriter = .init(&self.buffer.scratch);
            const inner = &self.writer.inner;
            inner.finder = .{ .lazy = undefined };
            flate.lazy.compressMedium(input, &bits, &inner.finder.lazy, &self.buffer.tokens, &inner.emitter) catch return error.WriteFailed;
            const framing = codecs.gzip.encode;
            var header: [framing.header_len]u8 = undefined;
            framing.writeHeader(&header, self.writer.options.level);
            var trailer: [framing.trailer_len]u8 = undefined;
            framing.writeTrailer(&trailer, std.hash.Crc32.hash(input), @intCast(input.len));
            try self.writer.output.writeAll(&header);
            try self.writer.output.writeAll(self.buffer.scratch[0..bits.pos]);
            try self.writer.output.writeAll(&trailer);
        }
    };
    const Whole = struct { codec: Codec, level: i32, input: std.Io.Writer.Allocating };

    /// The message Rust XSH's Encode::new refuses a level with, before
    /// anything is opened.
    pub fn levelFailure(gpa: Allocator, compression: Compression, level: ?i64) error{OutOfMemory}!?[]const u8 {
        const codec = Codec.of(compression).?;
        const wanted = level orelse 6;
        const range = codec.levelRange();
        if (wanted >= range[0] and wanted <= range[1]) return null;
        const message = try std.fmt.allocPrint(gpa, "{s} level must be between {d} and {d}", .{ @tagName(codec), range[0], range[1] });
        return message;
    }

    /// The level must have passed levelFailure.
    pub fn open(gpa: Allocator, compression: Compression, level: ?i64, output: *std.Io.Writer) error{OutOfMemory}!Outcome(Encoder) {
        const codec = Codec.of(compression).?;
        const wanted = level orelse 6;
        const state: State = switch (codec) {
            .gzip => gzip: {
                const gzip = try gpa.create(Gzip);
                gzip.writer.initInPlace(output, &gzip.buffer, .{ .level = @enumFromInt(wanted) });
                gzip.streaming = false;
                gzip.interface = .{
                    .buffer = gzip.writer.writer.buffer,
                    .vtable = &.{ .drain = Gzip.drain, .flush = std.Io.Writer.noopFlush },
                };
                break :gzip .{ .gzip = gzip };
            },
            .xz => .{ .xz = Resumable(codecs.xz.Compress).create(gpa, .{ .lzma = .preset(@intCast(wanted), false) }, output) catch |err| return encoderFailure(err) },
            .lzma => .{ .lzma = Resumable(codecs.lzma.Compress).create(gpa, .{ .lzma = .preset(@intCast(wanted), false), .format = .{ .alone = .{ .size_known = false } } }, output) catch |err| return encoderFailure(err) },
            .bzip2, .zstd => whole: {
                const whole = try gpa.create(Whole);
                whole.* = .{ .codec = codec, .level = @intCast(wanted), .input = .init(gpa) };
                break :whole .{ .whole = whole };
            },
        };
        return .{ .ok = .{ .gpa = gpa, .output = output, .state = state } };
    }

    fn encoderFailure(err: anyerror) error{OutOfMemory}!Outcome(Encoder) {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return .{ .failed = .{ .kind = .Io, .message = "starting compression: the encoder failed" } };
    }

    pub fn writer(e: *Encoder) *std.Io.Writer {
        return switch (e.state) {
            .gzip => |gzip| &gzip.interface,
            .xz => |xz| &xz.interface,
            .lzma => |lzma| &lzma.interface,
            .whole => |whole| &whole.input.writer,
        };
    }

    /// Ends the compressed stream and flushes output.
    pub fn finish(e: *Encoder) std.Io.Writer.Error!void {
        switch (e.state) {
            .gzip => |gzip| try gzip.finish(),
            .xz => |xz| try xz.finish(),
            .lzma => |lzma| try lzma.finish(),
            .whole => |whole| {
                const encoded = encode(e.gpa, whole.codec, whole.level, whole.input.written()) catch return error.WriteFailed;
                defer e.gpa.free(encoded);
                try e.output.writeAll(encoded);
            },
        }
        try e.output.flush();
    }

    pub fn deinit(e: *Encoder) void {
        switch (e.state) {
            .gzip => |gzip| e.gpa.destroy(gzip),
            .xz => |xz| xz.destroy(),
            .lzma => |lzma| lzma.destroy(),
            .whole => |whole| {
                whole.input.deinit();
                e.gpa.destroy(whole);
            },
        }
        e.* = undefined;
    }
};

/// An Io.Writer over a resumable compressor whose write and finish step
/// through caller output buffers.
fn Resumable(comptime Compress: type) type {
    return struct {
        const Self = @This();

        gpa: Allocator,
        state: Compress,
        output: *std.Io.Writer,
        interface: std.Io.Writer,
        buffer: [64 * 1024]u8,

        fn create(gpa: Allocator, options: Compress.Options, output: *std.Io.Writer) !*Self {
            const self = try gpa.create(Self);
            errdefer gpa.destroy(self);
            self.* = .{ .gpa = gpa, .state = try Compress.init(gpa, options), .output = output, .interface = .{ .vtable = &.{ .drain = drain }, .buffer = undefined, .end = 0 }, .buffer = undefined };
            self.interface.buffer = &self.buffer;
            return self;
        }

        fn destroy(self: *Self) void {
            self.state.deinit();
            self.gpa.destroy(self);
        }

        fn feed(self: *Self, input: []const u8) std.Io.Writer.Error!void {
            var at: usize = 0;
            var out: [4096]u8 = undefined;
            while (true) {
                const step = self.state.write(input[at..], &out) catch return error.WriteFailed;
                at += step.in_len;
                try self.output.writeAll(out[0..step.out_len]);
                if (at == input.len and step.out_len < out.len) return;
            }
        }

        fn drain(interface: *std.Io.Writer, data: []const []const u8, splat: usize) std.Io.Writer.Error!usize {
            const self: *Self = @alignCast(@fieldParentPtr("interface", interface));
            try self.feed(interface.buffered());
            interface.end = 0;
            var written: usize = 0;
            for (data[0 .. data.len - 1]) |part| {
                try self.feed(part);
                written += part.len;
            }
            const tail = data[data.len - 1];
            for (0..splat) |_| try self.feed(tail);
            return written + tail.len * splat;
        }

        fn finish(self: *Self) std.Io.Writer.Error!void {
            try self.feed(self.interface.buffered());
            self.interface.end = 0;
            var out: [4096]u8 = undefined;
            while (true) {
                const drained = self.state.finish(&out) catch return error.WriteFailed;
                try self.output.writeAll(out[0..drained.out_len]);
                if (drained.done) return;
            }
        }
    };
}

fn encode(gpa: Allocator, codec: Codec, level: i32, input: []const u8) ![]u8 {
    switch (codec) {
        .gzip => {
            const gzip = codecs.gzip;
            const out = try gpa.alloc(u8, gzip.encode.maxCompressedLength(input.len));
            errdefer gpa.free(out);
            const len = try gzip.encode.compress(input, out, .{ .level = @enumFromInt(level) });
            return shrink(gpa, out, len);
        },
        .bzip2 => return codecs.bzip2.encode.compress(gpa, input, .{ .level = @intCast(level) }),
        .xz => {
            const xz = codecs.xz;
            const settings: xz.Compressor.Options = .{ .lzma = .preset(@intCast(level), false) };
            var encoder = try xz.Compressor.init(gpa, settings);
            defer encoder.deinit();
            const out = try gpa.alloc(u8, xz.Compressor.bound(settings, input.len));
            errdefer gpa.free(out);
            return shrink(gpa, out, try encoder.compress(input, out));
        },
        .lzma => {
            const lzma = codecs.lzma;
            var encoder = try lzma.Compressor.init(gpa, .preset(@intCast(level), false), null);
            defer encoder.deinit();
            const out = try gpa.alloc(u8, lzma.Compressor.bound(.{ .alone = .{} }, input.len));
            errdefer gpa.free(out);
            return shrink(gpa, out, try encoder.compress(input, out, .{ .alone = .{} }));
        },
        .zstd => {
            const zstd = codecs.zstd;
            const scratch = try gpa.create(zstd.encode.Buffer);
            defer gpa.destroy(scratch);
            const out = try gpa.alloc(u8, zstd.encode.maxCompressedLength(input.len));
            errdefer gpa.free(out);
            const wide = zstd.encode.WideLevel.fromInt(level) orelse unreachable;
            return shrink(gpa, out, try zstd.encode.compressWideBuffered(input, out, scratch, .{ .level = wide }));
        },
    }
}

fn shrink(gpa: Allocator, buffer: []u8, len: usize) error{OutOfMemory}![]u8 {
    if (gpa.resize(buffer, len)) return buffer[0..len];
    defer gpa.free(buffer);
    return gpa.dupe(u8, buffer[0..len]);
}

fn decodeFailure(kind: ErrorKind, message: []const u8) Failure {
    return .{ .kind = kind, .message = message };
}

fn limitFailure(gpa: Allocator, limit: u64) error{OutOfMemory}!Failure {
    return .{ .kind = .Limit, .message = try std.fmt.allocPrint(gpa, "decoded output exceeds {d} bytes", .{limit}), .owned = true };
}

pub const StreamDecoder = struct {
    const Io = std.Io;
    const Gzip = struct { reader: codecs.gzip.Reader, buffer: codecs.gzip.Reader.Buffer };
    const Zstd = struct { reader: codecs.zstd.Reader, buffer: codecs.zstd.Reader.DefaultBuffer };
    const Xz = struct { reader: codecs.xz.Decompress.Reader, buffer: [16384]u8 };
    const Lzma = struct { reader: codecs.lzma.Decompress.Reader, buffer: [16384]u8, window: []u8 };
    const Decoder = union(enum) { gzip: *Gzip, zstd: *Zstd, xz: *Xz, lzma: *Lzma, bzip2: *codecs.bzip2.Reader.Decoder };

    gpa: Allocator,
    input: *Io.Reader,
    decoder: Decoder,
    member_done: bool = true,
    first: bool = true,

    pub fn open(gpa: Allocator, input: *Io.Reader, compression: Compression) error{OutOfMemory}!Outcome(StreamDecoder) {
        const decoder: Decoder = switch (compression) {
            .Gzip => .{ .gzip = try gpa.create(Gzip) },
            .Zstd => .{ .zstd = try gpa.create(Zstd) },
            .Xz => xz: {
                const state = try gpa.create(Xz);
                state.reader = .init(gpa, input, &state.buffer, 1 << 30, .{});
                break :xz .{ .xz = state };
            },
            .Lzma => lzma: {
                const header = input.peek(13) catch |err| return .{ .failed = switch (err) {
                    error.EndOfStream => decodeFailure(.Truncated, "failed to fill whole buffer"),
                    error.ReadFailed => .{ .kind = .Io, .os = err },
                } };
                if (header[0] >= 225) return .{ .failed = decodeFailure(.Corrupt, "end reached but not decoder finished") };
                const dictionary = std.mem.readInt(u32, header[1..5], .little);
                if (dictionary > 1 << 30) return .{ .failed = decodeFailure(.Io, "needed memory too big for mem_limit_kb") };

                const state = try gpa.create(Lzma);
                errdefer gpa.destroy(state);
                state.window = try gpa.alloc(u8, codecs.lzma.Decompress.windowLength(dictionary));
                state.reader = .init(input, &state.buffer, state.window, .alone, .{});
                break :lzma .{ .lzma = state };
            },
            .Bzip2 => bzip2: {
                const state = try gpa.create(codecs.bzip2.Reader.Decoder);
                errdefer gpa.destroy(state);
                state.* = try .init(gpa, input);
                break :bzip2 .{ .bzip2 = state };
            },
            .Auto, .Plain => unreachable,
        };
        return .{ .ok = .{ .gpa = gpa, .input = input, .decoder = decoder } };
    }

    pub fn deinit(self: *StreamDecoder) void {
        switch (self.decoder) {
            .gzip => |state| self.gpa.destroy(state),
            .zstd => |state| self.gpa.destroy(state),
            .xz => |state| {
                state.reader.deinit();
                self.gpa.destroy(state);
            },
            .lzma => |state| {
                self.gpa.free(state.window);
                self.gpa.destroy(state);
            },
            .bzip2 => |state| {
                state.deinit();
                self.gpa.destroy(state);
            },
        }
        self.* = undefined;
    }

    pub fn read(self: *StreamDecoder, out: []u8, canceled: Cancellation) error{OutOfMemory}!Outcome(usize) {
        if (out.len == 0) return .{ .ok = 0 };
        while (!canceled.requested()) {
            if (self.decoder == .bzip2) {
                const count = self.decoder.bzip2.read(out) catch |err| return .{ .failed = switch (err) {
                    error.UnexpectedEof => decodeFailure(.Truncated, "decompression not finished but EOF reached"),
                    error.InvalidMagic, error.TrailingData => decodeFailure(.Corrupt, "bzip2: bz2 header missing"),
                    else => decodeFailure(.Corrupt, "bzip2: invalid data"),
                } };
                return .{ .ok = count };
            }
            if (self.member_done) {
                if (!self.first) switch (self.decoder) {
                    .xz, .lzma => return .{ .ok = 0 },
                    .bzip2 => unreachable,
                    .gzip, .zstd => _ = self.input.peek(1) catch |err| return switch (err) {
                        error.EndOfStream => .{ .ok = 0 },
                        error.ReadFailed => .{ .failed = .{ .kind = .Io, .os = err } },
                    },
                };
                switch (self.decoder) {
                    .gzip => |state| {
                        _ = self.input.peek(10) catch |err| return .{ .failed = switch (err) {
                            error.EndOfStream => decodeFailure(.Truncated, "unexpected end of file"),
                            error.ReadFailed => .{ .kind = .Io, .os = err },
                        } };
                        state.reader = .init(self.input, &state.buffer);
                    },
                    .zstd => |state| state.reader = .init(codecs.zstd.Reader.default_window_len, self.input, &state.buffer, null),
                    .xz => {
                        const header = self.input.peek(12) catch |err| return .{ .failed = switch (err) {
                            error.EndOfStream => decodeFailure(.Truncated, "premature eof"),
                            error.ReadFailed => .{ .kind = .Io, .os = err },
                        } };
                        if (!std.mem.startsWith(u8, header, &xz_magic)) return .{ .failed = decodeFailure(.Corrupt, "stream/file format not recognized") };
                    },
                    .lzma => {},
                    .bzip2 => unreachable,
                }
                self.member_done = false;
                self.first = false;
            }
            const reader = switch (self.decoder) {
                .gzip => |state| &state.reader.reader,
                .zstd => |state| &state.reader.reader,
                .xz => |state| &state.reader.interface,
                .lzma => |state| &state.reader.interface,
                .bzip2 => unreachable,
            };
            const data = reader.buffered();
            if (data.len != 0) {
                const count = @min(data.len, out.len);
                @memcpy(out[0..count], data[0..count]);
                reader.toss(count);
                return .{ .ok = count };
            }
            var slices = [_][]u8{out};
            const count = reader.readVec(&slices) catch |err| switch (err) {
                error.ReadFailed => return .{ .failed = try self.failure() },
                error.EndOfStream => {
                    self.member_done = true;
                    continue;
                },
            };
            if (count != 0) return .{ .ok = count };
        }
        return .{ .failed = canceledFailure() };
    }

    fn failure(self: *const StreamDecoder) error{OutOfMemory}!Failure {
        return switch (self.decoder) {
            .gzip => |state| switch (state.reader.err orelse error.Truncated) {
                error.Truncated => decodeFailure(.Truncated, "unexpected end of file"),
                error.BadHeader, error.HeaderTooLong, error.WrongHeaderChecksum => decodeFailure(.Corrupt, "invalid gzip header"),
                error.WrongChecksum, error.WrongSize => decodeFailure(.Corrupt, "corrupt gzip stream does not have a matching checksum"),
                else => decodeFailure(.Corrupt, "corrupt deflate stream"),
            },
            .zstd => |state| switch (state.reader.err orelse error.Truncated) {
                error.Truncated => decodeFailure(.Truncated, "incomplete frame"),
                error.BadMagic => decodeFailure(.Io, "Unknown frame descriptor"),
                error.WrongChecksum => decodeFailure(.Io, "Restored data doesn't match checksum"),
                error.WindowTooLarge => decodeFailure(.Io, "Frame requires too much memory for decoding"),
                else => decodeFailure(.Io, "Corrupted block detected"),
            },
            .xz => |state| switch (state.reader.err() orelse error.Truncated) {
                error.OutOfMemory => error.OutOfMemory,
                error.Truncated => decodeFailure(.Truncated, "premature eof"),
                error.WorkspaceExceeded, error.WindowTooLarge => decodeFailure(.Limit, "xz decoder workspace exceeded"),
                error.InvalidStream, error.ChecksumMismatch => decodeFailure(.Corrupt, "lzma data error"),
            },
            .lzma => |state| switch (state.reader.err() orelse error.Truncated) {
                error.Truncated => decodeFailure(.Truncated, "failed to fill whole buffer"),
                else => decodeFailure(.Corrupt, "end reached but not decoder finished"),
            },
            .bzip2 => unreachable,
        };
    }
};

fn writeFailure() Failure {
    return .{ .kind = .Io, .os = error.WriteFailed };
}

fn decodeTo(gpa: Allocator, codec: Codec, input: *std.Io.Reader, out: *std.Io.Writer, limit: u64, canceled: *const fn () bool) error{OutOfMemory}!?Failure {
    const compression: Compression = switch (codec) {
        .gzip => .Gzip,
        .zstd => .Zstd,
        .xz => .Xz,
        .lzma => .Lzma,
        .bzip2 => .Bzip2,
    };
    var decoder = switch (try StreamDecoder.open(gpa, input, compression)) {
        .ok => |decoder| decoder,
        .failed => |failure| return failure,
    };
    defer decoder.deinit();
    var buffer: [16384]u8 = undefined;
    var written: u64 = 0;
    while (true) {
        const wanted: usize = @intCast(@min(buffer.len, (limit - written) +| 1));
        const count = switch (try decoder.read(buffer[0..wanted], .{ .poll = canceled })) {
            .ok => |count| count,
            .failed => |failure| return failure,
        };
        if (count == 0) return null;
        if (count > limit - written) {
            const failure = try limitFailure(gpa, limit);
            return failure;
        }
        out.writeAll(buffer[0..count]) catch return writeFailure();
        written += count;
    }
}

fn neverCancel() bool {
    return false;
}

threadlocal var decode_checks_left: u8 = 0;

fn cancelDuringDecode() bool {
    if (decode_checks_left == 0) return true;
    decode_checks_left -= 1;
    return false;
}

fn expectNoPendingOutput(dir: std.Io.Dir) !void {
    var entries = dir.iterate();
    while (try entries.next(std.testing.io)) |entry| {
        try std.testing.expect(!std.mem.startsWith(u8, entry.name, ".xsh-archive-out-"));
    }
}

fn exerciseDecodeAllocation(gpa: Allocator, source: []const u8, dest: []const u8, dir: std.Io.Dir) !void {
    const io = std.testing.io;
    const result = decompressFile(io, gpa, source, dest, .Gzip, .Refuse, neverCancel) catch |err| {
        try expectNoPendingOutput(dir);
        return err;
    };
    if (result == .failed) result.failed.deinit(gpa);
    try std.testing.expect(result == .ok);
    try dir.deleteFile(io, "decoded");
    try expectNoPendingOutput(dir);
}

test "gzip preserves the last archive block across flush and streaming boundaries" {
    const gpa = std.testing.allocator;
    const limit = codecs.flate.encode.max_block_size;
    const input = try gpa.alloc(u8, limit + 1);
    defer gpa.free(input);
    const decoded = try gpa.alloc(u8, input.len);
    defer gpa.free(decoded);
    var prng = std.Random.DefaultPrng.init(1);
    prng.random().bytes(input);
    for ([_]usize{ 0, 1, 261, 262, 263, 2048, limit, limit + 1 }) |len| {
        var out: std.Io.Writer.Allocating = .init(gpa);
        defer out.deinit();
        var encoder = switch (try Encoder.open(gpa, .Gzip, null, &out.writer)) {
            .ok => |value| value,
            .failed => return error.TestUnexpectedResult,
        };
        defer encoder.deinit();
        try encoder.writer().writeAll(input[0 .. len / 2]);
        try encoder.writer().flush();
        try encoder.writer().writeAll(input[len / 2 .. len]);
        try encoder.finish();
        const written = try codecs.gzip.decode.decompress(out.written(), decoded);
        try std.testing.expectEqualSlices(u8, input[0..len], decoded[0..written]);
    }
}

test "archive decompress bounds working memory and discards unpublished output" {
    const gpa = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();

    const base = try tmp.dir.realPathFileAlloc(io, ".", gpa);
    defer gpa.free(base);
    const source = try std.fs.path.join(gpa, &.{ base, "source.gz" });
    defer gpa.free(source);
    const dest = try std.fs.path.join(gpa, &.{ base, "decoded" });
    defer gpa.free(dest);

    const size = 8 * 1024 * 1024;
    {
        const file = try tmp.dir.createFile(io, "source.gz", .{});
        defer file.close(io);
        var buffer: [8192]u8 = undefined;
        var writer = file.writerStreaming(io, &buffer);
        var encoder = switch (try Encoder.open(gpa, .Gzip, null, &writer.interface)) {
            .ok => |value| value,
            .failed => return error.TestUnexpectedResult,
        };
        defer encoder.deinit();
        const chunk: [8192]u8 = @splat(0);
        for (0..size / chunk.len) |_| try encoder.writer().writeAll(&chunk);
        try encoder.finish();
    }

    const scratch = try gpa.alloc(u8, 1024 * 1024);
    defer gpa.free(scratch);
    var bounded: std.heap.FixedBufferAllocator = .init(scratch);
    const decoded = try decompressFile(io, bounded.allocator(), source, dest, .Auto, .Refuse, neverCancel);
    try std.testing.expect(decoded == .ok);
    try std.testing.expectEqual(@as(u64, size), (try tmp.dir.statFile(io, "decoded", .{})).size);
    try tmp.dir.deleteFile(io, "decoded");

    try std.testing.checkAllAllocationFailures(gpa, exerciseDecodeAllocation, .{ source, dest, tmp.dir });

    try tmp.dir.writeFile(io, .{ .sub_path = "decoded", .data = "original" });
    decode_checks_left = 16;
    const canceled = try decompressFile(io, gpa, source, dest, .Auto, .Replace, cancelDuringDecode);
    try std.testing.expect(canceled == .failed);
    try std.testing.expectEqual(ErrorKind.Canceled, canceled.failed.kind);
    const kept = try tmp.dir.readFileAlloc(io, "decoded", gpa, .limited("original".len + 1));
    defer gpa.free(kept);
    try std.testing.expectEqualStrings("original", kept);
    try expectNoPendingOutput(tmp.dir);
}
