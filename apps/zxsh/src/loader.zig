//! Finds every user module a script imports, transitively, as XSH resolves
//! them (SPEC 3.3): beside the importing file, then through each
//! `XSH_MODULE_PATH` directory, then through the project module roots of the
//! entry script's nearest `xsht-config.ini`. Dotted paths name
//! subdirectories. The result is the files to lay out in one source, the
//! order to check and initialize them in (imports first, the entry last), and
//! what each `use` resolved to.

const std = @import("std");
const builtin = @import("builtin");
const rootfs = @import("rootfs");
const ast = @import("ast.zig");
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

/// Evidence for the spelling in `File.absolute`, not a filesystem authority.
/// Ordinary path observation is distinct from a root-confined file descriptor;
/// synthetic and builtin sources do not establish a filesystem origin.
const module_origin = @import("module_origin.zig");
pub const OriginKind = module_origin.Kind;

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
    origin: OriginKind = .synthetic,
    text: []const u8,
    invalid_utf8_offset: ?u32 = null,
    embedded: ?Embedded = null,
    library: ?Library = null,
    graph_edges: []GraphEdge = &.{},
    /// One per top-level `use`, in source order.
    imports: []Target,
};

pub const ConfigFile = struct {
    /// Absolute path that was probed, with its symbolic links unresolved.
    path: []const u8,
    /// The file it named, as `File.absolute` records one.
    canonical: []const u8,
    size: usize,
    digest: [32]u8,
};

/// An absolute candidate path that resolved a `use`, with its symbolic links
/// unresolved, and the index of the file it named.
pub const ImportPath = struct {
    path: []const u8,
    file: u32,
    canonical: ?[]const u8 = null,
};

pub const Loaded = struct {
    /// The entry is file 0.
    files: []const File,
    /// Files in check and initialization order: every file after the files
    /// it imports, the entry last.
    order: []const u32,
    source: source_mod.Source,
    parsed: []const Parsed,
    expr_count: u32,
    /// `xsht-config.ini` files consulted during module-root discovery.
    config_files: []const ConfigFile = &.{},
    /// One per resolved `use`, repeats included. Redirecting a link in any of
    /// them changes resolution even when no file's bytes change.
    import_paths: []const ImportPath = &.{},
    /// Probed candidate paths (`xsht-config.ini` or `.xsh`) that were absent
    /// during module resolution; creating any of them invalidates resolution.
    absent_paths: []const []const u8 = &.{},

    /// Exact file-index association; the sequence is discovery order, not
    /// initialization order. No additional path lookup is done here.
    pub fn originsMatch(self: Loaded, origins: []const module_origin.Row) bool {
        if (origins.len != self.files.len or self.source.files.len != self.files.len) return false;
        for (self.files, self.source.files, origins) |file, range, origin| {
            if (!std.mem.eql(u8, range.path, file.display) or
                !origin.eql(.{ .kind = file.origin, .path = file.absolute })) return false;
        }
        return true;
    }

    /// Which files the script `index` consists of: itself and what it imports,
    /// directly or not.
    pub fn closure(self: Loaded, arena: std.mem.Allocator, index: usize) ![]const bool {
        const inside = try arena.alloc(bool, self.files.len);
        @memset(inside, false);
        inside[index] = true;
        var next = self.order.len;
        while (next > 0) {
            next -= 1;
            const file = self.order[next];
            if (!inside[file]) continue;
            for (self.files[file].imports) |target| if (target == .module) {
                inside[target.module] = true;
            };
        }
        return inside;
    }
};

pub const Parsed = struct {
    program: ?ast.Program,
    diagnostics: []const diag.Diagnostic = &.{},
};

const ParseClosure = struct {
    buffer: []u8 = &.{},
    end: usize = 0,
    lines: std.ArrayList(u32) = .empty,
    ranges: std.ArrayList(source_mod.File) = .empty,
    parsed: std.ArrayList(Parsed) = .empty,
    next_id: u32 = 0,
    patterns: @import("regex_literal.zig").Patterns = .init(std.heap.page_allocator),

    fn deinit(self: *ParseClosure) void {
        self.patterns.deinit();
        self.* = undefined;
    }

    fn source(self: ParseClosure) source_mod.Source {
        return .{
            .path = self.ranges.items[0].path,
            .text = self.buffer[0..self.end],
            .line_starts = self.lines.items,
            .files = self.ranges.items,
        };
    }

    fn parse(self: *ParseClosure, arena: std.mem.Allocator, file: *File) Error!?ast.Program {
        const text = if (std.unicode.utf8ValidateSlice(file.text)) file.text else text: {
            file.invalid_utf8_offset = @intCast(source_mod.invalidUtf8Offset(file.text));
            break :text try source_mod.lossyUtf8(arena, file.text);
        };
        if (self.ranges.getLastOrNull()) |previous| {
            if (previous.start == previous.end or self.buffer[self.end - 1] != '\n') {
                self.buffer[self.end] = '\n';
                self.end += 1;
            }
        }
        const needed = self.end + text.len + 1;
        const limit = std.math.maxInt(u32) - 1;
        if (needed > limit) return error.SourceTooLarge;
        if (needed > self.buffer.len) {
            // AST tokens may still point into the previous arena-backed buffer.
            const buffer = try arena.alloc(u8, @min(limit, @max(needed, self.buffer.len * 2)));
            @memcpy(buffer[0..self.end], self.buffer[0..self.end]);
            self.buffer = buffer;
        }

        const start: u32 = @intCast(self.end);
        @memcpy(self.buffer[self.end..][0..text.len], text);
        self.end += text.len;
        const range: source_mod.File = .{
            .path = file.display,
            .start = start,
            .end = @intCast(self.end),
            .first_line = @intCast(self.lines.items.len),
        };
        try self.ranges.append(arena, range);
        try self.lines.append(arena, start);
        for (text, 0..) |byte, i| {
            if (byte == '\n' and i + 1 < text.len) try self.lines.append(arena, start + @as(u32, @intCast(i + 1)));
        }

        var diagnostics: diag.List = .{ .arena = arena };
        const prep_profile = @import("prep_profile.zig");
        const parse_start = if (prep_profile.current.active) prep_profile.cpuNs() else 0;
        const program = if (file.invalid_utf8_offset == null)
            try parser.parseFileSharing(arena, self.source(), range, self.next_id, &diagnostics, &self.patterns)
        else
            null;
        if (prep_profile.current.active) prep_profile.current.parse_cpu_ns += prep_profile.cpuNs() -| parse_start;
        if (program) |p| self.next_id = p.expr_count;
        try self.parsed.append(arena, .{ .program = program, .diagnostics = diagnostics.items.items });
        return program;
    }

    fn finish(self: *ParseClosure, arena: std.mem.Allocator, files: []const File, order: []const u32) Error!Loaded {
        if (files.len == 1) {
            if (self.end != 0 and self.buffer[self.end - 1] == '\n') try self.lines.append(arena, @intCast(self.end));
        } else {
            const last = self.ranges.getLast();
            if (last.start == last.end or self.buffer[self.end - 1] != '\n') {
                self.buffer[self.end] = '\n';
                self.end += 1;
            }
        }
        return .{ .files = files, .order = order, .source = self.source(), .parsed = self.parsed.items, .expr_count = self.next_id };
    }
};

