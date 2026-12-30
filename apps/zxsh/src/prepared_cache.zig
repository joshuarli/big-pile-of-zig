//! Opt-in persistent verified prepared-IR cache for scripts and loaded modules.
//!
//! Disabled by default; enable explicitly with an absolute `XSH_PREPARED_CACHE`
//! directory or `on` (or `1` / `true`). Loaded modules use a separate domain.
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

/// The digest of every identity, input and checksum here. The x86-64-v3 builds
/// have no SHA-256 instructions, and software SHA-256 is several times slower.
pub const Hash = std.crypto.hash.Blake3;

pub const magic = "ZXSHPR09";
pub const format_version: u32 = 11;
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
    entry_text: []const u8,
    entry_text_digest: [Hash.digest_length]u8,
    entry_canonical: []const u8,

    /// The key of the part `name` of the program this key names. It has a file of its own, which
    /// no other key accepts.
    pub fn part(self: Key, arena: std.mem.Allocator, name: []const u8) error{OutOfMemory}!Key {
        return self.namedPart(arena, name, ".zxshprep");
    }

    fn namedPart(self: Key, arena: std.mem.Allocator, name: []const u8, suffix: []const u8) error{OutOfMemory}!Key {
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
        key.file_path = try std.fmt.allocPrint(arena, "{s}/{s}{s}", .{ self.dir, hex, suffix });
        return key;
    }
};

var cached_exe_digest: ?[Hash.digest_length]u8 = null;
var tmp_counter: std.atomic.Value(u64) = .init(0);

/// Returns whether caching is explicitly enabled for this environment and
/// resolves the private cache directory. Disabled by default (`null`) unless
/// `XSH_PREPARED_CACHE` is an absolute directory, `on`, `1`, or `true`.
pub fn resolveCacheDir(arena: std.mem.Allocator, env: *const std.process.Environ.Map) ?[]const u8 {
    const mode = env.get("XSH_PREPARED_CACHE") orelse return null;
    if (env.get("XSH_PREPARED_CACHE_RECEIPT") != null) return null;
    if (std.Io.Dir.path.isAbsolute(mode)) return arena.dupe(u8, mode) catch null;
    if (!std.mem.eql(u8, mode, "on") and !std.mem.eql(u8, mode, "1") and !std.mem.eql(u8, mode, "true")) return null;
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

/// Whether `item.path` still names the recorded file with the recorded bytes,
/// which it copies to `into`, if given. All checks use one descriptor, so a
/// concurrent redirect cannot split them, and the copy is what was digested.
fn inputUnchanged(item: ManifestEntry, into: ?[]u8) bool {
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
    const digest = (if (into) |text| readAndHash(fd, text) else hashFd(fd, item.size)) orelse return false;
    return std.mem.eql(u8, &digest, &item.digest);
}

/// Null when reading fails or the file does not hold exactly `into.len` bytes.
fn readAndHash(fd: std.c.fd_t, into: []u8) ?[Hash.digest_length]u8 {
    var filled: usize = 0;
    var past: [1]u8 = undefined;
    while (true) {
        const rest = if (filled < into.len) into[filled..] else &past;
        const n = std.c.read(fd, rest.ptr, rest.len);
        if (n < 0) return null;
        if (n == 0) break;
        if (filled == into.len) return null;
        filled += @intCast(n);
    }
    if (filled != into.len) return null;
    var out: [Hash.digest_length]u8 = undefined;
    Hash.hash(into, &out, .{});
    return out;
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
    const cwd = std.process.currentPathAlloc(io, arena) catch return null;
    return buildKeyAt(arena, io, dir, cwd, env.get("XSH_MODULE_PATH"), entry_path, entry_text);
}

fn buildKeyAt(
    arena: std.mem.Allocator,
    io: std.Io,
    dir: []const u8,
    cwd: []const u8,
    module_path: ?[]const u8,
    entry_path: []const u8,
    entry_text: []const u8,
) ?Key {
    const exe_digest = executableDigest(io, arena, dir) orelse return null;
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
    hashField(&cfg, module_path orelse "");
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
        .entry_text = entry_text,
        .entry_text_digest = entry_text_digest,
        .entry_canonical = entry_canonical,
    };
}


