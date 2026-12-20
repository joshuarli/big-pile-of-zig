//! The compression transform adapter: XSH's `compression.transform` and
//! `compression.gzip_name` over `libs/compress`.
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const compress = @import("compress");
const host_stat = @import("host_stat.zig");

pub const Codec = enum {
    gzip,
    zlib,
    deflate_raw,
    bzip2,
    xz,
    lzma,
    zstd,

    const all = [_]Codec{ .gzip, .bzip2, .xz, .lzma, .zstd };

    fn named(name: []const u8) ?Codec {
        const names = [_]struct { []const u8, Codec }{
            .{ "gz", .gzip }, .{ "gzip", .gzip }, .{ "bz2", .bzip2 }, .{ "bzip2", .bzip2 },
            .{ "xz", .xz },   .{ "lzma", .lzma }, .{ "zstd", .zstd }, .{ "zst", .zstd },
        };
        for (names) |entry| if (std.mem.eql(u8, entry[0], name)) return entry[1];
        return null;
    }

    fn levels(codec: Codec) struct { i64, i64 } {
        return switch (codec) {
            .gzip, .zlib, .deflate_raw, .xz, .lzma => .{ 0, 9 },
            .bzip2 => .{ 1, 9 },
            .zstd => .{ compress.zstd.encode.WideLevel.min, compress.zstd.encode.WideLevel.max },
        };
    }

    fn recognizes(codec: Codec, header: []const u8, detected: bool) bool {
        return switch (codec) {
            .gzip => std.mem.startsWith(u8, header, "\x1f\x8b"),
            .zlib, .deflate_raw => false,
            .bzip2 => std.mem.startsWith(u8, header, "BZh"),
            .xz => std.mem.startsWith(u8, header, "\xfd7zXZ\x00"),
            .lzma => lzmaHeader(header, detected),
            .zstd => std.mem.startsWith(u8, header, "\x28\xb5\x2f\xfd") or
                (header.len >= 4 and header[0] >= 0x50 and header[0] <= 0x5f and std.mem.eql(u8, header[1..4], "\x2a\x4d\x18")),
        };
    }

    fn emptyMessage(codec: Codec) []const u8 {
        return switch (codec) {
            .gzip => "unexpected end of file",
            .zlib, .deflate_raw => "incomplete DEFLATE stream",
            .bzip2 => "decompression not finished but EOF reached",
            .xz => "premature eof",
            .lzma => "Truncated: failed to fill whole buffer",
            .zstd => "incomplete frame",
        };
    }
};

const sniff_len = 13;
const buffer_len = 64 * 1024;
const workspace_bytes: u64 = 1 << 30;

fn lzmaHeader(header: []const u8, detected: bool) bool {
    if (header.len < sniff_len or header[0] >= 225) return false;
    const dictionary = std.mem.readInt(u32, header[1..5], .little);
    const standard = std.math.isPowerOfTwo(dictionary) or (dictionary % 3 == 0 and dictionary != 0 and std.math.isPowerOfTwo(dictionary / 3));
    if (detected and dictionary != std.math.maxInt(u32) and !standard) return false;
    const size = std.mem.readInt(u64, header[5..13], .little);
    return size == std.math.maxInt(u64) or size < 1 << 38;
}

pub const Request = struct {
    source: ?[:0]const u8,
    destination: ?[:0]const u8,
    format: []const u8,
    decode: bool = false,
    level: i64 = 6,
    integrity: bool = false,
    metadata: bool = true,
    overwrite: bool = false,
    pass_through: bool = false,
};

/// Where a transform with no destination writes: the interpreter's own
/// standard output, which the caller flushes and checks afterwards.
pub const Stdout = struct {
    writer: *Io.Writer,
    absent: bool,
};

pub const Failure = union(enum) {
    errno: std.posix.E,
    message: []const u8,
    /// Writing the interpreter's standard output failed; the caller knows why.
    stdout,
};

pub const Outcome = union(enum) { ok, failure: Failure };

fn invalid(message: []const u8) Outcome {
    return .{ .failure = .{ .message = message } };
}

