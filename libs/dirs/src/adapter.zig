//! Adapter from known-folders to the naming and environment rules of Rust's
//! `directories` 6.0.0, as used by XSH at 88c37ad.
const std = @import("std");
const builtin = @import("builtin");
const known_folders = @import("known-folders");

comptime {
    if (!builtin.os.tag.isDarwin() and builtin.os.tag != .linux)
        @compileError("dirs adapter supports macOS and Linux only");
}

pub const Options = struct {
    /// Used when HOME is unset or empty. Rust's dirs-sys resolves the passwd
    /// entry with getpwuid_r; this package takes the caller's value so it does
    /// not need a libc link. Pass null to report an unavailable home.
    /// Borrowed for the duration of the call.
    home_fallback: ?[]const u8 = null,
};

pub const UserDir = enum {
    home,
    audio,
    desktop,
    documents,
    downloads,
    fonts,
    pictures,
    public,
    templates,
    videos,
};

pub const ProjectDir = enum {
    cache,
    config,
    config_local,
    data,
    data_local,
    runtime,
    state,
};

const xdg_names = [_][]const u8{
    "XDG_CACHE_HOME",
    "XDG_CONFIG_HOME",
    "XDG_CONFIG_DIRS",
    "XDG_DATA_HOME",
    "XDG_STATE_HOME",
    "XDG_RUNTIME_DIR",
    "XDG_DESKTOP_DIR",
    "XDG_DOWNLOAD_DIR",
    "XDG_DOCUMENTS_DIR",
    "XDG_MUSIC_DIR",
    "XDG_PICTURES_DIR",
    "XDG_PUBLICSHARE_DIR",
    "XDG_TEMPLATES_DIR",
    "XDG_VIDEOS_DIR",
};

fn isAbsolute(value: []const u8) bool {
    return value.len != 0 and value[0] == '/';
}

fn home(environ: *const std.process.Environ.Map, options: Options) ?[]const u8 {
    if (environ.get("HOME")) |value| {
        if (value.len != 0) return value;
    }
    if (options.home_fallback) |value| {
        if (value.len != 0) return value;
    }
    return null;
}

fn filteredEnviron(
    alloc: std.mem.Allocator,
    environ: *const std.process.Environ.Map,
    options: Options,
) !?std.process.Environ.Map {
    const base = home(environ, options) orelse return null;
    var filtered = std.process.Environ.Map.init(alloc);
    errdefer filtered.deinit();
    try filtered.put("HOME", base);
    for (xdg_names) |name| {
        if (environ.get(name)) |value| {
            if (isAbsolute(value)) try filtered.put(name, value);
        }
    }
    return filtered;
}

fn join(alloc: std.mem.Allocator, parts: []const []const u8) ![]u8 {
    return std.Io.Dir.path.join(alloc, parts);
}

/// Resolves a user directory. Returns an owned slice from `alloc` or null
/// when the host has no such directory; free a non-null result.
pub fn userPath(
    alloc: std.mem.Allocator,
    io: std.Io,
    environ: *const std.process.Environ.Map,
    dir: UserDir,
    options: Options,
) !?[]const u8 {
    const base_home = home(environ, options) orelse return null;
    if (dir == .templates) return templatesPath(alloc, io, environ, base_home);

    const folder: known_folders.KnownFolder = switch (dir) {
        .home => .home,
        .audio => .music,
        .desktop => .desktop,
        .documents => .documents,
        .downloads => .downloads,
        .fonts => .fonts,
        .pictures => .pictures,
        .public => .public,
        .videos => .videos,
        .templates => unreachable,
    };
    var filtered = (try filteredEnviron(alloc, environ, options)) orelse return null;
    defer filtered.deinit();
    const resolved = try known_folders.getPath(io, alloc, &filtered, folder);
    return resolved;
}

