//! The per-user directories behind `fs.user_root` and `fs.project_root`.
//! XSH takes them from the `directories` crate, so these are its rules: the
//! XDG base directories and `user-dirs.dirs` on Linux, and fixed names below
//! the home directory on macOS.

const std = @import("std");
const builtin = @import("builtin");
const unicode_text = @import("text");

const darwin = builtin.os.tag == .macos;

pub const UserKind = enum { home, audio, desktop, documents, downloads, fonts, pictures, public, templates, videos };
pub const ProjectKind = enum { cache, config, data, data_local, runtime, state };

pub const Env = struct {
    home: []const u8,
    map: *const std.process.Environ.Map,

    /// An XDG variable counts only when it holds an absolute path.
    fn base(env: Env, arena: std.mem.Allocator, name: []const u8, fallback: []const u8) error{OutOfMemory}![]const u8 {
        return env.absolute(name) orelse join(arena, env.home, fallback);
    }

    fn absolute(env: Env, name: []const u8) ?[]const u8 {
        const value = env.map.get(name) orelse return null;
        return if (std.mem.startsWith(u8, value, "/")) value else null;
    }
};

/// Rust's `Path::join`: an absolute tail replaces the head, and an empty one
/// leaves a trailing separator.
fn join(arena: std.mem.Allocator, head: []const u8, tail: []const u8) error{OutOfMemory}![]const u8 {
    if (std.mem.startsWith(u8, tail, "/")) return tail;
    const separator = if (std.mem.endsWith(u8, head, "/")) "" else "/";
    return std.mem.concat(arena, u8, &.{ head, separator, tail });
}

pub fn projectPath(arena: std.mem.Allocator, env: Env, kind: ProjectKind, qualifier: []const u8, organization: []const u8, application: []const u8) error{OutOfMemory}!?[]const u8 {
    if (darwin) {
        const folder = switch (kind) {
            .cache => "Library/Caches",
            .config, .data, .data_local => "Library/Application Support",
            .runtime, .state => return null,
        };
        const path = try join(arena, try join(arena, env.home, folder), try bundleId(arena, qualifier, organization, application));
        return path;
    }
    const parent = switch (kind) {
        .cache => try env.base(arena, "XDG_CACHE_HOME", ".cache"),
        .config => try env.base(arena, "XDG_CONFIG_HOME", ".config"),
        .data, .data_local => try env.base(arena, "XDG_DATA_HOME", ".local/share"),
        .runtime => env.absolute("XDG_RUNTIME_DIR") orelse return null,
        .state => try env.base(arena, "XDG_STATE_HOME", ".local/state"),
    };
    const path = try join(arena, parent, try projectName(arena, application));
    return path;
}

fn bundleId(arena: std.mem.Allocator, qualifier: []const u8, organization: []const u8, application: []const u8) error{OutOfMemory}![]const u8 {
    var id: std.ArrayList(u8) = .empty;
    for ([_][]const u8{ qualifier, organization, application }, 0..) |part, index| {
        if (part.len == 0) continue;
        if (id.items.len != 0) try id.append(arena, '.');
        const start = id.items.len;
        try id.appendSlice(arena, part);
        if (index != 0) std.mem.replaceScalar(u8, id.items[start..], ' ', '-');
    }
    return id.items;
}

/// The application name in lower case with its white space removed.
fn projectName(arena: std.mem.Allocator, application: []const u8) error{OutOfMemory}![]const u8 {
    var joined: std.ArrayList(u8) = .empty;
    var iterator: std.unicode.Utf8Iterator = .{ .bytes = application, .i = 0 };
    var start: usize = 0;
    while (iterator.nextCodepoint()) |cp| {
        const slice = application[start..iterator.i];
        start = iterator.i;
        if (!isWhitespace(cp)) try joined.appendSlice(arena, slice);
    }
    return unicode_text.xsh.lower(arena, joined.items, .{}) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => unreachable,
    };
}

/// Unicode's White_Space property.
fn isWhitespace(point: u21) bool {
    return switch (point) {
        0x09...0x0d, ' ', 0x85, 0xa0, 0x1680, 0x2000...0x200a, 0x2028, 0x2029, 0x202f, 0x205f, 0x3000 => true,
        else => false,
    };
}

pub fn userPath(arena: std.mem.Allocator, io: std.Io, env: Env, kind: UserKind) error{ OutOfMemory, Canceled }!?[]const u8 {
    if (kind == .home) return env.home;
    if (darwin) {
        const path = try join(arena, env.home, switch (kind) {
            .home => unreachable,
            .audio => "Music",
            .desktop => "Desktop",
            .documents => "Documents",
            .downloads => "Downloads",
            .fonts => "Library/Fonts",
            .pictures => "Pictures",
            .public => "Public",
            .templates => return null,
            .videos => "Movies",
        });
        return path;
    }
    const name = switch (kind) {
        .home => unreachable,
        .fonts => return try join(arena, try env.base(arena, "XDG_DATA_HOME", ".local/share"), "fonts"),
        .audio => "MUSIC",
        .desktop => "DESKTOP",
        .documents => "DOCUMENTS",
        .downloads => "DOWNLOAD",
        .pictures => "PICTURES",
        .public => "PUBLICSHARE",
        .templates => "TEMPLATES",
        .videos => "VIDEOS",
    };
    const file = try join(arena, try env.base(arena, "XDG_CONFIG_HOME", ".config"), "user-dirs.dirs");
    const text = std.Io.Dir.cwd().readFileAlloc(io, file, arena, .limited(1 << 20)) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Canceled => return error.Canceled,
        else => return null,
    };
    return parseUserDir(arena, env.home, text, name);
}

