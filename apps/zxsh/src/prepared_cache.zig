//! Opt-in persistent verified prepared-IR cache for `zxsh` `.run` entries.
//!
//! Disabled by default until qualified; enable explicitly with
//! `XSH_PREPARED_CACHE=on` (or `1` / `true`).
//!
//! Caches only immutable preparation products (`Source`, `ir.Program`, and
//! preparation `notes`) bound to the complete transitive semantic inputs
//! (imported modules and `xsht-config.ini` files by probed path, canonical path
//! and contents, and probed-absent module resolution paths), the executable's loaded bytes, target/ABI, format
//! version, working directory, and `XSH_MODULE_PATH`.
//!
//! Every load performs bounded decoding, validates ownership and private
//! permissions without following symlinks, checks the payload digest and all
//! positive/negative resolution inputs, and runs `verify.verify` independently
//! before returning the program. Any mismatch, corruption, or truncation fails
//! closed and falls back to cold preparation.

const std = @import("std");
const builtin = @import("builtin");
const diag = @import("diag.zig");
const ir = @import("ir.zig");
const loader = @import("loader.zig");
const prep_profile = @import("prep_profile.zig");
const source_mod = @import("source.zig");
const verify = @import("verify.zig");
const zxsh = @import("zxsh.zig");

/// The digest of every identity, input and checksum here. A baseline x86-64
/// build has no SHA-256 instructions, and its software SHA-256 is several
/// times slower.
pub const Hash = std.crypto.hash.Blake3;

pub const magic = "ZXSHPR05";
pub const format_version: u32 = 5;
pub const max_entry_bytes: usize = 64 * 1024 * 1024;
pub const max_slice_len: u32 = 4 * 1024 * 1024;
pub const max_decode_depth: u32 = 64;
const max_manifest_files: u32 = 16384;
const max_absent_paths: u32 = 65536;

const target_tag = @tagName(builtin.cpu.arch) ++ "-" ++ @tagName(builtin.os.tag) ++ "-" ++ @tagName(builtin.abi);

pub const ManifestEntry = struct {
    /// Absolute path that resolution probed, its symbolic links unresolved.
    path: []const u8,
    /// The file `path` named: a module's identity, so redirecting a link
    /// invalidates the entry even between files with equal contents.
    canonical: []const u8,
    size: u64,
    digest: [Hash.digest_length]u8,
};

pub const CachedEntry = struct {
    source: source_mod.Source,
    program: ir.Program,
    notes: []const diag.Diagnostic,
    manifest: []const ManifestEntry,
    absent_paths: []const []const u8,
};

pub const Key = struct {
    dir: []const u8,
    file_path: []const u8,
    exe_digest: [Hash.digest_length]u8,
    config_digest: [Hash.digest_length]u8,
    entry_text_digest: [Hash.digest_length]u8,
    entry_canonical: []const u8,

    /// The key of the part `name` of the program this key names. It has a file of its own, which
    /// no other key accepts.
    pub fn part(self: Key, arena: std.mem.Allocator, name: []const u8) error{OutOfMemory}!Key {
        var hasher = Hash.init(.{});
        hasher.update("zxsh-prep-part-v1\x00");
        hashField(&hasher, self.file_path);
        hasher.update(&self.config_digest);
        hashField(&hasher, name);
        var digest: [Hash.digest_length]u8 = undefined;
        hasher.final(&digest);
        const hex = std.fmt.bytesToHex(digest, .lower);
        var key = self;
        key.config_digest = digest;
        key.file_path = try std.fmt.allocPrint(arena, "{s}/{s}.zxshprep", .{ self.dir, hex });
        return key;
    }
};

var cached_exe_digest: ?[Hash.digest_length]u8 = null;
var tmp_counter: std.atomic.Value(u64) = .init(0);

/// Returns whether caching is explicitly enabled for this environment and
/// resolves the private cache directory. Disabled by default (`null`) unless
/// `XSH_PREPARED_CACHE` is set to `on`, `1`, or `true`.
pub fn resolveCacheDir(arena: std.mem.Allocator, env: *const std.process.Environ.Map) ?[]const u8 {
    const mode = env.get("XSH_PREPARED_CACHE") orelse return null;
    if (!std.mem.eql(u8, mode, "on") and !std.mem.eql(u8, mode, "1") and !std.mem.eql(u8, mode, "true")) return null;
    if (env.get("XSH_PREPARED_CACHE_RECEIPT") != null) return null;
    if (env.get("XSH_PREPARED_CACHE_DIR")) |explicit| {
        if (explicit.len > 0 and std.fs.path.isAbsolute(explicit)) {
            return arena.dupe(u8, explicit) catch null;
        }
        return null;
    }
    if (env.get("XDG_CACHE_HOME")) |xdg| {
        if (xdg.len > 0 and std.fs.path.isAbsolute(xdg)) {
            return std.fs.path.join(arena, &.{ xdg, "zxsh", "prepared" }) catch null;
        }
    }
    if (env.get("HOME")) |home| {
        if (home.len > 0 and std.fs.path.isAbsolute(home)) {
            return std.fs.path.join(arena, &.{ home, ".cache", "zxsh", "prepared" }) catch null;
        }
    }
    return null;
}

const ExeStatKey = [48]u8;

fn readExeStatKey(exe_path: [:0]const u8) ?ExeStatKey {
    if (comptime builtin.os.tag != .linux) return null;
    var st: std.os.linux.Statx = undefined;
    if (std.c.statx(std.c.AT.FDCWD, exe_path, 0, .{ .INO = true, .SIZE = true, .MTIME = true, .CTIME = true }, &st) != 0) return null;
    var key: ExeStatKey = undefined;
    std.mem.writeInt(u32, key[0..4], st.dev_major, .little);
    std.mem.writeInt(u32, key[4..8], st.dev_minor, .little);
    std.mem.writeInt(u64, key[8..16], st.ino, .little);
    std.mem.writeInt(u64, key[16..24], st.size, .little);
    std.mem.writeInt(i64, key[24..32], st.mtime.sec, .little);
    std.mem.writeInt(u32, key[32..36], st.mtime.nsec, .little);
    std.mem.writeInt(i64, key[36..44], st.ctime.sec, .little);
    std.mem.writeInt(u32, key[44..48], st.ctime.nsec, .little);
    return key;
}

fn verifyPrivateFileFd(fd: std.c.fd_t, expected_max: usize) ?usize {
    if (comptime builtin.os.tag != .linux) return null;
    var st: std.os.linux.Statx = undefined;
    if (std.c.statx(fd, "", std.c.AT.EMPTY_PATH, .{ .TYPE = true, .MODE = true, .UID = true, .SIZE = true }, &st) != 0) return null;
    if ((st.mode & std.c.S.IFMT) != std.c.S.IFREG) return null;
    if (st.uid != std.c.getuid()) return null;
    if ((st.mode & 0o077) != 0) return null;
    if (st.size == 0 or st.size > expected_max) return null;
    return @intCast(st.size);
}

fn executableDigest(io: std.Io, arena: std.mem.Allocator, cache_dir: []const u8) ?[Hash.digest_length]u8 {
    if (cached_exe_digest) |d| return d;
    const exe_path = if (comptime builtin.os.tag == .linux)
        "/proc/self/exe"
    else
        std.process.executablePathAlloc(io, arena) catch return null;
    cached_exe_digest = recordedDigest(arena, cache_dir, exe_path);
    return cached_exe_digest;
}