fn errnoOutcome(code: std.posix.E) Outcome {
    return .{ .failure = .{ .errno = code } };
}

const FdReader = struct {
    interface: Io.Reader,
    fd: std.posix.fd_t,
    errno: ?std.posix.E = null,

    fn init(fd: std.posix.fd_t, buffer: []u8) FdReader {
        return .{ .fd = fd, .interface = .{ .vtable = &.{ .stream = stream, .readVec = readVec }, .buffer = buffer, .seek = 0, .end = 0 } };
    }

    fn readInto(r: *FdReader, out: []u8) Io.Reader.Error!usize {
        while (true) {
            const count = std.c.read(r.fd, out.ptr, out.len);
            const code = std.posix.errno(count);
            switch (code) {
                .SUCCESS => return if (count == 0) error.EndOfStream else @intCast(count),
                .INTR => continue,
                else => {
                    r.errno = code;
                    return error.ReadFailed;
                },
            }
        }
    }

    fn stream(interface: *Io.Reader, writer: *Io.Writer, limit: Io.Limit) Io.Reader.StreamError!usize {
        const r: *FdReader = @alignCast(@fieldParentPtr("interface", interface));
        _ = writer;
        if (limit == .nothing) return 0;
        const n = try r.readInto(limit.slice(interface.buffer));
        interface.seek = 0;
        interface.end = n;
        return 0;
    }

    fn readVec(interface: *Io.Reader, data: [][]u8) Io.Reader.Error!usize {
        const r: *FdReader = @alignCast(@fieldParentPtr("interface", interface));
        if (data[0].len != 0) return r.readInto(data[0]);
        const n = try r.readInto(interface.buffer[interface.end..]);
        interface.end += n;
        return 0;
    }
};

const FdWriter = struct {
    interface: Io.Writer,
    fd: std.posix.fd_t,
    errno: ?std.posix.E = null,

    fn init(fd: std.posix.fd_t, buffer: []u8) FdWriter {
        return .{ .fd = fd, .interface = .{ .vtable = &.{ .drain = drain }, .buffer = buffer, .end = 0 } };
    }

    fn writeAll(w: *FdWriter, bytes: []const u8) Io.Writer.Error!void {
        var offset: usize = 0;
        while (offset < bytes.len) {
            const count = std.c.write(w.fd, bytes[offset..].ptr, bytes.len - offset);
            const code = std.posix.errno(count);
            switch (code) {
                .SUCCESS => offset += @intCast(count),
                .INTR => continue,
                else => {
                    w.errno = code;
                    return error.WriteFailed;
                },
            }
        }
    }

    fn drain(interface: *Io.Writer, data: []const []const u8, splat: usize) Io.Writer.Error!usize {
        const w: *FdWriter = @alignCast(@fieldParentPtr("interface", interface));
        try w.writeAll(interface.buffer[0..interface.end]);
        interface.end = 0;
        var written: usize = 0;
        for (data[0 .. data.len - 1]) |bytes| {
            try w.writeAll(bytes);
            written += bytes.len;
        }
        const last = data[data.len - 1];
        for (0..splat) |_| {
            try w.writeAll(last);
            written += last.len;
        }
        return written;
    }
};

/// Candidate formats: one name, "auto" for every codec, or a comma-separated
/// list; several candidates are only meaningful when decoding.
fn parseFormats(value: []const u8, decode: bool, into: *std.ArrayList(Codec), gpa: std.mem.Allocator) error{OutOfMemory}!?[]const u8 {
    if (std.mem.eql(u8, value, "auto")) {
        try into.appendSlice(gpa, &Codec.all);
    } else if (std.mem.eql(u8, value, "zlib")) {
        try into.append(gpa, .zlib);
    } else if (std.mem.eql(u8, value, "deflate-raw")) {
        try into.append(gpa, .deflate_raw);
    } else {
        var names = std.mem.splitScalar(u8, value, ',');
        while (names.next()) |name| {
            if (Codec.named(name)) |codec| {
                try into.append(gpa, codec);
            } else if (std.mem.eql(u8, name, "auto") or name.len == 0) {
                return "explicit compression format required";
            } else return "unsupported compression";
        }
    }
    if (into.items.len > 1 and !decode) return "explicit compression format required";
    return null;
}

