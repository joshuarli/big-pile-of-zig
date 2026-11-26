//! Replay the recorded XSH directory cases against the adapter.
//!
//! The probes launch a child XSH under a controlled process environment; this
//! test supplies the same environment to the library and compares the
//! normalized observations byte for byte with `expected.zon`.
const std = @import("std");
const dirs = @import("dirs");

const cases_dir = "tests/xsh-contract/dirs";
const testing = std.testing;
const Io = std.Io;

const Spec = struct {
    origin: []const u8,
    effects: []const []const u8,
};

const RecordedEffect = struct {
    path: []const u8,
    content_hex: []const u8,
};

const Expected = struct {
    origin: []const u8,
    status: i32,
    stdout_hex: []const u8,
    stderr_hex: []const u8,
    effects: []const RecordedEffect,
};

const ObservedEffect = struct {
    path: []const u8,
    content: []const u8,
};

const ObservedCase = struct {
    effects: []const ObservedEffect,
    combined: []const u8,
};

fn readZon(comptime T: type, alloc: std.mem.Allocator, io: Io, path: []const u8) !T {
    const source = try std.Io.Dir.cwd().readFileAllocOptions(
        io,
        path,
        alloc,
        .limited(1024 * 1024),
        .@"1",
        0,
    );
    defer alloc.free(source);
    const terminated = try alloc.dupeSentinel(u8, source, 0);
    defer alloc.free(terminated);
    var diagnostics: std.zon.parse.Diagnostics = .{ .errors = &.{} };
    return std.zon.parse.fromSlice(T, .{
        .gpa = alloc,
        .arena = alloc,
        .source = terminated,
        .diagnostics = &diagnostics,
    });
}

fn decodeHex(alloc: std.mem.Allocator, hex: []const u8) ![]u8 {
    const bytes = try alloc.alloc(u8, hex.len / 2);
    _ = try std.fmt.hexToBytes(bytes, hex);
    return bytes;
}

fn check(
    alloc: std.mem.Allocator,
    io: Io,
    name: []const u8,
    combined: []const u8,
    effects: []const ObservedEffect,
) !void {
    const base = try std.fs.path.join(alloc, &.{ cases_dir, name });
    defer alloc.free(base);
    const spec_path = try std.fs.path.join(alloc, &.{ base, "case.zon" });
    defer alloc.free(spec_path);
    const expected_path = try std.fs.path.join(alloc, &.{ base, "expected.zon" });
    defer alloc.free(expected_path);

    const spec = try readZon(Spec, alloc, io, spec_path);
    const expected = try readZon(Expected, alloc, io, expected_path);
    try testing.expect(spec.origin.len != 0);
    try testing.expectEqualStrings(spec.origin, expected.origin);
    try testing.expectEqual(@as(i32, 0), expected.status);
    try testing.expectEqual(@as(usize, 0), expected.stderr_hex.len);
    try testing.expectEqual(spec.effects.len, expected.effects.len);
    try testing.expectEqual(effects.len, expected.effects.len);

    const expected_stdout = try decodeHex(alloc, expected.stdout_hex);
    defer alloc.free(expected_stdout);
    try testing.expectEqualStrings(expected_stdout, combined);

    for (spec.effects, expected.effects, effects) |listed, recorded, observed| {
        try testing.expectEqualStrings(listed, recorded.path);
        try testing.expectEqualStrings(listed, observed.path);
        const content = try decodeHex(alloc, recorded.content_hex);
        defer alloc.free(content);
        try testing.expectEqualStrings(content, observed.content);
    }
    std.debug.print("xsh-contract: case dirs/{s} pass\n", .{name});
}

const Fixture = struct {
    tmp: testing.TmpDir,
    home: []u8,

    fn init(alloc: std.mem.Allocator) !Fixture {
        var tmp = testing.tmpDir(.{});
        errdefer tmp.cleanup();
        const rel = try std.fs.path.join(alloc, &.{ ".zig-cache", "tmp", &tmp.sub_path });
        defer alloc.free(rel);
        const real = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, rel, alloc);
        defer alloc.free(real);
        return .{ .tmp = tmp, .home = try alloc.dupe(u8, real) };
    }

    fn deinit(fixture: *Fixture, alloc: std.mem.Allocator) void {
        alloc.free(fixture.home);
        fixture.tmp.cleanup();
    }
};