/// The digest of the executable at `exe_path`, taken from the record in
/// `cache_dir` while the file's identity, size and times still match it.
fn recordedDigest(arena: std.mem.Allocator, cache_dir: []const u8, exe_path: [:0]const u8) ?[Hash.digest_length]u8 {
    const id_path = std.fs.path.join(arena, &.{ cache_dir, ".exe-id-v1" }) catch null;
    const stat_key = readExeStatKey(exe_path);
    if (id_path) |path| if (stat_key) |sk| {
        if (verifyPrivateDir(cache_dir)) {
            var path_z: [4096]u8 = undefined;
            if (path.len < path_z.len) {
                @memcpy(path_z[0..path.len], path);
                path_z[path.len] = 0;
                const fd = std.c.open(@ptrCast(&path_z), .{ .ACCMODE = .RDONLY, .CLOEXEC = true, .NOFOLLOW = true });
                if (fd >= 0) {
                    defer _ = std.c.close(fd);
                    const want_len = @sizeOf(ExeStatKey) + Hash.digest_length;
                    if (verifyPrivateFileFd(fd, want_len) == want_len) {
                        var buf: [want_len]u8 = undefined;
                        if (std.c.read(fd, &buf, buf.len) == buf.len and std.mem.eql(u8, buf[0..@sizeOf(ExeStatKey)], &sk)) {
                            var d: [Hash.digest_length]u8 = undefined;
                            @memcpy(&d, buf[@sizeOf(ExeStatKey)..]);
                            return d;
                        }
                    }
                }
            }
        }
    };
    const digest = hashExecutable(exe_path) orelse return null;
    if (id_path) |path| if (stat_key) |sk| {
        if (ensurePrivateDir(cache_dir)) {
            var buf: [@sizeOf(ExeStatKey) + Hash.digest_length]u8 = undefined;
            @memcpy(buf[0..@sizeOf(ExeStatKey)], &sk);
            @memcpy(buf[@sizeOf(ExeStatKey)..], &digest);
            writeFileAtomic(arena, path, &buf);
        }
    };
    return digest;
}

/// Digests the bytes the kernel loads from the ELF file at `path`, headers
/// included. The debug data and symbols behind them cannot change what the
/// interpreter does, and they are most of the file. Any other file is
/// digested whole.
fn hashExecutable(path: []const u8) ?[Hash.digest_length]u8 {
    var path_z: [4096]u8 = undefined;
    if (path.len == 0 or path.len >= path_z.len) return null;
    @memcpy(path_z[0..path.len], path);
    path_z[path.len] = 0;

    const fd = std.c.open(@ptrCast(&path_z), .{ .ACCMODE = .RDONLY, .CLOEXEC = true });
    if (fd < 0) return null;
    defer _ = std.c.close(fd);
    const loaded = loadedLength(fd) orelse return hashFd(fd, std.math.maxInt(u64));
    return hashPrefix(fd, loaded);
}

/// The length of the shortest prefix that holds the headers and every loaded
/// segment of a little-endian ELF64 file. Null for anything else.
fn loadedLength(fd: std.c.fd_t) ?u64 {
    const Ehdr = std.elf.Elf64.Ehdr;
    const Phdr = std.elf.Elf64.Phdr;
    if (comptime builtin.cpu.arch.endian() != .little) return null;
    var header: Ehdr = undefined;
    const bytes = std.mem.asBytes(&header);
    if (std.c.pread(fd, bytes, bytes.len, 0) != bytes.len) return null;
    // Magic, 64-bit class, little-endian data.
    if (!std.mem.eql(u8, bytes[0..6], std.elf.MAGIC ++ "\x02\x01")) return null;
    var segments: [64]Phdr = undefined;
    if (header.phentsize != @sizeOf(Phdr) or header.phnum == 0 or header.phnum > segments.len) return null;
    const table = std.mem.sliceAsBytes(segments[0..header.phnum]);
    const table_offset = std.math.cast(std.c.off_t, header.phoff) orelse return null;
    if (std.c.pread(fd, table.ptr, table.len, table_offset) != table.len) return null;
    var end = @max(@sizeOf(Ehdr), std.math.add(u64, header.phoff, table.len) catch return null);
    var loads = false;
    for (segments[0..header.phnum]) |segment| {
        if (segment.type != .LOAD) continue;
        loads = true;
        end = @max(end, std.math.add(u64, segment.offset, segment.filesz) catch return null);
    }
    return if (loads) end else null;
}

/// Null when reading fails or the file is shorter than `length`.
fn hashPrefix(fd: std.c.fd_t, length: u64) ?[Hash.digest_length]u8 {
    var hasher = Hash.init(.{});
    var buf: [32 * 1024]u8 = undefined;
    var left = length;
    while (left > 0) {
        const n = std.c.read(fd, &buf, @min(buf.len, left));
        if (n <= 0) return null;
        hasher.update(buf[0..@intCast(n)]);
        left -= @intCast(n);
    }
    var out: [Hash.digest_length]u8 = undefined;
    hasher.final(&out);
    return out;
}

/// Whether `item.path` still names the recorded file with the recorded bytes.
/// Both checks use one descriptor, so a concurrent redirect cannot split them.
fn inputUnchanged(item: ManifestEntry) bool {
    if (comptime builtin.os.tag != .linux) return false;
    var path_z: [4096]u8 = undefined;
    if (item.path.len == 0 or item.path.len >= path_z.len) return false;
    @memcpy(path_z[0..item.path.len], item.path);
    path_z[item.path.len] = 0;

    // The path may name anything by now: a FIFO must not block the open.
    const fd = std.c.open(@ptrCast(&path_z), .{ .ACCMODE = .RDONLY, .CLOEXEC = true, .NONBLOCK = true });
    if (fd < 0) return false;
    defer _ = std.c.close(fd);

    var link_buf: [32]u8 = undefined;
    const link = std.fmt.bufPrintSentinel(&link_buf, "/proc/self/fd/{d}", .{fd}, 0) catch return false;
    var canonical: [4096]u8 = undefined;
    const len = std.c.readlink(link.ptr, &canonical, canonical.len);
    if (len < 0 or !std.mem.eql(u8, canonical[0..@intCast(len)], item.canonical)) return false;
    var st: std.os.linux.Statx = undefined;
    if (std.c.statx(fd, "", std.c.AT.EMPTY_PATH, .{ .TYPE = true, .SIZE = true }, &st) != 0) return false;
    if ((st.mode & std.c.S.IFMT) != std.c.S.IFREG or st.size != item.size) return false;
    const digest = hashFd(fd, item.size) orelse return false;
    return std.mem.eql(u8, &digest, &item.digest);
}

/// Null when reading fails or the file holds more than `limit` bytes.
fn hashFd(fd: std.c.fd_t, limit: u64) ?[Hash.digest_length]u8 {
    var hasher = Hash.init(.{});
    var buf: [32 * 1024]u8 = undefined;
    var total: u64 = 0;
    while (true) {
        const n = std.c.read(fd, &buf, buf.len);
        if (n < 0) return null;
        if (n == 0) break;
        total += @intCast(n);
        if (total > limit) return null;
        hasher.update(buf[0..@intCast(n)]);
    }
    var out: [Hash.digest_length]u8 = undefined;
    hasher.final(&out);
    return out;
}

fn pathIsAbsent(path: []const u8) bool {
    if (comptime builtin.os.tag != .linux) return false;
    var path_z: [4096]u8 = undefined;
    if (path.len == 0 or path.len >= path_z.len) return false;
    @memcpy(path_z[0..path.len], path);
    path_z[path.len] = 0;

    var st: std.os.linux.Statx = undefined;
    const rc = std.c.statx(std.c.AT.FDCWD, @ptrCast(&path_z), std.c.AT.SYMLINK_NOFOLLOW, .{ .TYPE = true }, &st);
    if (rc == 0) return false;
    const err = std.posix.errno(rc);
    return err == .NOENT or err == .NOTDIR;
}