/// Loaded programs inherit the caller's argument type and are not entry
/// scripts. Their whole resolved closure is already loaded and fingerprinted
/// by the evaluator. Bind that snapshot, the actual loader cwd/search path,
/// and the argument domain, even if two modules have identical entry text.
fn buildModuleKey(
    arena: std.mem.Allocator,
    io: std.Io,
    cache_env: *const std.process.Environ.Map,
    cwd: []const u8,
    module_path: ?[]const u8,
    loaded: loader.Loaded,
    arguments: ir.ScriptArguments,
    fingerprint: [32]u8,
) ?Key {
    if (comptime builtin.os.tag != .linux) return null;
    const dir = resolveCacheDir(arena, cache_env) orelse return null;
    if (loaded.files.len == 0) return null;
    const entry = loaded.files[0];
    if (!std.Io.Dir.path.isAbsolute(entry.import_path)) return null;
    const canonical = std.Io.Dir.cwd().realPathFileAlloc(io, entry.import_path, arena) catch return null;
    if (!std.mem.eql(u8, canonical, entry.absolute)) return null;
    const base = buildKeyAt(arena, io, dir, cwd, module_path, entry.import_path, entry.text) orelse return null;
    if (!std.mem.eql(u8, base.entry_canonical, canonical)) return null;
    const name = std.fmt.allocPrint(arena, "loaded-module-v1-{s}-{s}", .{ @tagName(arguments), std.fmt.bytesToHex(fingerprint, .lower) }) catch return null;
    return base.namedPart(arena, name, ".module.xshprep") catch null;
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

// The wire format. Integers are LEB128 varints: signed ones zigzag first, and
// a `u32` one higher with wraparound, so `ir.none` takes one byte. A string
// is written once and referred to by its order of appearance after that.
// Instructions, spans and line starts, most of an entry, have layouts of their
// own. Decoding checks structure only; `positionsInBounds` and `verify` judge
// the values.

/// A `CachedEntry` as written, its source text in pieces.
const Stored = struct {
    manifest: []const ManifestEntry,
    absent_paths: []const []const u8,
    path: []const u8,
    text: []const Piece,
    line_starts: []const u32,
    files: []const source_mod.File,
    notes: []const diag.Diagnostic,
    program: ir.Program,
};

/// Part of the source text. A file's text is in an input that a load reads and
/// digests to use the entry, so the entry only names the input.
const Piece = union(enum) {
    literal: []const u8,
    entry,
    /// An index in the manifest.
    input: u32,

    /// Null for an input that the manifest lacks.
    fn size(self: Piece, key: Key, manifest: []const ManifestEntry) ?u64 {
        return switch (self) {
            .literal => |bytes| bytes.len,
            .entry => key.entry_text.len,
            .input => |index| if (index < manifest.len) manifest[index].size else null,
        };
    }
};

fn splitText(arena: std.mem.Allocator, key: Key, entry: CachedEntry) error{OutOfMemory}![]const Piece {
    var inputs: std.AutoHashMapUnmanaged([Hash.digest_length]u8, u32) = .empty;
    for (entry.manifest, 0..) |item, i| try inputs.put(arena, item.digest, @intCast(i));
    const text = entry.source.text;
    var pieces: std.ArrayList(Piece) = .empty;
    var done: usize = 0;
    for (entry.source.files) |file| {
        if (file.start < done or file.end <= file.start or file.end > text.len) continue;
        const part = text[file.start..file.end];
        const piece: Piece = if (std.mem.eql(u8, part, key.entry_text)) .entry else input: {
            var digest: [Hash.digest_length]u8 = undefined;
            Hash.hash(part, &digest, .{});
            break :input .{ .input = inputs.get(digest) orelse continue };
        };
        if (file.start > done) try pieces.append(arena, .{ .literal = text[done..file.start] });
        try pieces.append(arena, piece);
        done = file.end;
    }
    if (done < text.len) try pieces.append(arena, .{ .literal = text[done..] });
    return pieces.items;
}

/// Puts the source text together, marking the inputs it read, which had to be
/// unchanged, in `read`.
fn joinText(arena: std.mem.Allocator, key: Key, stored: Stored, budget: *Budget, read: []bool) DecodeError![]const u8 {
    // `splitText` makes a piece for a file and for what precedes it, and one
    // for the end. Each input piece opens a file.
    if (stored.text.len > 2 * stored.files.len + 1) return error.Corrupt;
    var len: usize = 0;
    for (stored.text) |piece| {
        const size = piece.size(key, stored.manifest) orelse return error.Corrupt;
        budget.take(1, size) catch return error.Corrupt;
        len += size;
    }
    const text = try allocUnfilled(arena, u8, len);
    var rest = text;
    for (stored.text) |piece| {
        const part = rest[0..piece.size(key, stored.manifest).?];
        rest = rest[part.len..];
        switch (piece) {
            .literal => |bytes| @memcpy(part, bytes),
            .entry => @memcpy(part, key.entry_text),
            .input => |index| {
                if (!inputUnchanged(stored.manifest[index], part)) return error.Corrupt;
                read[index] = true;
            },
        }
    }
    return text;
}

/// Starts each instruction. The operands follow in this order, each taking the
/// bytes its field says, so that decoding one needs no branches.
const InstHeader = packed struct(u24) {
    op: u10,
    checkpoint: bool,
    a: Width,
    b: Width,
    c: Width,
    /// One higher with wraparound.
    d: Width,
    /// Zero for no span, else one more than the zigzag difference from the
    /// last span. Spans are far fewer than the 2^31 that could overflow it.
    span: Width,
    unused: u3 = 0,

    const Width = enum(u2) { zero, one, two, four };
    const widths = [_]u3{ 0, 1, 2, 4 };
    const masks = [_]u32{ 0, 0xff, 0xffff, 0xffffffff };
    /// The longest instruction. This many bytes also follow the last one, so
    /// decoding always reads from a whole window.
    const window = 3 + 5 * 4;

    /// An instruction's length by its five widths. Finding the next one from
    /// a single load lets the processor decode several at once.
    const lengths = lengths: {
        @setEvalBranchQuota(10_000);
        var table: [1 << 10]u8 = undefined;
        for (&table, 0..) |*length, fields| {
            length.* = 3;
            for (0..5) |field| length.* += widths[fields >> 2 * field & 3];
        }
        break :lengths table;
    };

    fn width(value: u32) Width {
        return if (value == 0) .zero else if (value <= 0xff) .one else if (value <= 0xffff) .two else .four;
    }
};

const op_count = @typeInfo(ir.Op).@"enum".field_names.len;
comptime {
    std.debug.assert(op_count <= 1 << 10);
    std.debug.assert(@intFromEnum(std.enums.values(ir.Op)[op_count - 1]) == op_count - 1);
    std.debug.assert(@typeInfo(ir.Inst).@"struct".field_names.len == 7);
}

/// Memory that is about to be filled. `Allocator.alloc` would write a pattern
/// over it first, and for large slices the page faults of that extra pass took
/// about as long as decoding.
fn allocUnfilled(arena: std.mem.Allocator, comptime T: type, len: usize) error{OutOfMemory}![]T {
    if (len == 0) return &.{};
    const size = std.math.mul(usize, len, @sizeOf(T)) catch return error.OutOfMemory;
    const items: [*]T = @ptrCast(@alignCast(arena.rawAlloc(size, .of(T), @returnAddress()) orelse return error.OutOfMemory));
    return items[0..len];
}

fn zigzag(comptime T: type, value: T) @Int(.unsigned, @bitSizeOf(T)) {
    return @bitCast((value << 1) ^ (value >> (@bitSizeOf(T) - 1)));
}

fn unzigzag(comptime T: type, value: @Int(.unsigned, @bitSizeOf(T))) T {
    return @bitCast((value >> 1) ^ (0 -% (value & 1)));
}

/// The memory an entry may take when decoded. The writer keeps to it as well,
/// so that it stores no entry that every later run would reject.
const Budget = struct {
    left: usize = max_entry_bytes * 2,

    fn take(self: *Budget, count: usize, item_size: usize) error{TooLarge}!void {
        if (count > max_slice_len) return error.TooLarge;
        const size = count * item_size;
        if (size > @min(self.left, max_entry_bytes)) return error.TooLarge;
        self.left -= size;
    }
};

const Reader = struct {
    bytes: []const u8,
    pos: usize = 0,
    budget: Budget = .{},
    strings: std.ArrayList([]const u8) = .empty,

    fn readBytes(self: *Reader, n: usize) DecodeError![]const u8 {
        if (n > self.bytes.len - self.pos) return error.Corrupt;
        const out = self.bytes[self.pos .. self.pos + n];
        self.pos += n;
        return out;
    }

    inline fn readByte(self: *Reader) DecodeError!u8 {
        if (self.pos == self.bytes.len) return error.Corrupt;
        const byte = self.bytes[self.pos];
        self.pos += 1;
        return byte;
    }

    /// Inline for the single byte that most varints take.
    inline fn readVarint(self: *Reader, comptime T: type) DecodeError!T {
        const first = try self.readByte();
        const value = if (first < 0x80) first else try self.readLongVarint(first);
        return std.math.cast(T, value) orelse error.Corrupt;
    }

    fn readLongVarint(self: *Reader, first: u8) DecodeError!u64 {
        var value: u64 = first & 0x7f;
        var shift: u6 = 7;
        while (true) {
            const byte = try self.readByte();
            // The tenth byte holds the last bit, and the last byte is never padding.
            if (shift == 63 and byte > 1) return error.Corrupt;
            value |= @as(u64, byte & 0x7f) << shift;
            if (byte < 0x80) {
                if (byte == 0) return error.Corrupt;
                return value;
            }
            shift += 7;
        }
    }

    fn readDelta(self: *Reader, previous: u32) DecodeError!u32 {
        return previous +% @as(u32, @bitCast(unzigzag(i32, try self.readVarint(u32))));
    }

    /// The length of a slice whose items take at least a byte each.
    fn readLen(self: *Reader) DecodeError!u32 {
        const len = try self.readVarint(u32);
        if (len > self.bytes.len - self.pos) return error.Corrupt;
        return len;
    }

    fn alloc(self: *Reader, arena: std.mem.Allocator, comptime T: type, len: u32) DecodeError![]T {
        self.budget.take(len, @sizeOf(T)) catch return error.Corrupt;
        return allocUnfilled(arena, T, len);
    }

    /// The result borrows the entry's bytes. A repeated string counts against
    /// the budget each time, since checking the program can cost its length.
    fn readString(self: *Reader, arena: std.mem.Allocator) DecodeError![]const u8 {
        const reference = try self.readVarint(u32);
        if (reference > self.strings.items.len) return error.Corrupt;
        const string = if (reference != 0) self.strings.items[reference - 1] else try self.readBytes(try self.readLen());
        self.budget.take(string.len, 1) catch return error.Corrupt;
        if (reference == 0) try self.strings.append(arena, string);
        return string;
    }

    fn readCode(self: *Reader, arena: std.mem.Allocator) DecodeError![]const ir.Inst {
        const code = try self.alloc(arena, ir.Inst, try self.readLen());
        var span: u32 = 0;
        var rest = self.bytes[self.pos..];
        for (code) |*inst| {
            if (rest.len < InstHeader.window) return error.Corrupt;
            const window = rest[0..InstHeader.window];
            const header: InstHeader = @bitCast(window[0..3].*);
            if (header.op >= op_count or header.unused != 0) return error.Corrupt;
            rest = rest[InstHeader.lengths[@as(u24, @bitCast(header)) >> @bitOffsetOf(InstHeader, "a") & 0x3ff]..];
            var at: usize = 3;
            var operands: [5]u32 = undefined;
            for (&operands, [_]InstHeader.Width{ header.a, header.b, header.c, header.d, header.span }) |*operand, width| {
                operand.* = std.mem.readInt(u32, window[at..][0..4], .little) & InstHeader.masks[@intFromEnum(width)];
                at += InstHeader.widths[@intFromEnum(width)];
            }
            const located = operands[4] != 0;
            const next = span +% @as(u32, @bitCast(unzigzag(i32, operands[4] -% 1)));
            span = if (located) next else span;
            inst.* = .{
                .op = @enumFromInt(header.op),
                .checkpoint = header.checkpoint,
                .a = operands[0],
                .b = operands[1],
                .c = operands[2],
                .d = operands[3] -% 1,
                .span = if (located) next else ir.none,
            };
        }
        self.pos = self.bytes.len - rest.len;
        _ = try self.readBytes(InstHeader.window);
        return code;
    }

    fn readSpans(self: *Reader, arena: std.mem.Allocator) DecodeError![]const source_mod.Span {
        const spans = try self.alloc(arena, source_mod.Span, try self.readLen());
        var start: u32 = 0;
        for (spans) |*span| {
            start = try self.readDelta(start);
            span.* = .{ .start = start, .end = start +% try self.readVarint(u32) };
        }
        return spans;
    }

    fn readLineStarts(self: *Reader, arena: std.mem.Allocator) DecodeError![]const u32 {
        const starts = try self.alloc(arena, u32, try self.readLen());
        var previous: u32 = 0;
        for (starts) |*start| {
            previous +%= try self.readVarint(u32);
            start.* = previous;
        }
        return starts;
    }

    fn readAny(self: *Reader, arena: std.mem.Allocator, comptime T: type, depth: u32) DecodeError!T {
        if (depth > max_decode_depth) return error.Corrupt;
        const info = @typeInfo(T);
        switch (info) {
            .bool => {
                const b = try self.readByte();
                if (b > 1) return error.Corrupt;
                return b == 1;
            },
            .int => |int| {
                if (T == u8) return self.readByte();
                if (T == u32) return (try self.readVarint(u32)) -% 1;
                if (int.signedness == .signed) return unzigzag(T, try self.readVarint(@Int(.unsigned, int.bits)));
                return self.readVarint(T);
            },
            .@"enum" => |e| return std.enums.fromInt(T, try self.readVarint(e.tag_type)) orelse error.Corrupt,
            .optional => |opt| {
                const present = try self.readAny(arena, bool, depth + 1);
                if (!present) return null;
                return try self.readAny(arena, opt.child, depth + 1);
            },
            .array => |arr| {
                if (arr.child == u8) return (try self.readBytes(arr.len))[0..arr.len].*;
                var out: T = undefined;
                for (&out) |*slot| slot.* = try self.readAny(arena, arr.child, depth + 1);
                return out;
            },
            .pointer => |ptr| {
                if (ptr.size == .one) {
                    self.budget.take(1, @sizeOf(ptr.child)) catch return error.Corrupt;
                    const item = try arena.create(ptr.child);
                    item.* = try self.readAny(arena, ptr.child, depth + 1);
                    return item;
                }
                if (ptr.size != .slice) @compileError("unsupported pointer type in prepared_cache: " ++ @typeName(T));
                switch (ptr.child) {
                    u8 => return self.readString(arena),
                    ir.Inst => return self.readCode(arena),
                    source_mod.Span => return self.readSpans(arena),
                    else => {},
                }
                const items = try self.alloc(arena, ptr.child, try self.readLen());
                for (items) |*slot| slot.* = try self.readAny(arena, ptr.child, depth + 1);
                return items;
            },
            .@"struct" => |st| {
                var out: T = undefined;
                inline for (st.field_names, st.field_types) |name, FieldType| {
                    @field(out, name) = if (comptime isLineStarts(T, name))
                        try self.readLineStarts(arena)
                    else
                        try self.readAny(arena, FieldType, depth + 1);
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

fn isLineStarts(comptime T: type, comptime field: []const u8) bool {
    return T == Stored and std.mem.eql(u8, field, "line_starts");
}

const Writer = struct {
    allocator: std.mem.Allocator,
    out: std.ArrayList(u8) = .empty,
    strings: std.StringHashMapUnmanaged(u32) = .empty,
    budget: Budget = .{},

    const Error = error{ OutOfMemory, TooLarge };

    fn deinit(self: *Writer) void {
        self.out.deinit(self.allocator);
        self.strings.deinit(self.allocator);
        self.* = undefined;
    }

    fn writeBytes(self: *Writer, bytes: []const u8) Error!void {
        try self.out.appendSlice(self.allocator, bytes);
    }

    fn writeVarint(self: *Writer, value: u64) Error!void {
        var rest = value;
        while (rest >= 0x80) : (rest >>= 7) try self.out.append(self.allocator, @as(u8, @truncate(rest)) | 0x80);
        try self.out.append(self.allocator, @intCast(rest));
    }

    fn writeLen(self: *Writer, len: usize, item_size: usize) Error!void {
        try self.budget.take(len, item_size);
        try self.writeVarint(len);
    }

    fn writeDelta(self: *Writer, previous: u32, value: u32) Error!void {
        try self.writeVarint(zigzag(i32, @bitCast(value -% previous)));
    }

    fn writeString(self: *Writer, string: []const u8) Error!void {
        try self.budget.take(string.len, 1);
        const gop = try self.strings.getOrPut(self.allocator, string);
        if (gop.found_existing) return self.writeVarint(gop.value_ptr.*);
        gop.value_ptr.* = self.strings.count();
        try self.writeVarint(0);
        try self.writeVarint(string.len);
        try self.writeBytes(string);
    }

    fn writeCode(self: *Writer, code: []const ir.Inst) Error!void {
        try self.writeLen(code.len, @sizeOf(ir.Inst));
        var span: u32 = 0;
        for (code) |inst| {
            const located = inst.span != ir.none;
            const operands = [5]u32{ inst.a, inst.b, inst.c, inst.d +% 1, if (located) zigzag(i32, @bitCast(inst.span -% span)) +% 1 else 0 };
            if (located) span = inst.span;
            const header: InstHeader = .{
                .op = @intCast(@intFromEnum(inst.op)),
                .checkpoint = inst.checkpoint,
                .a = InstHeader.width(operands[0]),
                .b = InstHeader.width(operands[1]),
                .c = InstHeader.width(operands[2]),
                .d = InstHeader.width(operands[3]),
                .span = InstHeader.width(operands[4]),
            };
            try self.writeBytes(&@as([3]u8, @bitCast(header)));
            for (operands) |operand| {
                try self.writeBytes(std.mem.asBytes(&std.mem.nativeToLittle(u32, operand))[0..InstHeader.widths[@intFromEnum(InstHeader.width(operand))]]);
            }
        }
        try self.writeBytes(&@as([InstHeader.window]u8, @splat(0)));
    }

    fn writeSpans(self: *Writer, spans: []const source_mod.Span) Error!void {
        try self.writeLen(spans.len, @sizeOf(source_mod.Span));
        var start: u32 = 0;
        for (spans) |span| {
            try self.writeDelta(start, span.start);
            try self.writeVarint(span.end -% span.start);
            start = span.start;
        }
    }

    fn writeLineStarts(self: *Writer, starts: []const u32) Error!void {
        try self.writeLen(starts.len, @sizeOf(u32));
        var previous: u32 = 0;
        for (starts) |start| {
            try self.writeVarint(start -% previous);
            previous = start;
        }
    }

    fn writeAny(self: *Writer, comptime T: type, value: T) Error!void {
        const info = @typeInfo(T);
        switch (info) {
            .bool => try self.writeBytes(&.{@intFromBool(value)}),
            .int => |int| {
                if (T == u8) return self.writeBytes(&.{value});
                if (T == u32) return self.writeVarint(value +% 1);
                try self.writeVarint(if (int.signedness == .signed) zigzag(T, value) else value);
            },
            .@"enum" => try self.writeVarint(@intCast(@backingInt(value))),
            .optional => |opt| {
                try self.writeAny(bool, value != null);
                if (value) |inner| try self.writeAny(opt.child, inner);
            },
            .array => |arr| {
                if (arr.child == u8) return self.writeBytes(&value);
                for (value) |item| try self.writeAny(arr.child, item);
            },
            .pointer => |ptr| {
                if (ptr.size == .one) {
                    try self.budget.take(1, @sizeOf(ptr.child));
                    return self.writeAny(ptr.child, value.*);
                }
                if (ptr.size != .slice) @compileError("unsupported pointer type in prepared_cache: " ++ @typeName(T));
                switch (ptr.child) {
                    u8 => return self.writeString(value),
                    ir.Inst => return self.writeCode(value),
                    source_mod.Span => return self.writeSpans(value),
                    else => {},
                }
                try self.writeLen(value.len, @sizeOf(ptr.child));
                for (value) |item| try self.writeAny(ptr.child, item);
            },
            .@"struct" => |st| {
                inline for (st.field_names, st.field_types) |name, FieldType| {
                    if (comptime isLineStarts(T, name)) {
                        try self.writeLineStarts(@field(value, name));
                    } else {
                        try self.writeAny(FieldType, @field(value, name));
                    }
                }
            },
            .@"union" => |un| {
                const Tag = un.tag_type orelse @compileError("untagged union in prepared_cache: " ++ @typeName(T));
                const active = std.meta.activeTag(value);
                try self.writeAny(Tag, active);
                inline for (un.field_names, un.field_types) |name, FieldType| {
                    if (active == @field(Tag, name)) {
                        if (FieldType != void) {
                            try self.writeAny(FieldType, @field(value, name));
                        }
                        return;
                    }
                }
            },
            .void => {},
            else => @compileError("unsupported type in prepared_cache: " ++ @typeName(T)),
        }
    }
};

pub fn encodeEntry(
    allocator: std.mem.Allocator,
    key: Key,
    entry: CachedEntry,
) error{ OutOfMemory, TooLarge }![]u8 {
    var writer: Writer = .{ .allocator = allocator };
    defer writer.deinit();

    try writer.writeBytes(magic);
    try writer.writeAny(u32, format_version);
    try writer.writeString(target_tag);
    try writer.writeBytes(&key.exe_digest);
    try writer.writeBytes(&key.config_digest);
    try writer.writeBytes(&key.entry_text_digest);
    try writer.writeString(key.entry_canonical);
    var scratch: std.heap.ArenaAllocator = .init(allocator);
    defer scratch.deinit();
    const pieces = try splitText(scratch.allocator(), key, entry);
    for (pieces) |piece| try writer.budget.take(1, piece.size(key, entry.manifest).?);
    try writer.writeAny(Stored, .{
        .manifest = entry.manifest,
        .absent_paths = entry.absent_paths,
        .path = entry.source.path,
        .text = pieces,
        .line_starts = entry.source.line_starts,
        .files = entry.source.files,
        .notes = entry.notes,
        .program = entry.program,
    });

    var digest: [Hash.digest_length]u8 = undefined;
    Hash.hash(writer.out.items, &digest, .{});
    try writer.writeBytes(&digest);
    return writer.out.toOwnedSlice(allocator);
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
    for (entry.program.spans) |span| if (!spanInBounds(span, len)) return false;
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

/// Decodes an entry, which borrows `raw`, and accepts it only after checking
/// its inputs and verifying its program.
fn decodeAndValidate(arena: std.mem.Allocator, key: Key, raw: []const u8, validate_files: bool) DecodeError!CachedEntry {
    return decodeAndValidateGraph(arena, key, raw, validate_files, null);
}

fn decodeAndValidateGraph(
    arena: std.mem.Allocator,
    key: Key,
    raw: []const u8,
    validate_files: bool,
    expected_graph: ?loader.Loaded,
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
    if (try reader.readAny(arena, u32, 0) != format_version) return error.Corrupt;
    const hdr_target = try reader.readString(arena);
    if (!std.mem.eql(u8, hdr_target, target_tag)) return error.Corrupt;
    const hdr_exe = try reader.readAny(arena, [Hash.digest_length]u8, 0);
    if (!std.mem.eql(u8, &hdr_exe, &key.exe_digest)) return error.Corrupt;
    const hdr_cfg = try reader.readAny(arena, [Hash.digest_length]u8, 0);
    if (!std.mem.eql(u8, &hdr_cfg, &key.config_digest)) return error.Corrupt;
    const hdr_entry_digest = try reader.readAny(arena, [Hash.digest_length]u8, 0);
    if (!std.mem.eql(u8, &hdr_entry_digest, &key.entry_text_digest)) return error.Corrupt;
    const hdr_entry_canonical = try reader.readString(arena);
    if (!std.mem.eql(u8, hdr_entry_canonical, key.entry_canonical)) return error.Corrupt;

    const stored = try reader.readAny(arena, Stored, 0);
    if (reader.pos != payload.len) return error.Corrupt;
    if (stored.manifest.len > max_manifest_files) return error.Corrupt;
    if (stored.absent_paths.len > max_absent_paths) return error.Corrupt;
    if (stored.program.requiresModuleOrigins() or stored.program.module_origins.len != 0) {
        // Ordinary scripts and unchecked CLI selectors have no fresh graph.
        // Equal bytes, checksum, and manifest membership are insufficient to
        // authenticate which independently resolved file is at a local index.
        const graph = expected_graph orelse return error.Corrupt;
        if (!validate_files or !graph.originsMatch(stored.program.module_origins)) return error.Corrupt;
    }
    if (prep_profile.current.active) prep_profile.current.cache_decode_cpu_ns += prep_profile.cpuNs() -| decode_start;

    const val_start = if (prep_profile.current.active) prep_profile.cpuNs() else 0;
    const read = try arena.alloc(bool, stored.manifest.len);
    @memset(read, false);
    const entry: CachedEntry = .{
        .source = .{
            .path = stored.path,
            .text = try joinText(arena, key, stored, &reader.budget, read),
            .line_starts = stored.line_starts,
            .files = stored.files,
        },
        .program = stored.program,
        .notes = stored.notes,
        .manifest = stored.manifest,
        .absent_paths = stored.absent_paths,
    };
    if (validate_files) {
        for (entry.manifest, read) |item, done| {
            if (!done and !inputUnchanged(item, null)) return error.Corrupt;
        }
        for (entry.absent_paths) |absent| {
            if (!pathIsAbsent(absent)) return error.Corrupt;
        }
    }
    if (!positionsInBounds(entry)) return error.Corrupt;
    if (prep_profile.current.active) prep_profile.current.cache_validate_cpu_ns += prep_profile.cpuNs() -| val_start;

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
    return loadEntry(arena, key, true, null);
}

/// `load` that only checks the inputs whose text the entry takes, for a verified entry that only picks
/// which other entry to load.
pub fn loadUnchecked(arena: std.mem.Allocator, key: Key) ?CachedEntry {
    return loadEntry(arena, key, false, null);
}

fn loadEntry(arena: std.mem.Allocator, key: Key, validate_files: bool, expected_graph: ?loader.Loaded) ?CachedEntry {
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
    const buf = allocUnfilled(arena, u8, len) catch return null;
    var offset: usize = 0;
    while (offset < len) {
        const n = std.c.read(fd, buf[offset..].ptr, len - offset);
        if (n <= 0) return null;
        offset += @intCast(n);
    }
    if (prep_profile.current.active) prep_profile.current.cache_read_cpu_ns += prep_profile.cpuNs() -| read_start;
    return decodeAndValidateGraph(arena, key, buf, validate_files, expected_graph) catch null;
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
    if (program.requiresModuleOrigins()) return;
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
    if (program.requiresModuleOrigins()) {
        if (!loaded.originsMatch(program.module_origins)) return null;
    } else if (program.module_origins.len != 0) return null;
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
        manifest_list.append(arena, .{ .path = import.path, .canonical = import.canonical orelse file.absolute, .size = file.text.len, .digest = digest }) catch return null;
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


fn sameSource(left: source_mod.Source, right: source_mod.Source) bool {
    if (!std.mem.eql(u8, left.path, right.path) or !std.mem.eql(u8, left.text, right.text) or
        !std.mem.eql(u32, left.line_starts, right.line_starts) or left.files.len != right.files.len) return false;
    for (left.files, right.files) |a, b| {
        if (!std.mem.eql(u8, a.path, b.path) or a.start != b.start or a.end != b.end or a.first_line != b.first_line) return false;
    }
    return true;
}

fn sameManifest(left: CachedEntry, right: CachedEntry) bool {
    if (left.manifest.len != right.manifest.len or left.absent_paths.len != right.absent_paths.len) return false;
    for (left.manifest, right.manifest) |a, b| {
        if (!std.mem.eql(u8, a.path, b.path) or !std.mem.eql(u8, a.canonical, b.canonical) or a.size != b.size or
            !std.mem.eql(u8, &a.digest, &b.digest)) return false;
    }
    for (left.absent_paths, right.absent_paths) |a, b| if (!std.mem.eql(u8, a, b)) return false;
    return true;
}

/// Only verified programs, with the exact module argument type, may take the
/// module route. No CLI projections or initialized values are serialized.
fn moduleArgumentsMatch(program: ir.Program, arguments: ir.ScriptArguments) bool {
    if (program.global_types.len == 0 or program.cli != null or program.cli_entries.len != 0) return false;
    const view: ir.types.View = .{ .descs = program.types };
    const actual = view.desc(program.global_types[0]);
    return actual == .list and actual.list == (if (arguments == .text) ir.Type.str else ir.Type.bytes);
}

fn loadModule(arena: std.mem.Allocator, key: Key, loaded: loader.Loaded, arguments: ir.ScriptArguments) ?CachedEntry {
    const cached = loadEntry(arena, key, true, loaded) orelse return null;
    if (!sameSource(cached.source, loaded.source) or !moduleArgumentsMatch(cached.program, arguments)) return null;
    // Do not trust even a valid image for another resolution snapshot.
    // Describe the fresh loader graph and compare all resolution evidence.
    const expected = describe(arena, key, loaded, loaded.source, cached.program, &.{}) orelse return null;
    if (!sameManifest(cached, expected)) return null;
    return cached;
}

/// Prepare an immutable loaded module with the ordinary verified cache.
/// The caller's loader graph and existing cycle/initialized-image checks
/// precede this call. On a hit only compilation is skipped; instantiation,
/// initialization and contract checks remain the evaluator's responsibility.
pub fn prepareModuleCached(
    arena: std.mem.Allocator,
    io: std.Io,
    cache_env: *const std.process.Environ.Map,
    cwd: []const u8,
    module_path: ?[]const u8,
    loaded: loader.Loaded,
    arguments: ir.ScriptArguments,
    fingerprint: [32]u8,
    compiler: zxsh.eval.ModuleCompiler,
) error{ OutOfMemory, SourceTooLarge, VerificationFailed }!zxsh.eval.ModulePreparation {
    const key = buildModuleKey(arena, io, cache_env, cwd, module_path, loaded, arguments, fingerprint);
    if (key) |candidate| {
        if (loadModule(arena, candidate, loaded, arguments)) |cached| {
            return .{ .program = .{ .source = loaded.source, .ir = cached.program } };
        }
    }
    const prepared = try compiler(arena, loaded, arguments);
    if (key) |candidate| {
        if (prepared == .program and sameSource(prepared.program.source, loaded.source) and moduleArgumentsMatch(prepared.program.ir, arguments)) {
            if (describe(arena, candidate, loaded, prepared.program.source, prepared.program.ir, &.{})) |entry| write(arena, candidate, entry);
        }
    }
    return prepared;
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

    try env.put("XSH_PREPARED_CACHE", "/tmp/zxsh-module-cache");
    try testing.expectEqualStrings("/tmp/zxsh-module-cache", resolveCacheDir(arena, &env).?);
    try env.put("XSH_PREPARED_CACHE_RECEIPT", "/tmp/zxsh-receipt");
    try testing.expect(resolveCacheDir(arena, &env) == null);
    _ = env.swapRemove("XSH_PREPARED_CACHE_RECEIPT");
    for ([_][]const u8{ "", "relative/cache", "off" }) |mode| {
        try env.put("XSH_PREPARED_CACHE", mode);
        try testing.expect(resolveCacheDir(arena, &env) == null);
    }
}


test "prepared module cache real compiler bypass and fail-closed image identity" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    const testing = std.testing;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(testing.io, "lib");
    try tmp.dir.createDirPath(testing.io, "shadow");
    const cwd = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const path = try std.fs.path.join(arena, &.{ cwd, "plugin.xsh" });
    const cache_dir = try std.fs.path.joinZ(arena, &.{ cwd, "cache" });
    const search = try std.fmt.allocPrint(arena, "{s}/shadow:{s}/lib", .{ cwd, cwd });
    const shared = "##! Shared.\n## Value.\nexport const value = 42\n";
    const text = "##! Plugin.\nuse shared\n## Value.\nexport let value: Int = shared.value\n";
    const wrong = "##! Plugin.\nuse shared\n## Value.\nexport let value: Int = \"many\"\n";
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "lib/shared.xsh", .data = shared });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "plugin.xsh", .data = text });
    var env: std.process.Environ.Map = .init(arena);
    try env.put("XSH_PREPARED_CACHE", cache_dir);
    const saved_digest = cached_exe_digest;
    cached_exe_digest = @splat(0x11);
    defer cached_exe_digest = saved_digest;

    const Count = struct {
        var calls: usize = 0;

        fn compile(memory: std.mem.Allocator, loaded: loader.Loaded, arguments: ir.ScriptArguments) error{ OutOfMemory, SourceTooLarge, VerificationFailed }!zxsh.eval.ModulePreparation {
            calls += 1;
            return zxsh.prepareModule(memory, loaded, arguments);
        }

        fn prepare(memory: std.mem.Allocator, environment: *const std.process.Environ.Map, root: []const u8, module_search: []const u8, loaded: loader.Loaded, arguments: ir.ScriptArguments) !zxsh.eval.ModulePreparation {
            return prepareModuleCached(memory, testing.io, environment, root, module_search, loaded, arguments, loader.fingerprint(loaded), compile);
        }
    };
    Count.calls = 0;
    const loaded = (try loader.load(arena, testing.io, cwd, path, text, search)).loaded;
    const fingerprint = loader.fingerprint(loaded);
    const key = buildModuleKey(arena, testing.io, &env, cwd, search, loaded, .text, fingerprint) orelse return error.TestUnexpectedResult;
    const bytes_key = buildModuleKey(arena, testing.io, &env, cwd, search, loaded, .bytes, fingerprint) orelse return error.TestUnexpectedResult;
    const script_key = buildKeyAt(arena, testing.io, cache_dir, cwd, search, path, text) orelse return error.TestUnexpectedResult;
    try testing.expect(std.mem.endsWith(u8, key.file_path, ".module.xshprep"));
    try testing.expect(!std.mem.eql(u8, key.file_path, bytes_key.file_path));
    try testing.expect(!std.mem.eql(u8, key.file_path, script_key.file_path));
    try testing.expect(loadModule(arena, key, loaded, .text) == null);

    const cold = try Count.prepare(arena, &env, cwd, search, loaded, .text);
    try testing.expect(cold == .program);
    try testing.expectEqual(@as(usize, 1), Count.calls);
    const original_stat = try std.Io.Dir.cwd().statFile(testing.io, key.file_path, .{});
    const raw = try std.Io.Dir.cwd().readFileAlloc(testing.io, key.file_path, arena, .limited(max_entry_bytes));
    const reloaded = (try loader.load(arena, testing.io, cwd, path, text, search)).loaded;
    const warm = try Count.prepare(arena, &env, cwd, search, reloaded, .text);
    try testing.expect(warm == .program);
    try testing.expectEqual(@as(usize, 1), Count.calls);
    try testing.expectEqualDeep(cold.program.ir, warm.program.ir);
    const warm_stat = try std.Io.Dir.cwd().statFile(testing.io, key.file_path, .{});
    try testing.expectEqual(original_stat.inode, warm_stat.inode);
    try testing.expectEqual(original_stat.mtime, warm_stat.mtime);

    // The same immutable image placed under the wrong domain is refused,
    // even in a correctly private file with its unchanged checksum.
    writeFileAtomic(arena, bytes_key.file_path, raw);
    try testing.expect(loadModule(arena, bytes_key, loaded, .bytes) == null);
    writeFileAtomic(arena, script_key.file_path, raw);
    try testing.expect(load(arena, script_key) == null);
    try testing.expect(loadModule(arena, key, loaded, .bytes) == null);

    const hit = loadModule(arena, key, loaded, .text) orelse return error.TestUnexpectedResult;
    try testing.expect(hit.absent_paths.len > 0);
    var incomplete = hit;
    incomplete.absent_paths = &.{};
    writeFileAtomic(arena, key.file_path, try encodeEntry(arena, key, incomplete));
    try testing.expect(loadModule(arena, key, loaded, .text) == null);
    writeFileAtomic(arena, key.file_path, raw);
    var wrong_source = hit;
    wrong_source.source.path = "/unrelated/module.xsh";
    writeFileAtomic(arena, key.file_path, try encodeEntry(arena, key, wrong_source));
    try testing.expect(loadModule(arena, key, loaded, .text) == null);
    const corrupt = try arena.dupe(u8, raw);
    corrupt[corrupt.len / 2] ^= 1;
    writeFileAtomic(arena, key.file_path, corrupt);
    try testing.expect(loadModule(arena, key, loaded, .text) == null);
    writeFileAtomic(arena, key.file_path, raw[0 .. raw.len - 1]);
    try testing.expect(loadModule(arena, key, loaded, .text) == null);

    // Rechecksummed invalid IR still cannot be installed; ordinary compiler
    // repairs the cache. No unverified image can skip the compilation.
    var invalid = hit;
    const code = try arena.dupe(ir.Inst, hit.program.code);
    code[0] = .{ .op = .jump, .a = 999_999 };
    invalid.program.code = code;
    writeFileAtomic(arena, key.file_path, try encodeEntry(arena, key, invalid));
    try testing.expect(loadModule(arena, key, loaded, .text) == null);
    const repaired = try Count.prepare(arena, &env, cwd, search, loaded, .text);
    try testing.expect(repaired == .program);
    try testing.expectEqual(@as(usize, 2), Count.calls);
    try testing.expectEqualDeep(cold.program.ir, repaired.program.ir);
    const repaired_stat = try std.Io.Dir.cwd().statFile(testing.io, key.file_path, .{});
    const repaired_bytes = try std.Io.Dir.cwd().readFileAlloc(testing.io, key.file_path, arena, .limited(max_entry_bytes));
    try testing.expect(loadModule(arena, key, loaded, .text) != null);

    // Preserve the existing private-directory, private-file and no-follow
    // admission, including a private valid target under a symbolic link.
    const key_z = try arena.dupeSentinel(u8, key.file_path, 0);
    try testing.expectEqual(@as(c_int, 0), std.c.chmod(key_z, 0o644));
    try testing.expect(loadModule(arena, key, loaded, .text) == null);
    try testing.expectEqual(@as(c_int, 0), std.c.chmod(key_z, 0o600));
    try testing.expectEqual(@as(c_int, 0), std.c.chmod(cache_dir, 0o755));
    try testing.expect(loadModule(arena, key, loaded, .text) == null);
    try testing.expect((try Count.prepare(arena, &env, cwd, search, loaded, .text)) == .program);
    try testing.expectEqual(@as(usize, 3), Count.calls);
    try testing.expectEqual(@as(c_int, 0), std.c.chmod(cache_dir, 0o700));
    const private_refusal = try std.Io.Dir.cwd().statFile(testing.io, key.file_path, .{});
    try testing.expectEqual(repaired_stat.inode, private_refusal.inode);
    try testing.expectEqual(repaired_stat.mtime, private_refusal.mtime);
    const link_path = try std.fs.path.joinZ(arena, &.{ cache_dir, "alias.module.xshprep" });
    try testing.expectEqual(@as(c_int, 0), std.c.symlink(key_z, link_path));
    var link_key = key;
    link_key.file_path = link_path;
    try testing.expect(loadModule(arena, link_key, loaded, .text) == null);

    // A failed check produces no new image and never changes the old key.
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "plugin.xsh", .data = wrong });
    const bad_loaded = (try loader.load(arena, testing.io, cwd, path, wrong, search)).loaded;
    const bad_key = buildModuleKey(arena, testing.io, &env, cwd, search, bad_loaded, .text, loader.fingerprint(bad_loaded)) orelse return error.TestUnexpectedResult;
    for (0..2) |_| {
        const refused = try Count.prepare(arena, &env, cwd, search, bad_loaded, .text);
        try testing.expect(refused == .rejected);
        try testing.expectError(error.FileNotFound, std.Io.Dir.cwd().statFile(testing.io, bad_key.file_path, .{}));
    }
    try testing.expectEqual(@as(usize, 5), Count.calls);
    const preserved = try std.Io.Dir.cwd().statFile(testing.io, key.file_path, .{});
    try testing.expectEqual(repaired_stat.inode, preserved.inode);
    try testing.expectEqual(repaired_stat.mtime, preserved.mtime);
    try testing.expectEqualSlices(u8, repaired_bytes, try std.Io.Dir.cwd().readFileAlloc(testing.io, key.file_path, arena, .limited(max_entry_bytes)));

    // Changed transitive bytes and newly present resolution probes miss the
    // old closure, even when the entry's source and argument type agree.
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "plugin.xsh", .data = text });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "lib/shared.xsh", .data = "##! Shared.\n## Value.\nexport const value = 43\n" });
    try testing.expect(loadModule(arena, key, loaded, .text) == null);
    const edited = (try loader.load(arena, testing.io, cwd, path, text, search)).loaded;
    const edited_key = buildModuleKey(arena, testing.io, &env, cwd, search, edited, .text, loader.fingerprint(edited)) orelse return error.TestUnexpectedResult;
    try testing.expect(!std.mem.eql(u8, key.file_path, edited_key.file_path));
    try testing.expect((try Count.prepare(arena, &env, cwd, search, edited, .text)) == .program);
    try testing.expectEqual(@as(usize, 6), Count.calls);
    try testing.expect(loadModule(arena, edited_key, edited, .text) != null);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "shadow/shared.xsh", .data = shared });
    try testing.expect(loadModule(arena, edited_key, edited, .text) == null);
    const shadowed = (try loader.load(arena, testing.io, cwd, path, text, search)).loaded;
    try testing.expect((try Count.prepare(arena, &env, cwd, search, shadowed, .text)) == .program);
    try testing.expectEqual(@as(usize, 7), Count.calls);
    try testing.expectEqualSlices(u8, repaired_bytes, try std.Io.Dir.cwd().readFileAlloc(testing.io, key.file_path, arena, .limited(max_entry_bytes)));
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
        .entry_text = entry_text,
        .entry_text_digest = text_digest,
        .entry_canonical = main_path,
    };

    // Atomic store + independent verified load.
    store(arena, key, loaded, prog.source, prog.ir, prog.notes);
    const raw = try std.Io.Dir.cwd().readFileAlloc(testing.io, cache_file, arena, .limited(max_entry_bytes));
    try testing.expect(std.mem.startsWith(u8, raw, magic));

    const hit = load(arena, key) orelse return error.TestUnexpectedResult;
    try testing.expectEqualDeep(prog.ir, hit.program);
    try testing.expectEqualDeep(prog.source, hit.source);
    try testing.expectEqualDeep(prog.notes, hit.notes);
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

    // An entry in an earlier format misses, even whole and at the current
    // entry's path: by its magic and, on its own, by its version.
    const payload_len = raw.len - Hash.digest_length;
    for ([_]usize{ magic.len - 1, magic.len }) |at| {
        const earlier = try arena.dupe(u8, raw);
        earlier[at] -= 1;
        Hash.hash(earlier[0..payload_len], earlier[payload_len..][0..Hash.digest_length], .{});
        try testing.expectError(error.Corrupt, decodeAndValidate(arena, key, earlier, true));
    }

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
            .entry_text = entry_text,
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
        .entry_text = text,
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