const Sink = union(enum) {
    discard: Io.Writer.Discarding,
    file: FdWriter,
    stdout: *Io.Writer,

    fn writer(sink: *Sink) *Io.Writer {
        return switch (sink.*) {
            .discard => |*d| &d.writer,
            .file => |*f| &f.interface,
            .stdout => |w| w,
        };
    }

    fn writeFailure(sink: *const Sink) Failure {
        return switch (sink.*) {
            .discard => .{ .errno = .IO },
            .file => |f| .{ .errno = f.errno orelse .IO },
            .stdout => .stdout,
        };
    }
};

const Temp = struct {
    fd: std.posix.fd_t,
    path: [:0]u8,
};

fn createTemp(gpa: std.mem.Allocator, destination: []const u8) error{OutOfMemory}!union(enum) { temp: Temp, errno: std.posix.E } {
    const parent = std.fs.path.dirname(destination) orelse ".";
    const alphabet = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789";
    var attempt: usize = 0;
    while (true) : (attempt += 1) {
        var name: [6]u8 = undefined;
        var seed: [8]u8 = undefined;
        randomBytes(&seed);
        var bits = std.mem.readInt(u64, &seed, .little);
        for (&name) |*c| {
            c.* = alphabet[bits % alphabet.len];
            bits /= alphabet.len;
        }
        const path = try std.fmt.allocPrintSentinel(gpa, "{s}/.tmp{s}", .{ parent, &name }, 0);
        const fd = std.c.open(path, .{ .ACCMODE = .RDWR, .CREAT = true, .EXCL = true, .CLOEXEC = true }, @as(std.c.mode_t, 0o666));
        const code = std.posix.errno(fd);
        if (code == .SUCCESS) return .{ .temp = .{ .fd = fd, .path = path } };
        gpa.free(path);
        if (code != .EXIST or attempt == 100) return .{ .errno = code };
    }
}

fn randomBytes(out: []u8) void {
    if (builtin.os.tag.isDarwin()) {
        std.c.arc4random_buf(out.ptr, out.len);
    } else {
        _ = std.os.linux.getrandom(out.ptr, out.len, 0);
    }
}