fn hashField(hasher: *Hash, bytes: []const u8) void {
    var len_buf: [8]u8 = undefined;
    std.mem.writeInt(u64, &len_buf, @intCast(bytes.len), .little);
    hasher.update(&len_buf);
    hasher.update(bytes);
}

pub fn buildKey(
    arena: std.mem.Allocator,
    io: std.Io,
    env: *const std.process.Environ.Map,
    entry_path: []const u8,
    entry_text: []const u8,
) ?Key {
    const dir = resolveCacheDir(arena, env) orelse return null;
    const exe_digest = executableDigest(io, arena, dir) orelse return null;
    const cwd = std.process.currentPathAlloc(io, arena) catch return null;
    const entry_abs = if (std.fs.path.isAbsolute(entry_path))
        entry_path
    else
        std.fs.path.resolve(arena, &.{ cwd, entry_path }) catch return null;
    const entry_canonical = std.Io.Dir.cwd().realPathFileAlloc(io, entry_abs, arena) catch entry_abs;

    var entry_text_digest: [Hash.digest_length]u8 = undefined;
    Hash.hash(entry_text, &entry_text_digest, .{});

    var cfg = Hash.init(.{});
    cfg.update("zxsh-prep-cfg-v3\x00");
    hashField(&cfg, target_tag);
    hashField(&cfg, cwd);
    hashField(&cfg, entry_path);
    hashField(&cfg, env.get("XSH_MODULE_PATH") orelse "");
    var config_digest: [Hash.digest_length]u8 = undefined;
    cfg.final(&config_digest);

    var key_hash = Hash.init(.{});
    key_hash.update(magic);
    var ver_buf: [4]u8 = undefined;
    std.mem.writeInt(u32, &ver_buf, format_version, .little);
    key_hash.update(&ver_buf);
    key_hash.update(&exe_digest);
    key_hash.update(&config_digest);
    hashField(&key_hash, entry_canonical);
    key_hash.update(&entry_text_digest);
    var key_digest: [Hash.digest_length]u8 = undefined;
    key_hash.final(&key_digest);

    const hex = std.fmt.bytesToHex(key_digest, .lower);
    const filename = std.fmt.allocPrint(arena, "{s}.zxshprep", .{hex}) catch return null;
    const file_path = std.fs.path.join(arena, &.{ dir, filename }) catch return null;

    return .{
        .dir = dir,
        .file_path = file_path,
        .exe_digest = exe_digest,
        .config_digest = config_digest,
        .entry_text_digest = entry_text_digest,
        .entry_canonical = entry_canonical,
    };
}

fn verifyPrivateDir(dir_path: []const u8) bool {
    if (comptime builtin.os.tag != .linux) return false;
    var path_z: [4096]u8 = undefined;
    if (dir_path.len == 0 or dir_path.len >= path_z.len) return false;
    @memcpy(path_z[0..dir_path.len], dir_path);
    path_z[dir_path.len] = 0;

    var st: std.os.linux.Statx = undefined;
    if (std.c.statx(std.c.AT.FDCWD, @ptrCast(&path_z), std.c.AT.SYMLINK_NOFOLLOW, .{ .TYPE = true, .MODE = true, .UID = true }, &st) != 0) return false;
    if ((st.mode & std.c.S.IFMT) != std.c.S.IFDIR) return false;
    if (st.uid != std.c.getuid()) return false;
    if ((st.mode & 0o077) != 0) return false;
    return true;
}

fn ensurePrivateDir(dir_path: []const u8) bool {
    var path_z: [4096]u8 = undefined;
    if (dir_path.len == 0 or dir_path.len >= path_z.len) return false;
    var i: usize = 1;
    while (i < dir_path.len) : (i += 1) {
        if (dir_path[i] == '/') {
            @memcpy(path_z[0..i], dir_path[0..i]);
            path_z[i] = 0;
            _ = std.c.mkdir(@ptrCast(&path_z), 0o700);
        }
    }
    @memcpy(path_z[0..dir_path.len], dir_path);
    path_z[dir_path.len] = 0;
    _ = std.c.mkdir(@ptrCast(&path_z), 0o700);
    return verifyPrivateDir(dir_path);
}

const DecodeError = error{ OutOfMemory, Corrupt };

const Reader = struct {
    bytes: []const u8,
    pos: usize = 0,
    allocated_bytes: usize = 0,

    fn readBytes(self: *Reader, n: usize) DecodeError![]const u8 {
        if (n > self.bytes.len - self.pos) return error.Corrupt;
        const out = self.bytes[self.pos .. self.pos + n];
        self.pos += n;
        return out;
    }

    fn readInt(self: *Reader, comptime T: type) DecodeError!T {
        const size = @sizeOf(T);
        const raw = try self.readBytes(size);
        return std.mem.readInt(T, raw[0..size], .little);
    }

    fn checkAlloc(self: *Reader, bytes: usize) DecodeError!void {
        if (bytes > max_entry_bytes or self.allocated_bytes + bytes > max_entry_bytes * 2) return error.Corrupt;
        self.allocated_bytes += bytes;
    }

    fn readAny(self: *Reader, arena: std.mem.Allocator, comptime T: type, depth: u32) DecodeError!T {
        if (depth > max_decode_depth) return error.Corrupt;
        const info = @typeInfo(T);
        switch (info) {
            .bool => {
                const b = try self.readInt(u8);
                if (b > 1) return error.Corrupt;
                return b == 1;
            },
            .int => return try self.readInt(T),
            .@"enum" => |e| {
                const Wire = if (@bitSizeOf(e.tag_type) <= 32) u32 else u64;
                const raw = try self.readInt(Wire);
                return std.enums.fromInt(T, raw) orelse return error.Corrupt;
            },
            .optional => |opt| {
                const present = try self.readAny(arena, bool, depth + 1);
                if (!present) return null;
                return try self.readAny(arena, opt.child, depth + 1);
            },
            .array => |arr| {
                var out: T = undefined;
                if (arr.child == u8) {
                    const raw = try self.readBytes(arr.len);
                    @memcpy(&out, raw);
                    return out;
                }
                for (&out) |*slot| slot.* = try self.readAny(arena, arr.child, depth + 1);
                return out;
            },
            .pointer => |ptr| {
                if (ptr.size == .one) {
                    try self.checkAlloc(@sizeOf(ptr.child));
                    const item = try arena.create(ptr.child);
                    item.* = try self.readAny(arena, ptr.child, depth + 1);
                    return item;
                }
                if (ptr.size != .slice) @compileError("unsupported pointer type in prepared_cache: " ++ @typeName(T));
                const len = try self.readInt(u32);
                if (len > max_slice_len) return error.Corrupt;
                if (len == 0) return &.{};
                if (ptr.child == u8) {
                    const raw = try self.readBytes(len);
                    try self.checkAlloc(len);
                    return try arena.dupe(u8, raw);
                }
                const byte_size = std.math.mul(usize, len, @sizeOf(ptr.child)) catch return error.Corrupt;
                try self.checkAlloc(byte_size);
                const items = try arena.alloc(ptr.child, len);
                for (items) |*slot| slot.* = try self.readAny(arena, ptr.child, depth + 1);
                return items;
            },
            .@"struct" => |st| {
                var out: T = undefined;
                inline for (st.field_names, st.field_types) |name, FieldType| {
                    @field(out, name) = try self.readAny(arena, FieldType, depth + 1);
                }
                return out;
            },
            .@"union" => |un| {
                const Tag = un.tag_type orelse @compileError("untagged union in prepared_cache: " ++ @typeName(T));
                const tag = try self.readAny(arena, Tag, depth + 1);
                inline for (un.field_names, un.field_types) |name, FieldType| {
                    if (tag == @field(Tag, name)) {
                        if (FieldType == void) {
                            return @unionInit(T, name, {});
                        }
                        const payload = try self.readAny(arena, FieldType, depth + 1);
                        return @unionInit(T, name, payload);
                    }
                }
                return error.Corrupt;
            },
            .void => return {},
            else => @compileError("unsupported type in prepared_cache: " ++ @typeName(T)),
        }
    }
};

