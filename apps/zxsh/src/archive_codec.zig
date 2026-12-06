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
    else
        return @import("archive_extract.zig").moduleType(table, arena, name);
    return value;
}

pub fn isNamedEnum(view: types.RuntimeView, ty: Type, name: []const u8) bool {
    const desc = view.desc(ty);
    return desc == .enumeration and std.mem.eql(u8, desc.enumeration.name, name);
}

pub fn isErrorFamily(view: anytype, ty: Type) bool {
    const desc = view.desc(ty);
    return desc == .error_family and desc.error_family.module == null and std.mem.eql(u8, desc.error_family.name, "ArchiveError");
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
    const input = switch (try readSource(gpa, source, canceled)) {
        .ok => |bytes| bytes,
        .failed => |failure| return .{ .failed = failure },
    };
    defer gpa.free(input);
    const codec = resolveRead(compression, input, source) orelse return .{ .failed = refuse("compression format required") };
    const leaf = finalName(dest) orelse return .{ .failed = refuse("destination has no final name") };
    var pending = switch (Pending.open(io, dest, leaf)) {
        .ok => |value| value,
        .failed => |failure| return .{ .failed = failure },
    };
    const decoded = switch (try decode(gpa, codec, input, default_file_limit)) {
        .ok => |bytes| bytes,
        .failed => |failure| {
            pending.discard(io);
            return .{ .failed = failure };
        },
    };
    defer gpa.free(decoded);
    return pending.finish(io, decoded, collision);
}

/// Decodes the file at source into memory, failing once the output passes limit.
pub fn decompressBytes(gpa: Allocator, source: []const u8, compression: Compression, limit: u64, canceled: *const fn () bool) error{OutOfMemory}!Outcome([]u8) {
    const input = switch (try readSource(gpa, source, canceled)) {
        .ok => |bytes| bytes,
        .failed => |failure| return .{ .failed = failure },
    };
    defer gpa.free(input);
    const codec = resolveRead(compression, input, source) orelse return .{ .failed = refuse("compression format required") };
    return decode(gpa, codec, input, limit);
}

fn resolveRead(compression: Compression, input: []const u8, source: []const u8) ?Codec {
    if (compression != .Auto) return Codec.of(compression);
    return Codec.detect(input[0..@min(input.len, 13)]) orelse Codec.fromSuffix(source);
}