/// Resolves an application directory with Rust `directories` naming. Returns
/// an owned slice from `alloc` or null; free a non-null result. The caller
/// creates the directory if it needs to exist.
pub fn projectPath(
    alloc: std.mem.Allocator,
    io: std.Io,
    environ: *const std.process.Environ.Map,
    qualifier: []const u8,
    organization: []const u8,
    application: []const u8,
    dir: ProjectDir,
    options: Options,
) !?[]const u8 {
    if (builtin.os.tag.isDarwin() and (dir == .runtime or dir == .state)) return null;

    const folder: known_folders.KnownFolder = switch (dir) {
        .cache => .cache,
        .config, .config_local => .local_configuration,
        .data, .data_local => .data,
        .runtime => .runtime,
        .state => .logs,
    };
    var filtered = (try filteredEnviron(alloc, environ, options)) orelse return null;
    defer filtered.deinit();
    const base = (try known_folders.getPath(io, alloc, &filtered, folder)) orelse return null;
    defer alloc.free(base);

    const segment = try projectSegment(alloc, qualifier, organization, application);
    defer alloc.free(segment);
    if (segment.len == 0) {
        const copy = try alloc.dupe(u8, base);
        return copy;
    }
    const joined = try join(alloc, &.{ base, segment });
    return joined;
}

fn projectSegment(
    alloc: std.mem.Allocator,
    qualifier: []const u8,
    organization: []const u8,
    application: []const u8,
) ![]u8 {
    if (builtin.os.tag.isDarwin()) {
        const org = try replaceSpaces(alloc, organization);
        defer alloc.free(org);
        const app = try replaceSpaces(alloc, application);
        defer alloc.free(app);
        var parts: std.ArrayList([]const u8) = .empty;
        defer parts.deinit(alloc);
        for ([_][]const u8{ qualifier, org, app }) |part| {
            if (part.len != 0) try parts.append(alloc, part);
        }
        return std.mem.join(alloc, ".", parts.items);
    }

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(alloc);
    var words = std.mem.tokenizeAny(u8, application, " \t\n\r\x0b\x0c");
    while (words.next()) |word| {
        for (word) |byte| try out.append(alloc, std.ascii.toLower(byte));
    }
    return out.toOwnedSlice(alloc);
}

fn replaceSpaces(alloc: std.mem.Allocator, text: []const u8) ![]u8 {
    const out = try alloc.dupe(u8, text);
    for (out) |*byte| {
        if (byte.* == ' ') byte.* = '-';
    }
    return out;
}

fn templatesPath(
    alloc: std.mem.Allocator,
    io: std.Io,
    environ: *const std.process.Environ.Map,
    base_home: []const u8,
) !?[]const u8 {
    if (builtin.os.tag.isDarwin()) return null;

    const config_home = if (environ.get("XDG_CONFIG_HOME")) |value|
        if (isAbsolute(value)) value else try join(alloc, &.{ base_home, ".config" })
    else
        try join(alloc, &.{ base_home, ".config" });
    defer if (environ.get("XDG_CONFIG_HOME")) |value| {
        if (!isAbsolute(value)) alloc.free(config_home);
    } else alloc.free(config_home);

    const file_path = try join(alloc, &.{ config_home, "user-dirs.dirs" });
    defer alloc.free(file_path);
    const data = std.Io.Dir.cwd().readFileAllocOptions(
        io,
        file_path,
        alloc,
        .limited(1024 * 1024),
        .@"1",
        0,
    ) catch return null;
    defer alloc.free(data);

    const resolved = try parseUserDir(alloc, data, "XDG_TEMPLATES_DIR", base_home);
    return resolved;
}

fn trimBlank(bytes: []const u8) []const u8 {
    var start: usize = 0;
    while (start < bytes.len and (bytes[start] == ' ' or bytes[start] == '\t')) start += 1;
    var end = bytes.len;
    while (end > start and (bytes[end - 1] == ' ' or bytes[end - 1] == '\t')) end -= 1;
    return bytes[start..end];
}

fn unescape(alloc: std.mem.Allocator, bytes: []const u8) ![]u8 {
    const out = try alloc.alloc(u8, bytes.len);
    errdefer alloc.free(out);
    var count: usize = 0;
    var i: usize = 0;
    while (i < bytes.len) : (i += 1) {
        if (bytes[i] == '\\' and i + 1 < bytes.len) i += 1;
        out[count] = bytes[i];
        count += 1;
    }
    return alloc.realloc(out, count);
}