fn writeInt(out: *std.ArrayList(u8), allocator: std.mem.Allocator, comptime T: type, value: T) error{OutOfMemory}!void {
    var buf: [@sizeOf(T)]u8 = undefined;
    std.mem.writeInt(T, &buf, value, .little);
    try out.appendSlice(allocator, &buf);
}

fn writeAny(out: *std.ArrayList(u8), allocator: std.mem.Allocator, comptime T: type, value: T) error{OutOfMemory}!void {
    const info = @typeInfo(T);
    switch (info) {
        .bool => try writeInt(out, allocator, u8, if (value) 1 else 0),
        .int => try writeInt(out, allocator, T, value),
        .@"enum" => |e| {
            const Wire = if (@bitSizeOf(e.tag_type) <= 32) u32 else u64;
            try writeInt(out, allocator, Wire, @intCast(@backingInt(value)));
        },
        .optional => |opt| {
            if (value) |inner| {
                try writeAny(out, allocator, bool, true);
                try writeAny(out, allocator, opt.child, inner);
            } else {
                try writeAny(out, allocator, bool, false);
            }
        },
        .array => |arr| {
            if (arr.child == u8) {
                try out.appendSlice(allocator, &value);
            } else {
                for (value) |item| try writeAny(out, allocator, arr.child, item);
            }
        },
        .pointer => |ptr| {
            if (ptr.size == .one) {
                try writeAny(out, allocator, ptr.child, value.*);
                return;
            }
            if (ptr.size != .slice) @compileError("unsupported pointer type in prepared_cache: " ++ @typeName(T));
            try writeInt(out, allocator, u32, @intCast(value.len));
            if (ptr.child == u8) {
                try out.appendSlice(allocator, value);
            } else {
                for (value) |item| try writeAny(out, allocator, ptr.child, item);
            }
        },
        .@"struct" => |st| {
            inline for (st.field_names, st.field_types) |name, FieldType| {
                try writeAny(out, allocator, FieldType, @field(value, name));
            }
        },
        .@"union" => |un| {
            const Tag = un.tag_type orelse @compileError("untagged union in prepared_cache: " ++ @typeName(T));
            const active = std.meta.activeTag(value);
            try writeAny(out, allocator, Tag, active);
            inline for (un.field_names, un.field_types) |name, FieldType| {
                if (active == @field(Tag, name)) {
                    if (FieldType != void) {
                        try writeAny(out, allocator, FieldType, @field(value, name));
                    }
                    return;
                }
            }
        },
        .void => {},
        else => @compileError("unsupported type in prepared_cache: " ++ @typeName(T)),
    }
}

pub fn encodeEntry(
    allocator: std.mem.Allocator,
    key: Key,
    entry: CachedEntry,
) error{OutOfMemory}![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    try out.appendSlice(allocator, magic);
    try writeInt(&out, allocator, u32, format_version);
    try writeAny(&out, allocator, []const u8, target_tag);
    try writeAny(&out, allocator, [Hash.digest_length]u8, key.exe_digest);
    try writeAny(&out, allocator, [Hash.digest_length]u8, key.config_digest);
    try writeAny(&out, allocator, [Hash.digest_length]u8, key.entry_text_digest);
    try writeAny(&out, allocator, []const u8, key.entry_canonical);
    try writeAny(&out, allocator, CachedEntry, entry);

    var digest: [Hash.digest_length]u8 = undefined;
    Hash.hash(out.items, &digest, .{});
    try out.appendSlice(allocator, &digest);
    return out.toOwnedSlice(allocator);
}

/// Whether every position a diagnostic could render lies in the source text.
/// `verify` checks span indexes but never sees the source, and rendering
/// slices the text without checking.
fn positionsInBounds(entry: CachedEntry) bool {
    const source = entry.source;
    const len = source.text.len;
    if (source.files.len == 0 or source.line_starts.len == 0 or source.line_starts[0] != 0 or source.files[0].start != 0) return false;
    for (source.line_starts[1..], source.line_starts[0 .. source.line_starts.len - 1]) |start, previous| {
        if (start < previous or start > len) return false;
    }
    var previous_end: u32 = 0;
    for (source.files) |file| {
        if (file.start < previous_end or file.end < file.start or file.end > len) return false;
        if (file.first_line >= source.line_starts.len or source.line_starts[file.first_line] != file.start) return false;
        previous_end = file.end;
    }
    for ([_][]const source_mod.Span{ entry.program.spans, entry.program.map_bodies }) |spans| {
        for (spans) |span| if (!spanInBounds(span, len)) return false;
    }
    for (entry.notes) |note| {
        if (!spanInBounds(note.span, len)) return false;
        for (note.secondary) |secondary| if (!spanInBounds(secondary.span, len)) return false;
        for (note.fix_edits) |edit| if (!spanInBounds(edit.span, len)) return false;
        for ([_]?diag.SourceEdit{ note.migration_edit, note.fix_edit }) |optional| {
            if (optional) |edit| if (!spanInBounds(edit.span, len)) return false;
        }
    }
    return true;
}

fn spanInBounds(span: source_mod.Span, len: usize) bool {
    return span.start <= span.end and span.end <= len;
}

