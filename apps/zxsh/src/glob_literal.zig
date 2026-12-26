const std = @import("std");
const Dir = std.Io.Dir;
const probe = @import("host_stat.zig").probe;

pub const Error = error{InvalidGlobPattern} || std.mem.Allocator.Error ||
    Dir.OpenError || Dir.StatFileError || Dir.Iterator.Error;

const Step = struct {
    path: []const u8,
    remaining: []const u8,
};

/// Returns sorted, unique path spellings owned by the caller's scratch arena.
pub fn expand(arena: std.mem.Allocator, io: std.Io, cwd: []const u8, pattern: []const u8) Error![]const []const u8 {
    if (std.mem.indexOfScalar(u8, pattern, 0) != null) return error.InvalidGlobPattern;
    const first = std.mem.trimStart(u8, pattern, "/");
    if (first.len == 0) return &.{};

    var pending: std.ArrayList(Step) = .empty;
    var paths: std.ArrayList([]const u8) = .empty;
    try pending.append(arena, .{ .path = if (first.len == pattern.len) "" else "/", .remaining = first });
    while (pending.pop()) |step| {
        if (step.remaining.len == 0) {
            try paths.append(arena, if (step.path.len == 0) "." else step.path);
            continue;
        }

        var parts = std.mem.tokenizeScalar(u8, step.remaining, '/');
        const component = parts.next().?;
        const remaining = parts.rest();
        const recursive = std.mem.eql(u8, component, "**");
        if (recursive) try pending.append(arena, .{ .path = step.path, .remaining = remaining });

        const host_path = if (step.path.len == 0) cwd else if (step.path[0] == '/') step.path else try appendComponent(arena, cwd, step.path);
        if (!recursive and std.mem.indexOfAny(u8, component, "*?[") == null) {
            const next = try appendComponent(arena, host_path, component);
            // XSH treats failed literal component probes as non-matches.
            const directory = switch (probe(std.c.AT.FDCWD, next, true)) {
                .directory => true,
                .other => false,
                .absent => continue,
                .unknown => (Dir.cwd().statFile(io, next, .{}) catch |err| switch (err) {
                    error.Canceled => return error.Canceled,
                    else => continue,
                }).kind == .directory,
            };
            if (remaining.len == 0 or directory) {
                try pending.append(arena, .{ .path = try appendComponent(arena, step.path, component), .remaining = remaining });
            }
            continue;
        }

        var dir = Dir.cwd().openDir(io, host_path, .{ .iterate = true }) catch |err| switch (err) {
            error.FileNotFound, error.NotDir => continue,
            else => return err,
        };
        defer dir.close(io);
        var entries = dir.iterate();
        while (try entries.next(io)) |entry| {
            const directory = switch (probe(dir.handle, entry.name, false)) {
                .directory => true,
                .other => false,
                .absent => continue,
                .unknown => (dir.statFile(io, entry.name, .{ .follow_symlinks = false }) catch |err| switch (err) {
                    error.FileNotFound => continue,
                    else => return err,
                }).kind == .directory,
            };
            if (recursive) {
                if (!directory) continue;
            } else {
                if (entry.name[0] == '.' and component[0] != '.') continue;
                if (!matches(component, entry.name) or (remaining.len != 0 and !directory)) continue;
            }
            try pending.append(arena, .{
                .path = try appendComponent(arena, step.path, entry.name),
                .remaining = if (recursive) step.remaining else remaining,
            });
        }
    }
    std.mem.sort([]const u8, paths.items, {}, lessThan);
    var unique: usize = 0;
    for (paths.items) |path| {
        if (unique != 0 and std.mem.eql(u8, paths.items[unique - 1], path)) continue;
        paths.items[unique] = path;
        unique += 1;
    }
    return paths.items[0..unique];
}

fn appendComponent(arena: std.mem.Allocator, prefix: []const u8, component: []const u8) std.mem.Allocator.Error![]const u8 {
    if (prefix.len == 0) return arena.dupe(u8, component);
    const separator = if (prefix[prefix.len - 1] == '/') "" else "/";
    return std.mem.concat(arena, u8, &.{ prefix, separator, component });
}

fn lessThan(_: void, left: []const u8, right: []const u8) bool {
    return std.mem.lessThan(u8, left, right);
}

pub fn matches(pattern: []const u8, name: []const u8) bool {
    var pattern_index: usize = 0;
    var name_index: usize = 0;
    var star_suffix: ?usize = null;
    var star_end: usize = 0;
    while (name_index < name.len) {
        if (pattern_index < pattern.len and pattern[pattern_index] == '*') {
            pattern_index += 1;
            star_suffix = pattern_index;
            star_end = name_index;
            continue;
        }
        if (pattern_index < pattern.len) {
            const token = pattern[pattern_index];
            const byte = name[name_index];
            const class = if (token == '[') matchClass(pattern[pattern_index..], byte) else null;
            const matched = if (class) |result| result.matched else token == '?' or token == byte;
            if (matched) {
                pattern_index += if (class) |result| result.width else 1;
                name_index += 1;
                continue;
            }
        }
        pattern_index = star_suffix orelse return false;
        star_end += 1;
        name_index = star_end;
    }
    while (pattern_index < pattern.len and pattern[pattern_index] == '*') pattern_index += 1;
    return pattern_index == pattern.len;
}

fn matchClass(pattern: []const u8, candidate: u8) ?struct { matched: bool, width: usize } {
    const negated = pattern.len > 1 and (pattern[1] == '!' or pattern[1] == '^');
    const first: usize = if (negated) 2 else 1;
    var index = first;
    var matched = false;
    while (index < pattern.len) {
        if (pattern[index] == ']' and index != first) return .{ .matched = matched != negated, .width = index + 1 };
        if (pattern.len - index > 2 and pattern[index + 1] == '-' and pattern[index + 2] != ']') {
            const start = pattern[index];
            const end = pattern[index + 2];
            matched = matched or (candidate >= @min(start, end) and candidate <= @max(start, end));
            index += 3;
        } else {
            matched = matched or pattern[index] == candidate;
            index += 1;
        }
    }
    return null;
}
