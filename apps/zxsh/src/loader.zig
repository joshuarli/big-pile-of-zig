//! Finds every user module a script imports, transitively, as XSH resolves
//! them (SPEC 3.3): beside the importing file, then through each
//! `XSH_MODULE_PATH` directory, then through the project module roots of the
//! entry script's nearest `xsht-config.ini`. Dotted paths name
//! subdirectories. The result is the files to lay out in one source, the
//! order to check and initialize them in (imports first, the entry last), and
//! what each `use` resolved to.

const std = @import("std");
const diag = @import("diag.zig");
const parser = @import("parser.zig");
const source_mod = @import("source.zig");

pub const Target = union(enum) {
    module: u32,
    /// A standard module, always available; `use` of one binds nothing.
    standard,
    missing: []const []const u8,
    read_error: []const u8,
    /// The import closes a cycle.
    cycle,
};

pub const File = struct {
    /// As diagnostics print it.
    display: []const u8,
    /// The entry operand or the candidate that supplied an imported file.
    import_path: []const u8,
    /// Canonical, with symbolic links resolved, as Rust XSH keys a module;
    /// absolute and normalized when the path cannot be canonicalized. A
    /// module's identity, and the prefix of its callables' names in a call
    /// path.
    absolute: []const u8,
    text: []const u8,
    invalid_utf8_offset: ?u32 = null,
    /// One per top-level `use`, in source order.
    imports: []Target,
};

pub const Loaded = struct {
    /// The entry is file 0.
    files: []const File,
    /// Files in check and initialization order: every file after the files
    /// it imports, the entry last.
    order: []const u32,
};

/// Identifies the resolved closure, including import edges and every file's
/// bytes, so a cached program is invalidated when an import changes.
pub fn fingerprint(loaded: Loaded) [32]u8 {
    var hash: std.crypto.hash.sha2.Sha256 = .init(.{});
    const file_count: u64 = @intCast(loaded.files.len);
    hash.update(std.mem.asBytes(&file_count));
    for (loaded.files) |file| {
        hashField(&hash, file.absolute);
        hashField(&hash, file.text);
        const import_count: u64 = @intCast(file.imports.len);
        hash.update(std.mem.asBytes(&import_count));
        for (file.imports) |target| switch (target) {
            .module => |index| {
                hash.update("m");
                hash.update(std.mem.asBytes(&index));
            },
            .standard => hash.update("s"),
            .missing => |paths| {
                hash.update("x");
                const count: u64 = @intCast(paths.len);
                hash.update(std.mem.asBytes(&count));
                for (paths) |path| hashField(&hash, path);
            },
            .read_error => |message| {
                hash.update("r");
                hashField(&hash, message);
            },
            .cycle => hash.update("c"),
        };
    }
    var result: [32]u8 = undefined;
    hash.final(&result);
    return result;
}

fn hashField(hash: *std.crypto.hash.sha2.Sha256, bytes: []const u8) void {
    const len: u64 = @intCast(bytes.len);
    hash.update(std.mem.asBytes(&len));
    hash.update(bytes);
}

pub const Error = error{ OutOfMemory, SourceTooLarge };

/// Standard module names at the compatibility target, one per line.
const standard_names = @embedFile("xsh_modules.txt");

fn isStandard(name: []const u8) bool {
    var lines = std.mem.tokenizeScalar(u8, standard_names, '\n');
    while (lines.next()) |line| {
        if (line[0] != '#' and std.mem.eql(u8, line, name)) return true;
    }
    return false;
}

/// `text` as a program of one file, without reading anything: each `use`
/// names a standard module or is missing.
pub fn alone(arena: std.mem.Allocator, path: []const u8, text: []const u8) Error!Loaded {
    const files = try arena.alloc(File, 1);
    files[0] = .{ .display = path, .import_path = path, .absolute = path, .text = text, .imports = &.{} };
    const uses = try discoverUses(arena, &files[0]);
    const imports = try arena.alloc(Target, uses.len);
    for (uses, imports) |segments, *target| {
        target.* = if (segments.len == 1 and isStandard(segments[0])) .standard else .{ .missing = &.{} };
    }
    files[0].imports = imports;
    return .{ .files = files, .order = &.{0} };
}