test "prepared_cache wire format keeps every value and repeats no string" {
    const testing = std.testing;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();

    const edges = [_]u32{ 0, 1, 0x7f, 0x80, 0xff, 0x100, 0xffff, 0x10000, 0x7ffffffe, 0x7fffffff, 0x80000000, ir.none - 1, ir.none };
    var code: std.ArrayList(ir.Inst) = .empty;
    var spans: std.ArrayList(source_mod.Span) = .empty;
    for (edges, 0..) |x, i| {
        const y = edges[(i + 5) % edges.len];
        const op = std.enums.values(ir.Op)[if (i % 2 == 0) i else op_count - 1 - i];
        // Span indexes stay under the limit on slices.
        const span = if (x == ir.none) x else x % max_slice_len;
        try code.append(arena, .{ .op = op, .checkpoint = i % 3 == 0, .a = x, .b = y, .c = x ^ y, .d = x, .span = span });
        try code.append(arena, .{ .op = op, .a = y, .d = y, .span = span });
        try spans.append(arena, .{ .start = x, .end = y });
    }
    const Sample = struct {
        code: []const ir.Inst,
        spans: []const source_mod.Span,
        stored: Stored,
        words: []const u32,
        ints: []const i64,
        long: u64,
        strings: []const []const u8,
        optional: ?ir.Type,
    };
    const sample: Sample = .{
        .code = code.items,
        .spans = spans.items,
        .stored = .{
            .manifest = &.{},
            .absent_paths = &.{},
            .path = "p",
            .text = &.{ .{ .literal = "text" }, .entry, .{ .input = ir.none } },
            .line_starts = &edges,
            .files = &.{},
            .notes = &.{},
            .program = .{ .types = &.{}, .functions = &.{}, .code = &.{}, .slot_types = &.{}, .global_types = &.{}, .global_names = &.{}, .ints = &.{}, .strings = &.{}, .extra = &.{}, .captures = &.{}, .spans = &.{}, .assertions = &.{} },
        },
        .words = &edges,
        .ints = &.{ 0, -1, 1, -64, 64, std.math.minInt(i64), std.math.maxInt(i64) },
        .long = std.math.maxInt(u64),
        .strings = &.{ "", "text", "a long string that is stored once", "", "a long string that is stored once" },
        .optional = null,
    };
    var writer: Writer = .{ .allocator = arena };
    try writer.writeAny(Sample, sample);
    const bytes = writer.out.items;
    try testing.expectEqual(1, std.mem.count(u8, bytes, "stored once"));
    var reader: Reader = .{ .bytes = bytes };
    try testing.expectEqualDeep(sample, try reader.readAny(arena, Sample, 0));
    try testing.expectEqual(bytes.len, reader.pos);
}