/// Compresses or decompresses one stream, as Rust XSH's `compression.transform`
/// does: a named destination is published through a temporary file beside it,
/// and standard output may receive a partial stream before a failure.
pub fn transform(gpa: std.mem.Allocator, request: Request, stdout: Stdout, stdin_closed: bool) error{OutOfMemory}!Outcome {
    if (request.integrity and (request.destination != null or !request.decode))
        return invalid("integrity testing requires decode and no destination");
    if (request.pass_through and (!request.decode or request.integrity or request.destination != null))
        return invalid("pass-through requires decoding to stdout without integrity testing");
    var formats: std.ArrayList(Codec) = .empty;
    defer formats.deinit(gpa);
    if (try parseFormats(request.format, request.decode, &formats, gpa)) |message| return invalid(message);
    const codec = formats.items[0];
    const explicit_deflate = codec == .zlib or codec == .deflate_raw;
    if (explicit_deflate and request.pass_through) return invalid("explicit DEFLATE framing does not support pass-through");
    if (formats.items.len == 1) {
        const low, const high = codec.levels();
        if (request.level < low or request.level > high) {
            if (explicit_deflate) return invalid("DEFLATE level must be between 0 and 9");
            return .{ .failure = .{ .message = try std.fmt.allocPrint(gpa, "Options: {s} level must be between {d} and {d}", .{ @tagName(codec), low, high }) } };
        }
    }

    var source_fd: std.posix.fd_t = 0;
    var source_stat: ?host_stat.Stat = null;
    defer if (request.source != null) {
        _ = std.c.close(source_fd);
    };
    if (request.source) |path| {
        source_fd = std.c.open(path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, @as(std.c.mode_t, 0));
        const code = std.posix.errno(source_fd);
        if (code != .SUCCESS) {
            source_fd = -1;
            return errnoOutcome(code);
        }
        switch (host_stat.descriptor(source_fd)) {
            .stat => |st| source_stat = st,
            .errno => |e| return errnoOutcome(e),
        }
    } else if (stdin_closed) return errnoOutcome(.BADF);

    if (request.destination) |destination| if (request.source) |source| {
        const same_file = switch (host_stat.at(std.c.AT.FDCWD, destination, true)) {
            .stat => |st| st.device == source_stat.?.device and st.inode == source_stat.?.inode,
            .errno => |code| if (code == .NOENT) false else return errnoOutcome(code),
        };
        if (same_file or std.mem.eql(u8, source, destination)) return invalid("source and destination are the same file");
    };

    var temp: ?Temp = null;
    defer if (temp) |t| {
        _ = std.c.close(t.fd);
        _ = std.c.unlink(t.path);
        gpa.free(t.path);
    };
    if (request.destination) |destination| switch (try createTemp(gpa, destination)) {
        .temp => |t| temp = t,
        .errno => |code| return errnoOutcome(code),
    };

    const write_buffer = try gpa.alloc(u8, buffer_len);
    defer gpa.free(write_buffer);
    var sink: Sink = if (request.integrity)
        .{ .discard = .init(write_buffer) }
    else if (temp) |t|
        .{ .file = .init(t.fd, write_buffer) }
    else blk: {
        if (stdout.absent) return errnoOutcome(.BADF);
        break :blk .{ .stdout = stdout.writer };
    };

    const read_buffer = try gpa.alloc(u8, buffer_len);
    defer gpa.free(read_buffer);
    var input: FdReader = .init(source_fd, read_buffer);

    var header_time: ?u32 = null;
    if (request.decode) {
        switch (try decodeInput(gpa, &input, &sink, formats.items, request.pass_through, &header_time)) {
            .ok => {},
            .failure => |failure| return .{ .failure = failure },
        }
    } else {
        const name: []const u8 = if (request.source) |path| std.fs.path.basename(path) else "";
        const mtime: u32 = if (source_stat) |st| @intCast(std.math.clamp(st.mtime.sec, 0, std.math.maxInt(u32))) else 0;
        switch (try encodeInput(gpa, &input, &sink, codec, request.level, if (request.metadata and codec == .gzip) .{ .name = name, .mtime = mtime } else null, request.source != null)) {
            .ok => {},
            .failure => |failure| return .{ .failure = failure },
        }
    }
    sink.writer().flush() catch return .{ .failure = sink.writeFailure() };

    if (temp) |t| {
        if (source_stat) |st| {
            const changed = std.posix.errno(std.c.fchmod(t.fd, @intCast(st.mode & 0o7777)));
            if (changed != .SUCCESS) return errnoOutcome(changed);
            var modified = st.mtime;
            if (request.metadata) if (header_time) |seconds| {
                modified = .{ .sec = seconds, .nsec = 0 };
            };
            const times = [2]std.c.timespec{ st.atime, modified };
            const code = std.posix.errno(std.c.futimens(t.fd, &times));
            if (code != .SUCCESS) return errnoOutcome(code);
        }
        const synced = std.posix.errno(std.c.fsync(t.fd));
        if (synced != .SUCCESS) return errnoOutcome(synced);
        const destination = request.destination.?;
        if (request.overwrite) {
            const code = std.posix.errno(std.c.rename(t.path, destination));
            if (code != .SUCCESS) return errnoOutcome(code);
        } else {
            const code = std.posix.errno(std.c.linkat(std.c.AT.FDCWD, t.path, std.c.AT.FDCWD, destination, 0));
            if (code != .SUCCESS) return errnoOutcome(code);
            _ = std.c.unlink(t.path);
        }
        _ = std.c.close(t.fd);
        gpa.free(t.path);
        temp = null;
    }
    return .ok;
}

const GzipHeader = struct { name: []const u8, mtime: u32 };