/// Loads the closure of `entry`. `cwd` makes paths absolute; `module_path`
/// is `XSH_MODULE_PATH`, or null when unset.
pub fn load(
    arena: std.mem.Allocator,
    io: std.Io,
    cwd: []const u8,
    entry_path: []const u8,
    entry_text: []const u8,
    module_path: ?[]const u8,
) Error!Loaded {
    var files: std.ArrayList(File) = .empty;
    const entry_abs = try absolute(arena, cwd, entry_path);
    try files.append(arena, .{ .display = try diagnosticPath(arena, cwd, entry_path), .import_path = entry_path, .absolute = try identity(arena, io, entry_abs), .text = entry_text, .imports = &.{} });

    var search: std.ArrayList([]const u8) = .empty;
    if (module_path) |list| {
        var dirs = std.mem.tokenizeScalar(u8, list, ':');
        while (dirs.next()) |dir| try search.append(arena, dir);
    }
    try projectRoots(arena, io, std.fs.path.dirname(entry_abs) orelse "/", &search);

    var next: usize = 0;
    while (next < files.items.len) : (next += 1) {
        const uses = try discoverUses(arena, &files.items[next]);
        const imports = try arena.alloc(Target, uses.len);
        for (uses, imports) |segments, *target| {
            target.* = try resolve(arena, io, cwd, &files, next, segments, search.items);
        }
        files.items[next].imports = imports;
    }

    var order: std.ArrayList(u32) = .empty;
    const state = try arena.alloc(enum { new, visiting, done }, files.items.len);
    @memset(state, .new);
    try visit(arena, files.items, state, &order, 0);
    return .{ .files = files.items, .order = order.items };
}

fn visit(arena: std.mem.Allocator, files: []File, state: anytype, order: *std.ArrayList(u32), index: u32) error{OutOfMemory}!void {
    state[index] = .visiting;
    for (files[index].imports) |*target| {
        const t = switch (target.*) {
            .module => |t| t,
            else => continue,
        };
        switch (state[t]) {
            .visiting => target.* = .cycle,
            .new => try visit(arena, files, state, order, t),
            .done => {},
        }
    }
    state[index] = .done;
    try order.append(arena, index);
}

/// The module paths of a file's top-level `use` statements. The file is
/// parsed on its own; its syntax errors are reported when it is parsed
/// again as part of the program.
fn discoverUses(arena: std.mem.Allocator, file: *File) Error![]const []const []const u8 {
    if (!std.unicode.utf8ValidateSlice(file.text)) {
        file.invalid_utf8_offset = @intCast(source_mod.invalidUtf8Offset(file.text));
        return &.{};
    }
    const single = try source_mod.Source.init(arena, file.display, file.text);
    var scratch: diag.List = .{ .arena = arena };
    const program = try parser.parse(arena, single, &scratch);
    var uses: std.ArrayList([]const []const u8) = .empty;
    for (program.stmts) |stmt| switch (stmt.kind) {
        .use => |u| try uses.append(arena, u.segments),
        else => {},
    };
    return uses.items;
}

fn resolve(
    arena: std.mem.Allocator,
    io: std.Io,
    cwd: []const u8,
    files: *std.ArrayList(File),
    importer: usize,
    segments: []const []const u8,
    search: []const []const u8,
) Error!Target {
    if (segments.len == 1 and isStandard(segments[0])) return .standard;
    const relative = try std.mem.concat(arena, u8, &.{ try std.mem.join(arena, "/", segments), ".xsh" });
    const importer_file = files.items[importer];
    const beside = std.fs.path.dirname(importer_file.import_path) orelse "";
    var candidates: std.ArrayList([]const u8) = .empty;
    for (0..search.len + 1) |i| {
        const dir = if (i == 0) beside else search[i - 1];
        const candidate = try std.fs.path.join(arena, &.{ dir, relative });
        if (for (candidates.items) |previous| {
            if (std.mem.eql(u8, previous, candidate)) break true;
        } else false) continue;
        try candidates.append(arena, candidate);
        const path = try absolute(arena, cwd, candidate);
        const key = try identity(arena, io, path);
        for (files.items, 0..) |existing, index| {
            if (std.mem.eql(u8, existing.absolute, key)) return .{ .module = @intCast(index) };
        }
        const text = std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(64 * 1024 * 1024)) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.FileNotFound, error.NotDir => continue,
            else => return .{ .read_error = try std.fmt.allocPrint(arena, "`{s}`: {s}", .{ candidate, @errorName(err) }) },
        };
        const display = try diagnosticPath(arena, cwd, candidate);
        const index: u32 = @intCast(files.items.len);
        try files.append(arena, .{ .display = display, .import_path = candidate, .absolute = key, .text = text, .imports = &.{} });
        return .{ .module = index };
    }
    return .{ .missing = candidates.items };
}

/// `path` with symbolic links resolved, allocated in `arena`, or `path`
/// itself when it cannot be resolved: Rust XSH falls back to the lexical
/// path for any canonicalization failure, and a missing file is reported
/// when it is read.
fn identity(arena: std.mem.Allocator, io: std.Io, path: []const u8) error{OutOfMemory}![]const u8 {
    return std.Io.Dir.cwd().realPathFileAlloc(io, path, arena) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => path,
    };
}