fn environ(alloc: std.mem.Allocator, home: []const u8) !std.process.Environ.Map {
    var map = std.process.Environ.Map.init(alloc);
    errdefer map.deinit();
    try map.put("HOME", home);
    return map;
}

fn relative(alloc: std.mem.Allocator, path: []const u8, home: []const u8) !?[]const u8 {
    _ = alloc;
    if (!std.mem.startsWith(u8, path, home)) return null;
    if (path.len == home.len) return "";
    if (path[home.len] != '/') return null;
    return path[home.len + 1 ..];
}

fn projectObservation(
    alloc: std.mem.Allocator,
    io: Io,
    map: *const std.process.Environ.Map,
    qualifier: []const u8,
    organization: []const u8,
    application: []const u8,
    kind: dirs.ProjectDir,
    home: []const u8,
) ![]const u8 {
    const path = try dirs.projectPath(alloc, io, map, qualifier, organization, application, kind, .{});
    const value = path orelse return "unavailable";
    return (try relative(alloc, value, home)) orelse "unexpected";
}

fn userObservation(
    alloc: std.mem.Allocator,
    io: Io,
    map: *const std.process.Environ.Map,
    kind: dirs.UserDir,
    home: []const u8,
) ![]const u8 {
    const path = try dirs.userPath(alloc, io, map, kind, .{});
    const value = path orelse return "unavailable";
    return (try relative(alloc, value, home)) orelse "unexpected";
}

fn observeProjectNaming(alloc: std.mem.Allocator, io: Io) ![]const u8 {
    var fixture = try Fixture.init(alloc);
    defer fixture.deinit(alloc);
    var map = try environ(alloc, fixture.home);
    defer map.deinit();

    const cache = try projectObservation(alloc, io, &map, "dev", "LaputaSystems", "Probe App", .cache, fixture.home);
    const config = try projectObservation(alloc, io, &map, "", "", "Probe App", .config, fixture.home);
    const data = try projectObservation(alloc, io, &map, "dev", "Laputa Systems", "Probe App", .data, fixture.home);
    const state = try projectObservation(alloc, io, &map, "dev", "", "Probe App", .state, fixture.home);
    const runtime = try projectObservation(alloc, io, &map, "dev", "", "Probe App", .runtime, fixture.home);

    const lines = try std.fmt.allocPrint(alloc,
        "cache {s}\nconfig {s}\ndata {s}\nstate {s}\nruntime {s}\n",
        .{
            if (std.mem.eql(u8, cache, "Library/Caches/dev.LaputaSystems.Probe-App") or std.mem.eql(u8, cache, ".cache/probeapp")) "ok" else "unexpected",
            if (std.mem.eql(u8, config, "Library/Application Support/Probe-App") or std.mem.eql(u8, config, ".config/probeapp")) "ok" else "unexpected",
            if (std.mem.eql(u8, data, "Library/Application Support/dev.Laputa-Systems.Probe-App") or std.mem.eql(u8, data, ".local/share/probeapp")) "ok" else "unexpected",
            if (std.mem.eql(u8, state, ".local/state/probeapp") or std.mem.eql(u8, state, "unavailable")) "ok" else "unexpected",
            if (std.mem.eql(u8, runtime, "unavailable")) "unavailable" else "unexpected",
        },
    );
    return lines;
}