pub const LoadResult = union(enum) {
    loaded: Loaded,
    project_error: []const u8,
};

/// Identifies the resolved closure, including import edges, every file's
/// bytes and the evidence for its identity spelling. A cached module image
/// cannot mistake a lexical fallback for a later canonical observation.
pub fn fingerprint(loaded: Loaded) [32]u8 {
    var hash: std.crypto.hash.sha2.Sha256 = .init(.{});
    const file_count: u64 = @intCast(loaded.files.len);
    hash.update(std.mem.asBytes(&file_count));
    for (loaded.files) |file| {
        hashField(&hash, file.absolute);
        hash.update(&.{@intFromEnum(file.origin)});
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

/// A standard module whose functions are, at least in part, XSH source.
pub const Embedded = enum {
    template,
    sqlite,

    fn text(module: Embedded) []const u8 {
        return switch (module) {
            .template => @embedFile("stdlib/template.xsh"),
            .sqlite => @embedFile("stdlib/sqlite.xsh"),
        };
    }

    /// Whether a file can name a function that the source of this module defines.
    fn usedBy(module: Embedded, source: []const u8) bool {
        return switch (module) {
            .template => std.mem.indexOf(u8, source, "template") != null,
            .sqlite => for ([_][]const u8{ "sqlite.rows", "sqlite.migrate", "sqlite.check" }) |name| {
                if (std.mem.indexOf(u8, source, name) != null) break true;
            } else false,
        };
    }

    /// The function `module.name`, when XSH source defines it.
    pub fn defining(module: []const u8, name: []const u8) ?Embedded {
        const functions = [_]struct { Embedded, []const u8 }{
            .{ .template, "render" }, .{ .sqlite, "rows" }, .{ .sqlite, "migrate" }, .{ .sqlite, "check" },
        };
        for (functions) |function| {
            if (std.mem.eql(u8, module, @tagName(function[0])) and std.mem.eql(u8, name, function[1])) return function[0];
        }
        return null;
    }
};

/// Appends the embedded modules that `files` use and returns the index of the first.
fn appendEmbedded(arena: std.mem.Allocator, files: *std.ArrayList(File)) Error!u32 {
    const first: u32 = @intCast(files.items.len);
    for (std.enums.values(Embedded)) |module| {
        for (files.items[0..first]) |file| {
            if (file.invalid_utf8_offset == null and module.usedBy(file.text)) break;
        } else continue;
        const path = try std.fmt.allocPrint(arena, "<stdlib/{t}.xsh>", .{module});
        try files.append(arena, .{
            .display = path,
            .import_path = path,
            .absolute = path,
            .origin = .builtin,
            .text = module.text(),
            .imports = &.{},
            .embedded = module,
        });
    }
    return first;
}

/// User-importable libraries, at the pinned XSH compatibility revision.
pub const Library = enum {
    git,
    redact,

    fn named(segments: []const []const u8) ?Library {
        if (segments.len != 2 or !std.mem.eql(u8, segments[0], "stdlib")) return null;
        return std.meta.stringToEnum(Library, segments[1]);
    }

    fn text(self: Library) []const u8 {
        return switch (self) {
            .git => @embedFile("stdlib/git.xsh"),
            .redact => @embedFile("stdlib/redact.xsh"),
        };
    }
};

pub fn isStandard(name: []const u8) bool {
    var lines = std.mem.tokenizeScalar(u8, standard_names, '\n');
    while (lines.next()) |line| {
        if (line[0] != '#' and std.mem.eql(u8, line, name)) return true;
    }
    return false;
}

/// `text` as a program of one file, without reading anything: each `use`
/// names a standard module or is missing.
pub fn alone(arena: std.mem.Allocator, path: []const u8, text: []const u8) Error!Loaded {
    var files: std.ArrayList(File) = .empty;
    try files.append(arena, .{ .display = path, .import_path = path, .absolute = path, .text = text, .imports = &.{} });
    var closure: ParseClosure = .{};
    defer closure.deinit();
    const uses = try discoverUses(arena, try closure.parse(arena, &files.items[0]));
    const imports = try arena.alloc(Target, uses.len);
    for (uses, imports) |segments, *target| {
        target.* = if (segments.len == 1 and isStandard(segments[0])) .standard else .{ .missing = &.{} };
    }
    files.items[0].imports = imports;
    const embedded = try appendEmbedded(arena, &files);
    for (files.items[embedded..]) |*file| _ = try closure.parse(arena, file);
    const order = try arena.alloc(u32, files.items.len);
    for (order[0 .. order.len - 1], embedded..) |*index, file| index.* = @intCast(file);
    order[order.len - 1] = 0;
    return closure.finish(arena, files.items, order);
}

/// Replaces the first `texts.len` files in load order, starting at the entry.
/// The result borrows paths, imports and text. Changed use edges return null.
pub fn reparse(arena: std.mem.Allocator, loaded: Loaded, texts: []const []const u8) Error!?Loaded {
    if (loaded.files.len == 0 or loaded.files.len != loaded.parsed.len or texts.len > loaded.files.len) return null;
    const files = try arena.dupe(File, loaded.files);
    for (texts, 0..) |text, i| files[i].text = text;
    var closure: ParseClosure = .{};
    defer closure.deinit();
    for (files, loaded.parsed) |*file, before| {
        file.invalid_utf8_offset = null;
        const uses = try discoverUses(arena, try closure.parse(arena, file));
        const original = try discoverUses(arena, before.program);
        if (uses.len != original.len or uses.len != file.imports.len) return null;
        for (uses, original) |use, original_use| {
            if (use.len != original_use.len) return null;
            for (use, original_use) |segment, original_segment| if (!std.mem.eql(u8, segment, original_segment)) return null;
        }
    }
    const order = try arena.dupe(u32, loaded.order);
    const reparsed = try closure.finish(arena, files, order);
    return reparsed;
}

/// Which files import which, for a command over many scripts: every file is
/// read once for each set of directories that its importers search.
pub const Graph = struct {
    arena: std.mem.Allocator,
    io: std.Io,
    cwd: []const u8,
    module_path: ?[]const u8,
    projects: std.StringHashMapUnmanaged(*Project) = .empty,

    const Project = struct {
        search: []const []const u8,
        files: std.ArrayList(File) = .empty,
        expanded: usize = 0,
    };

    pub const Node = struct {
        project: *const Project,
        index: u32,

        pub fn file(self: Node) File {
            return self.project.files.items[self.index];
        }

        /// The file and everything that it imports, in the order in which
        /// `load` finds them.
        pub fn closure(self: Node, arena: std.mem.Allocator) error{OutOfMemory}![]const Node {
            const seen = try arena.alloc(bool, self.project.files.items.len);
            @memset(seen, false);
            var nodes: std.ArrayList(Node) = .empty;
            seen[self.index] = true;
            try nodes.append(arena, self);
            var next: usize = 0;
            while (next < nodes.items.len) : (next += 1) for (nodes.items[next].file().imports) |target| {
                if (target != .module or seen[target.module]) continue;
                seen[target.module] = true;
                try nodes.append(arena, .{ .project = self.project, .index = target.module });
            };
            return nodes.items;
        }
    };

    /// The node of a script that a command names. A script that cannot be
    /// read, or whose project configuration is invalid, has none.
    pub fn node(self: *Graph, path: []const u8) Error!?Node {
        const arena = self.arena;
        const text = std.Io.Dir.cwd().readFileAlloc(self.io, path, arena, .limited(64 * 1024 * 1024)) catch |failure| switch (failure) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return null,
        };
        const entry_abs = try absolute(arena, self.cwd, path);
        var search: std.ArrayList([]const u8) = .empty;
        if (self.module_path) |list| {
            var dirs = std.mem.tokenizeScalar(u8, list, ':');
            while (dirs.next()) |dir| try search.append(arena, dir);
        }
        if (try projectRoots(arena, self.io, self.cwd, path, entry_abs, &search, null, null) != null) return null;
        const slot = try self.projects.getOrPut(arena, try std.mem.join(arena, "\x00", search.items));
        if (!slot.found_existing) {
            slot.value_ptr.* = try arena.create(Project);
            slot.value_ptr.*.* = .{ .search = search.items };
        }
        const project = slot.value_ptr.*;
        const observed = try identityInfo(arena, self.io, entry_abs);
        const key = observed.path;
        const index: u32 = for (project.files.items, 0..) |file, i| {
            if (std.mem.eql(u8, file.absolute, key)) break @intCast(i);
        } else new: {
            try project.files.append(arena, .{ .display = try diagnosticPath(arena, self.cwd, path), .import_path = path, .absolute = key, .origin = observed.kind, .text = text, .imports = &.{} });
            break :new @intCast(project.files.items.len - 1);
        };
        var import_paths: std.ArrayList(ImportPath) = .empty;
        var absent_paths: std.ArrayList([]const u8) = .empty;
        while (project.expanded < project.files.items.len) : (project.expanded += 1) {
            const importer = project.expanded;
            var state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
            defer state.deinit();
            var parsing: ParseClosure = .{};
            defer parsing.deinit();
            var file = project.files.items[importer];
            const uses = try discoverUses(state.allocator(), try parsing.parse(state.allocator(), &file));
            const imports = try arena.alloc(Target, uses.len);
            for (uses, imports) |segments, *target| {
                target.* = try resolve(arena, self.io, self.cwd, &project.files, importer, segments, project.search, &import_paths, &absent_paths, null, null);
            }
            project.files.items[importer].imports = imports;
        }
        return .{ .project = project, .index = index };
    }
};

/// The program of one imported file: an empty entry, the file and what it
/// imports, in their former order. A changed text of the file can be checked
/// with `reparse` in it without the files that don't matter to it.
pub const FileClosure = struct { loaded: Loaded, file: u32 };

pub fn fileClosure(arena: std.mem.Allocator, loaded: Loaded, file: u32) Error!FileClosure {
    const indices = try arena.alloc(?u32, loaded.files.len);
    @memset(indices, null);
    var pending: std.ArrayList(u32) = .empty;
    indices[file] = 0;
    try pending.append(arena, file);
    while (pending.pop()) |index| for (loaded.files[index].imports) |target| {
        if (target != .module or indices[target.module] != null) continue;
        indices[target.module] = 0;
        try pending.append(arena, target.module);
    };
    var files: std.ArrayList(File) = .empty;
    try files.append(arena, .{ .display = "", .import_path = "", .absolute = "", .text = "", .imports = &.{} });
    for (loaded.files, indices) |original, *index| {
        if (original.embedded != null) index.* = 0;
        if (index.* == null) continue;
        index.* = @intCast(files.items.len);
        try files.append(arena, original);
    }
    for (files.items) |*copy| {
        const imports = try arena.dupe(Target, copy.imports);
        for (imports) |*target| {
            if (target.* == .module) target.* = .{ .module = indices[target.module].? };
        }
        copy.imports = imports;
    }
    var order: std.ArrayList(u32) = .empty;
    for (loaded.order) |index| if (indices[index]) |kept| try order.append(arena, kept);
    try order.append(arena, 0);
    var closure: ParseClosure = .{};
    defer closure.deinit();
    for (files.items) |*copy| _ = try closure.parse(arena, copy);
    return .{ .loaded = try closure.finish(arena, files.items, order.items), .file = indices[file].? };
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
) Error!LoadResult {
    var files: std.ArrayList(File) = .empty;
    const entry_abs = try absolute(arena, cwd, entry_path);
    const display = try diagnosticPath(arena, cwd, entry_path);
    if (!std.unicode.utf8ValidateSlice(entry_text)) return .{ .loaded = try alone(arena, display, entry_text) };
    const observed = try identityInfo(arena, io, entry_abs);
    try files.append(arena, .{ .display = display, .import_path = entry_path, .absolute = observed.path, .origin = observed.kind, .text = entry_text, .imports = &.{} });

    var search: std.ArrayList([]const u8) = .empty;
    var config_files: std.ArrayList(ConfigFile) = .empty;
    var import_paths: std.ArrayList(ImportPath) = .empty;
    var absent_paths: std.ArrayList([]const u8) = .empty;
    if (module_path) |list| {
        var dirs = std.mem.tokenizeScalar(u8, list, ':');
        while (dirs.next()) |dir| try search.append(arena, dir);
    }
    if (try projectRoots(arena, io, cwd, entry_path, entry_abs, &search, &config_files, &absent_paths)) |message| return .{ .project_error = message };

    var closure: ParseClosure = .{};
    defer closure.deinit();
    var next: usize = 0;
    while (next < files.items.len) : (next += 1) {
        const uses = try discoverUses(arena, try closure.parse(arena, &files.items[next]));
        const imports = try arena.alloc(Target, uses.len);
        for (uses, imports) |segments, *target| {
            target.* = try resolve(arena, io, cwd, &files, next, segments, search.items, &import_paths, &absent_paths, null, null);
        }
        files.items[next].imports = imports;
    }

    const embedded = try appendEmbedded(arena, &files);
    for (files.items[embedded..]) |*file| _ = try closure.parse(arena, file);
    var order: std.ArrayList(u32) = .empty;
    const state = try arena.alloc(enum { new, visiting, done }, files.items.len);
    @memset(state, .new);
    for (embedded..files.items.len) |index| try visit(arena, files.items, state, &order, @intCast(index));
    try visit(arena, files.items, state, &order, 0);
    var loaded = try closure.finish(arena, files.items, order.items);
    loaded.config_files = config_files.items;
    loaded.import_paths = import_paths.items;
    loaded.absent_paths = absent_paths.items;
    return .{ .loaded = loaded };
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

fn discoverUses(arena: std.mem.Allocator, parsed: ?ast.Program) error{OutOfMemory}![]const []const []const u8 {
    const program = parsed orelse return &.{};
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
    import_paths: *std.ArrayList(ImportPath),
    absent_paths: *std.ArrayList([]const u8),
    root: ?RootBoundary,
    found: ?*?[]const u8,
) Error!Target {
    if (segments.len == 1 and isStandard(segments[0])) return .standard;
    const library = Library.named(segments);
    var copies: std.ArrayList(ImportPath) = .empty;
    const relative = try std.mem.concat(arena, u8, &.{ try std.mem.join(arena, "/", segments), ".xsh" });
    const importer_file = files.items[importer];
    const beside = std.fs.path.dirname(importer_file.import_path) orelse "";
    var candidates: std.ArrayList([]const u8) = .empty;
    for (0..search.len + 1) |i| {
        const dir = if (i == 0) beside else search[i - 1];
        const candidate = try std.fs.path.join(arena, &.{ dir, relative });
        if (std.mem.eql(u8, std.fs.path.basename(candidate), std.fs.path.basename(importer_file.import_path)) and
            std.mem.eql(u8, try absoluteSpelling(arena, cwd, candidate), try absoluteSpelling(arena, cwd, importer_file.import_path))) continue;
        if (for (candidates.items) |previous| {
            if (std.mem.eql(u8, previous, candidate)) break true;
        } else false) continue;
        try candidates.append(arena, candidate);
        const path = try absolute(arena, cwd, candidate);
        const observed = try identityInfo(arena, io, path);
        const key = observed.path;
        if (root) |boundary| {
            if (relativeBelow(boundary.path, key) == null) return .{ .read_error = try std.fmt.allocPrint(arena, "module is outside the module root: `{s}`", .{key}) };
        }
        if (library == null and root == null) for (files.items, 0..) |existing, index| {
            if (!std.mem.eql(u8, existing.absolute, key)) continue;
            try import_paths.append(arena, .{ .path = path, .file = @intCast(index) });
            return .{ .module = @intCast(index) };
        };
        const read: RootRead = if (root) |boundary| try readBelowRoot(arena, io, boundary, path) else read: {
            const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(64 * 1024 * 1024)) catch |failure| switch (failure) {
                error.OutOfMemory => return error.OutOfMemory,
                error.FileNotFound, error.NotDir => break :read .absent,
                else => break :read .{ .failure = @errorName(failure) },
            };
            break :read .{ .source = .{ .text = bytes, .canonical = key, .origin = observed.kind } };
        };
        const input = switch (read) {
            .absent => {
                try absent_paths.append(arena, path);
                continue;
            },
            .failure => |message| return .{ .read_error = try std.fmt.allocPrint(arena, "`{s}`: {s}", .{ candidate, message }) },
            .source => |input| input,
        };
        if (library) |lib| {
            if (!std.mem.eql(u8, input.text, lib.text())) return .{ .read_error = try std.fmt.allocPrint(arena, "`stdlib.{0t}` is `stdlib/{0t}.xsh` inside this XSH executable, and `{1s}` is another module of that name; rename the file", .{ lib, candidate }) };
            try copies.append(arena, .{ .path = path, .file = 0, .canonical = input.canonical });
            continue;
        }
        if (found) |out| out.* = candidate;
        for (files.items, 0..) |existing, index| {
            if (!std.mem.eql(u8, existing.absolute, input.canonical)) continue;
            try import_paths.append(arena, .{ .path = path, .file = @intCast(index) });
            return .{ .module = @intCast(index) };
        }
        const display = try diagnosticPath(arena, cwd, candidate);
        const index: u32 = @intCast(files.items.len);
        try files.append(arena, .{ .display = display, .import_path = candidate, .absolute = input.canonical, .origin = input.origin, .text = input.text, .imports = &.{} });
        try import_paths.append(arena, .{ .path = path, .file = index });
        return .{ .module = index };
    }
    if (library) |lib| {
        const key = try std.fmt.allocPrint(arena, "<xsh-library:{t}>", .{lib});
        const index: u32 = for (files.items, 0..) |file, i| {
            if (std.mem.eql(u8, file.absolute, key)) break @intCast(i);
        } else new: {
            try files.append(arena, .{ .display = key, .import_path = key, .absolute = key, .origin = .builtin, .text = lib.text(), .library = lib, .imports = &.{} });
            break :new @intCast(files.items.len - 1);
        };
        for (copies.items) |copy| try import_paths.append(arena, .{ .path = copy.path, .file = index, .canonical = copy.canonical });
        return .{ .module = index };
    }
    return .{ .missing = candidates.items };
}

/// One resolved edge, retaining the spelling that won the shared search.
pub const GraphEdge = struct {
    found: ?[]const u8 = null,
    cycle: ?[]const u8 = null,
};

pub const RootGraph = struct {
    loaded: Loaded,
    entries: []const u32,
};

pub const RootResult = union(enum) {
    graph: RootGraph,
    failure: []const u8,
};

const RootRead = union(enum) {
    source: struct { text: []const u8, canonical: []const u8, origin: OriginKind },
    absent,
    failure: []const u8,
};

/// The plain path of a file below a canonical root, not the root itself.
pub fn graphRelative(root: []const u8, path: []const u8) ?[]const u8 {
    const relative = relativeBelow(root, path) orelse return null;
    if (std.mem.eql(u8, relative, ".")) return null;
    return relative;
}

pub fn readError(failure: anyerror) []const u8 {
    return switch (failure) {
        error.FileNotFound => "No such file or directory (os error 2)",
        error.NotDir => "Not a directory (os error 20)",
        error.IsDir => "Is a directory (os error 21)",
        error.AccessDenied, error.PermissionDenied => "Permission denied (os error 13)",
        else => @errorName(failure),
    };
}

const RootBoundary = struct {
    path: []const u8,
    fd: std.posix.fd_t,
};

/// Canonical spelling is only a discovery/diagnostic hint. Every source is
/// actually acquired beneath the same held root descriptor, O_PATH-pinned and
/// admitted as regular before reopening that inode read-only. Even a concurrent
/// substitution with a FIFO or device cannot be opened for I/O.
fn readBelowRoot(arena: std.mem.Allocator, io: std.Io, root: RootBoundary, path: []const u8) Error!RootRead {
    const before = std.Io.Dir.cwd().realPathFileAlloc(io, path, arena) catch |failure| switch (failure) {
        error.OutOfMemory => return error.OutOfMemory,
        error.FileNotFound, error.NotDir => return .absent,
        else => return .{ .failure = readError(failure) },
    };
    const relative = graphRelative(root.path, before) orelse return .{ .failure = try std.fmt.allocPrint(arena, "module is outside the module root: `{s}`", .{before}) };
    const fd = rootfs.confine.openRegular(root.fd, relative) catch |failure| switch (failure) {
        error.FileNotFound, error.NotDir => return .absent,
        error.NotRegular => return .{ .failure = "not a regular source file" },
        error.RegularOpenUnavailable => return .{ .failure = "regular source acquisition unavailable on this platform or proc mount" },
        error.IdentityChanged => return .{ .failure = "source descriptor identity changed" },
        else => return .{ .failure = readError(failure) },
    };
    const file: std.Io.File = .{ .handle = fd, .flags = .{ .nonblocking = true } };
    defer file.close(io);
    var path_buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const canonical_len = file.realPath(io, &path_buffer) catch |failure| return .{ .failure = readError(failure) };
    const canonical = path_buffer[0..canonical_len];
    if (graphRelative(root.path, canonical) == null) return .{ .failure = try std.fmt.allocPrint(arena, "module is outside the module root: `{s}`", .{canonical}) };
    var buffer: [8192]u8 = undefined;
    var reader = file.reader(io, &buffer);
    const bytes = reader.interface.allocRemaining(arena, .limited(64 * 1024 * 1024)) catch |failure| switch (failure) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return .{ .failure = readError(failure) },
    };
    return .{ .source = .{ .text = bytes, .canonical = try arena.dupe(u8, canonical), .origin = .descriptor } };
}