fn absolute(arena: std.mem.Allocator, cwd: []const u8, path: []const u8) error{OutOfMemory}![]const u8 {
    return std.fs.path.resolvePosix(arena, &.{ cwd, path });
}

fn diagnosticPath(arena: std.mem.Allocator, cwd: []const u8, path: []const u8) Error![]const u8 {
    if (std.mem.indexOfScalar(u8, path, '/') == null) return path;
    const is_absolute = std.fs.path.isAbsolutePosix(path);
    if (!is_absolute and !std.fs.path.isAbsolutePosix(cwd)) return path;
    var display: std.ArrayList(u8) = .empty;
    const double_root = std.mem.startsWith(u8, path, "//") and !std.mem.startsWith(u8, path, "///");
    try display.appendSlice(arena, if (!is_absolute) cwd else if (double_root) "//" else "/");
    var components = std.mem.tokenizeScalar(u8, path, '/');
    while (components.next()) |component| {
        if (std.mem.eql(u8, component, ".")) continue;
        if (display.getLast() != '/') try display.append(arena, '/');
        try display.appendSlice(arena, component);
    }
    if (path[path.len - 1] == '/' and display.getLast() != '/') try display.append(arena, '/');
    return display.items;
}

/// The `module_path` roots of the nearest `xsht-config.ini` at or above
/// `start`, relative to the config's directory; a config without
/// `module_path` names its own directory.
fn projectRoots(arena: std.mem.Allocator, io: std.Io, start: []const u8, out: *std.ArrayList([]const u8)) error{OutOfMemory}!void {
    var dir: []const u8 = start;
    while (true) {
        const config_path = try std.fs.path.join(arena, &.{ dir, "xsht-config.ini" });
        if (std.Io.Dir.cwd().readFileAlloc(io, config_path, arena, .limited(1024 * 1024))) |config| {
            const roots = try modulePath(arena, config);
            if (roots.len == 0) return out.append(arena, dir);
            for (roots) |root| try out.append(arena, try std.fs.path.resolvePosix(arena, &.{ dir, root }));
            return;
        } else |err| if (err == error.OutOfMemory) return error.OutOfMemory;
        const parent = std.fs.path.dirname(dir) orelse return;
        if (std.mem.eql(u8, parent, dir)) return;
        dir = parent;
    }
}

/// The `module_path` entries of a config's top section: a value, then
/// indented continuation lines.
fn modulePath(arena: std.mem.Allocator, config: []const u8) error{OutOfMemory}![]const []const u8 {
    var entries: std.ArrayList([]const u8) = .empty;
    var collecting = false;
    var lines = std.mem.splitScalar(u8, config, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trimEnd(u8, raw, "\r");
        if (std.mem.startsWith(u8, line, "[")) break;
        const trimmed = std.mem.trim(u8, line, " \t");
        if (collecting and line.len != 0 and (line[0] == ' ' or line[0] == '\t') and trimmed.len != 0 and trimmed[0] != '#') {
            try entries.append(arena, trimmed);
            continue;
        }
        collecting = false;
        const eq = std.mem.indexOfScalar(u8, line, '=') orelse continue;
        if (!std.mem.eql(u8, std.mem.trim(u8, line[0..eq], " \t"), "module_path")) continue;
        collecting = true;
        const value = std.mem.trim(u8, line[eq + 1 ..], " \t");
        if (value.len != 0) try entries.append(arena, value);
    }
    return entries.items;
}

test "module_path reads a value and its continuation lines" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const roots = try modulePath(arena_state.allocator(), "include = dev\nmodule_path = .\n  dev\n  core\nexclude = x\n[lint]\nmodule_path = no\n");
    try std.testing.expectEqual(@as(usize, 3), roots.len);
    try std.testing.expectEqualStrings("core", roots[2]);
}

test "diagnostic source paths preserve basenames and written parent components" {
    const testing = std.testing;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const cases = [_]struct { path: []const u8, display: []const u8 }{
        .{ .path = "main.xsh", .display = "main.xsh" },
        .{ .path = "./main.xsh", .display = "/workspace/main.xsh" },
        .{ .path = "nested//main.xsh", .display = "/workspace/nested/main.xsh" },
        .{ .path = "nested/../main.xsh", .display = "/workspace/nested/../main.xsh" },
        .{ .path = "/workspace/./nested/main.xsh", .display = "/workspace/nested/main.xsh" },
    };
    for (cases) |case| {
        try testing.expectEqualStrings(case.display, try diagnosticPath(arena, "/workspace", case.path));
    }
}