fn preferFixedLiterals(plain: []const u8, encoded: []u8, framed: bool) usize {
    const flate = compress.flate.encode;
    const start: usize = if (framed) compress.zlib.encode.header_len else 0;
    const end = encoded.len - if (framed) @as(usize, compress.zlib.encode.trailer_len) else 0;
    if (plain.len > flate.max_block_size or plain.len + 2 >= end - start) return encoded.len;
    var bits: usize = 3 + flate.fixed_literal_codes[256].len;
    for (plain) |byte| bits += flate.fixed_literal_codes[byte].len;
    if ((bits + 7) / 8 >= end - start) return encoded.len;
    var writer = flate.BitWriter.init(encoded[start..end]);
    writer.writeBits(0b011, 3) catch unreachable;
    for (plain) |byte| writer.writeCode(flate.fixed_literal_codes[byte]) catch unreachable;
    writer.writeCode(flate.fixed_literal_codes[256]) catch unreachable;
    writer.finish() catch unreachable;
    const written = start + writer.pos;
    std.mem.copyForwards(u8, encoded[written..], encoded[end..]);
    return written + (encoded.len - end);
}

fn encodeInput(gpa: std.mem.Allocator, input: *FdReader, sink: *Sink, codec: Codec, level: i64, gzip_header: ?GzipHeader, size_known: bool) error{OutOfMemory}!Outcome {
    const plain = input.interface.allocRemaining(gpa, .unlimited) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.ReadFailed => return errnoOutcome(input.errno orelse .IO),
        error.StreamTooLong => return errnoOutcome(.FBIG),
    };
    defer gpa.free(plain);
    const out = sink.writer();
    switch (codec) {
        inline .zlib, .deflate_raw => |framing| {
            const encoder = if (framing == .zlib) compress.zlib.encode else compress.flate.encode;
            const target = try gpa.alloc(u8, encoder.maxCompressedLength(plain.len));
            defer gpa.free(target);
            const encoded = encoder.compress(plain, target, .{ .level = @enumFromInt(level) }) catch return errnoOutcome(.FBIG);
            const len = if (level == 0) encoded else preferFixedLiterals(plain, target[0..encoded], framing == .zlib);
            out.writeAll(target[0..len]) catch return .{ .failure = sink.writeFailure() };
        },
        .gzip => {
            const flate_level: compress.flate.encode.Level = @enumFromInt(level);
            var header: compress.gzip.metadata.Header = .{ .xfl = if (level >= 9) 2 else if (level <= 1) 4 else 0 };
            if (gzip_header) |fields| {
                header.name = fields.name;
                header.mtime = fields.mtime;
            }
            const target = try gpa.alloc(u8, compress.gzip.encode.maxCompressedLength(plain.len) + compress.gzip.metadata.headerLen(header));
            defer gpa.free(target);
            const len = compress.gzip.metadata.compressWithHeader(plain, target, header, .{ .level = flate_level }) catch
                return invalid("invalid gzip header");
            out.writeAll(target[0..len]) catch return .{ .failure = sink.writeFailure() };
        },
        .bzip2 => {
            const packed_bytes = compress.bzip2.encode.compress(gpa, plain, .{ .level = @intCast(level) }) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => return invalid("bzip2 compression failed"),
            };
            defer gpa.free(packed_bytes);
            out.writeAll(packed_bytes) catch return .{ .failure = sink.writeFailure() };
        },
        .xz => {
            const options: compress.xz.Compressor.Options = .{ .lzma = .preset(@intCast(level), false), .check = .crc64 };
            var encoder = compress.xz.Compressor.init(gpa, options) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => return invalid("Options: xz encoder options are not supported"),
            };
            defer encoder.deinit();
            const target = try gpa.alloc(u8, compress.xz.Compressor.bound(options, plain.len));
            defer gpa.free(target);
            const len = encoder.compress(plain, target) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => return invalid("xz compression failed"),
            };
            out.writeAll(target[0..len]) catch return .{ .failure = sink.writeFailure() };
        },
        .lzma => {
            const format: compress.lzma.Compressor.Format = .{ .alone = .{ .size_known = size_known } };
            var encoder = compress.lzma.Compressor.init(gpa, .preset(@intCast(level), false), null) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => return invalid("Options: lzma encoder options are not supported"),
            };
            defer encoder.deinit();
            const target = try gpa.alloc(u8, compress.lzma.Compressor.bound(format, plain.len));
            defer gpa.free(target);
            const len = encoder.compress(plain, target, format) catch return invalid("lzma compression failed");
            out.writeAll(target[0..len]) catch return .{ .failure = sink.writeFailure() };
        },
        .zstd => {
            const target = try gpa.alloc(u8, compress.zstd.encode.maxCompressedLength(plain.len));
            defer gpa.free(target);
            const buffer = try gpa.create(compress.zstd.encode.Buffer);
            defer gpa.destroy(buffer);
            buffer.* = .{};
            const len = compress.zstd.encode.compressWideBuffered(plain, target, buffer, .{ .level = .{ .value = @intCast(level) } }) catch
                return invalid("zstd compression failed");
            out.writeAll(target[0..len]) catch return .{ .failure = sink.writeFailure() };
        },
    }
    return .ok;
}