/// Root-only discovery uses the execution loader's source parser and import
/// resolver but omits environment/project roots, type checking and execution.
/// A DFS preserves the first physical identity's importer spelling, including
/// when multiple entries or contained aliases name one file.
pub fn loadRootGraph(arena: std.mem.Allocator, io: std.Io, root: []const u8, entries: []const []const u8) Error!RootResult {
    if (comptime builtin.os.tag != .linux or @sizeOf(c_long) != 8)
        return .{ .failure = "regular source acquisition unavailable on this platform\n" };
    const anchor = rootfs.Root.openSearchable(root) catch |failure|
        return .{ .failure = try std.fmt.allocPrint(arena, "cannot open module root `{s}`: {s}\n", .{ root, readError(failure) }) };
    defer anchor.close();
    const root_file: std.Io.File = .{ .handle = anchor.fd, .flags = .{ .nonblocking = false } };
    var root_buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const root_len = root_file.realPath(io, &root_buffer) catch |failure|
        return .{ .failure = try std.fmt.allocPrint(arena, "cannot authenticate module root `{s}`: {s}\n", .{ root, readError(failure) }) };
    if (!std.mem.eql(u8, root, root_buffer[0..root_len])) return .{ .failure = "module root identity changed\n" };
    const boundary: RootBoundary = .{ .path = root, .fd = anchor.fd };
    var files: std.ArrayList(File) = .empty;
    var closure: ParseClosure = .{};
    defer closure.deinit();
    var entry_ids: std.ArrayList(u32) = .empty;
    var order: std.ArrayList(u32) = .empty;
    var observations: std.ArrayList(ImportPath) = .empty;
    var absent: std.ArrayList([]const u8) = .empty;
    var stack: std.ArrayList(GraphFrame) = .empty;
    for (entries) |entry| {
        const path = try std.fs.path.join(arena, &.{ root, entry });
        const input = switch (try readBelowRoot(arena, io, boundary, path)) {
            .source => |input| input,
            .absent => return .{ .failure = try std.fmt.allocPrint(arena, "cannot read entry `{s}`: No such file or directory (os error 2)\n", .{entry}) },
            .failure => |reason| return .{ .failure = try std.fmt.allocPrint(arena, "cannot read entry `{s}`: {s}\n", .{ entry, reason }) },
        };
        const index: u32 = for (files.items, 0..) |file, i| {
            if (std.mem.eql(u8, file.absolute, input.canonical)) break @intCast(i);
        } else new: {
            const stat = std.Io.Dir.cwd().statFile(io, path, .{ .follow_symlinks = false }) catch null;
            const importer = if (stat != null and stat.?.kind == .sym_link) input.canonical else path;
            try files.append(arena, .{ .display = importer, .import_path = importer, .absolute = input.canonical, .origin = input.origin, .text = input.text, .imports = &.{} });
            const id: u32 = @intCast(files.items.len - 1);
            try pushGraphFrame(arena, &closure, &files, &stack, id);
            break :new id;
        };
        try entry_ids.append(arena, index);
        while (stack.items.len != 0) {
            const frame = stack.getLast();
            if (frame.next == frame.uses.len) {
                _ = stack.pop();
                try order.append(arena, frame.file);
                continue;
            }
            stack.items[stack.items.len - 1].next += 1;
            const i = frame.next;
            const edges = files.items[frame.file].graph_edges;
            const target = try resolve(arena, io, root, &files, frame.file, frame.uses[i], &.{root}, &observations, &absent, boundary, &edges[i].found);
            files.items[frame.file].imports[i] = target;
            if (target != .module) continue;
            const id = target.module;
            for (stack.items, 0..) |active, depth| {
                if (active.file != id) continue;
                var members: std.ArrayList([]const u8) = .empty;
                for (stack.items[depth..]) |member| try members.append(arena, try std.fmt.allocPrint(arena, "`{s}`", .{files.items[member.file].display}));
                try members.append(arena, try std.fmt.allocPrint(arena, "`{s}`", .{files.items[id].display}));
                edges[i].cycle = try std.mem.join(arena, " imports ", members.items);
                files.items[frame.file].imports[i] = .cycle;
                break;
            } else if (id >= closure.parsed.items.len) {
                try pushGraphFrame(arena, &closure, &files, &stack, id);
            }
        }
    }
    return .{ .graph = .{ .loaded = try closure.finish(arena, files.items, order.items), .entries = entry_ids.items } };
}