/// The last `XDG_NAME_DIR="..."` entry that names an absolute path or a path
/// below `$HOME`. Pointing a directory at `$HOME/` itself disables that line.
fn parseUserDir(arena: std.mem.Allocator, home: []const u8, text: []const u8, name: []const u8) error{OutOfMemory}!?[]const u8 {
    var found: ?[]const u8 = null;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        const equals = std.mem.findScalar(u8, line, '=') orelse continue;
        const key = std.mem.trim(u8, line[0..equals], " \t");
        if (!std.mem.startsWith(u8, key, "XDG_") or !std.mem.endsWith(u8, key, "_DIR") or key.len < 8) continue;
        if (!std.mem.eql(u8, key[4 .. key.len - 4], name)) continue;
        const quoted = std.mem.trim(u8, line[equals + 1 ..], " \t");
        if (quoted.len < 2 or quoted[0] != '"' or quoted[quoted.len - 1] != '"') continue;
        const value = quoted[1 .. quoted.len - 1];
        const relative = std.mem.startsWith(u8, value, "$HOME/");
        if (std.mem.eql(u8, value, "$HOME/") or !(relative or std.mem.startsWith(u8, value, "/"))) continue;
        const path = try unescape(arena, if (relative) value["$HOME/".len..] else value);
        found = if (relative) try join(arena, home, path) else path;
    }
    return found;
}

fn unescape(arena: std.mem.Allocator, text: []const u8) error{OutOfMemory}![]const u8 {
    var plain: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < text.len) : (i += 1) {
        if (text[i] == '\\') i += 1;
        if (i < text.len) try plain.append(arena, text[i]);
    }
    return plain.items;
}

test "user directory entries follow the XDG file" {
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const text =
        \\# written by xdg-user-dirs-update
        \\XDG_MUSIC_DIR="$HOME/Old"
        \\ XDG_MUSIC_DIR = "$HOME/My \"best\" music"
        \\XDG_DESKTOP_DIR="$HOME/"
        \\XDG_VIDEOS_DIR="/srv/video"
        \\XDG_TEMPLATES_DIR="templates"
        \\XDG_PICTURES_DIR=$HOME/Pictures
        \\XDG_DIR="/short"
        \\XDG_DOWNLOAD_DIR="
    ;
    try std.testing.expectEqualStrings("/home/a/My \"best\" music", (try parseUserDir(arena, "/home/a", text, "MUSIC")).?);
    try std.testing.expectEqualStrings("/srv/video", (try parseUserDir(arena, "/home/a", text, "VIDEOS")).?);
    for ([_][]const u8{ "DESKTOP", "TEMPLATES", "PICTURES", "DOWNLOAD", "DOCUMENTS" }) |name|
        try std.testing.expectEqual(null, try parseUserDir(arena, "/home/a", text, name));
}

test "project directories use the application name and absolute XDG variables" {
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    try std.testing.expectEqualStrings("myäpp", try projectName(arena, " My \u{a0}ÄPP\t"));
    try std.testing.expectEqualStrings("dev.Laputa-Systems.My-App", try bundleId(arena, "dev", "Laputa Systems", "My App"));
    try std.testing.expectEqualStrings("App", try bundleId(arena, "", "", "App"));
    if (darwin) return;
    var map: std.process.Environ.Map = .init(arena);
    try map.put("XDG_CACHE_HOME", "/var/cache/a");
    try map.put("XDG_DATA_HOME", "relative");
    const env: Env = .{ .home = "/home/a", .map = &map };
    try std.testing.expectEqualStrings("/var/cache/a/app", (try projectPath(arena, env, .cache, "", "", "App")).?);
    try std.testing.expectEqualStrings("/home/a/.local/share/app", (try projectPath(arena, env, .data, "", "", "App")).?);
    try std.testing.expectEqualStrings("/home/a/.local/state/app", (try projectPath(arena, env, .state, "", "", "App")).?);
    try std.testing.expectEqual(null, try projectPath(arena, env, .runtime, "", "", "App"));
}

test "project names preserve complete UTF-8 units while filtering Unicode whitespace" {
    var state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer state.deinit();
    try std.testing.expectEqualStrings("héllo", try projectName(state.allocator(), "  Hé\u{3000}LLO "));
}