/// Reads with blocking reads: the source may be a FIFO, which std.Io's
/// readiness wait does not see reach end of file. canceled is polled
/// between reads.
fn readSource(gpa: Allocator, path: []const u8, canceled: *const fn () bool) error{OutOfMemory}!Outcome([]u8) {
    const path_z = try gpa.dupeSentinel(u8, path, 0);
    defer gpa.free(path_z);
    const fd = while (true) {
        const rc = std.c.open(path_z, .{ .ACCMODE = .RDONLY, .CLOEXEC = true });
        if (rc >= 0) break rc;
        const code = std.posix.errno(rc);
        if (code != .INTR) return .{ .failed = .{ .kind = .Open, .os = errnoError(code) } };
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
        // ziglint-ignore: Z026 -- as in XSH, a temporary file it cannot remove is left behind and the original failure is reported
        pending.dir.deleteFile(io, pending.temp()) catch {};
    }

    fn finish(pending: *Pending, io: std.Io, bytes: []const u8, collision: Collision) Outcome(void) {
        pending.file.writeStreamingAll(io, bytes) catch |err| {
            pending.discard(io);
            return .{ .failed = .{ .kind = .Io, .os = err } };
        };
        pending.file.close(io);
        defer pending.dir.close(io);
        const renamed = switch (collision) {
            .Replace => pending.dir.rename(pending.temp(), pending.dir, pending.leaf, io),
            .Refuse => pending.dir.renamePreserve(pending.temp(), pending.dir, pending.leaf, io),
        };
        renamed catch |err| {
            pending.removeTemp(io);
            if (err == error.PathAlreadyExists) return .{ .failed = .{ .kind = .Collision, .message = "destination exists" } };
            return .{ .failed = .{ .kind = .Io, .os = err } };
        };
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

    const Gzip = struct { writer: codecs.gzip.Writer, buffer: codecs.gzip.Writer.Buffer };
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
            .gzip => |gzip| &gzip.writer.writer,
            .xz => |xz| &xz.interface,
            .lzma => |lzma| &lzma.interface,
            .whole => |whole| &whole.input.writer,
        };
    }

    /// Ends the compressed stream and flushes output.
    pub fn finish(e: *Encoder) std.Io.Writer.Error!void {
        switch (e.state) {
            .gzip => |gzip| try gzip.writer.finish(),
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

fn room(limit: u64, used: usize) std.Io.Limit {
    return .limited(@intCast(limit - used + 1));
}

/// What an archive reader sees of a compressed stream: the bytes decoded
/// before the decoder failed, then that failure.
pub const Prefix = struct { bytes: []u8, failure: ?Failure };

pub fn decodePrefix(gpa: Allocator, compression: Compression, input: []const u8, limit: u64) error{OutOfMemory}!Prefix {
    const codec = Codec.of(compression).?;
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    const failure = switch (codec) {
        .gzip => try decodeGzip(gpa, input, limit, &out),
        .zstd => try decodeZstd(gpa, input, limit, &out),
        .bzip2 => try decodeBzip2(gpa, input, limit, &out),
        .xz => try decodeXz(gpa, input, limit, &out),
        .lzma => try decodeLzma(gpa, input, limit, &out),
    };
    if (failure != null and codec != .gzip and codec != .zstd) out.clearRetainingCapacity();
    return .{ .bytes = try out.toOwnedSlice(gpa), .failure = failure };
}

fn decode(gpa: Allocator, codec: Codec, input: []const u8, limit: u64) error{OutOfMemory}!Outcome([]u8) {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    const failure = switch (codec) {
        .gzip => try decodeGzip(gpa, input, limit, &out),
        .zstd => try decodeZstd(gpa, input, limit, &out),
        .bzip2 => try decodeBzip2(gpa, input, limit, &out),
        .xz => try decodeXz(gpa, input, limit, &out),
        .lzma => try decodeLzma(gpa, input, limit, &out),
    };
    if (failure) |value| {
        out.deinit(gpa);
        return .{ .failed = value };
    }
    return .{ .ok = try out.toOwnedSlice(gpa) };
}

fn decodeGzip(gpa: Allocator, input: []const u8, limit: u64, out: *std.ArrayList(u8)) error{OutOfMemory}!?Failure {
    const gzip = codecs.gzip;
    const buffer = try gpa.create(gzip.Reader.Buffer);
    defer gpa.destroy(buffer);
    const reader = try gpa.create(gzip.Reader);
    defer gpa.destroy(reader);
    var in: std.Io.Reader = .fixed(input);
    var first = true;
    while (first or in.seek < in.end) : (first = false) {
        if (in.end - in.seek < 10) return decodeFailure(.Truncated, "unexpected end of file");
        reader.* = .init(&in, buffer);
        reader.reader.appendRemaining(gpa, out, room(limit, out.items.len)) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.StreamTooLong => return try limitFailure(gpa, limit),
            error.ReadFailed => return switch (reader.err orelse error.Truncated) {
                error.Truncated => decodeFailure(.Truncated, "unexpected end of file"),
                error.BadHeader, error.HeaderTooLong, error.WrongHeaderChecksum => decodeFailure(.Corrupt, "invalid gzip header"),
                error.WrongChecksum, error.WrongSize => decodeFailure(.Corrupt, "corrupt gzip stream does not have a matching checksum"),
                else => decodeFailure(.Corrupt, "corrupt deflate stream"),
            },
        };
    }
    return null;
}

fn decodeZstd(gpa: Allocator, input: []const u8, limit: u64, out: *std.ArrayList(u8)) error{OutOfMemory}!?Failure {
    const zstd = codecs.zstd;
    const window = zstd.Reader.default_window_len;
    const buffer = try gpa.create(zstd.Reader.Buffer(window));
    defer gpa.destroy(buffer);
    const reader = try gpa.create(zstd.Reader);
    defer gpa.destroy(reader);
    var in: std.Io.Reader = .fixed(input);
    var first = true;
    while (first or in.seek < in.end) : (first = false) {
        reader.* = .init(window, &in, buffer, null);
        reader.reader.appendRemaining(gpa, out, room(limit, out.items.len)) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.StreamTooLong => return try limitFailure(gpa, limit),
            error.ReadFailed => return switch (reader.err orelse error.Truncated) {
                error.Truncated => decodeFailure(.Truncated, "incomplete frame"),
                error.BadMagic => decodeFailure(.Io, "Unknown frame descriptor"),
                error.WrongChecksum => decodeFailure(.Io, "Restored data doesn't match checksum"),
                error.WindowTooLarge => decodeFailure(.Io, "Frame requires too much memory for decoding"),
                else => decodeFailure(.Io, "Corrupted block detected"),
            },
        };
    }
    return null;
}