const GraphFrame = struct {
    file: u32,
    uses: []const []const []const u8,
    next: usize = 0,
};

fn pushGraphFrame(arena: std.mem.Allocator, closure: *ParseClosure, files: *std.ArrayList(File), stack: *std.ArrayList(GraphFrame), id: u32) Error!void {
    const file = &files.items[id];
    const program = try closure.parse(arena, file);
    const uses = try discoverUses(arena, if (closure.parsed.items[id].diagnostics.len == 0) program else null);
    file.imports = try arena.alloc(Target, uses.len);
    file.graph_edges = try arena.alloc(GraphEdge, uses.len);
    @memset(file.graph_edges, .{});
    try stack.append(arena, .{ .file = id, .uses = uses });
}

/// `path` with symbolic links resolved, allocated in `arena`, or `path`
/// itself when it cannot be resolved: Rust XSH falls back to the lexical
/// path for any canonicalization failure, and a missing file is reported
/// when it is read.
fn identity(arena: std.mem.Allocator, io: std.Io, path: []const u8) error{OutOfMemory}![]const u8 {
    return (try identityInfo(arena, io, path)).path;
}

const Origin = struct { path: []const u8, kind: OriginKind };

fn identityInfo(arena: std.mem.Allocator, io: std.Io, path: []const u8) error{OutOfMemory}!Origin {
    const canonical = std.Io.Dir.cwd().realPathFileAlloc(io, path, arena) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return .{ .path = path, .kind = .lexical_fallback },
    };
    return .{ .path = canonical, .kind = .realpath_observed };
}