fn parseUserDir(
    alloc: std.mem.Allocator,
    data: []const u8,
    key_wanted: []const u8,
    base_home: []const u8,
) !?[]const u8 {
    var result: ?[]const u8 = null;
    errdefer if (result) |value| alloc.free(value);

    var lines = std.mem.splitScalar(u8, data, '\n');
    while (lines.next()) |line| {
        const equals = std.mem.findScalar(u8, line, '=') orelse continue;
        const key = trimBlank(line[0..equals]);
        if (!std.mem.startsWith(u8, key, "XDG_") or !std.mem.endsWith(u8, key, "_DIR")) continue;
        if (!std.mem.eql(u8, key, key_wanted)) continue;

        const quoted = trimBlank(line[equals + 1 ..]);
        if (quoted.len < 2 or quoted[0] != '"' or quoted[quoted.len - 1] != '"') continue;
        const value = quoted[1 .. quoted.len - 1];

        const relative = if (std.mem.eql(u8, value, "$HOME/")) {
            continue;
        } else if (std.mem.startsWith(u8, value, "$HOME/")) blk: {
            break :blk value["$HOME/".len..];
        } else if (value.len != 0 and value[0] == '/') {
            const decoded = try unescape(alloc, value);
            if (result) |old| alloc.free(old);
            result = decoded;
            continue;
        } else continue;

        const decoded = try unescape(alloc, relative);
        defer alloc.free(decoded);
        const combined = try join(alloc, &.{ base_home, decoded });
        if (result) |old| alloc.free(old);
        result = combined;
    }
    return result;
}

test "empty and relative XDG values fall back to defaults" {
    const alloc = std.testing.allocator;

    var environ = std.process.Environ.Map.init(alloc);
    defer environ.deinit();
    try environ.put("HOME", "/probe/home");
    try environ.put("XDG_CACHE_HOME", "relative/cache");

    const cache = (try projectPath(alloc, std.testing.io, &environ, "dev", "Org", "App", .cache, .{})).?;
    defer alloc.free(cache);
    if (builtin.os.tag.isDarwin()) {
        try std.testing.expectEqualStrings("/probe/home/Library/Caches/dev.Org.App", cache);
    } else {
        try std.testing.expectEqualStrings("/probe/home/.cache/app", cache);
    }

    try environ.put("XDG_CACHE_HOME", "");
    const empty = (try projectPath(alloc, std.testing.io, &environ, "dev", "Org", "App", .cache, .{})).?;
    defer alloc.free(empty);
    try std.testing.expectEqualStrings(cache, empty);

    try environ.put("XDG_CACHE_HOME", "/absolute/cache");
    const absolute = (try projectPath(alloc, std.testing.io, &environ, "dev", "Org", "App", .cache, .{})).?;
    defer alloc.free(absolute);
    if (builtin.os.tag.isDarwin()) {
        try std.testing.expectEqualStrings(cache, absolute);
    } else {
        try std.testing.expectEqualStrings("/absolute/cache/app", absolute);
    }
}

test "runtime and state availability follows the host" {
    const alloc = std.testing.allocator;

    var environ = std.process.Environ.Map.init(alloc);
    defer environ.deinit();
    try environ.put("HOME", "/probe/home");
    try environ.put("XDG_RUNTIME_DIR", "relative/runtime");

    const runtime = try projectPath(alloc, std.testing.io, &environ, "", "", "App", .runtime, .{});
    defer if (runtime) |value| alloc.free(value);
    const state = try projectPath(alloc, std.testing.io, &environ, "", "", "App", .state, .{});
    defer if (state) |value| alloc.free(value);
    if (builtin.os.tag.isDarwin()) {
        try std.testing.expect(runtime == null);
        try std.testing.expect(state == null);
    } else {
        try std.testing.expect(runtime == null);
        try std.testing.expectEqualStrings("/probe/home/.local/state/app", state.?);
    }
}