fn decodeAndValidate(
    arena: std.mem.Allocator,
    key: Key,
    raw: []const u8,
    validate_files: bool,
) DecodeError!CachedEntry {
    const hash_start = if (prep_profile.current.active) prep_profile.cpuNs() else 0;
    if (raw.len < magic.len + Hash.digest_length or raw.len > max_entry_bytes) return error.Corrupt;
    if (!std.mem.eql(u8, raw[0..magic.len], magic)) return error.Corrupt;

    const payload = raw[0 .. raw.len - Hash.digest_length];
    const stored_digest = raw[raw.len - Hash.digest_length ..];
    var actual_digest: [Hash.digest_length]u8 = undefined;
    Hash.hash(payload, &actual_digest, .{});
    if (!std.mem.eql(u8, &actual_digest, stored_digest)) return error.Corrupt;
    if (prep_profile.current.active) prep_profile.current.cache_read_cpu_ns += prep_profile.cpuNs() -| hash_start;

    const decode_start = if (prep_profile.current.active) prep_profile.cpuNs() else 0;
    var reader: Reader = .{ .bytes = payload };
    _ = try reader.readBytes(magic.len);
    const ver = try reader.readInt(u32);
    if (ver != format_version) return error.Corrupt;
    const hdr_target = try reader.readAny(arena, []const u8, 0);
    if (!std.mem.eql(u8, hdr_target, target_tag)) return error.Corrupt;
    const hdr_exe = try reader.readAny(arena, [Hash.digest_length]u8, 0);
    if (!std.mem.eql(u8, &hdr_exe, &key.exe_digest)) return error.Corrupt;
    const hdr_cfg = try reader.readAny(arena, [Hash.digest_length]u8, 0);
    if (!std.mem.eql(u8, &hdr_cfg, &key.config_digest)) return error.Corrupt;
    const hdr_entry_digest = try reader.readAny(arena, [Hash.digest_length]u8, 0);
    if (!std.mem.eql(u8, &hdr_entry_digest, &key.entry_text_digest)) return error.Corrupt;
    const hdr_entry_canonical = try reader.readAny(arena, []const u8, 0);
    if (!std.mem.eql(u8, hdr_entry_canonical, key.entry_canonical)) return error.Corrupt;

    const entry = try reader.readAny(arena, CachedEntry, 0);
    if (reader.pos != payload.len) return error.Corrupt;
    if (entry.manifest.len > max_manifest_files) return error.Corrupt;
    if (entry.absent_paths.len > max_absent_paths) return error.Corrupt;
    if (!positionsInBounds(entry)) return error.Corrupt;
    if (prep_profile.current.active) prep_profile.current.cache_decode_cpu_ns += prep_profile.cpuNs() -| decode_start;

    if (validate_files) {
        const val_start = if (prep_profile.current.active) prep_profile.cpuNs() else 0;
        for (entry.manifest) |item| {
            if (!inputUnchanged(item)) return error.Corrupt;
        }
        for (entry.absent_paths) |absent| {
            if (!pathIsAbsent(absent)) return error.Corrupt;
        }
        if (prep_profile.current.active) prep_profile.current.cache_validate_cpu_ns += prep_profile.cpuNs() -| val_start;
    }

    const verify_start = if (prep_profile.current.active) prep_profile.cpuNs() else 0;
    // The arena never returns freed memory, so the verifier's scratch comes from its own pages.
    switch (try verify.verify(std.heap.page_allocator, entry.program)) {
        .ok => {},
        .failed => return error.Corrupt,
    }
    if (prep_profile.current.active) {
        prep_profile.current.verify_cpu_ns += prep_profile.cpuNs() -| verify_start;
        prep_profile.current.rss_after_verify_kib = prep_profile.currentRssKib();
    }
    return entry;
}

pub fn load(arena: std.mem.Allocator, key: Key) ?CachedEntry {
    return loadEntry(arena, key, true);
}

/// `load` without checking that the inputs are unchanged, for a verified entry that only picks
/// which other entry to load.
pub fn loadUnchecked(arena: std.mem.Allocator, key: Key) ?CachedEntry {
    return loadEntry(arena, key, false);
}

fn loadEntry(arena: std.mem.Allocator, key: Key, validate_files: bool) ?CachedEntry {
    if (!verifyPrivateDir(key.dir)) return null;
    const read_start = if (prep_profile.current.active) prep_profile.cpuNs() else 0;
    var path_z: [4096]u8 = undefined;
    if (key.file_path.len == 0 or key.file_path.len >= path_z.len) return null;
    @memcpy(path_z[0..key.file_path.len], key.file_path);
    path_z[key.file_path.len] = 0;

    const fd = std.c.open(@ptrCast(&path_z), .{ .ACCMODE = .RDONLY, .CLOEXEC = true, .NOFOLLOW = true });
    if (fd < 0) return null;
    defer _ = std.c.close(fd);

    const len = verifyPrivateFileFd(fd, max_entry_bytes) orelse return null;
    const buf = arena.alloc(u8, len) catch return null;
    var offset: usize = 0;
    while (offset < len) {
        const n = std.c.read(fd, buf[offset..].ptr, len - offset);
        if (n <= 0) return null;
        offset += @intCast(n);
    }
    if (prep_profile.current.active) prep_profile.current.cache_read_cpu_ns += prep_profile.cpuNs() -| read_start;
    return decodeAndValidate(arena, key, buf, validate_files) catch null;
}

fn writeFileAtomic(arena: std.mem.Allocator, dst_path: []const u8, bytes: []const u8) void {
    const seq = tmp_counter.fetchAdd(1, .monotonic);
    const pid = std.c.getpid();
    const tmp_path = std.fmt.allocPrint(arena, "{s}.tmp.{d}.{d}", .{ dst_path, pid, seq }) catch return;
    if (tmp_path.len >= 4096 or dst_path.len >= 4096) return;

    var tmp_z: [4096]u8 = undefined;
    @memcpy(tmp_z[0..tmp_path.len], tmp_path);
    tmp_z[tmp_path.len] = 0;

    var dst_z: [4096]u8 = undefined;
    @memcpy(dst_z[0..dst_path.len], dst_path);
    dst_z[dst_path.len] = 0;

    const fd = std.c.open(@ptrCast(&tmp_z), .{ .ACCMODE = .WRONLY, .CREAT = true, .EXCL = true, .CLOEXEC = true, .NOFOLLOW = true }, @as(std.c.mode_t, 0o600));
    if (fd < 0) return;

    var ok = true;
    var written: usize = 0;
    while (written < bytes.len) {
        const n = std.c.write(fd, bytes[written..].ptr, bytes.len - written);
        if (n <= 0) {
            ok = false;
            break;
        }
        written += @intCast(n);
    }
    if (std.c.close(fd) != 0) ok = false;
    if (!ok) {
        _ = std.c.unlink(@ptrCast(&tmp_z));
        return;
    }
    if (std.c.rename(@ptrCast(&tmp_z), @ptrCast(&dst_z)) != 0) {
        _ = std.c.unlink(@ptrCast(&tmp_z));
    }
}

pub fn store(
    arena: std.mem.Allocator,
    key: Key,
    loaded: loader.Loaded,
    source: source_mod.Source,
    program: ir.Program,
    notes: []const diag.Diagnostic,
) void {
    write(arena, key, describe(arena, key, loaded, source, program, notes) orelse return);
}

/// The entry for a program that `loaded` was prepared as, with the inputs that must not change.
pub fn describe(
    arena: std.mem.Allocator,
    key: Key,
    loaded: loader.Loaded,
    source: source_mod.Source,
    program: ir.Program,
    notes: []const diag.Diagnostic,
) ?CachedEntry {
    // The loader resolves `..` lexically before links, so it can identify the
    // entry as another file than the key does. No input records that file.
    if (!std.mem.eql(u8, loaded.files[0].absolute, key.entry_canonical)) return null;

    var manifest_list: std.ArrayList(ManifestEntry) = .empty;
    for (loaded.config_files) |cfg| {
        manifest_list.append(arena, .{ .path = cfg.path, .canonical = cfg.canonical, .size = cfg.size, .digest = cfg.digest }) catch return null;
    }
    // Several `use` statements often resolve through one path.
    var recorded: std.StringHashMapUnmanaged(u32) = .empty;
    for (loaded.import_paths) |import| {
        const gop = recorded.getOrPut(arena, import.path) catch return null;
        if (gop.found_existing) {
            // The path named two files while the closure was being read.
            if (gop.value_ptr.* != import.file) return null;
            continue;
        }
        gop.value_ptr.* = import.file;
        const file = loaded.files[import.file];
        var digest: [Hash.digest_length]u8 = undefined;
        Hash.hash(file.text, &digest, .{});
        manifest_list.append(arena, .{ .path = import.path, .canonical = file.absolute, .size = file.text.len, .digest = digest }) catch return null;
    }

    // Deduplicate probed absent paths to keep the manifest compact.
    var absent_list: std.ArrayList([]const u8) = .empty;
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    for (loaded.absent_paths) |p| {
        const gop = seen.getOrPut(arena, p) catch return null;
        if (!gop.found_existing) absent_list.append(arena, p) catch return null;
    }

    return .{
        .source = source,
        .program = program,
        .notes = notes,
        .manifest = manifest_list.items,
        .absent_paths = absent_list.items,
    };
}