/// XSH_MODULE_PATH for the xsh children of the tests in `entry_path`: the
/// inherited `module_path` entries, then that file's project module roots
/// as absolute paths, without adding repeats. No overlay is installed
/// when there are no entries or a configured path cannot be encoded.
pub fn childModulePath(arena: std.mem.Allocator, io: std.Io, cwd: []const u8, entry_path: []const u8, module_path: ?[]const u8) error{OutOfMemory}!?[]const u8 {
    var entries: std.ArrayList([]const u8) = .empty;
    if (module_path) |list| {
        var dirs = std.mem.splitScalar(u8, list, ':');
        while (dirs.next()) |dir| try entries.append(arena, dir);
    }
    var roots: std.ArrayList([]const u8) = .empty;
    if (try projectRoots(arena, io, cwd, entry_path, try absolute(arena, cwd, entry_path), &roots, null, null) == null) {
        for (roots.items) |root| {
            const full = try absolute(arena, cwd, root);
            if (std.mem.indexOfScalar(u8, full, ':') != null) return null;
            for (entries.items) |entry| {
                if (std.mem.eql(u8, entry, full)) break;
            } else try entries.append(arena, full);
        }
    }
    if (entries.items.len == 0) return null;
    const joined = try std.mem.join(arena, ":", entries.items);
    return joined;
}