/// Decodes the input, choosing among several candidate codecs from its first
/// bytes. The sniffed bytes stay buffered in the reader, so standard input is
/// read once. Unrecognized input is copied through when `pass_through` is set.
fn decodeInput(gpa: std.mem.Allocator, input: *FdReader, sink: *Sink, formats: []const Codec, pass_through: bool, header_time: *?u32) error{OutOfMemory}!Outcome {
    const in = &input.interface;
    const out = sink.writer();
    const detected = formats.len > 1;
    in.fill(sniff_len) catch |err| switch (err) {
        error.EndOfStream => {},
        error.ReadFailed => return errnoOutcome(input.errno orelse .IO),
    };
    const prefix = in.buffered()[0..@min(in.bufferedLen(), sniff_len)];
    var chosen = formats[0];
    if (detected or pass_through) {
        for (formats) |format| {
            if (format.recognizes(prefix, detected)) {
                chosen = format;
                break;
            }
        } else {
            if (pass_through) {
                _ = in.streamRemaining(out) catch |err| switch (err) {
                    error.ReadFailed => return errnoOutcome(input.errno orelse .IO),
                    error.WriteFailed => return .{ .failure = sink.writeFailure() },
                };
                return .ok;
            }
            if (std.mem.startsWith(u8, prefix, "LZIP")) return invalid("lzip streams are not supported");
            return invalid("File format not recognized");
        }
    }
    if (prefix.len == 0) return invalid(chosen.emptyMessage());
    if (chosen == .gzip and prefix.len >= 8) {
        const seconds = std.mem.readInt(u32, prefix[4..8], .little);
        if (seconds != 0) header_time.* = seconds;
    }
    const message: []const u8 = switch (chosen) {
        inline .zlib, .deflate_raw => |framing| {
            const Reader = if (framing == .zlib) compress.zlib.Reader else compress.flate.Reader;
            const window = try gpa.create(Reader.Buffer);
            defer gpa.destroy(window);
            var member: Reader = .init(in, window, null);
            _ = member.reader.streamRemaining(out) catch |err| switch (err) {
                error.WriteFailed => return .{ .failure = sink.writeFailure() },
                error.ReadFailed => {
                    if (input.errno) |code| return errnoOutcome(code);
                    if ((member.err orelse error.Truncated) == error.Truncated) return invalid("incomplete DEFLATE stream");
                    return invalid("deflate decompression error");
                },
            };
            _ = in.peekByte() catch |err| switch (err) {
                error.EndOfStream => return .ok,
                error.ReadFailed => return errnoOutcome(input.errno orelse .IO),
            };
            return invalid("trailing bytes after DEFLATE stream");
        },
        .gzip => message: {
            const window = try gpa.create(compress.gzip.Reader.Buffer);
            defer gpa.destroy(window);
            while (true) {
                _ = in.peekByte() catch |err| switch (err) {
                    error.EndOfStream => return .ok,
                    error.ReadFailed => return errnoOutcome(input.errno orelse .IO),
                };
                in.fill(10) catch |err| switch (err) {
                    error.EndOfStream => break :message "unexpected end of file",
                    error.ReadFailed => return errnoOutcome(input.errno orelse .IO),
                };
                var member: compress.gzip.Reader = .init(in, window);
                _ = member.reader.streamRemaining(out) catch |err| switch (err) {
                    error.WriteFailed => return .{ .failure = sink.writeFailure() },
                    error.ReadFailed => break :message switch (member.err orelse error.Truncated) {
                        error.Truncated => "unexpected end of file",
                        error.BadHeader, error.HeaderTooLong, error.WrongHeaderChecksum => "invalid gzip header",
                        else => "corrupt deflate stream",
                    },
                };
            }
        },
        .bzip2 => message: {
            compress.bzip2.Reader.streamAll(gpa, in, out, .{}) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.WriteFailed => return .{ .failure = sink.writeFailure() },
                error.UnexpectedEof => break :message "decompression not finished but EOF reached",
                error.InvalidMagic => break :message "bz2 header missing",
                error.BlockCrcMismatch, error.StreamCrcMismatch => break :message "data integrity (CRC) error in data",
                else => break :message "corrupt bzip2 stream",
            };
            return .ok;
        },
        .xz => message: {
            const buffer = try gpa.alloc(u8, buffer_len);
            defer gpa.free(buffer);
            var reader: compress.xz.Decompress.Reader = .init(gpa, in, buffer, @intCast(@min(workspace_bytes, std.math.maxInt(usize))), .{ .max_workspace = workspace_bytes });
            defer reader.deinit();
            _ = reader.interface.streamRemaining(out) catch |err| switch (err) {
                error.WriteFailed => return .{ .failure = sink.writeFailure() },
                error.ReadFailed => break :message switch (reader.err() orelse error.InvalidStream) {
                    error.OutOfMemory => return error.OutOfMemory,
                    error.Truncated => "premature eof",
                    error.ChecksumMismatch => "xz checksum mismatch",
                    error.WindowTooLarge, error.WorkspaceExceeded => "xz decoder workspace exceeded",
                    error.InvalidStream => "corrupt xz stream",
                },
            };
            return .ok;
        },
        .lzma => message: {
            if (prefix.len < sniff_len) break :message "Truncated: failed to fill whole buffer";
            const dictionary = std.mem.readInt(u32, prefix[1..5], .little);
            const window_len = compress.lzma.Decompress.windowLength(dictionary);
            if (window_len > workspace_bytes) break :message "lzma decoder memory limit exceeded";
            const window = try gpa.alloc(u8, window_len);
            defer gpa.free(window);
            const buffer = try gpa.alloc(u8, buffer_len);
            defer gpa.free(buffer);
            var reader: compress.lzma.Decompress.Reader = .init(in, buffer, window, .alone, .{});
            _ = reader.interface.streamRemaining(out) catch |err| switch (err) {
                error.WriteFailed => return .{ .failure = sink.writeFailure() },
                error.ReadFailed => break :message switch (reader.err() orelse error.InvalidStream) {
                    error.Truncated => "Truncated: failed to fill whole buffer",
                    error.WindowTooLarge => "lzma decoder memory limit exceeded",
                    error.InvalidStream => "Corrupt: corrupt lzma stream",
                },
            };
            return .ok;
        },
        .zstd => message: {
            _ = compress.zstd.Reader.streamAllAlloc(gpa, in, out, null) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.WriteFailed => return .{ .failure = sink.writeFailure() },
                error.ReadFailed => break :message "corrupt zstd frame",
            };
            return .ok;
        },
    };
    if (input.errno) |code| return errnoOutcome(code);
    return invalid(message);
}

