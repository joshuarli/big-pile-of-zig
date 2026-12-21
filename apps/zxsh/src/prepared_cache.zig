//! Persistent verified prepared-IR cache for `zxsh` `.run` entries.
//!
//! Caches only immutable preparation products (`Source` + `ir.Program`) bound
//! to the complete transitive semantic inputs, executable SHA-256, target/ABI,
//! format version, preparation mode, and module-resolution configuration.
//! Every load performs bounded decoding, verifies the payload SHA-256 and all
//! transitive input digests, and runs `verify.verify` independently before
//! returning the program. Any mismatch, corruption, or truncation fails closed
//! and falls back to cold preparation.

const std = @import("std");
const builtin = @import("builtin");
const ir = @import("ir.zig");
const loader = @import("loader.zig");
const source_mod = @import("source.zig");
const verify = @import("verify.zig");

const Sha256 = std.crypto.hash.sha2.Sha256;

pub const magic = "ZXSHPR01";
pub const promoted_magic = "ZXSHPR02";
pub const format_version: u32 = 1;
pub const max_entry_bytes: usize = 64 * 1024 * 1024;
pub const max_slice_len: u32 = 4 * 1024 * 1024;
pub const max_decode_depth: u32 = 64;
const max_manifest_files: u32 = 16384;

const target_tag = @tagName(builtin.cpu.arch) ++ "-" ++ @tagName(builtin.os.tag) ++ "-" ++ @tagName(builtin.abi);

pub const ManifestEntry = struct {
    absolute_path: []const u8,
    digest: [Sha256.digest_length]u8,
};

pub const CachedEntry = struct {
    source: source_mod.Source,
    program: ir.Program,
    manifest: []const ManifestEntry,
};

pub const Key = struct {
    dir: []const u8,
    file_path: []const u8,
    exe_digest: [Sha256.digest_length]u8,
    config_digest: [Sha256.digest_length]u8,
    entry_text_digest: [Sha256.digest_length]u8,
    entry_canonical: []const u8,
    force_verify: bool = false,
};

var cached_exe_digest: ?[Sha256.digest_length]u8 = null;
var tmp_counter: std.atomic.Value(u64) = .init(0);