fn absolute(arena: std.mem.Allocator, cwd: []const u8, path: []const u8) error{OutOfMemory}![]const u8 {
    return std.fs.path.resolvePosix(arena, &.{ cwd, path });
}

fn diagnosticPath(arena: std.mem.Allocator, cwd: []const u8, path: []const u8) Error![]const u8 {
    if (std.mem.indexOfScalar(u8, path, '/') == null) return path;
    return absoluteSpelling(arena, cwd, path);
}

fn absoluteSpelling(arena: std.mem.Allocator, cwd: []const u8, path: []const u8) Error![]const u8 {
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
fn projectRoots(
    arena: std.mem.Allocator,
    io: std.Io,
    cwd: []const u8,
    entry: []const u8,
    entry_abs: []const u8,
    out: *std.ArrayList([]const u8),
    config_files: ?*std.ArrayList(ConfigFile),
    absent_paths: ?*std.ArrayList([]const u8),
) error{OutOfMemory}!?[]const u8 {
    var dir = std.fs.path.dirname(entry_abs) orelse "/";
    while (true) {
        const config_path = try std.fs.path.join(arena, &.{ dir, "xsht-config.ini" });
        const stat = std.Io.Dir.cwd().statFile(io, config_path, .{}) catch null;
        if (stat != null and stat.?.kind == .file) {
            const shown_dir = if (!std.fs.path.isAbsolutePosix(entry))
                relativeBelow(cwd, dir) orelse dir
            else
                dir;
            const shown_path = try std.fs.path.join(arena, &.{ shown_dir, "xsht-config.ini" });
            const config = std.Io.Dir.cwd().readFileAlloc(io, config_path, arena, .limited(1024 * 1024)) catch |err| switch (err) {
                // Removed since the stat: absent, so the search continues above.
                error.FileNotFound => {
                    if (absent_paths) |list| try list.append(arena, config_path);
                    dir = std.fs.path.dirname(dir) orelse return null;
                    continue;
                },
                error.OutOfMemory => return error.OutOfMemory,
                else => {
                    const message = try std.fmt.allocPrint(arena, "failed to read xsht-config.ini '{s}': {s}", .{ shown_path, @errorName(err) });
                    return message;
                },
            };
            if (config_files) |list| {
                var digest: [32]u8 = undefined;
                @import("prepared_cache.zig").Hash.hash(config, &digest, .{});
                try list.append(arena, .{ .path = config_path, .canonical = try identity(arena, io, config_path), .size = config.len, .digest = digest });
            }
            if (!std.unicode.utf8ValidateSlice(config)) {
                const message = try std.fmt.allocPrint(arena, "failed to read xsht-config.ini '{s}': stream did not contain valid UTF-8", .{shown_path});
                return message;
            }
            switch (try modulePath(arena, config)) {
                .entries => |roots| {
                    for (roots) |root| try out.append(arena, if (std.fs.path.isAbsolutePosix(root)) root else try std.fs.path.join(arena, &.{ shown_dir, root }));
                    return null;
                },
                .invalid_ini => |reason| {
                    const message = try std.fmt.allocPrint(arena, "invalid xsht-config.ini '{s}': {s}", .{ shown_path, reason });
                    return message;
                },
                .module_path_section => {
                    const message = try std.fmt.allocPrint(arena, "invalid xsht-config.ini module_path: expected a list of directories, not a section in '{s}'", .{shown_path});
                    return message;
                },
            }
        } else if (absent_paths) |list| {
            try list.append(arena, config_path);
        }
        const parent = std.fs.path.dirname(dir) orelse return null;
        if (std.mem.eql(u8, parent, dir)) return null;
        dir = parent;
    }
}

fn relativeBelow(cwd: []const u8, path: []const u8) ?[]const u8 {
    if (std.mem.eql(u8, cwd, path)) return ".";
    if (std.mem.eql(u8, cwd, "/")) return path[1..];
    if (path.len > cwd.len and path[cwd.len] == '/' and std.mem.startsWith(u8, path, cwd)) return path[cwd.len + 1 ..];
    return null;
}

const ModulePath = union(enum) {
    entries: []const []const u8,
    invalid_ini: []const u8,
    module_path_section,
};

fn modulePath(arena: std.mem.Allocator, config: []const u8) error{OutOfMemory}!ModulePath {
    var entries: std.ArrayList([]const u8) = .empty;
    var sections: std.StringHashMapUnmanaged(std.StringHashMapUnmanaged(void)) = .empty;
    var section: []const u8 = "";
    var in_section = false;
    var root_keys: std.StringHashMapUnmanaged(void) = .empty;
    var pending_indent: ?usize = null;
    var collecting = false;
    var module_path_section = false;
    var blanks: usize = 0;
    var remaining = config;
    while (remaining.len != 0) {
        const end = std.mem.indexOfAny(u8, remaining, "\r\n") orelse remaining.len;
        const raw = remaining[0..end];
        const terminator: usize = if (std.mem.startsWith(u8, remaining[end..], "\r\n")) 2 else 1;
        remaining = remaining[@min(end + terminator, remaining.len)..];
        const start = std.mem.trimStart(u8, raw, " \t");
        const line = std.mem.trimEnd(u8, start, " \t");
        if (line.len == 0) {
            blanks += 1;
            continue;
        }
        if (line[0] == '#' or line[0] == ';') continue;
        const indent = raw.len - start.len;
        if (pending_indent != null and pending_indent.? < indent) {
            if (collecting) {
                if (entries.items.len == 1 and entries.items[0].len == 0) {
                    entries.items.len = 0;
                } else {
                    try entries.appendNTimes(arena, "", blanks);
                }
                try entries.append(arena, trimConfigComment(line));
            }
            blanks = 0;
            continue;
        }
        blanks = 0;
        pending_indent = null;
        collecting = false;
        if (line[0] == '[') {
            var close: ?usize = null;
            for (line, 0..) |char, i| {
                if (char != ']') continue;
                const rest = std.mem.trimStart(u8, line[i + 1 ..], " \t");
                if (rest.len == 0 or rest[0] == '#' or rest[0] == ';') {
                    close = i;
                    break;
                }
            }
            const section_end = close orelse return .{ .invalid_ini = if (std.mem.indexOfScalar(u8, line, ']') != null)
                "unexpected text after the section header"
            else
                "missing `]` of the section header" };
            section = line[1..section_end];
            in_section = true;
            if (root_keys.contains(section)) return .{ .invalid_ini = try std.fmt.allocPrint(arena, "`{s}` is a key and a section", .{section}) };
            const group = try sections.getOrPut(arena, section);
            if (!group.found_existing) group.value_ptr.* = .empty;
            if (std.mem.eql(u8, section, "module_path")) module_path_section = true;
            continue;
        }
        const delimiter = std.mem.indexOfAny(u8, line, "=:") orelse return .{ .invalid_ini = "expected `=` or `:` after the key" };
        const key = std.mem.trimEnd(u8, line[0..delimiter], " \t");
        if (key.len == 0) return .{ .invalid_ini = "missing key before the delimiter" };
        const keys = if (in_section) sections.getPtr(section).? else &root_keys;
        if ((try keys.getOrPut(arena, key)).found_existing) {
            return .{ .invalid_ini = try std.fmt.allocPrint(arena, "duplicate key `{s}`", .{key}) };
        }
        pending_indent = indent;
        collecting = !in_section and std.mem.eql(u8, key, "module_path");
        if (collecting) try entries.append(arena, try configValue(arena, line[delimiter + 1 ..]));
    }
    if (module_path_section) return .module_path_section;
    return .{ .entries = if (root_keys.contains("module_path")) entries.items else &.{"."} };
}

fn configValue(arena: std.mem.Allocator, raw: []const u8) error{OutOfMemory}![]const u8 {
    const trimmed = std.mem.trimStart(u8, raw, " \t");
    if (trimmed.len > 1 and (trimmed[0] == '"' or trimmed[0] == '\'')) {
        const quote = trimmed[0];
        var end: usize = 1;
        var escapes = false;
        while (end < trimmed.len and trimmed[end] != quote) : (end += 1) {
            if (quote == '"' and escapedConfigByte(trimmed[end..])) {
                escapes = true;
                end += 1;
            }
        }
        if (end < trimmed.len) {
            const rest = std.mem.trimStart(u8, trimmed[end + 1 ..], " \t");
            if (rest.len == 0 or rest[0] == '#' or rest[0] == ';') {
                const value = trimmed[1..end];
                if (!escapes) return value;
                var decoded: std.ArrayList(u8) = .empty;
                var i: usize = 0;
                while (i < value.len) : (i += 1) {
                    if (escapedConfigByte(value[i..])) i += 1;
                    try decoded.append(arena, value[i]);
                }
                return decoded.items;
            }
        }
    }
    return trimConfigComment(raw);
}

fn escapedConfigByte(text: []const u8) bool {
    return text.len > 1 and text[0] == '\\' and (text[1] == '"' or text[1] == '\\');
}

fn trimConfigComment(raw: []const u8) []const u8 {
    var seen_text = false;
    for (raw, 0..) |char, i| {
        if (i != 0 and (raw[i - 1] == ' ' or raw[i - 1] == '\t') and (char == ';' or (char == '#' and seen_text))) {
            return std.mem.trim(u8, raw[0..i], " \t");
        }
        if (char != ' ' and char != '\t') seen_text = true;
    }
    return std.mem.trim(u8, raw, " \t");
}

test "a same-name import skips the importing path before trying the next root" {
    const testing = std.testing;
    var state = std.heap.ArenaAllocator.init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const cwd = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    try tmp.dir.createDir(testing.io, "lib", .default_dir);
    const module = "export const root = \"project\"\n";
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "lib/origin.xsh", .data = module });
    const search = try std.fmt.allocPrint(arena, "{s}:lib", .{cwd});
    const entry = "use origin\nprint ${origin.root}\n";
    const graph = (try load(arena, testing.io, cwd, "origin.xsh", entry, search)).loaded;
    try testing.expectEqual(2, graph.files.len);
    try testing.expectEqualStrings(module, graph.files[1].text);
    try testing.expectEqual(1, graph.files[0].imports[0].module);
    const missing = (try load(arena, testing.io, cwd, "origin.xsh", entry, cwd)).loaded;
    try testing.expectEqual(0, missing.files[0].imports[0].missing.len);
}