fn observeUserDirs(alloc: std.mem.Allocator, io: Io) ![]const u8 {
    var fixture = try Fixture.init(alloc);
    defer fixture.deinit(alloc);

    const names = [_][]const u8{ "Documents", "Downloads", "Templates", "Music", "Pictures", "Desktop", "Public", "Videos", "Movies", ".config", "Library/Fonts", ".local/share/fonts" };
    for (names) |name| {
        const path = try std.fs.path.join(alloc, &.{ fixture.home, name });
        defer alloc.free(path);
        try std.Io.Dir.cwd().createDirPath(io, path);
    }
    const user_dirs_path = try std.fs.path.join(alloc, &.{ ".zig-cache", "tmp", &fixture.tmp.sub_path, ".config", "user-dirs.dirs" });
    defer alloc.free(user_dirs_path);
    try std.Io.Dir.cwd().writeFile(io, .{
        .sub_path = user_dirs_path,
        .data = "XDG_DOCUMENTS_DIR=\"$HOME/Documents\"\nXDG_DOWNLOAD_DIR=\"$HOME/Downloads\"\nXDG_TEMPLATES_DIR=\"$HOME/Templates\"\nXDG_MUSIC_DIR=\"$HOME/Music\"\nXDG_PICTURES_DIR=\"$HOME/Pictures\"\nXDG_DESKTOP_DIR=\"$HOME/Desktop\"\nXDG_PUBLICSHARE_DIR=\"$HOME/Public\"\nXDG_VIDEOS_DIR=\"$HOME/Videos\"\n",
    });

    var map = try environ(alloc, fixture.home);
    defer map.deinit();

    const home = try dirs.userPath(alloc, io, &map, .home, .{});
    const documents = try userObservation(alloc, io, &map, .documents, fixture.home);
    const downloads = try userObservation(alloc, io, &map, .downloads, fixture.home);
    const templates = try userObservation(alloc, io, &map, .templates, fixture.home);
    const fonts = try userObservation(alloc, io, &map, .fonts, fixture.home);
    const videos = try userObservation(alloc, io, &map, .videos, fixture.home);
    const audio = try userObservation(alloc, io, &map, .audio, fixture.home);
    const pictures = try userObservation(alloc, io, &map, .pictures, fixture.home);
    const public_dir = try userObservation(alloc, io, &map, .public, fixture.home);
    const desktop = try userObservation(alloc, io, &map, .desktop, fixture.home);

    return std.fmt.allocPrint(alloc,
        "home {s}\ndocuments {s}\ndownloads {s}\ntemplates {s}\nfonts {s}\nvideos {s}\naudio {s}\npictures {s}\npublic {s}\ndesktop {s}\n",
        .{
            if (home != null and std.mem.eql(u8, home.?, fixture.home)) "ok" else "unexpected",
            if (std.mem.eql(u8, documents, "Documents")) "ok" else "unexpected",
            if (std.mem.eql(u8, downloads, "Downloads")) "ok" else "unexpected",
            if (std.mem.eql(u8, templates, "Templates") or std.mem.eql(u8, templates, "unavailable")) "ok" else "unexpected",
            if (std.mem.eql(u8, fonts, "Library/Fonts") or std.mem.eql(u8, fonts, ".local/share/fonts")) "ok" else "unexpected",
            if (std.mem.eql(u8, videos, "Movies") or std.mem.eql(u8, videos, "Videos")) "ok" else "unexpected",
            if (std.mem.eql(u8, audio, "Music")) "ok" else "unexpected",
            if (std.mem.eql(u8, pictures, "Pictures")) "ok" else "unexpected",
            if (std.mem.eql(u8, public_dir, "Public")) "ok" else "unexpected",
            if (std.mem.eql(u8, desktop, "Desktop")) "ok" else "unexpected",
        },
    );
}