test "prepared_cache rejects malformed varints, lengths, references and instructions" {
    const testing = std.testing;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const Read = struct {
        fn one(allocator: std.mem.Allocator, comptime T: type, bytes: []const u8) DecodeError!T {
            var reader: Reader = .{ .bytes = bytes };
            return reader.readAny(allocator, T, 0);
        }
    };
    const max_u64 = "\xff\xff\xff\xff\xff\xff\xff\xff\xff\x01";
    try testing.expectEqual(std.math.maxInt(u64), try Read.one(arena, u64, max_u64));
    // Cut short, padded, past 64 bits, and past the type.
    for ([_][]const u8{ "", "\x80", "\x80\x00", "\xff\xff\xff\xff\xff\xff\xff\xff\xff\x02", "\xff\xff\xff\xff\xff\xff\xff\xff\xff\xff\x01" }) |bytes| {
        try testing.expectError(error.Corrupt, Read.one(arena, u64, bytes));
    }
    try testing.expectError(error.Corrupt, Read.one(arena, u32, "\x80\x80\x80\x80\x10"));
    try testing.expectError(error.Corrupt, Read.one(arena, bool, "\x02"));
    try testing.expectError(error.Corrupt, Read.one(arena, ir.FuncKind, "\x05"));
    // More items than bytes left, before anything is allocated for them.
    try testing.expectError(error.Corrupt, Read.one(.failing, []const u32, "\x03\x01\x01"));
    try testing.expectError(error.Corrupt, Read.one(.failing, []const ir.Function, "\xff\xff\xff\x01" ++ @as([64]u8, @splat(0))));
    try testing.expectError(error.Corrupt, Read.one(arena, []const u8, "\x00\x05four"));
    // A reference to a string that has not appeared.
    try testing.expectError(error.Corrupt, Read.one(arena, []const []const u8, "\x02\x00\x01a\x02"));

    const padding: [InstHeader.window]u8 = @splat(0);
    const valid = [_]u8{ 1, 1, 0, 0 } ++ padding;
    try testing.expectEqual(1, (try Read.one(arena, []const ir.Inst, &valid)).len);
    try testing.expectError(error.Corrupt, Read.one(arena, []const ir.Inst, valid[0 .. valid.len - 1]));
    for ([_]InstHeader{
        .{ .op = op_count, .checkpoint = false, .a = .zero, .b = .zero, .c = .zero, .d = .zero, .span = .zero },
        .{ .op = 0, .checkpoint = false, .a = .zero, .b = .zero, .c = .zero, .d = .zero, .span = .zero, .unused = 1 },
    }) |header| {
        const bytes = [_]u8{1} ++ @as([3]u8, @bitCast(header)) ++ padding;
        try testing.expectError(error.Corrupt, Read.one(arena, []const ir.Inst, &bytes));
    }
}