test "templates are absent on macOS and read from user-dirs.dirs on Linux" {
    const alloc = std.testing.allocator;

    var environ = std.process.Environ.Map.init(alloc);
    defer environ.deinit();
    try environ.put("HOME", "/probe/home");
    try environ.put("XDG_TEMPLATES_DIR", "relative/templates");

    const templates = try userPath(alloc, std.testing.io, &environ, .templates, .{});
    defer if (templates) |value| alloc.free(value);
    if (builtin.os.tag.isDarwin()) {
        try std.testing.expect(templates == null);
        return;
    }

    try std.testing.expect(templates == null);
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(std.testing.io, "config");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "config/user-dirs.dirs", .data = "XDG_TEMPLATES_DIR=\"$HOME/Templates From File\"\n" });
    const cwd_path = try std.Io.Dir.path.join(alloc, &.{ ".zig-cache", "tmp", &tmp.sub_path, "config" });
    defer alloc.free(cwd_path);
    const abs = try std.Io.Dir.cwd().realPathFileAlloc(std.testing.io, cwd_path, alloc);
    defer alloc.free(abs);
    try environ.put("XDG_CONFIG_HOME", abs);
    const from_file = (try userPath(alloc, std.testing.io, &environ, .templates, .{})).?;
    defer alloc.free(from_file);
    try std.testing.expectEqualStrings("/probe/home/Templates From File", from_file);
}

test "an escaped user directory can be freed, and lookups free what they took when memory runs out" {
    if (builtin.os.tag.isDarwin()) return;
    const alloc = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "user-dirs.dirs",
        .data = "XDG_TEMPLATES_DIR=\"$HOME/first\"\nXDG_TEMPLATES_DIR=\"/a\\ b\"\nXDG_MUSIC_DIR=\"/a\"\nXDG_MUSIC_DIR=\"$HOME/c\\ d\"\n",
    });
    const relative = try std.Io.Dir.path.join(alloc, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer alloc.free(relative);
    const config = try std.Io.Dir.cwd().realPathFileAlloc(std.testing.io, relative, alloc);
    defer alloc.free(config);
    var environ = std.process.Environ.Map.init(alloc);
    defer environ.deinit();
    try environ.put("HOME", "/probe/home");
    try environ.put("XDG_CONFIG_HOME", config);

    const templates = (try userPath(alloc, std.testing.io, &environ, .templates, .{})).?;
    defer alloc.free(templates);
    try std.testing.expectEqualStrings("/a b", templates);
    try std.testing.checkAllAllocationFailures(alloc, struct {
        fn run(gpa: std.mem.Allocator, map: *const std.process.Environ.Map) !void {
            const music = (try userPath(gpa, std.testing.io, map, .audio, .{})).?;
            defer gpa.free(music);
            try std.testing.expectEqualStrings("/probe/home/c d", music);
            const state = (try projectPath(gpa, std.testing.io, map, "", "", "An App", .config, .{})).?;
            gpa.free(state);
        }
    }.run, .{&environ});
    try std.testing.checkAllAllocationFailures(alloc, struct {
        fn run(gpa: std.mem.Allocator) !void {
            const path = (try parseUserDir(gpa, "XDG_A_DIR=\"/x\\ y\"\nXDG_A_DIR=\"$HOME/z\\ \"\n", "XDG_A_DIR", "/home")).?;
            gpa.free(path);
        }
    }.run, .{});
}

test "unset and empty HOME use the caller's fallback" {
    const alloc = std.testing.allocator;

    var environ = std.process.Environ.Map.init(alloc);
    defer environ.deinit();
    try environ.put("HOME", "");

    const options: Options = .{ .home_fallback = "/fallback/home" };
    const resolved = (try userPath(alloc, std.testing.io, &environ, .home, options)).?;
    defer alloc.free(resolved);
    try std.testing.expectEqualStrings("/fallback/home", resolved);
    try std.testing.expect((try userPath(alloc, std.testing.io, &environ, .home, .{})) == null);
}