/// Returns whether caching is enabled for this environment and resolves the
/// private cache directory. Returns `null` when disabled (`XSH_PREPARED_CACHE=off`
/// or `0` or `false`), when an explicit absolute `XSH_PREPARED_CACHE` path is set
/// (handled separately by the caller), or when no private home/cache dir exists.
pub fn resolveCacheDir(arena: std.mem.Allocator, env: *const std.process.Environ.Map) ?[]const u8 {
    if (env.get("XSH_PREPARED_CACHE")) |val| {
        if (val.len == 0 or std.mem.eql(u8, val, "off") or std.mem.eql(u8, val, "0") or std.mem.eql(u8, val, "false")) return null;
        if (std.fs.path.isAbsolute(val)) return null;
        return null;
    }
    if (env.get("XSH_PREPARED_CACHE_RECEIPT") != null) return null;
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

fn readExeStatKey() ?ExeStatKey {
    if (comptime builtin.os.tag != .linux) return null;
    var st: std.os.linux.Statx = undefined;
    if (std.c.statx(std.c.AT.FDCWD, "/proc/self/exe", 0, .{ .INO = true, .SIZE = true, .MTIME = true, .CTIME = true }, &st) != 0) return null;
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

fn executableDigest(io: std.Io, arena: std.mem.Allocator, cache_dir: []const u8) ?[Sha256.digest_length]u8 {
    if (cached_exe_digest) |d| return d;
    const id_path = std.fs.path.join(arena, &.{ cache_dir, ".exe-id-v1" }) catch null;
    const stat_key = readExeStatKey();
    if (id_path) |path| if (stat_key) |sk| {
        var path_z: [4096]u8 = undefined;
        if (path.len < path_z.len) {
            @memcpy(path_z[0..path.len], path);
            path_z[path.len] = 0;
            const fd = std.c.open(@ptrCast(&path_z), .{ .ACCMODE = .RDONLY, .CLOEXEC = true });
            if (fd >= 0) {
                defer _ = std.c.close(fd);
                var buf: [@sizeOf(ExeStatKey) + Sha256.digest_length]u8 = undefined;
                if (std.c.read(fd, &buf, buf.len) == buf.len and std.mem.eql(u8, buf[0..@sizeOf(ExeStatKey)], &sk)) {
                    var d: [Sha256.digest_length]u8 = undefined;
                    @memcpy(&d, buf[@sizeOf(ExeStatKey)..]);
                    cached_exe_digest = d;
                    return d;
                }
            }
        }
    };
    const exe_path = if (comptime builtin.os.tag == .linux)
        "/proc/self/exe"
    else
        std.process.executablePathAlloc(io, arena) catch return null;
    const digest = hashFile(exe_path) orelse return null;
    cached_exe_digest = digest;
    if (id_path) |path| if (stat_key) |sk| {
        if (ensurePrivateDir(cache_dir)) {
            var buf: [@sizeOf(ExeStatKey) + Sha256.digest_length]u8 = undefined;
            @memcpy(buf[0..@sizeOf(ExeStatKey)], &sk);
            @memcpy(buf[@sizeOf(ExeStatKey)..], &digest);
            writeFileAtomic(arena, path, &buf);
        }
    };
    return digest;
}

fn hashFile(path: []const u8) ?[Sha256.digest_length]u8 {
    var path_z: [4096]u8 = undefined;
    if (path.len == 0 or path.len >= path_z.len) return null;
    @memcpy(path_z[0..path.len], path);
    path_z[path.len] = 0;

    const fd = std.c.open(@ptrCast(&path_z), .{ .ACCMODE = .RDONLY, .CLOEXEC = true });
    if (fd < 0) return null;
    defer _ = std.c.close(fd);

    var hasher = Sha256.init(.{});
    var buf: [32 * 1024]u8 = undefined;
    while (true) {
        const n = std.c.read(fd, &buf, buf.len);
        if (n < 0) return null;
        if (n == 0) break;
        hasher.update(buf[0..@intCast(n)]);
    }
    var out: [Sha256.digest_length]u8 = undefined;
    hasher.final(&out);
    return out;
}

fn hashField(hasher: *Sha256, bytes: []const u8) void {
    var len_buf: [8]u8 = undefined;
    std.mem.writeInt(u64, &len_buf, @intCast(bytes.len), .little);
    hasher.update(&len_buf);
    hasher.update(bytes);
}

fn findNearestConfigDigest(arena: std.mem.Allocator, entry_canonical: []const u8) [Sha256.digest_length]u8 {
    var hasher = Sha256.init(.{});
    hasher.update("xsht-config-v1\x00");
    var dir = std.fs.path.dirname(entry_canonical) orelse "";
    var depth: usize = 0;
    while (dir.len > 0 and depth < 64) : (depth += 1) {
        const candidate = std.fs.path.join(arena, &.{ dir, "xsht-config.ini" }) catch break;
        if (hashFile(candidate)) |digest| {
            hashField(&hasher, candidate);
            hasher.update(&digest);
            break;
        }
        const parent = std.fs.path.dirname(dir) orelse break;
        if (std.mem.eql(u8, parent, dir)) break;
        dir = parent;
    }
    var out: [Sha256.digest_length]u8 = undefined;
    hasher.final(&out);
    return out;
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

    var entry_text_digest: [Sha256.digest_length]u8 = undefined;
    Sha256.hash(entry_text, &entry_text_digest, .{});

    var cfg = Sha256.init(.{});
    cfg.update("zxsh-prep-cfg-v1\x00");
    hashField(&cfg, target_tag);
    hashField(&cfg, env.get("XSH_MODULE_PATH") orelse "");
    const xsht_cfg = findNearestConfigDigest(arena, entry_canonical);
    cfg.update(&xsht_cfg);
    var config_digest: [Sha256.digest_length]u8 = undefined;
    cfg.final(&config_digest);

    var key_hash = Sha256.init(.{});
    key_hash.update(magic);
    var ver_buf: [4]u8 = undefined;
    std.mem.writeInt(u32, &ver_buf, format_version, .little);
    key_hash.update(&ver_buf);
    key_hash.update(&exe_digest);
    key_hash.update(&config_digest);
    hashField(&key_hash, entry_canonical);
    key_hash.update(&entry_text_digest);
    var key_digest: [Sha256.digest_length]u8 = undefined;
    key_hash.final(&key_digest);

    const hex = std.fmt.bytesToHex(key_digest, .lower);
    const filename = std.fmt.allocPrint(arena, "{s}.zxshprep", .{hex}) catch return null;
    const file_path = std.fs.path.join(arena, &.{ dir, filename }) catch return null;
    const force_verify = if (env.get("XSH_PREPARED_CACHE_VERIFY")) |v| v.len > 0 else false;

    return .{
        .dir = dir,
        .file_path = file_path,
        .exe_digest = exe_digest,
        .config_digest = config_digest,
        .entry_text_digest = entry_text_digest,
        .entry_canonical = entry_canonical,
        .force_verify = force_verify,
    };
}

fn ensurePrivateDir(dir_path: []const u8) bool {
    var path_z: [4096]u8 = undefined;
    if (dir_path.len == 0 or dir_path.len >= path_z.len) return false;
    // Create ancestor components as needed.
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

    if (comptime builtin.os.tag == .linux) {
        var st: std.os.linux.Statx = undefined;
        if (std.c.statx(std.c.AT.FDCWD, @ptrCast(&path_z), 0, .{ .TYPE = true, .MODE = true, .UID = true }, &st) != 0) return false;
        if ((st.mode & std.c.S.IFMT) != std.c.S.IFDIR) return false;
        if (st.uid != std.c.getuid()) return false;
        if ((st.mode & 0o022) != 0) return false;
    }
    return true;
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

fn computeProofDigest(exe_digest: [Sha256.digest_length]u8, payload_digest: [Sha256.digest_length]u8) [Sha256.digest_length]u8 {
    var hasher = Sha256.init(.{});
    hasher.update("zxsh-verified-proof-v1\x00");
    hasher.update(&exe_digest);
    hasher.update(&payload_digest);
    var out: [Sha256.digest_length]u8 = undefined;
    hasher.final(&out);
    return out;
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
    try writeAny(&out, allocator, [Sha256.digest_length]u8, key.exe_digest);
    try writeAny(&out, allocator, [Sha256.digest_length]u8, key.config_digest);
    try writeAny(&out, allocator, [Sha256.digest_length]u8, key.entry_text_digest);
    try writeAny(&out, allocator, []const u8, key.entry_canonical);
    try writeAny(&out, allocator, CachedEntry, entry);

    var digest: [Sha256.digest_length]u8 = undefined;
    Sha256.hash(out.items, &digest, .{});
    try out.appendSlice(allocator, &digest);
    return out.toOwnedSlice(allocator);
}

pub const Decoded = struct {
    entry: CachedEntry,
    promoted: bool,
    payload_digest: [Sha256.digest_length]u8,
};

fn decodeAndValidate(
    arena: std.mem.Allocator,
    key: Key,
    raw: []const u8,
    validate_files: bool,
) DecodeError!CachedEntry {
    return (try decodeAndValidateDetailed(arena, key, raw, validate_files)).entry;
}

fn decodeAndValidateDetailed(
    arena: std.mem.Allocator,
    key: Key,
    raw: []const u8,
    validate_files: bool,
) DecodeError!Decoded {
    if (raw.len < magic.len + Sha256.digest_length or raw.len > max_entry_bytes) return error.Corrupt;
    const is_promoted = std.mem.eql(u8, raw[0..magic.len], promoted_magic);
    if (!is_promoted and !std.mem.eql(u8, raw[0..magic.len], magic)) return error.Corrupt;

    const trailer_len: usize = if (is_promoted) Sha256.digest_length * 2 else Sha256.digest_length;
    if (raw.len < magic.len + trailer_len) return error.Corrupt;

    const payload = raw[0 .. raw.len - trailer_len];
    const stored_digest = raw[raw.len - trailer_len .. raw.len - trailer_len + Sha256.digest_length];
    var actual_digest: [Sha256.digest_length]u8 = undefined;
    // Hash with canonical magic prefix so payload_digest is identical across unpromoted and promoted forms.
    var payload_hasher = Sha256.init(.{});
    payload_hasher.update(magic);
    payload_hasher.update(payload[magic.len..]);
    payload_hasher.final(&actual_digest);
    if (!std.mem.eql(u8, &actual_digest, stored_digest)) return error.Corrupt;

    if (is_promoted) {
        const stored_proof = raw[raw.len - Sha256.digest_length ..];
        const expected_proof = computeProofDigest(key.exe_digest, actual_digest);
        if (!std.mem.eql(u8, &expected_proof, stored_proof)) return error.Corrupt;
    }

    var reader: Reader = .{ .bytes = payload };
    _ = try reader.readBytes(magic.len);
    const ver = try reader.readInt(u32);
    if (ver != format_version) return error.Corrupt;
    const hdr_target = try reader.readAny(arena, []const u8, 0);
    if (!std.mem.eql(u8, hdr_target, target_tag)) return error.Corrupt;
    const hdr_exe = try reader.readAny(arena, [Sha256.digest_length]u8, 0);
    if (!std.mem.eql(u8, &hdr_exe, &key.exe_digest)) return error.Corrupt;
    const hdr_cfg = try reader.readAny(arena, [Sha256.digest_length]u8, 0);
    if (!std.mem.eql(u8, &hdr_cfg, &key.config_digest)) return error.Corrupt;
    const hdr_entry_digest = try reader.readAny(arena, [Sha256.digest_length]u8, 0);
    if (!std.mem.eql(u8, &hdr_entry_digest, &key.entry_text_digest)) return error.Corrupt;
    const hdr_entry_canonical = try reader.readAny(arena, []const u8, 0);
    if (!std.mem.eql(u8, hdr_entry_canonical, key.entry_canonical)) return error.Corrupt;

    const entry = try reader.readAny(arena, CachedEntry, 0);
    if (reader.pos != payload.len) return error.Corrupt;
    if (entry.manifest.len > max_manifest_files) return error.Corrupt;

    if (validate_files) {
        for (entry.manifest) |item| {
            const disk_digest = hashFile(item.absolute_path) orelse return error.Corrupt;
            if (!std.mem.eql(u8, &disk_digest, &item.digest)) return error.Corrupt;
        }
    }

    if (!is_promoted or key.force_verify) {
        switch (try verify.verify(arena, entry.program)) {
            .ok => {},
            .failed => return error.Corrupt,
        }
    }
    return .{ .entry = entry, .promoted = is_promoted, .payload_digest = actual_digest };
}

pub fn load(arena: std.mem.Allocator, key: Key) ?CachedEntry {
    var path_z: [4096]u8 = undefined;
    if (key.file_path.len == 0 or key.file_path.len >= path_z.len) return null;
    @memcpy(path_z[0..key.file_path.len], key.file_path);
    path_z[key.file_path.len] = 0;

    const fd = std.c.open(@ptrCast(&path_z), .{ .ACCMODE = .RDONLY, .CLOEXEC = true });
    if (fd < 0) return null;
    defer _ = std.c.close(fd);

    var len: usize = 0;
    if (comptime builtin.os.tag == .linux) {
        var st: std.os.linux.Statx = undefined;
        if (std.c.statx(fd, "", std.c.AT.EMPTY_PATH, .{ .TYPE = true, .UID = true, .SIZE = true }, &st) != 0) return null;
        if ((st.mode & std.c.S.IFMT) != std.c.S.IFREG) return null;
        if (st.uid != std.c.getuid()) return null;
        if (st.size == 0 or st.size > max_entry_bytes) return null;
        len = @intCast(st.size);
    } else return null;
    const buf = arena.alloc(u8, len) catch return null;
    var offset: usize = 0;
    while (offset < len) {
        const n = std.c.read(fd, buf[offset..].ptr, len - offset);
        if (n <= 0) return null;
        offset += @intCast(n);
    }
    const decoded = decodeAndValidateDetailed(arena, key, buf, true) catch return null;
    if (!decoded.promoted and !key.force_verify) {
        // Promote verified ZXSHPR01 -> ZXSHPR02 atomically with executable-bound proof digest.
        const promoted_len = buf.len + Sha256.digest_length;
        if (promoted_len <= max_entry_bytes) {
            if (arena.alloc(u8, promoted_len)) |promoted_buf| {
                @memcpy(promoted_buf[0..magic.len], promoted_magic);
                @memcpy(promoted_buf[magic.len..buf.len], buf[magic.len..]);
                const proof = computeProofDigest(key.exe_digest, decoded.payload_digest);
                @memcpy(promoted_buf[buf.len..], &proof);
                writeFileAtomic(arena, key.file_path, promoted_buf);
            } else |_| {}
        }
    }
    return decoded.entry;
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

    const fd = std.c.open(@ptrCast(&tmp_z), .{ .ACCMODE = .WRONLY, .CREAT = true, .EXCL = true, .CLOEXEC = true }, @as(std.c.mode_t, 0o600));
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
) void {
    if (!ensurePrivateDir(key.dir)) return;

    // Build transitive manifest of all disk-backed imported files (index 1..len).
    // Compiled-in embedded templates (e.g. <stdlib/template.xsh>) are already bound by exe_digest.
    var manifest_list: std.ArrayList(ManifestEntry) = .empty;
    if (loaded.files.len > 1) {
        for (loaded.files[1..]) |file| {
            if (file.embedded_template) continue;
            var digest: [Sha256.digest_length]u8 = undefined;
            Sha256.hash(file.text, &digest, .{});
            manifest_list.append(arena, .{ .absolute_path = file.absolute, .digest = digest }) catch return;
        }
    }

    const encoded = encodeEntry(arena, key, .{
        .source = source,
        .program = program,
        .manifest = manifest_list.items,
    }) catch return;
    if (encoded.len > max_entry_bytes) return;

    writeFileAtomic(arena, key.file_path, encoded);
}

test "prepared_cache round-trip, corruption, truncation, and invalidation" {
    const testing = std.testing;
    const zxsh = @import("zxsh.zig");

    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();

    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const dep_text = "##! Helper.\n## Adds two numbers.\nexport pure add(a: Int, b: Int) -> Int { a + b }\n";
    const entry_text = "use helper\nlet x = helper.add(2, 3)\nassert x == 5\n";
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "helper.xsh", .data = dep_text });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "main.xsh", .data = entry_text });
    const cwd = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const main_path = try std.fs.path.join(arena, &.{ cwd, "main.xsh" });
    const cache_dir = try std.fs.path.join(arena, &.{ cwd, "cache" });

    const loaded = (try loader.load(arena, testing.io, cwd, main_path, entry_text, null)).loaded;
    const prepared = try zxsh.prepareLoaded(arena, loaded, .run);
    const prog = prepared.program;

    var exe_digest: [Sha256.digest_length]u8 = @splat(0x11);
    var cfg_digest: [Sha256.digest_length]u8 = @splat(0x22);
    var text_digest: [Sha256.digest_length]u8 = undefined;
    Sha256.hash(entry_text, &text_digest, .{});

    const cache_file = try std.fs.path.join(arena, &.{ cache_dir, "entry.zxshprep" });
    const key: Key = .{
        .dir = cache_dir,
        .file_path = cache_file,
        .exe_digest = exe_digest,
        .config_digest = cfg_digest,
        .entry_text_digest = text_digest,
        .entry_canonical = main_path,
    };

    // Atomic store creates an unpromoted ZXSHPR01 artifact.
    store(arena, key, loaded, prog.source, prog.ir);
    const raw_v1 = try std.Io.Dir.cwd().readFileAlloc(testing.io, cache_file, arena, .limited(max_entry_bytes));
    try testing.expect(std.mem.startsWith(u8, raw_v1, magic));

    // First load independently verifies IR and promotes on disk to ZXSHPR02.
    const hit = load(arena, key) orelse return error.TestUnexpectedResult;
    try testing.expectEqual(prog.ir.code.len, hit.program.code.len);
    try testing.expectEqual(prog.ir.functions.len, hit.program.functions.len);
    try testing.expectEqual(@as(usize, 1), hit.manifest.len);

    const raw_v2 = try std.Io.Dir.cwd().readFileAlloc(testing.io, cache_file, arena, .limited(max_entry_bytes));
    try testing.expect(std.mem.startsWith(u8, raw_v2, promoted_magic));
    try testing.expectEqual(raw_v1.len + Sha256.digest_length, raw_v2.len);

    // Second load hits the promoted ZXSHPR02 artifact without re-verifying.
    const hit2 = load(arena, key) orelse return error.TestUnexpectedResult;
    try testing.expectEqual(prog.ir.code.len, hit2.program.code.len);

    // Tampering with the executable-bound proof digest fails closed.
    const bad_proof = try arena.dupe(u8, raw_v2);
    bad_proof[bad_proof.len - 1] ^= 0x01;
    try testing.expectError(error.Corrupt, decodeAndValidate(arena, key, bad_proof, false));

    // Executable digest mismatch fails closed (even on promoted artifact).
    var other_exe = key;
    other_exe.exe_digest[0] ^= 0xff;
    try testing.expect(load(arena, other_exe) == null);

    // Config digest mismatch fails closed.
    var other_cfg = key;
    other_cfg.config_digest[0] ^= 0xff;
    try testing.expect(load(arena, other_cfg) == null);

    // Corrupting a payload byte fails closed.
    const corrupted = try arena.dupe(u8, raw_v2);
    corrupted[corrupted.len / 2] ^= 0x01;
    try testing.expectError(error.Corrupt, decodeAndValidate(arena, key, corrupted, true));

    // Truncated artifact fails closed.
    try testing.expectError(error.Corrupt, decodeAndValidate(arena, key, raw_v2[0 .. raw_v2.len - 1], true));
    try testing.expectError(error.Corrupt, decodeAndValidate(arena, key, raw_v2[0..16], true));

    // Editing a transitive dependency invalidates the cache entry.
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "helper.xsh", .data = "##! Helper.\n## Adds two numbers plus one.\nexport pure add(a: Int, b: Int) -> Int { a + b + 1 }\n" });
    try testing.expect(load(arena, key) == null);
    _ = &exe_digest;
    _ = &cfg_digest;
}