test "prepared_cache keeps writing and reading to one budget" {
    const testing = std.testing;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const words = try arena.alloc(u32, 100_000);
    for (words, 0..) |*word, i| word.* = @truncate(i *% 0x9e3779b1);
    var writer: Writer = .{ .allocator = arena };
    try writer.writeAny([]const u32, words);
    var reader: Reader = .{ .bytes = writer.out.items };
    try testing.expectEqualSlices(u32, words, try reader.readAny(arena, []const u32, 0));
    try testing.expectEqual(writer.budget, reader.budget);

    // One long string many times is short on disk and refused by both sides.
    const long = try arena.alloc(u8, 1 << 20);
    @memset(long, 'x');
    const repeats: [200][]const u8 = @splat(long);
    writer = .{ .allocator = arena };
    try testing.expectError(error.TooLarge, writer.writeAny([]const []const u8, &repeats));
    writer = .{ .allocator = arena, .budget = .{ .left = std.math.maxInt(usize) } };
    try writer.writeAny([]const []const u8, &repeats);
    reader = .{ .bytes = writer.out.items };
    try testing.expectError(error.Corrupt, reader.readAny(arena, []const []const u8, 0));
}

test "prepared_cache survives changed and missing bytes under a valid checksum" {
    const testing = std.testing;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const text =
        \\pure twice(value: Int) -> Int { value * 2 }
        \\let names = ["a", "b"]
        \\for name in names { print $name }
        \\assert twice(21) == 42
        \\
    ;
    const loaded = try loader.alone(arena, "main.xsh", text);
    const program = (try zxsh.prepareLoaded(arena, loaded, .run)).program;
    const key: Key = .{
        .dir = "",
        .file_path = "",
        .exe_digest = @splat(0x11),
        .config_digest = @splat(0x22),
        .entry_text = text,
        .entry_text_digest = @splat(0x33),
        .entry_canonical = "/main.xsh",
    };
    const encoded = try encodeEntry(arena, key, .{
        .source = program.source,
        .program = program.ir,
        .notes = &.{.{ .severity = .warn, .code = "test.note", .message = "note", .span = .{ .start = 4, .end = 9 }, .label = "" }},
        .manifest = &.{.{ .path = "/lib/a.xsh", .canonical = "/real/a.xsh", .size = 300, .digest = @splat(0x44) }},
        .absent_paths = &.{"/lib/b.xsh"},
    });
    const payload_len = encoded.len - Hash.digest_length;
    var scratch: std.heap.ArenaAllocator = .init(testing.allocator);
    defer scratch.deinit();
    _ = try decodeAndValidate(scratch.allocator(), key, encoded, false);
    const damaged = try arena.dupe(u8, encoded);
    for (0..payload_len) |at| {
        for ([_]u8{ 0x01, 0x80, 0xff }) |flip| {
            damaged[at] ^= flip;
            defer damaged[at] ^= flip;
            Hash.hash(damaged[0..payload_len], damaged[payload_len..][0..Hash.digest_length], .{});
            _ = scratch.reset(.retain_capacity);
            // The change may leave another valid program; `verify` decides that.
            _ = decodeAndValidate(scratch.allocator(), key, damaged, false) catch |err| try testing.expectEqual(error.Corrupt, err);
        }
        const cut = try arena.dupe(u8, encoded[0 .. at + Hash.digest_length]);
        Hash.hash(cut[0..at], cut[at..][0..Hash.digest_length], .{});
        _ = scratch.reset(.retain_capacity);
        try testing.expectError(error.Corrupt, decodeAndValidate(scratch.allocator(), key, cut, false));
        arena.free(cut);
    }
}