pub fn write(arena: std.mem.Allocator, key: Key, entry: CachedEntry) void {
    if (!ensurePrivateDir(key.dir)) return;
    const encoded = encodeEntry(arena, key, entry) catch return;
    if (encoded.len > max_entry_bytes) return;

    writeFileAtomic(arena, key.file_path, encoded);
}

test "prepared_cache is opt-in by default" {
    const testing = std.testing;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();

    var env: std.process.Environ.Map = .init(arena);
    try env.put("HOME", "/tmp/zxsh-optin-test");
    try testing.expect(resolveCacheDir(arena, &env) == null);

    try env.put("XSH_PREPARED_CACHE", "off");
    try testing.expect(resolveCacheDir(arena, &env) == null);

    try env.put("XSH_PREPARED_CACHE", "on");
    const dir = resolveCacheDir(arena, &env) orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("/tmp/zxsh-optin-test/.cache/zxsh/prepared", dir);

    try env.put("XSH_PREPARED_CACHE_DIR", "/tmp/zxsh-explicit-cache");
    const explicit = resolveCacheDir(arena, &env) orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("/tmp/zxsh-explicit-cache", explicit);
}

test "prepared_cache round-trip, mandatory verifier, module-resolution invalidation, symlink, and concurrency" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    const testing = std.testing;

    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();

    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(testing.io, "lib");
    try tmp.dir.createDirPath(testing.io, "shadow");
    const dep_text = "##! Helper.\n## Adds two numbers.\nexport pure add(a: Int, b: Int) -> Int { a + b }\n";
    const entry_text = "use helper\nlet x = helper.add(2, 3)\nassert x == 5\n";
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "lib/helper.xsh", .data = dep_text });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "main.xsh", .data = entry_text });
    const cwd = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const main_path = try std.fs.path.join(arena, &.{ cwd, "main.xsh" });
    const shadow_dir = try std.fs.path.join(arena, &.{ cwd, "shadow" });
    const lib_dir = try std.fs.path.join(arena, &.{ cwd, "lib" });
    const mod_path = try std.fmt.allocPrint(arena, "{s}:{s}", .{ shadow_dir, lib_dir });
    const cache_dir = try std.fs.path.join(arena, &.{ cwd, "cache" });

    const loaded = (try loader.load(arena, testing.io, cwd, main_path, entry_text, mod_path)).loaded;
    const prepared = try zxsh.prepareLoaded(arena, loaded, .run);
    const prog = prepared.program;

    const exe_digest: [Hash.digest_length]u8 = @splat(0x11);
    const cfg_digest: [Hash.digest_length]u8 = @splat(0x22);
    var text_digest: [Hash.digest_length]u8 = undefined;
    Hash.hash(entry_text, &text_digest, .{});

    const cache_file = try std.fs.path.join(arena, &.{ cache_dir, "entry.zxshprep" });
    const key: Key = .{
        .dir = cache_dir,
        .file_path = cache_file,
        .exe_digest = exe_digest,
        .config_digest = cfg_digest,
        .entry_text_digest = text_digest,
        .entry_canonical = main_path,
    };

    // Atomic store + independent verified load.
    store(arena, key, loaded, prog.source, prog.ir, prog.notes);
    const raw = try std.Io.Dir.cwd().readFileAlloc(testing.io, cache_file, arena, .limited(max_entry_bytes));
    try testing.expect(std.mem.startsWith(u8, raw, magic));

    const hit = load(arena, key) orelse return error.TestUnexpectedResult;
    try testing.expectEqual(prog.ir.code.len, hit.program.code.len);
    try testing.expectEqual(prog.ir.functions.len, hit.program.functions.len);
    try testing.expectEqual(prog.notes.len, hit.notes.len);
    try testing.expect(hit.absent_paths.len > 0);

    // Tampering with IR while recomputing a valid payload digest MUST still
    // be rejected by independent verify.verify at the load boundary.
    var bad_prog = hit.program;
    const bad_code = try arena.dupe(ir.Inst, hit.program.code);
    bad_code[0] = .{ .op = .jump, .a = 999_999 };
    bad_prog.code = bad_code;
    const bad_encoded = try encodeEntry(arena, key, .{
        .source = hit.source,
        .program = bad_prog,
        .notes = hit.notes,
        .manifest = hit.manifest,
        .absent_paths = hit.absent_paths,
    });
    try testing.expectError(error.Corrupt, decodeAndValidate(arena, key, bad_encoded, false));

    // Executable and config digest mismatches fail closed.
    var other_exe = key;
    other_exe.exe_digest[0] ^= 0xff;
    try testing.expect(load(arena, other_exe) == null);

    var other_cfg = key;
    other_cfg.config_digest[0] ^= 0xff;
    try testing.expect(load(arena, other_cfg) == null);

    // Payload corruption and truncation fail closed.
    const corrupted = try arena.dupe(u8, raw);
    corrupted[corrupted.len / 2] ^= 0x01;
    try testing.expectError(error.Corrupt, decodeAndValidate(arena, key, corrupted, true));
    try testing.expectError(error.Corrupt, decodeAndValidate(arena, key, raw[0 .. raw.len - 1], true));
    try testing.expectError(error.Corrupt, decodeAndValidate(arena, key, raw[0..16], true));

    // An entry in an earlier format misses, even at the current entry's path.
    const earlier = try arena.dupe(u8, raw);
    @memcpy(earlier[0..magic.len], "ZXSHPR04");
    try testing.expectError(error.Corrupt, decodeAndValidate(arena, key, earlier, true));

    // Stray interrupted-publication temp file does not break valid reads.
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "cache/entry.zxshprep.tmp.99999.0", .data = "partial" });
    try testing.expect(load(arena, key) != null);

    // Concurrent writers racing store() on the same key leave a valid entry.
    const WorkerCtx = struct {
        key: Key,
        loaded: loader.Loaded,
        source: source_mod.Source,
        program: ir.Program,
        notes: []const diag.Diagnostic,
    };
    const worker_ctx: WorkerCtx = .{
        .key = key,
        .loaded = loaded,
        .source = prog.source,
        .program = prog.ir,
        .notes = prog.notes,
    };
    const runner = struct {
        fn run(ctx: WorkerCtx) void {
            var local_arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
            defer local_arena.deinit();
            for (0..3) |_| {
                store(local_arena.allocator(), ctx.key, ctx.loaded, ctx.source, ctx.program, ctx.notes);
            }
        }
    };
    var threads: [4]std.Thread = undefined;
    for (&threads) |*t| t.* = try std.Thread.spawn(.{}, runner.run, .{worker_ctx});
    for (threads) |t| t.join();
    try testing.expect(load(arena, key) != null);

    // Symlinked cache file fails closed (O_NOFOLLOW).
    const link_path = try std.fs.path.join(arena, &.{ cache_dir, "symlink.zxshprep" });
    var link_z: [4096]u8 = undefined;
    @memcpy(link_z[0..link_path.len], link_path);
    link_z[link_path.len] = 0;
    var target_z: [4096]u8 = undefined;
    @memcpy(target_z[0..cache_file.len], cache_file);
    target_z[cache_file.len] = 0;
    try testing.expectEqual(@as(c_int, 0), std.c.symlink(@ptrCast(&target_z), @ptrCast(&link_z)));
    var link_key = key;
    link_key.file_path = link_path;
    try testing.expect(load(arena, link_key) == null);

    // Adding a shadowing module earlier in XSH_MODULE_PATH invalidates!
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "shadow/helper.xsh", .data = dep_text });
    try testing.expect(load(arena, key) == null);
    try tmp.dir.deleteFile(testing.io, "shadow/helper.xsh");
    try testing.expect(load(arena, key) != null);

    // Adding a new xsht-config.ini in the script directory invalidates!
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "xsht-config.ini", .data = "module_path = lib\n" });
    try testing.expect(load(arena, key) == null);
    try tmp.dir.deleteFile(testing.io, "xsht-config.ini");
    try testing.expect(load(arena, key) != null);

    // Editing a transitive dependency invalidates!
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "lib/helper.xsh", .data = "##! Helper.\n## Adds two numbers plus one.\nexport pure add(a: Int, b: Int) -> Int { a + b + 1 }\n" });
    try testing.expect(load(arena, key) == null);
}