pub const NameOutcome = union(enum) {
    name: ?[]const u8,
    errno: std.posix.E,
    invalid_header,
};

/// The safe file-name component stored in a gzip header, as Rust XSH's
/// `compression.gzip_name` reads it.
pub fn gzipName(gpa: std.mem.Allocator, path: [:0]const u8) error{OutOfMemory}!NameOutcome {
    const fd = std.c.open(path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, @as(std.c.mode_t, 0));
    const code = std.posix.errno(fd);
    if (code != .SUCCESS) return .{ .errno = code };
    defer _ = std.c.close(fd);
    const buffer = try gpa.alloc(u8, buffer_len);
    defer gpa.free(buffer);
    var input: FdReader = .init(fd, buffer);
    const in = &input.interface;
    const fixed = in.take(10) catch return .invalid_header;
    if (fixed[0] != 0x1f or fixed[1] != 0x8b or fixed[2] != 8 or fixed[3] & 0xe0 != 0) return .invalid_header;
    const flags = fixed[3];
    if (flags & 0x04 != 0) {
        const extra = in.takeInt(u16, .little) catch return .invalid_header;
        in.discardAll(extra) catch return .invalid_header;
    }
    if (flags & 0x08 == 0) return .{ .name = null };
    const stored = in.takeDelimiterExclusive(0) catch return .invalid_header;
    const name = std.fs.path.basename(stored);
    if (name.len == 0 or std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) return .{ .name = null };
    return .{ .name = try gpa.dupe(u8, name) };
}