test "prepared_cache takes source text from the inputs it checks" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    const testing = std.testing;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const cwd = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    // Two modules with one text, and files that lack their last line break.
    const module = "##! Module.\n## Marked once.\nexport pure marked() -> Int { 1 }";
    const text = "use first\nuse second\nassert first.marked() == second.marked()";
    try tmp.dir.createDirPath(testing.io, "lib");
    for ([_][]const u8{ "lib/first.xsh", "lib/second.xsh" }) |name| try tmp.dir.writeFile(testing.io, .{ .sub_path = name, .data = module });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "main.xsh", .data = text });
    const main_path = try std.fs.path.join(arena, &.{ cwd, "main.xsh" });
    const cache_dir = try std.fs.path.join(arena, &.{ cwd, "cache" });
    const key: Key = .{
        .dir = cache_dir,
        .file_path = try std.fs.path.join(arena, &.{ cache_dir, "entry.zxshprep" }),
        .exe_digest = @splat(0x11),
        .config_digest = @splat(0x22),
        .entry_text = text,
        .entry_text_digest = @splat(0x33),
        .entry_canonical = main_path,
    };
    const loaded = (try loader.load(arena, testing.io, cwd, main_path, text, try std.fs.path.join(arena, &.{ cwd, "lib" }))).loaded;
    const program = (try zxsh.prepareLoaded(arena, loaded, .run)).program;
    store(arena, key, loaded, program.source, program.ir, program.notes);

    const raw = try std.Io.Dir.cwd().readFileAlloc(testing.io, key.file_path, arena, .limited(max_entry_bytes));
    try testing.expect(std.mem.find(u8, raw, "Marked once") == null);
    try testing.expect(std.mem.find(u8, raw, "assert first") == null);
    try testing.expectEqualStrings(program.source.text, load(arena, key).?.source.text);

    // Text that no input holds stays in the entry.
    var entry = describe(arena, key, loaded, program.source, program.ir, program.notes).?;
    entry.manifest = &.{};
    const kept = try encodeEntry(arena, key, entry);
    try testing.expectEqual(2, std.mem.count(u8, kept, "Marked once"));
    try testing.expectEqualStrings(program.source.text, (try decodeAndValidate(arena, key, kept, false)).source.text);

    // Both texts come from one of the twins, but a change to either counts.
    // Without checking inputs, only a change to that one does.
    var unchecked: usize = 0;
    for ([_][]const u8{ "lib/first.xsh", "lib/second.xsh" }) |name| {
        try tmp.dir.writeFile(testing.io, .{ .sub_path = name, .data = module[0 .. module.len - 3] ++ "2 }" });
        try testing.expect(load(arena, key) == null);
        if (loadUnchecked(arena, key)) |hit| {
            unchecked += 1;
            try testing.expectEqualStrings(program.source.text, hit.source.text);
        }
        try tmp.dir.writeFile(testing.io, .{ .sub_path = name, .data = module });
        try testing.expect(load(arena, key) != null);
    }
    try testing.expectEqual(1, unchecked);

    // An input that is missing, too large, or named by more pieces than files need.
    var stored: Stored = .{ .manifest = &.{}, .absent_paths = &.{}, .path = "", .text = &.{.{ .input = 0 }}, .line_starts = &.{}, .files = &.{}, .notes = &.{}, .program = program.ir };
    var budget: Budget = .{};
    try testing.expectError(error.Corrupt, joinText(arena, key, stored, &budget, &.{}));
    stored.manifest = &.{.{ .path = "/", .canonical = "/", .size = std.math.maxInt(u64), .digest = @splat(0) }};
    var read = [_]bool{false};
    try testing.expectError(error.Corrupt, joinText(arena, key, stored, &budget, &read));
    stored.text = &.{ .{ .literal = "a" }, .{ .literal = "b" } };
    try testing.expectError(error.Corrupt, joinText(arena, key, stored, &budget, &read));

    // The writer counts text that the entry does not hold.
    entry.source.text = try arena.alloc(u8, max_entry_bytes + 1);
    @memset(@constCast(entry.source.text), ' ');
    entry.source.files = &.{.{ .path = "main.xsh", .start = 0, .end = max_entry_bytes + 1, .first_line = 0 }};
    var large_key = key;
    large_key.entry_text = entry.source.text;
    try testing.expectError(error.TooLarge, encodeEntry(arena, large_key, entry));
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
    try testing.expect(inputUnchanged(item, null));
    var copy: [3]u8 = undefined;
    try testing.expect(inputUnchanged(item, &copy));
    try testing.expectEqualStrings("abc", &copy);
    for ([_][]const u8{ "abd", "ab", "abcd" }) |other| {
        try tmp.dir.writeFile(testing.io, .{ .sub_path = "input", .data = other });
        try testing.expect(!inputUnchanged(item, null));
        try testing.expect(!inputUnchanged(item, &copy));
        // Had the size changed only after it was checked.
        const fd = std.c.open(path.ptr, .{ .ACCMODE = .RDONLY, .CLOEXEC = true });
        defer _ = std.c.close(fd);
        try testing.expectEqual(other.len == copy.len, readAndHash(fd, &copy) != null);
    }
    try tmp.dir.deleteFile(testing.io, "input");
    // With no writer, a blocking open of a FIFO would never return.
    try testing.expectEqual(@as(c_int, 0), mkfifo(path, 0o600));
    try testing.expect(!inputUnchanged(item, null));
    try tmp.dir.deleteFile(testing.io, "input");
    // Sparse, but hashing 1 TiB of it would not finish.
    const file = try tmp.dir.createFile(testing.io, "input", .{});
    defer file.close(testing.io);
    try file.setLength(testing.io, 1 << 40);
    try testing.expect(!inputUnchanged(item, null));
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