fn decodeBzip2(gpa: Allocator, input: []const u8, limit: u64, out: *std.ArrayList(u8)) error{OutOfMemory}!?Failure {
    const truncated = decodeFailure(.Truncated, "decompression not finished but EOF reached");
    if (input.len == 0) return truncated;
    const decoded = codecs.bzip2.decode.decompress(gpa, input, .{}) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.UnexpectedEof => truncated,
        error.InvalidMagic, error.TrailingData => decodeFailure(.Corrupt, "bzip2: bz2 header missing"),
        else => decodeFailure(.Corrupt, "bzip2: invalid data"),
    };
    out.* = .fromOwnedSlice(decoded);
    if (decoded.len > limit) {
        const failure = try limitFailure(gpa, limit);
        return failure;
    }
    return null;
}

/// The output of one whole-buffer decode doubles until it fits or passes
/// the budget; decodeOne returns null when the output was too small.
fn decodeGrowing(gpa: Allocator, input: []const u8, limit: u64, out: *std.ArrayList(u8), context: anytype) error{OutOfMemory}!union(enum) { done: usize, failed: Failure } {
    const base = out.items.len;
    const ceiling: usize = @intCast(limit + 1);
    var size: usize = @min(ceiling - base, @max(64 << 10, input.len *| 4));
    while (true) {
        try out.resize(gpa, base + size);
        switch (context.decodeOne(input, out.items[base..])) {
            .written => |result| {
                if (base + result.out_len > limit) return .{ .failed = try limitFailure(gpa, limit) };
                out.shrinkRetainingCapacity(base + result.out_len);
                return .{ .done = result.in_len };
            },
            .failed => |failure| return .{ .failed = failure },
            .too_small => {},
        }
        if (base + size >= ceiling) return .{ .failed = try limitFailure(gpa, limit) };
        size = @min(ceiling - base, size *| 2);
    }
}

const Step = union(enum) { written: struct { in_len: usize, out_len: usize }, too_small, failed: Failure };

fn decodeLzma(gpa: Allocator, input: []const u8, limit: u64, out: *std.ArrayList(u8)) error{OutOfMemory}!?Failure {
    if (input.len >= 5 and input[0] < 225 and std.mem.readInt(u32, input[1..5], .little) > 1 << 30)
        return decodeFailure(.Io, "needed memory too big for mem_limit_kb");
    const Context = struct {
        fn decodeOne(_: @This(), in: []const u8, target: []u8) Step {
            var decoder: codecs.lzma.Decompressor = .init;
            const result = decoder.decompressAlone(in, target, .{}) catch |err| return switch (err) {
                error.OutputTooSmall => .too_small,
                error.Truncated => .{ .failed = decodeFailure(.Truncated, "failed to fill whole buffer") },
                else => .{ .failed = decodeFailure(.Corrupt, "end reached but not decoder finished") },
            };
            return .{ .written = .{ .in_len = result.in_len, .out_len = result.out_len } };
        }
    };
    return switch (try decodeGrowing(gpa, input, limit, out, Context{})) {
        .done => null,
        .failed => |failure| failure,
    };
}

/// liblzma reads streams and four-byte zero padding while input remains.
fn decodeXz(gpa: Allocator, input: []const u8, limit: u64, out: *std.ArrayList(u8)) error{OutOfMemory}!?Failure {
    const truncated = decodeFailure(.Truncated, "premature eof");
    const Context = struct {
        fn decodeOne(_: @This(), in: []const u8, target: []u8) Step {
            var decoder: codecs.xz.Decompressor = .init;
            const result = decoder.decompress(in, target, .{ .streams = .one }) catch |err| return switch (err) {
                error.OutputTooSmall => .too_small,
                error.Truncated => .{ .failed = decodeFailure(.Truncated, "premature eof") },
                error.WorkspaceExceeded => .{ .failed = decodeFailure(.Limit, "xz decoder workspace exceeded") },
                error.InvalidStream, error.ChecksumMismatch => .{ .failed = decodeFailure(.Corrupt, "lzma data error") },
            };
            return .{ .written = .{ .in_len = result.in_len, .out_len = result.out_len } };
        }
    };
    var rest = input;
    var first = true;
    while (true) : (first = false) {
        if (!first) {
            const zeros = std.mem.findNone(u8, rest, &.{0}) orelse rest.len;
            if (zeros % 4 != 0) return decodeFailure(.Corrupt, "lzma data error");
            rest = rest[zeros..];
            if (rest.len == 0) return null;
        }
        if (rest.len < 12) return truncated;
        if (!std.mem.startsWith(u8, rest, &xz_magic)) return decodeFailure(.Corrupt, "stream/file format not recognized");
        switch (try decodeGrowing(gpa, rest, limit, out, Context{})) {
            .done => |taken| rest = rest[taken..],
            .failed => |failure| return failure,
        }
    }
}