fn observeXdgEdges(alloc: std.mem.Allocator, io: Io) !ObservedCase {
    var fixture = try Fixture.init(alloc);
    errdefer fixture.deinit(alloc);

    const printed_order = [_][]const u8{ "unset", "empty", "relative", "absolute" };
    const effect_order = [_][]const u8{ "absolute", "empty", "relative", "unset" };
    const results = try alloc.alloc([]const u8, printed_order.len);
    for (printed_order, 0..) |name, index| {
        var map = try environ(alloc, fixture.home);
        defer map.deinit();
        if (std.mem.eql(u8, name, "empty")) {
            try map.put("XDG_CACHE_HOME", "");
            try map.put("XDG_RUNTIME_DIR", "");
        } else if (std.mem.eql(u8, name, "relative")) {
            try map.put("XDG_CACHE_HOME", "relative/cache");
            try map.put("XDG_RUNTIME_DIR", "relative/runtime");
        } else if (std.mem.eql(u8, name, "absolute")) {
            const cache = try std.fs.path.join(alloc, &.{ fixture.home, "xdg-cache" });
            defer alloc.free(cache);
            const runtime = try std.fs.path.join(alloc, &.{ fixture.home, "xdg-runtime" });
            defer alloc.free(runtime);
            try map.put("XDG_CACHE_HOME", cache);
            try map.put("XDG_RUNTIME_DIR", runtime);
        }

        const cache = try projectObservation(alloc, io, &map, "dev", "LaputaSystems", "Probe App", .cache, fixture.home);
        const runtime = try projectObservation(alloc, io, &map, "dev", "LaputaSystems", "Probe App", .runtime, fixture.home);
        const cache_ok = std.mem.eql(u8, cache, "Library/Caches/dev.LaputaSystems.Probe-App") or
            std.mem.eql(u8, cache, ".cache/probeapp") or
            (std.mem.eql(u8, name, "absolute") and std.mem.eql(u8, cache, "xdg-cache/probeapp"));
        const runtime_ok = if (std.mem.eql(u8, name, "absolute"))
            std.mem.eql(u8, runtime, "xdg-runtime/probeapp") or std.mem.eql(u8, runtime, "unavailable")
        else
            std.mem.eql(u8, runtime, "unavailable");
        results[index] = try std.fmt.allocPrint(alloc, "cache-{s} {s}\nruntime-{s} {s}\n", .{
            name,
            if (cache_ok) "ok" else "unexpected",
            name,
            if (!runtime_ok) "unexpected" else if (std.mem.eql(u8, name, "absolute")) "ok" else "unavailable",
        });
    }
    defer fixture.deinit(alloc);

    const effects = try alloc.alloc(ObservedEffect, effect_order.len);
    for (effect_order, 0..) |name, index| {
        var result_index: usize = 0;
        for (printed_order, 0..) |printed, candidate| {
            if (std.mem.eql(u8, printed, name)) result_index = candidate;
        }
        effects[index] = .{
            .path = try std.fmt.allocPrint(alloc, "effects/{s}.txt", .{name}),
            .content = results[result_index],
        };
    }

    var combined: std.ArrayList(u8) = .empty;
    for (results) |result| {
        try combined.appendSlice(alloc, result);
        try combined.append(alloc, '\n');
    }
    return .{ .effects = effects, .combined = try combined.toOwnedSlice(alloc) };
}

fn observeHomeFallback(alloc: std.mem.Allocator, io: Io) !ObservedCase {
    var ambient = try testing.environ.createMap(alloc);
    defer ambient.deinit();
    const passwd_home = try alloc.dupe(u8, ambient.get("HOME") orelse return error.HomeUnavailable);
    const options: dirs.Options = .{ .home_fallback = passwd_home };

    const printed_order = [_][]const u8{ "unset", "empty" };
    const effect_order = [_][]const u8{ "empty", "unset" };
    const results = try alloc.alloc([]const u8, printed_order.len);
    for (printed_order, 0..) |name, index| {
        var map = std.process.Environ.Map.init(alloc);
        defer map.deinit();
        if (std.mem.eql(u8, name, "empty")) try map.put("HOME", "");
        const path = try dirs.userPath(alloc, io, &map, .home, options);
        results[index] = try std.fmt.allocPrint(alloc, "home-{s} {s}\n", .{
            name,
            if (path != null and std.mem.eql(u8, path.?, passwd_home)) "ok" else "unexpected",
        });
    }

    const effects = try alloc.alloc(ObservedEffect, effect_order.len);
    for (effect_order, 0..) |name, index| {
        const result = if (std.mem.eql(u8, name, "unset")) results[0] else results[1];
        effects[index] = .{
            .path = try std.fmt.allocPrint(alloc, "effects/{s}.txt", .{name}),
            .content = result,
        };
    }
    var combined: std.ArrayList(u8) = .empty;
    for (results) |result| {
        try combined.appendSlice(alloc, result);
        try combined.append(alloc, '\n');
    }
    return .{ .effects = effects, .combined = try combined.toOwnedSlice(alloc) };
}

test "dirs XSH contract cases replay" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const io = testing.io;

    const naming = try observeProjectNaming(alloc, io);
    try check(alloc, io, "project-naming", try std.fmt.allocPrint(alloc, "{s}\n", .{naming}), &.{
        .{ .path = "effects/observed.txt", .content = naming },
    });

    const user = try observeUserDirs(alloc, io);
    try check(alloc, io, "user-dirs", try std.fmt.allocPrint(alloc, "{s}\n", .{user}), &.{
        .{ .path = "effects/observed.txt", .content = user },
    });

    const edges = try observeXdgEdges(alloc, io);
    try check(alloc, io, "xdg-edge-values", edges.combined, edges.effects);

    const fallback = try observeHomeFallback(alloc, io);
    try check(alloc, io, "home-fallback", fallback.combined, fallback.effects);
}