test "prepared_cache preserves text pattern plans and rejects valid-checksum malformed plans" {
    const testing = std.testing;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const text = "let subject = \"key=42\"\nif let f\"{name}={amount:d}\" = subject { assert amount == 42; assert name == \"key\" }\nassert subject is f\"{_}={_:d}\"\n";
    const loaded = try loader.alone(arena, "main.xsh", text);
    const program = (try zxsh.prepareLoaded(arena, loaded, .run)).program;
    const key: Key = .{
        .dir = "",
        .file_path = "",
        .exe_digest = @splat(0x11),
        .config_digest = @splat(0x22),
        .entry_text = text,
        .entry_text_digest = @splat(0x33),
        .entry_canonical = "/main.xsh",
    };
    var entry: CachedEntry = .{ .source = program.source, .program = program.ir, .notes = program.notes, .manifest = &.{}, .absent_paths = &.{} };
    const encoded = try encodeEntry(arena, key, entry);
    const hit = try decodeAndValidate(arena, key, encoded, false);
    try testing.expectEqualDeep(program.ir, hit.program);
    const stale = try arena.dupe(u8, encoded);
    stale[magic.len] = format_version - 1;
    const payload_len = stale.len - Hash.digest_length;
    Hash.hash(stale[0..payload_len], stale[payload_len..][0..Hash.digest_length], .{});
    try testing.expectError(error.Corrupt, decodeAndValidate(arena, key, stale, false));
    const extra = try arena.dupe(u32, program.ir.extra);
    const offset = for (program.ir.code) |inst| {
        if (inst.op == .text_pattern_capture) break inst.c;
    } else return error.TestUnexpectedResult;
    extra[offset] = ir.none;
    entry.program.extra = extra;
    const malformed = try encodeEntry(arena, key, entry);
    try testing.expectError(error.Corrupt, decodeAndValidate(arena, key, malformed, false));
}