const testing = std.testing;

test "a detected lzma header must name a standard dictionary; a named one need not" {
    const odd = "\x5d\x05\x00\x00\x00\xff\xff\xff\xff\xff\xff\xff\xff";
    try testing.expect(!Codec.lzma.recognizes(odd, true));
    try testing.expect(Codec.lzma.recognizes(odd, false));
    const standard = "\x5d\x00\x00\x80\x00\xff\xff\xff\xff\xff\xff\xff\xff";
    try testing.expect(Codec.lzma.recognizes(standard, true));
    try testing.expect(!Codec.lzma.recognizes(standard[0..12], false));
    try testing.expect(Codec.zstd.recognizes("\x5a\x2a\x4d\x18", true));
}

test "format lists detect only when decoding and reject auto or empty members" {
    const cases = [_]struct { []const u8, bool, ?[]const u8 }{
        .{ "auto", true, null },
        .{ "auto", false, "explicit compression format required" },
        .{ "xz,lzma", false, "explicit compression format required" },
        .{ "xz,auto", true, "explicit compression format required" },
        .{ "xz,", true, "explicit compression format required" },
        .{ "xz,lz4", true, "unsupported compression" },
        .{ "gz", false, null },
    };
    for (cases) |case| {
        var formats: std.ArrayList(Codec) = .empty;
        defer formats.deinit(testing.allocator);
        const message = try parseFormats(case[0], case[1], &formats, testing.allocator);
        if (case[2]) |expected| try testing.expectEqualStrings(expected, message.?) else try testing.expectEqual(null, message);
    }
}

test "every codec round-trips a file, and a gzip header keeps the source name" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const plain = "round trip, round trip, round trip, round trip, round trip\n";
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "plain", .data = plain });
    const dir = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const source = try std.fmt.allocPrintSentinel(arena, "{s}/plain", .{dir}, 0);
    var discard: Io.Writer.Discarding = .init(&.{});
    const stdout: Stdout = .{ .writer = &discard.writer, .absent = false };
    for (Codec.all) |codec| {
        const packed_path = try std.fmt.allocPrintSentinel(arena, "{s}/packed.{t}", .{ dir, codec }, 0);
        const decoded_path = try std.fmt.allocPrintSentinel(arena, "{s}/decoded.{t}", .{ dir, codec }, 0);
        try testing.expectEqual(Outcome.ok, try transform(testing.allocator, .{ .source = source, .destination = packed_path, .format = @tagName(codec) }, stdout, false));
        try testing.expectEqual(Outcome.ok, try transform(testing.allocator, .{ .source = packed_path, .destination = decoded_path, .format = "auto", .decode = true }, stdout, false));
        const decoded = try tmp.dir.readFileAlloc(testing.io, std.fs.path.basename(decoded_path), arena, .unlimited);
        try testing.expectEqualStrings(plain, decoded);
        const again = try transform(testing.allocator, .{ .source = source, .destination = packed_path, .format = @tagName(codec) }, stdout, false);
        try testing.expectEqual(std.posix.E.EXIST, again.failure.errno);
    }
    const name = try gzipName(arena, try std.fmt.allocPrintSentinel(arena, "{s}/packed.gzip", .{dir}, 0));
    try testing.expectEqualStrings("plain", name.name.?);
}