test "prepared_cache follows redirected module, directory and config links" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    const testing = std.testing;

    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const cwd = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const entry_text = "use helper\nassert helper.version() > 0\n";
    try tmp.dir.createDirPath(testing.io, "app");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "app/main.xsh", .data = entry_text });
    // v3 repeats v1's bytes: a module is identified by its file, not its text.
    for ([_][]const u8{ "v1", "v2", "v3" }, [_]u8{ 1, 2, 1 }) |dir, version| {
        try tmp.dir.createDirPath(testing.io, dir);
        const text = try std.fmt.allocPrint(arena, "##! Helper.\n## Version.\nexport pure version() -> Int {{ {d} }}\n", .{version});
        try tmp.dir.writeFile(testing.io, .{ .sub_path = try std.fs.path.join(arena, &.{ dir, "helper.xsh" }), .data = text });
        try tmp.dir.writeFile(testing.io, .{ .sub_path = try std.fmt.allocPrint(arena, "{s}.ini", .{dir}), .data = try std.fmt.allocPrint(arena, "module_path = {s}\n", .{dir}) });
    }
    try tmp.dir.createDirPath(testing.io, "lib");
    try tmp.dir.createDirPath(testing.io, "empty");

    const main_path = try std.fs.path.join(arena, &.{ cwd, "app", "main.xsh" });
    const cache_dir = try std.fs.path.join(arena, &.{ cwd, "cache" });
    const Case = struct { link: []const u8, first: []const u8, redirects: []const []const u8, search: ?[]const u8 };
    for ([_]Case{
        .{ .link = "lib/helper.xsh", .first = "../v1/helper.xsh", .redirects = &.{ "../v2/helper.xsh", "../v3/helper.xsh", "missing" }, .search = "lib" },
        .{ .link = "current", .first = "v1", .redirects = &.{ "v2", "v3", "missing" }, .search = "current" },
        // An absent candidate behind a directory link.
        .{ .link = "early", .first = "empty", .redirects = &.{"v2"}, .search = "early:v1" },
        .{ .link = "xsht-config.ini", .first = "v1.ini", .redirects = &.{ "v2.ini", "v3.ini" }, .search = null },
    }, 0..) |case, i| {
        try tmp.dir.symLink(testing.io, case.first, case.link, .{});
        const search = if (case.search) |list| search: {
            var dirs: std.ArrayList([]const u8) = .empty;
            var names = std.mem.splitScalar(u8, list, ':');
            while (names.next()) |name| try dirs.append(arena, try std.fs.path.join(arena, &.{ cwd, name }));
            break :search try std.mem.join(arena, ":", dirs.items);
        } else null;
        const loaded = (try loader.load(arena, testing.io, cwd, main_path, entry_text, search)).loaded;
        const program = (try zxsh.prepareLoaded(arena, loaded, .run)).program;
        const key: Key = .{
            .dir = cache_dir,
            .file_path = try std.fmt.allocPrint(arena, "{s}/{d}.zxshprep", .{ cache_dir, i }),
            .exe_digest = @splat(0x11),
            .config_digest = @splat(0x22),
            .entry_text_digest = @splat(0x33),
            .entry_canonical = main_path,
        };
        store(arena, key, loaded, program.source, program.ir, program.notes);
        try testing.expect(load(arena, key) != null);
        for (case.redirects) |target| {
            try tmp.dir.deleteFile(testing.io, case.link);
            try tmp.dir.symLink(testing.io, target, case.link, .{});
            try testing.expect(load(arena, key) == null);
        }
        try tmp.dir.deleteFile(testing.io, case.link);
        try tmp.dir.symLink(testing.io, case.first, case.link, .{});
        try testing.expect(load(arena, key) != null);
        try tmp.dir.deleteFile(testing.io, case.link);
    }
}

test "prepared_cache rejects positions outside the cached source" {
    const testing = std.testing;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const text = "let first = 1\nassert first == 1\n";
    const loaded = try loader.alone(arena, "main.xsh", text);
    const program = (try zxsh.prepareLoaded(arena, loaded, .run)).program;
    const key: Key = .{
        .dir = "",
        .file_path = "",
        .exe_digest = @splat(0x11),
        .config_digest = @splat(0x22),
        .entry_text_digest = @splat(0x33),
        .entry_canonical = "/main.xsh",
    };
    const valid: CachedEntry = .{ .source = program.source, .program = program.ir, .notes = &.{.{ .severity = .warn, .code = "test.note", .message = "note", .span = .{ .start = 4, .end = 9 }, .label = "" }}, .manifest = &.{}, .absent_paths = &.{} };
    _ = try decodeAndValidate(arena, key, try encodeEntry(arena, key, valid), false);

    const end: u32 = @intCast(text.len);
    const past: source_mod.Span = .{ .start = end, .end = end + 1 };
    var cases: [10]CachedEntry = @splat(valid);
    cases[0].source.line_starts = &.{};
    cases[1].source.line_starts = &.{ 0, end + 1 };
    cases[2].source.line_starts = &.{ 0, 14, 3 };
    cases[3].source.files = &.{};
    cases[4].source.files = &.{.{ .path = "main.xsh", .start = 0, .end = end + 1, .first_line = 0 }};
    cases[5].source.files = &.{.{ .path = "main.xsh", .start = 0, .end = end, .first_line = 1 }};
    cases[6].program.spans = try std.mem.concat(arena, source_mod.Span, &.{ valid.program.spans, &.{past} });
    cases[7].program.spans = try std.mem.concat(arena, source_mod.Span, &.{ valid.program.spans, &.{.{ .start = 2, .end = 1 }} });
    const notes = try arena.dupe(diag.Diagnostic, valid.notes);
    notes[0].span = past;
    cases[8].notes = notes;
    cases[9].source.files = &.{.{ .path = "main.xsh", .start = 14, .end = end, .first_line = 1 }};
    for (cases) |case| {
        try testing.expectError(error.Corrupt, decodeAndValidate(arena, key, try encodeEntry(arena, key, case), false));
    }
}

extern "c" fn mkfifo(path: [*:0]const u8, mode: std.c.mode_t) c_int;

test "prepared_cache refuses inputs replaced by a FIFO or an oversized file" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    const testing = std.testing;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const cwd = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const path = try std.fs.path.joinZ(arena, &.{ cwd, "input" });
    var item: ManifestEntry = .{ .path = path, .canonical = path, .size = 3, .digest = undefined };
    Hash.hash("abc", &item.digest, .{});

    try tmp.dir.writeFile(testing.io, .{ .sub_path = "input", .data = "abc" });
    try testing.expect(inputUnchanged(item));
    try tmp.dir.deleteFile(testing.io, "input");
    // With no writer, a blocking open of a FIFO would never return.
    try testing.expectEqual(@as(c_int, 0), mkfifo(path, 0o600));
    try testing.expect(!inputUnchanged(item));
    try tmp.dir.deleteFile(testing.io, "input");
    // Sparse, but hashing 1 TiB of it would not finish.
    const file = try tmp.dir.createFile(testing.io, "input", .{});
    defer file.close(testing.io);
    try file.setLength(testing.io, 1 << 40);
    try testing.expect(!inputUnchanged(item));
}