test "nominal module provenance cache only admits an exact fresh module graph" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    const testing = std.testing;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const cwd = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const path = try std.fs.path.join(arena, &.{ cwd, "plugin.xsh" });
    const cache_dir = try std.fs.path.joinZ(arena, &.{ cwd, "cache" });
    // Two independently resolved files with exactly the same bytes.
    const family = "##! Family.\n## Error.\nexport error E = A\n";
    const text = "##! Plugin.\nuse one\nuse two\n## Fails with the first family.\nexport pure f() -> Result[Int, one.E] { Err(one.E.A(\"x\")) }\n";
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "one.xsh", .data = family });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "two.xsh", .data = family });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "plugin.xsh", .data = text });
    var env: std.process.Environ.Map = .init(arena);
    try env.put("XSH_PREPARED_CACHE", cache_dir);
    const saved_digest = cached_exe_digest;
    cached_exe_digest = @splat(0x11);
    defer cached_exe_digest = saved_digest;

    const Count = struct {
        var calls: usize = 0;
        fn compile(memory: std.mem.Allocator, loaded: loader.Loaded, arguments: ir.ScriptArguments) error{ OutOfMemory, SourceTooLarge, VerificationFailed }!zxsh.eval.ModulePreparation {
            calls += 1;
            return zxsh.prepareModule(memory, loaded, arguments);
        }
    };
    Count.calls = 0;
    const loaded = (try loader.load(arena, testing.io, cwd, path, text, null)).loaded;
    const key = buildModuleKey(arena, testing.io, &env, cwd, null, loaded, .text, loader.fingerprint(loaded)) orelse return error.TestUnexpectedResult;
    const cold = try prepareModuleCached(arena, testing.io, &env, cwd, null, loaded, .text, loader.fingerprint(loaded), Count.compile);
    try testing.expect(cold == .program);
    try testing.expectEqual(@as(usize, 1), Count.calls);
    const fresh = (try loader.load(arena, testing.io, cwd, path, text, null)).loaded;
    const warm = try prepareModuleCached(arena, testing.io, &env, cwd, null, fresh, .text, loader.fingerprint(fresh), Count.compile);
    try testing.expect(warm == .program);
    try testing.expectEqual(@as(usize, 1), Count.calls);
    try testing.expectEqualDeep(cold.program.ir, warm.program.ir);
    const hit = loadModule(arena, key, fresh, .text) orelse return error.TestUnexpectedResult;
    try testing.expect(hit.program.requiresModuleOrigins());
    try testing.expect(fresh.originsMatch(hit.program.module_origins));
    try testing.expectEqual(@as(usize, 3), hit.program.module_origins.len);
    const export_family = hit.program.comparisonExport(hit.program.exports[0]) orelse return error.TestUnexpectedResult;
    try testing.expectEqual(@as(?u32, 1), export_family.module);
    try testing.expect(std.mem.endsWith(u8, hit.program.module_origins[1].path, "/one.xsh"));
    try testing.expect(std.mem.endsWith(u8, hit.program.module_origins[2].path, "/two.xsh"));
    try testing.expectEqualStrings(fresh.files[1].text, fresh.files[2].text);

    // Even a valid private, checksum-correct encoded image cannot be
    // admitted by the ordinary or unchecked CLI-selector routes.
    const raw = try encodeEntry(arena, key, hit);
    try testing.expectError(error.Corrupt, decodeAndValidate(arena, key, raw, true));
    try testing.expectError(error.Corrupt, decodeAndValidate(arena, key, raw, false));
    try testing.expect(load(arena, key) == null);
    try testing.expect(loadUnchecked(arena, key) == null);
    try testing.expectError(error.Corrupt, decodeAndValidateGraph(arena, key, raw, false, fresh));
    var kind_reader: Reader = .{ .bytes = "\x05" };
    try testing.expectError(error.Corrupt, kind_reader.readAny(arena, loader.OriginKind, 0));
    const stale = try arena.dupe(u8, raw);
    stale[magic.len] = format_version - 1;
    Hash.hash(stale[0 .. stale.len - Hash.digest_length], stale[stale.len - Hash.digest_length ..][0..Hash.digest_length], .{});
    try testing.expectError(error.Corrupt, decodeAndValidateGraph(arena, key, stale, true, fresh));

    for (0..9) |which| {
        var bad = hit;
        const origins = try arena.dupe(ir.ModuleOrigin, hit.program.module_origins);
        bad.program.module_origins = switch (which) {
            0 => &.{},
            1 => origins[0..2],
            2 => extra: {
                const more = try arena.alloc(ir.ModuleOrigin, origins.len + 1);
                @memcpy(more[0..origins.len], origins);
                more[origins.len] = .{ .kind = .realpath_observed, .path = "/unrelated.xsh" };
                break :extra more;
            },
            3 => swap: {
                std.mem.swap(ir.ModuleOrigin, &origins[1], &origins[2]);
                // Coherent path set and identical bytes are insufficient.
                var swapped = hit.program;
                swapped.module_origins = origins;
                try testing.expectEqual(verify.Result.ok, try verify.verify(arena, swapped));
                break :swap origins;
            },
            4 => duplicate: {
                origins[2] = origins[1];
                break :duplicate origins;
            },
            5 => wrong_kind: {
                origins[1].kind = .lexical_fallback;
                break :wrong_kind origins;
            },
            6 => wrong_path: {
                origins[1].path = "/unrelated.xsh";
                break :wrong_path origins;
            },
            7 => relative: {
                origins[1].path = "one.xsh";
                break :relative origins;
            },
            else => nul: {
                origins[1].path = "/one\x00.xsh";
                break :nul origins;
            },
        };
        // Encoding recomputes the payload checksum; these are well-checksummed
        // but unauthenticated/invalid provenance, not random corruption.
        const encoded = try encodeEntry(arena, key, bad);
        try testing.expectError(error.Corrupt, decodeAndValidateGraph(arena, key, encoded, true, fresh));
        writeFileAtomic(arena, key.file_path, encoded);
        try testing.expect(loadModule(arena, key, fresh, .text) == null);
    }
    const repaired = try prepareModuleCached(arena, testing.io, &env, cwd, null, fresh, .text, loader.fingerprint(fresh), Count.compile);
    try testing.expect(repaired == .program);
    try testing.expectEqual(@as(usize, 2), Count.calls);
    try testing.expect(loadModule(arena, key, fresh, .text) != null);
}

test "comparison-only ordinary preparation remains cold and cannot create CLI cache parts" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    const testing = std.testing;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const cwd = try std.process.currentPathAlloc(testing.io, arena);
    const path = try std.fs.path.join(arena, &.{ root, "loader.xsh" });
    const cache_dir = try std.fs.path.joinZ(arena, &.{ root, "cache" });
    var env: std.process.Environ.Map = .init(arena);
    try env.put("XSH_PREPARED_CACHE", cache_dir);
    const saved_digest = cached_exe_digest;
    cached_exe_digest = @splat(0x11);
    defer cached_exe_digest = saved_digest;
    const saved_profile = prep_profile.current;
    defer prep_profile.current = saved_profile;
    const text =
        \\error E = A
        \\type P = module { export pure f() -> Result[Int, E] }
        \\cli main one(path: Path) [fs, io, error] {
        \\  match module.load(path)?.require(P) {
        \\    Ok(_) => print "required"
        \\    Err(failure) => print $failure.message
        \\  }
        \\}
        \\cli main two() { print 2 }
        \\
    ;
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "loader.xsh", .data = text });
    const key = buildKey(arena, testing.io, &env, path, text) orelse return error.TestUnexpectedResult;
    for (0..2) |attempt| {
        const before_stat = if (attempt == 0) null else try std.Io.Dir.cwd().statFile(testing.io, key.file_path, .{});
        prep_profile.current = .{ .active = true };
        const prepared = try zxsh.prepareScript(arena, testing.io, &env, path, text, .run);
        try testing.expect(prepared == .prepared and prepared.prepared == .program);
        const program = prepared.prepared.program.ir;
        try testing.expect(program.cli != null and program.requiresModuleOrigins());
        try testing.expectEqualStrings("miss", prep_profile.current.cache_status);
        try testing.expect((try @import("command_program.zig").command(arena, program, 0)) == null);
        try testing.expect((try @import("command_program.zig").interface(arena, program)) == null);
        // No ordinary image was written on first cold preparation, and
        // an existing refused image is not replaced on the second.
        if (before_stat) |stat| {
            const after = try std.Io.Dir.cwd().statFile(testing.io, key.file_path, .{});
            try testing.expectEqual(stat.inode, after.inode);
            try testing.expectEqual(stat.mtime, after.mtime);
        } else try testing.expectError(error.FileNotFound, std.Io.Dir.cwd().statFile(testing.io, key.file_path, .{}));
        // Simulate a real independently generated map with correct checksum,
        // but no independent graph on ordinary/selector read.
        try testing.expect(load(arena, key) == null);
        const loaded = (try loader.load(arena, testing.io, cwd, path, text, null)).loaded;
        const entry = describe(arena, key, loaded, prepared.prepared.program.source, program, prepared.prepared.program.notes) orelse return error.TestUnexpectedResult;
        write(arena, key, entry);
        const interface_key = try key.part(arena, "interface");
        const command_key = try key.part(arena, "command-0");
        write(arena, interface_key, entry);
        write(arena, command_key, entry);
        try testing.expect(load(arena, key) == null);
        try testing.expect(loadUnchecked(arena, interface_key) == null);
        try testing.expect(load(arena, command_key) == null);
    }

    // Unrelated CLI or ordinary data programs still take the actual warm
    // cache route, not a generic cold-preparation workaround.
    const ordinary = "cli main one() { print 1 }\ncli main two() { print 2 }\n";
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "loader.xsh", .data = ordinary });
    for (0..2) |i| {
        prep_profile.current = .{ .active = true };
        const prepared = try zxsh.prepareScript(arena, testing.io, &env, path, ordinary, .run);
        try testing.expect(prepared == .prepared and prepared.prepared == .program);
        const program = prepared.prepared.program.ir;
        try testing.expect(!program.requiresModuleOrigins() and program.module_origins.len == 0);
        try testing.expectEqualStrings(if (i == 0) "miss" else "hit", prep_profile.current.cache_status);
        try testing.expect((try @import("command_program.zig").command(arena, program, 0)) != null);
        try testing.expect((try @import("command_program.zig").interface(arena, program)) != null);
    }
}