test "module_path reads a value and its continuation lines" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const roots = (try modulePath(arena_state.allocator(), "include = dev\nmodule_path = .\n  dev\n  core\nexclude = x\n[lint]\nmodule_path = no\n")).entries;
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

test "root-bound source refuses external and replaced roots before consuming bytes" {
    if (comptime builtin.os.tag != .linux or @sizeOf(c_long) != 8) return error.SkipZigTest;
    const testing = std.testing;
    var state = std.heap.ArenaAllocator.init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDir(io, "root", .default_dir);
    try tmp.dir.writeFile(io, .{ .sub_path = "root/inside.xsh", .data = "print \"inside\"\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "outside.xsh", .data = "unread outside sentinel\n" });
    try tmp.dir.symLink(io, "inside.xsh", "root/alias.xsh", .{});
    try tmp.dir.symLink(io, "../outside.xsh", "root/external.xsh", .{});
    const path = try tmp.dir.realPathFileAlloc(io, "root", arena);
    const anchor = try rootfs.Root.openSearchable(path);
    defer anchor.close();
    const boundary: RootBoundary = .{ .path = path, .fd = anchor.fd };
    const alias = try std.fs.path.join(arena, &.{ path, "alias.xsh" });
    const admitted = try readBelowRoot(arena, io, boundary, alias);
    try testing.expect(admitted == .source);
    try testing.expectEqualStrings("print \"inside\"\n", admitted.source.text);
    try testing.expectEqual(OriginKind.descriptor, admitted.source.origin);

    const external = try std.fs.path.join(arena, &.{ path, "external.xsh" });
    const refused = try readBelowRoot(arena, io, boundary, external);
    try testing.expect(refused == .failure);
    try testing.expect(std.mem.indexOf(u8, refused.failure, "module is outside the module root") != null);
    try testing.expect(std.mem.indexOf(u8, refused.failure, "outside.xsh") != null);
    try testing.expect(std.mem.indexOf(u8, refused.failure, "unread outside sentinel") == null);

    // Replace the ambient root pathname while retaining the original anchor.
    // The old inode can be pinned, but no bytes may be read after its actual
    // resolved location leaves the named root.
    try tmp.dir.rename("root", tmp.dir, "moved", io);
    try tmp.dir.createDir(io, "root", .default_dir);
    try tmp.dir.writeFile(io, .{ .sub_path = "root/inside.xsh", .data = "print \"replacement\"\n" });
    const original_path = try std.fs.path.join(arena, &.{ path, "inside.xsh" });
    const replaced = try readBelowRoot(arena, io, boundary, original_path);
    try testing.expect(replaced == .failure);
    try testing.expect(std.mem.indexOf(u8, replaced.failure, "module is outside the module root") != null);
}

test "module graph origin evidence preserves alias identity and distinct acquisition kinds" {
    const testing = std.testing;
    var state = std.heap.ArenaAllocator.init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const cwd = try tmp.dir.realPathFileAlloc(io, ".", arena);
    try tmp.dir.writeFile(io, .{ .sub_path = "xsht-config.ini", .data = "" });
    const entry = "use origin\nuse shared_alias\nuse left.common\nuse right.common\n";
    try tmp.dir.writeFile(io, .{ .sub_path = "entry.xsh", .data = entry });
    const declaration = "export const marker = 1\n";
    try tmp.dir.writeFile(io, .{ .sub_path = "origin.xsh", .data = declaration });
    try tmp.dir.symLink(io, "origin.xsh", "shared_alias.xsh", .{});
    try tmp.dir.createDir(io, "left", .default_dir);
    try tmp.dir.createDir(io, "right", .default_dir);
    try tmp.dir.writeFile(io, .{ .sub_path = "left/common.xsh", .data = declaration });
    try tmp.dir.writeFile(io, .{ .sub_path = "right/common.xsh", .data = declaration });
    const graph = (try load(arena, io, cwd, "entry.xsh", entry, null)).loaded;
    try testing.expectEqual(@as(usize, 4), graph.files.len);
    try testing.expectEqual(OriginKind.realpath_observed, graph.files[0].origin);
    try testing.expectEqual(OriginKind.realpath_observed, graph.files[1].origin);
    try testing.expectEqualStrings(try tmp.dir.realPathFileAlloc(io, "origin.xsh", arena), graph.files[1].absolute);
    try testing.expectEqual(@as(u32, 1), graph.files[0].imports[0].module);
    try testing.expectEqual(graph.files[0].imports[0].module, graph.files[0].imports[1].module);
    try testing.expectEqual(@as(usize, 4), graph.import_paths.len);
    try testing.expectEqual(graph.import_paths[0].file, graph.import_paths[1].file);
    try testing.expect(!std.mem.eql(u8, graph.import_paths[0].path, graph.import_paths[1].path));
    const left = graph.files[graph.files[0].imports[2].module];
    const right = graph.files[graph.files[0].imports[3].module];
    try testing.expectEqual(OriginKind.realpath_observed, left.origin);
    try testing.expectEqual(OriginKind.realpath_observed, right.origin);
    try testing.expectEqualStrings(left.text, right.text);
    try testing.expectEqualStrings(std.fs.path.basename(left.absolute), std.fs.path.basename(right.absolute));
    try testing.expect(!std.mem.eql(u8, left.absolute, right.absolute));
    const missing_path = try std.fs.path.join(arena, &.{ cwd, "absent.xsh" });
    const missing = try identityInfo(arena, io, missing_path);
    try testing.expectEqual(OriginKind.lexical_fallback, missing.kind);
    try testing.expectEqualStrings(missing_path, missing.path);
    const fallback_graph = (try load(arena, io, cwd, "absent.xsh", "let marker = 1\n", null)).loaded;
    try testing.expectEqual(OriginKind.lexical_fallback, fallback_graph.files[0].origin);
    try testing.expectEqualStrings(missing_path, fallback_graph.files[0].absolute);
    const supplied = try alone(arena, missing_path, "let marker = 1\n");
    try testing.expectEqual(OriginKind.synthetic, supplied.files[0].origin);
    try testing.expectEqualStrings(missing_path, supplied.files[0].absolute);
    const embedded = try alone(arena, "synthetic.xsh", "use template\n");
    try testing.expectEqual(@as(usize, 2), embedded.files.len);
    try testing.expectEqual(OriginKind.synthetic, embedded.files[0].origin);
    try testing.expectEqual(OriginKind.builtin, embedded.files[1].origin);
}

test "module graph fingerprint and file closure retain origin evidence" {
    const testing = std.testing;
    var state = std.heap.ArenaAllocator.init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    // These in-memory substitutions isolate the provenance tag as the only
    // change. They do not claim that a synthetic path acquired authority.
    const graph = try alone(arena, "/synthetic/module.xsh", "let marker = 1\n");
    var changed = graph;
    changed.files = try arena.dupe(File, graph.files);
    var fingerprints: [std.enums.values(OriginKind).len][32]u8 = undefined;
    for (std.enums.values(OriginKind), 0..) |kind, i| {
        changed.files[0].origin = kind;
        fingerprints[i] = fingerprint(changed);
        for (fingerprints[0..i]) |prior| try testing.expect(!std.mem.eql(u8, &prior, &fingerprints[i]));
        const closure = try fileClosure(arena, changed, 0);
        try testing.expectEqual(kind, closure.loaded.files[closure.file].origin);
        try testing.expectEqualStrings(graph.files[0].absolute, closure.loaded.files[closure.file].absolute);
        try testing.expectEqual(OriginKind.synthetic, closure.loaded.files[0].origin);
        const reparsed = (try reparse(arena, changed, &.{changed.files[0].text})).?;
        try testing.expectEqual(kind, reparsed.files[0].origin);
        try testing.expectEqualSlices(u8, &fingerprints[i], &fingerprint(reparsed));
    }
    try testing.expectEqual(OriginKind.synthetic, graph.files[0].origin);
}