test "prepared_cache stores nothing when the loader and the key name different entries" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    const testing = std.testing;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const cwd = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const text = "let value = 1\nassert value == 1\n";
    // `link/..` is `other` to the kernel and the top directory to the loader.
    try tmp.dir.createDirPath(testing.io, "other/sub");
    try tmp.dir.symLink(testing.io, "other/sub", "link", .{});
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "other/main.xsh", .data = text });
    var env: std.process.Environ.Map = .init(arena);
    try env.put("XSH_PREPARED_CACHE", "on");
    try env.put("XSH_PREPARED_CACHE_DIR", try std.fs.path.join(arena, &.{ cwd, "cache" }));
    for ([_][]const u8{ "link/../main.xsh", "other/main.xsh" }, [_]bool{ false, true }) |spelling, stored| {
        const path = try std.mem.concat(arena, u8, &.{ cwd, "/", spelling });
        cached_exe_digest = @splat(0x11);
        defer cached_exe_digest = null;
        const key = buildKey(arena, testing.io, &env, path, text) orelse return error.TestUnexpectedResult;
        const loaded = (try loader.load(arena, testing.io, cwd, path, text, null)).loaded;
        const program = (try zxsh.prepareLoaded(arena, loaded, .run)).program;
        store(arena, key, loaded, program.source, program.ir, program.notes);
        try testing.expectEqual(stored, load(arena, key) != null);
    }
}

test "prepared_cache identifies an executable by every byte the kernel loads" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    const testing = std.testing;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try std.fs.path.join(arena, &.{ try tmp.dir.realPathFileAlloc(testing.io, ".", arena), "exe" });

    // Two loaded segments, out of order, then bytes that are never loaded.
    const Ehdr = std.elf.Elf64.Ehdr;
    const Phdr = std.elf.Elf64.Phdr;
    var header = std.mem.zeroes(Ehdr);
    @memcpy(std.mem.asBytes(&header)[0..6], std.elf.MAGIC ++ "\x02\x01");
    header.phoff = @sizeOf(Ehdr);
    header.phentsize = @sizeOf(Phdr);
    header.phnum = 3;
    var segments = std.mem.zeroes([3]Phdr);
    for (&segments, [_]std.elf.PT{ .LOAD, .LOAD, .NOTE }, [_]u64{ 600, 0, 700 }, [_]u64{ 40, 600, 300 }) |*segment, kind, offset, size| {
        segment.type = kind;
        segment.offset = offset;
        segment.filesz = size;
    }
    var image: [1000]u8 = @splat(7);
    @memcpy(image[0..@sizeOf(Ehdr)], std.mem.asBytes(&header));
    @memcpy(image[@sizeOf(Ehdr)..][0..@sizeOf(@TypeOf(segments))], std.mem.asBytes(&segments));

    const digest = struct {
        fn of(dir: std.Io.Dir, file: []const u8, bytes: []const u8) !?[Hash.digest_length]u8 {
            try dir.writeFile(testing.io, .{ .sub_path = "exe", .data = bytes });
            return hashExecutable(file);
        }
    }.of;
    const original = (try digest(tmp.dir, path, &image)).?;
    // The debug data can change, or be stripped.
    try testing.expectEqual(original, (try digest(tmp.dir, path, image[0..640])).?);
    // Every loaded byte counts, headers included. Changing a header can also
    // make the file unusable or digested whole, never the same.
    for (0..640) |at| {
        var modified = image;
        modified[at] ^= 1;
        const other = (try digest(tmp.dir, path, &modified)) orelse continue;
        try testing.expect(!std.mem.eql(u8, &original, &other));
    }
    // A truncated image has no identity, so nothing is cached for it.
    try testing.expectEqual(null, try digest(tmp.dir, path, image[0..639]));
    // Without headers this code understands, every byte counts.
    const magic_byte = 0;
    const class = 4;
    const data = 5;
    const entry_size = @offsetOf(Ehdr, "phentsize");
    const entry_count = @offsetOf(Ehdr, "phnum");
    for ([_]usize{ magic_byte, class, data, entry_size, entry_count + 1 }) |at| {
        var unknown = image;
        unknown[at] ^= 1;
        const whole = (try digest(tmp.dir, path, &unknown)).?;
        unknown[999] ^= 1;
        try testing.expect(!std.mem.eql(u8, &whole, &(try digest(tmp.dir, path, &unknown)).?));
    }
}

test "prepared_cache digests the executable again when the file behind it changes" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    const testing = std.testing;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const dir = try std.fs.path.join(arena, &.{ root, "cache" });
    const exe = try std.fs.path.joinZ(arena, &.{ root, "exe" });
    const record_path = "cache/.exe-id-v1";
    const planted: [Hash.digest_length]u8 = @splat(0xaa);

    try tmp.dir.writeFile(testing.io, .{ .sub_path = "exe", .data = "first" });
    const first = recordedDigest(arena, dir, exe).?;

    // The record holds the file's identity and times, then the digest.
    var record: [@sizeOf(ExeStatKey) + Hash.digest_length]u8 = undefined;
    try testing.expectEqual(record.len, (try tmp.dir.readFile(testing.io, record_path, &record)).len);
    try testing.expectEqualSlices(u8, &first, record[@sizeOf(ExeStatKey)..]);

    // An unchanged file reuses the record: a planted digest comes back.
    record[@sizeOf(ExeStatKey)..].* = planted;
    try tmp.dir.writeFile(testing.io, .{ .sub_path = record_path, .data = &record });
    try testing.expectEqual(planted, recordedDigest(arena, dir, exe).?);
    // A record for another device, inode, size or time does not.
    for (0..@sizeOf(ExeStatKey)) |at| {
        var other = record;
        other[at] ^= 1;
        try tmp.dir.writeFile(testing.io, .{ .sub_path = record_path, .data = &other });
        try testing.expectEqual(first, recordedDigest(arena, dir, exe).?);
    }

    // A same-sized modification in place counts even with its mtime restored.
    try tmp.dir.writeFile(testing.io, .{ .sub_path = record_path, .data = &record });
    const before = try tmp.dir.statFile(testing.io, "exe", .{});
    try testing.io.sleep(.fromMilliseconds(20), .awake);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "exe", .data = "other" });
    try tmp.dir.setTimestamps(testing.io, "exe", .{ .modify_timestamp = .{ .new = before.mtime } });
    const after = try tmp.dir.statFile(testing.io, "exe", .{});
    try testing.expectEqual(before.inode, after.inode);
    try testing.expectEqual(before.size, after.size);
    try testing.expectEqual(before.mtime, after.mtime);
    const modified = recordedDigest(arena, dir, exe).?;
    try testing.expect(!std.mem.eql(u8, &planted, &modified));
    try testing.expect(!std.mem.eql(u8, &first, &modified));

    // So does another file renamed over it.
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "new", .data = "third" });
    try tmp.dir.rename("new", tmp.dir, "exe", testing.io);
    const replaced = recordedDigest(arena, dir, exe).?;
    try testing.expect(!std.mem.eql(u8, &modified, &replaced));
    // The record follows, so going back is a change too.
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "new", .data = "first" });
    try tmp.dir.rename("new", tmp.dir, "exe", testing.io);
    try testing.expectEqual(first, recordedDigest(arena, dir, exe).?);
}
