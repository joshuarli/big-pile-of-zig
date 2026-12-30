//! XSH-aligned lazy walking and globbing over `libs/rootfs` descriptors.
//!
//! XSH (`88c37ad`) drives `laputa-ignore 0.4.33` for `fs.walk` and its own
//! component-wise expansion for `Path.glob`/`Path.rglob`. This module pins
//! those observed rules: byte-wise ordering, byte-wise raw names, hidden-file
//! policy, and ignore precedence (custom `.fdignore` above `.ignore` above
//! `.gitignore` above repository and global excludes above inherited rules).
const std = @import("std");
const rootfs = @import("rootfs");
const zlob = @import("zlob_core");

const Io = std.Io;
const Allocator = std.mem.Allocator;
const GitIgnore = zlob.GitIgnore;
const owned_directory = @import("owned_directory.zig");
pub const OwnedDirectory = owned_directory.OwnedDirectory;
pub const PrivateScope = owned_directory.PrivateScope;

pub const Kind = std.Io.File.Kind;

pub const Entry = struct {
    /// Root-relative path with '/' separators and raw bytes.
    path: []const u8,
    /// Basename, a slice of `path`.
    name: []const u8,
    kind: Kind,
};

pub const Emit = enum { all, files, dirs };

pub const Sources = struct {
    gitignore: bool = true,
    dot_ignore: bool = true,
    fdignore: bool = true,
    /// Contents of `core.excludesFile`, anchored at the walk root.
    global_excludes: ?[]const u8 = null,
    /// Contents of `$GIT_DIR/info/exclude`, anchored at the walk root.
    git_exclude: ?[]const u8 = null,
    /// Rules supplied by the caller. Checked deepest, so a negation here
    /// overrides every document below it.
    extra_ignore: ?[]const u8 = null,
};

pub const Options = struct {
    sources: Sources = .{},
    hidden: bool = true,
    emit: Emit = .all,
    exts: []const []const u8 = &.{},
    include_no_ext: bool = false,
    follow_symlinks: bool = false,
    /// XSH's ignore builder never enters a `.git` directory, even when hidden
    /// entries are requested.
    skip_git_dir: bool = true,
    /// Private trusted caller only; never constructed from ignore patterns,
    /// user configuration or the ambient temporary-directory environment.
    /// This is one exact descriptor-qualified subtree of the current root.
    owned_directory: ?OwnedDirectory = null,
};

pub const DiagnosticKind = enum { open, read, stat, pattern };

pub const Diagnostic = struct {
    kind: DiagnosticKind = .read,
    path: []const u8 = &.{},
    message: []const u8 = &.{},
    cause: ?anyerror = null,
};

pub const WalkError = Allocator.Error || error{
    RootNotDirectory,
    DescendFailed,
    EntryFailed,
    NameTooLong,
};

const Scope = struct {
    prefix: []const u8,
    matcher: GitIgnore,
};

/// Directories a walk holds open at once. Opening one more first reads the
/// rest of the oldest open directory into memory and closes it, as XSH's
/// `walkdir` does with its `max_open` limit, so depth does not cost a
/// descriptor per level.
pub const max_open_dirs = 16;

const Pending = struct {
    name: []const u8,
    kind: Io.Dir.StatFileError!Kind,
};

const Source = union(enum) {
    open: struct { dir: Io.Dir, iter: Io.Dir.Iterator },
    buffered: struct {
        items: []Pending,
        index: usize = 0,
        failure: ?Io.Dir.Iterator.Error,
    },
};

const Frame = struct {
    rel: []const u8,
    source: Source,

    fn deinit(frame: *Frame, backing: Allocator, io: Io) void {
        switch (frame.source) {
            .open => |*open| open.dir.close(io),
            .buffered => |buffered| {
                for (buffered.items) |item| backing.free(item.name);
                backing.free(buffered.items);
            },
        }
        backing.free(frame.rel);
        frame.* = undefined;
    }
};

fn openDir(root: rootfs.Root, rel: []const u8) !Io.Dir {
    const fd = try rootfs.confine.open(root.fd, if (rel.len == 0) "." else rel, .dir, 0, false);
    return .{ .handle = fd };
}

/// A lazy pre-order walk. Each `next` performs at most one directory read;
/// ignore documents are loaded only when their directory is entered.
pub const Walker = struct {
    arena: std.heap.ArenaAllocator,
    root: rootfs.Root,
    options: Options,
    stack: std.ArrayList(Frame),
    all_scopes: std.ArrayList(*Scope) = .empty,
    extra: ?GitIgnore = null,
    global: ?GitIgnore = null,
    exclude: ?GitIgnore = null,
    next_index: usize = 0,
    started: bool = false,
    start: []const u8 = "",
    finished: bool = false,
    root_name: []const u8,
    /// Path of the entry `next` last returned; freed by the following call.
    current: ?[]const u8 = null,
    diagnostic: Diagnostic = .{},
    /// A directory that would not open fails after its own entry is returned.
    unopened: bool = false,

    pub fn init(
        backing: Allocator,
        io: Io,
        root: rootfs.Root,
        root_name: []const u8,
        options: Options,
    ) !Walker {
        const alloc = backing;
        const info = try root.stat(io, ".");
        if (info.kind != .directory) return error.RootNotDirectory;
        var self = Walker{
            .arena = std.heap.ArenaAllocator.init(alloc),
            .root = root,
            .options = options,
            .stack = .empty,
            .root_name = try alloc.dupe(u8, std.Io.Dir.path.basename(root_name)),
        };
        errdefer self.deinit(alloc, io);
        self.extra = if (options.sources.extra_ignore) |text| try GitIgnore.parse(backing, text) else null;
        self.global = if (options.sources.global_excludes) |text| try GitIgnore.parse(backing, text) else null;
        self.exclude = if (options.sources.git_exclude) |text| try GitIgnore.parse(backing, text) else null;
        return self;
    }

    /// Walks only the named subtree, with ignore rules from its ancestors
    /// inside `root`. Returned entry paths are relative to `root`.
    pub fn initSubtree(backing: Allocator, io: Io, root: rootfs.Root, path: []const u8, options: Options) !Walker {
        try rootfs.confine.validate(path);
        var self = try init(backing, io, root, path, options);
        errdefer self.deinit(backing, io);
        self.start = try self.arena.allocator().dupe(u8, path);
        try self.loadScopes(backing, io, "");
        for (path, 0..) |byte, index| {
            if (byte == '/' and index != 0) try self.loadScopes(backing, io, path[0..index]);
        }
        return self;
    }

    pub fn deinit(self: *Walker, backing: Allocator, io: Io) void {
        for (self.stack.items) |*frame| frame.deinit(backing, io);
        self.stack.deinit(backing);
        if (self.current) |path| backing.free(path);
        backing.free(self.root_name);
        for (self.all_scopes.items) |scope| {
            scope.matcher.deinit();
            backing.destroy(scope);
        }
        self.all_scopes.deinit(backing);
        if (self.extra) |*matcher| matcher.deinit();
        if (self.global) |*matcher| matcher.deinit();
        if (self.exclude) |*matcher| matcher.deinit();
        self.arena.deinit();
        self.* = undefined;
    }

    fn addScope(self: *Walker, backing: Allocator, path: []const u8, file: []const u8, io: Io) !void {
        var matcher = self.readIgnore(backing, io, path, file) catch |err| switch (err) {
            error.FileNotFound => return,
            else => return err,
        };
        errdefer matcher.deinit();
        const scope = try backing.create(Scope);
        errdefer backing.destroy(scope);
        scope.* = .{ .prefix = try self.arena.allocator().dupe(u8, path), .matcher = matcher };
        try self.all_scopes.append(backing, scope);
    }

    fn loadScopes(self: *Walker, backing: Allocator, io: Io, path: []const u8) !void {
        if (self.options.sources.gitignore) try self.addScope(backing, path, ".gitignore", io);
        if (self.options.sources.dot_ignore) try self.addScope(backing, path, ".ignore", io);
        if (self.options.sources.fdignore) try self.addScope(backing, path, ".fdignore", io);
    }

    fn push(self: *Walker, backing: Allocator, io: Io, rel: []const u8) !void {
        try self.release(backing, io);
        const owned = try backing.dupe(u8, rel);
        const dir = openDir(self.root, owned) catch |err| {
            backing.free(owned);
            return err;
        };
        var frame = Frame{
            .rel = owned,
            .source = .{ .open = .{ .dir = dir, .iter = dir.iterate() } },
        };
        errdefer frame.deinit(backing, io);
        try self.loadScopes(backing, io, owned);
        try self.stack.append(backing, frame);
    }

    /// Keep fewer than `max_open_dirs` descriptors open before another open.
    fn release(self: *Walker, backing: Allocator, io: Io) Allocator.Error!void {
        var open: usize = 0;
        for (self.stack.items) |frame| {
            if (frame.source == .open) open += 1;
        }
        if (open < max_open_dirs) return;
        for (self.stack.items) |*frame| {
            if (frame.source == .open) return self.drain(backing, io, frame);
        }
    }

    fn drain(self: *Walker, backing: Allocator, io: Io, frame: *Frame) Allocator.Error!void {
        const open = &frame.source.open;
        var items: std.ArrayList(Pending) = .empty;
        defer {
            for (items.items) |item| backing.free(item.name);
            items.deinit(backing);
        }
        var failure: ?Io.Dir.Iterator.Error = null;
        while (true) {
            const item = (open.iter.next(io) catch |err| {
                failure = err;
                break;
            }) orelse break;
            if (self.skipped(item.name)) continue;
            const name = try backing.dupe(u8, item.name);
            items.append(backing, .{ .name = name, .kind = self.kindOf(open.dir, io, item) }) catch |err| {
                backing.free(name);
                return err;
            };
        }
        const owned = try items.toOwnedSlice(backing);
        open.dir.close(io);
        frame.source = .{ .buffered = .{ .items = owned, .failure = failure } };
    }

    fn skipped(self: *const Walker, name: []const u8) bool {
        return name.len == 0 or (!self.options.hidden and name[0] == '.');
    }

    /// Asks the file system only when the directory did not say, so an entry
    /// removed after it was listed is still reported, as XSH's walk does.
    fn kindOf(self: *const Walker, dir: Io.Dir, io: Io, item: Io.Dir.Entry) Io.Dir.StatFileError!Kind {
        const follow = self.options.follow_symlinks;
        if (item.kind != .unknown and !(follow and item.kind == .sym_link)) return item.kind;
        const stat = try dir.statFile(io, item.name, .{ .follow_symlinks = follow });
        return stat.kind;
    }

    /// The next unskipped entry of `frame`; its name is valid until the
    /// frame is read or drained again.
    fn pull(self: *Walker, frame: *Frame, io: Io) Io.Dir.Iterator.Error!?Pending {
        switch (frame.source) {
            .open => |*open| while (try open.iter.next(io)) |item| {
                if (self.skipped(item.name)) continue;
                return .{ .name = item.name, .kind = self.kindOf(open.dir, io, item) };
            } else return null,
            .buffered => |*buffered| {
                if (buffered.index == buffered.items.len) {
                    if (buffered.failure) |err| {
                        buffered.failure = null;
                        return err;
                    }
                    return null;
                }
                defer buffered.index += 1;
                return buffered.items[buffered.index];
            },
        }
    }

    fn fail(self: *Walker, kind: DiagnosticKind, path: []const u8, err: anyerror) Allocator.Error!void {
        self.diagnostic = .{
            .kind = kind,
            .path = try self.arena.allocator().dupe(u8, path),
            .message = @errorName(err),
            .cause = err,
        };
    }

    fn readIgnore(self: *Walker, backing: Allocator, io: Io, rel: []const u8, file: []const u8) !GitIgnore {
        const path = if (rel.len == 0)
            try backing.dupe(u8, file)
        else
            try std.Io.Dir.path.join(backing, &.{ rel, file });
        defer backing.free(path);
        const text = try self.root.readAlloc(io, backing, path, 1024 * 1024);
        defer backing.free(text);
        return GitIgnore.parse(backing, text);
    }

    fn verdict(self: *const Walker, rel: []const u8, name: []const u8, kind: Kind) ?bool {
        var answer: ?bool = null;
        if (self.global) |*matcher| answer = matcher.checkInode(rel, name, kind == .directory) orelse answer;
        if (self.exclude) |*matcher| answer = matcher.checkInode(rel, name, kind == .directory) orelse answer;
        for (self.all_scopes.items) |scope| {
            const tail = if (scope.prefix.len == 0)
                rel
            else if (std.mem.startsWith(u8, rel, scope.prefix) and rel.len > scope.prefix.len and rel[scope.prefix.len] == '/')
                rel[scope.prefix.len + 1 ..]
            else
                continue;
            answer = scope.matcher.checkInode(tail, name, kind == .directory) orelse answer;
        }
        if (self.extra) |*matcher| answer = matcher.checkInode(rel, name, kind == .directory) orelse answer;
        return answer;
    }

    /// Post-walk query for a path that may never have been visited. Unlike the
    /// walk's own verdict this includes excluded ancestors: a re-including
    /// rule cannot resurrect a path under a directory that is already ignored.
    pub fn isIgnored(self: *const Walker, rel: []const u8, name: []const u8, kind: Kind) ?bool {
        _ = name;
        var answer: ?bool = null;
        if (self.global) |*matcher| answer = matcher.check(rel, kind == .directory) orelse answer;
        if (self.exclude) |*matcher| answer = matcher.check(rel, kind == .directory) orelse answer;
        for (self.all_scopes.items) |scope| {
            const tail = if (scope.prefix.len == 0)
                rel
            else if (std.mem.startsWith(u8, rel, scope.prefix) and rel.len > scope.prefix.len and rel[scope.prefix.len] == '/')
                rel[scope.prefix.len + 1 ..]
            else
                continue;
            answer = scope.matcher.check(tail, kind == .directory) orelse answer;
        }
        if (self.extra) |*matcher| answer = matcher.check(rel, kind == .directory) orelse answer;
        return answer;
    }

    fn matchesExt(self: *const Walker, name: []const u8) bool {
        if (self.options.exts.len == 0) return true;
        const dot = std.mem.findScalarLast(u8, name, '.') orelse return self.options.include_no_ext;
        if (dot == 0) return self.options.include_no_ext;
        const ext = name[dot + 1 ..];
        for (self.options.exts) |wanted| {
            if (std.mem.eql(u8, wanted, ext)) return true;
        }
        return false;
    }

    fn emitted(self: *const Walker, kind: Kind, name: []const u8) bool {
        return switch (self.options.emit) {
            .all => true,
            .files => if (self.options.follow_symlinks) kind == .file else kind != .directory,
            .dirs => kind == .directory,
        } and self.matchesExt(name);
    }

    /// The next entry in walk order. Its `path` and `name` stay valid until
    /// the following `next` or `deinit`.
    pub fn next(self: *Walker, backing: Allocator, io: Io) WalkError!?Entry {
        if (self.current) |path| backing.free(path);
        self.current = null;
        if (self.finished) return null;
        if (!self.started) {
            self.started = true;
            self.push(backing, io, self.start) catch |err| {
                if (err == error.OutOfMemory) return error.OutOfMemory;
                try self.fail(.open, if (self.start.len == 0) "." else self.start, err);
                return error.DescendFailed;
            };
        }
        while (self.stack.items.len != 0) {
            if (self.unopened) return error.DescendFailed;
            const frame = &self.stack.items[self.stack.items.len - 1];
            const item = (self.pull(frame, io) catch |err| {
                try self.fail(.read, frame.rel, err);
                return error.EntryFailed;
            }) orelse {
                var done = self.stack.pop().?;
                done.deinit(backing, io);
                continue;
            };
            const rel = if (frame.rel.len == 0)
                try backing.dupe(u8, item.name)
            else
                try std.Io.Dir.path.join(backing, &.{ frame.rel, item.name });
            var returned = false;
            defer if (!returned) backing.free(rel);
            const name = rel[rel.len - item.name.len ..];
            var kind = item.kind catch |err| {
                try self.fail(.stat, rel, err);
                return error.EntryFailed;
            };
            if (kind == .sym_link and self.options.follow_symlinks) kind = .directory;
            if (self.verdict(rel, name, kind) orelse false) continue;
            const is_dir = kind == .directory;
            if (is_dir and self.options.skip_git_dir and self.options.sources.gitignore and std.mem.eql(u8, name, ".git")) continue;
            if (is_dir) {
                if (self.options.owned_directory) |scope| {
                    if (scope.matches(self.root, rel)) continue;
                }
                self.push(backing, io, rel) catch |err| {
                    if (err == error.OutOfMemory) return error.OutOfMemory;
                    try self.fail(.open, rel, err);
                    self.unopened = true;
                };
            }
            self.next_index += 1;
            if (!self.emitted(kind, name)) continue;
            returned = true;
            self.current = rel;
            return .{ .path = rel, .name = name, .kind = kind };
        }
        self.finished = true;
        return null;
    }

    pub fn rootEntry(self: *const Walker) Entry {
        return .{ .path = "", .name = self.root_name, .kind = .directory };
    }
};

pub const GlobError = Allocator.Error || error{
    EmptyPattern,
    AbsolutePattern,
    NulInPattern,
    ReadFailed,
};

/// XSH's raw-byte component matcher, exposed for in-memory callers. No UTF-8
/// decoding or case folding happens here.
pub fn componentMatches(pattern: []const u8, name: []const u8) bool {
    return componentMatchesInner(pattern, name);
}

fn componentHasMeta(component: []const u8) bool {
    for (component) |byte| switch (byte) {
        '*', '?', '[' => return true,
        else => {},
    };
    return false;
}

fn classMatches(pattern: []const u8, candidate: u8) ?struct { matched: bool, consumed: usize } {
    if (pattern.len == 0 or pattern[0] != '[') return null;
    var index: usize = 1;
    const negated = index < pattern.len and (pattern[index] == '!' or pattern[index] == '^');
    if (negated) index += 1;
    var matched = false;
    var saw_item = false;
    while (index < pattern.len) {
        if (pattern[index] == ']' and saw_item) {
            return .{ .matched = if (negated) !matched else matched, .consumed = index + 1 };
        }
        saw_item = true;
        if (index + 2 < pattern.len and pattern[index + 1] == '-' and pattern[index + 2] != ']') {
            const lo = @min(pattern[index], pattern[index + 2]);
            const hi = @max(pattern[index], pattern[index + 2]);
            if (candidate >= lo and candidate <= hi) matched = true;
            index += 3;
        } else {
            if (candidate == pattern[index]) matched = true;
            index += 1;
        }
    }
    return null;
}

fn componentMatchesInner(pattern: []const u8, name: []const u8) bool {
    if (pattern.len == 0) return name.len == 0;
    switch (pattern[0]) {
        '*' => return componentMatchesInner(pattern[1..], name) or
            (name.len != 0 and componentMatchesInner(pattern, name[1..])),
        '?' => return name.len != 0 and componentMatchesInner(pattern[1..], name[1..]),
        '[' => {
            const class = classMatches(pattern, if (name.len == 0) 0 else name[0]) orelse
                return name.len != 0 and name[0] == '[' and componentMatchesInner(pattern[1..], name[1..]);
            return class.matched and name.len != 0 and componentMatchesInner(pattern[class.consumed..], name[1..]);
        },
        else => return name.len != 0 and name[0] == pattern[0] and componentMatchesInner(pattern[1..], name[1..]),
    }
}

fn lessName(_: void, left: []const u8, right: []const u8) bool {
    return std.mem.order(u8, left, right) == .lt;
}

/// Expand `pattern` below a confined root, following XSH's component-wise
/// expansion. Results are root-relative raw-byte paths in byte order.
pub fn glob(
    alloc: Allocator,
    io: Io,
    root: rootfs.Root,
    pattern: []const u8,
    recursive: bool,
) GlobError![][]const u8 {
    if (std.mem.findScalar(u8, pattern, 0) != null) return error.NulInPattern;
    if (pattern.len != 0 and pattern[0] == '/') return error.AbsolutePattern;
    var components: std.ArrayList([]const u8) = .empty;
    defer components.deinit(alloc);
    var it = std.mem.splitScalar(u8, pattern, '/');
    while (it.next()) |part| {
        if (part.len != 0) try components.append(alloc, part);
    }
    if (components.items.len == 0) return error.EmptyPattern;
    if (recursive) try components.insert(alloc, 0, "**");

    var matches: std.ArrayList([]const u8) = .empty;
    errdefer {
        for (matches.items) |item| alloc.free(item);
        matches.deinit(alloc);
    }
    try expand(alloc, io, root, "", components.items, 0, &matches);
    std.mem.sort([]const u8, matches.items, {}, lessName);
    var unique: usize = 0;
    for (matches.items) |item| {
        if (unique != 0 and std.mem.eql(u8, item, matches.items[unique - 1])) {
            alloc.free(item);
            continue;
        }
        matches.items[unique] = item;
        unique += 1;
    }
    matches.items.len = unique;
    return matches.toOwnedSlice(alloc);
}

fn readDirNames(alloc: Allocator, io: Io, root: rootfs.Root, rel: []const u8) GlobError![]const []const u8 {
    const dir = openDir(root, rel) catch return error.ReadFailed;
    defer dir.close(io);
    var names: std.ArrayList([]const u8) = .empty;
    errdefer {
        for (names.items) |name| alloc.free(name);
        names.deinit(alloc);
    }
    var iter = dir.iterate();
    while (true) {
        const entry = iter.next(io) catch return error.ReadFailed;
        const item = entry orelse break;
        if (item.name.len == 0) continue;
        _ = dir.statFile(io, item.name, .{ .follow_symlinks = false }) catch |err| switch (err) {
            error.FileNotFound => continue,
            else => return error.ReadFailed,
        };
        try names.ensureUnusedCapacity(alloc, 1);
        names.appendAssumeCapacity(try alloc.dupe(u8, item.name));
    }
    std.mem.sort([]const u8, names.items, {}, lessName);
    return names.toOwnedSlice(alloc);
}

fn joinComponent(alloc: Allocator, prefix: []const u8, name: []const u8) ![]u8 {
    if (prefix.len == 0) return alloc.dupe(u8, name);
    return std.Io.Dir.path.join(alloc, &.{ prefix, name });
}

fn expand(
    alloc: Allocator,
    io: Io,
    root: rootfs.Root,
    output: []const u8,
    components: []const []const u8,
    index: usize,
    matches: *std.ArrayList([]const u8),
) GlobError!void {
    if (index == components.len) {
        try matches.ensureUnusedCapacity(alloc, 1);
        matches.appendAssumeCapacity(try alloc.dupe(u8, if (output.len == 0) "." else output));
        return;
    }
    const component = components[index];
    if (std.mem.eql(u8, component, "**")) {
        try expand(alloc, io, root, output, components, index + 1, matches);
        const names = try readDirNames(alloc, io, root, output);
        defer {
            for (names) |name| alloc.free(name);
            alloc.free(names);
        }
        for (names) |name| {
            const next = try joinComponent(alloc, output, name);
            defer alloc.free(next);
            const stat = root.statNoFollow(io, next) catch |err| switch (err) {
                error.FileNotFound => continue,
                else => return error.ReadFailed,
            };
            if (stat.kind != .directory) continue;
            try expand(alloc, io, root, next, components, index, matches);
        }
        return;
    }
    if (componentHasMeta(component)) {
        const include_hidden = component.len != 0 and component[0] == '.';
        const names = try readDirNames(alloc, io, root, output);
        defer {
            for (names) |name| alloc.free(name);
            alloc.free(names);
        }
        for (names) |name| {
            if (!include_hidden and name.len != 0 and name[0] == '.') continue;
            if (!componentMatchesInner(component, name)) continue;
            try matches.ensureUnusedCapacity(alloc, 1);
            const next = try joinComponent(alloc, output, name);
            if (index + 1 == components.len) {
                matches.appendAssumeCapacity(next);
            } else {
                defer alloc.free(next);
                const stat = root.statNoFollow(io, next) catch |err| switch (err) {
                    error.FileNotFound => continue,
                    else => return error.ReadFailed,
                };
                if (stat.kind != .directory) continue;
                try expand(alloc, io, root, next, components, index + 1, matches);
            }
        }
        return;
    }
    try matches.ensureUnusedCapacity(alloc, 1);
    const next = try joinComponent(alloc, output, component);
    if (index + 1 == components.len) {
        _ = root.stat(io, next) catch |err| {
            alloc.free(next);
            return switch (err) {
                error.FileNotFound => {},
                else => error.ReadFailed,
            };
        };
        matches.appendAssumeCapacity(next);
        return;
    }
    defer alloc.free(next);
    const stat = root.stat(io, next) catch |err| return switch (err) {
        error.FileNotFound => {},
        else => error.ReadFailed,
    };
    if (stat.kind != .directory) return;
    try expand(alloc, io, root, next, components, index + 1, matches);
}

test "owned scratch pruning leaves lookalike sources and nested roots discoverable" {
    const testing = std.testing;
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.createDirPath(io, "tmp");
    try tmp.dir.createDir(io, "tmp/owned", .fromMode(0o700));
    try tmp.dir.createDir(io, "tmp/owned-lookalike", .fromMode(0o700));
    try tmp.dir.writeFile(io, .{ .sub_path = "tmp/owned/nested.xsh", .data = "print 1\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "tmp/owned-lookalike/source.xsh", .data = "print 2\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "ordinary.xsh", .data = "print 3\n" });
    const abs = try tmp.dir.realPathFileAlloc(io, ".", testing.allocator);
    defer testing.allocator.free(abs);
    const root = try rootfs.Root.open(abs);
    defer root.close();
    const held = try rootfs.confine.open(root.fd, "tmp/owned", .dir, 0, true);
    defer _ = std.c.close(held);
    const scope = try OwnedDirectory.fromValidatedOwner(root, "tmp/owned", held);
    var walker = try Walker.init(testing.allocator, io, root, ".", .{ .emit = .files, .exts = &.{"xsh"}, .owned_directory = scope });
    defer walker.deinit(testing.allocator, io);
    var files: usize = 0;
    while (try walker.next(testing.allocator, io)) |entry| {
        try testing.expect(!std.mem.startsWith(u8, entry.path, "tmp/owned/"));
        try testing.expect(std.mem.eql(u8, entry.path, "ordinary.xsh") or std.mem.eql(u8, entry.path, "tmp/owned-lookalike/source.xsh"));
        files += 1;
    }
    try testing.expectEqual(@as(usize, 2), files);
    // A nested project inside the same directory never receives an
    // exclusion for its own root. It continues to see its source.
    const nested_root: rootfs.Root = .{ .fd = held };
    var nested = try Walker.init(testing.allocator, io, nested_root, "owned", .{ .emit = .files, .exts = &.{"xsh"} });
    defer nested.deinit(testing.allocator, io);
    try testing.expectEqualStrings("nested.xsh", (try nested.next(testing.allocator, io)).?.path);
    try testing.expectEqual(null, try nested.next(testing.allocator, io));
}

test "a stale owned scope cannot hide replacement or disappearing ordinary source" {
    const testing = std.testing;
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.createDirPath(io, "tmp");
    try tmp.dir.createDir(io, "tmp/owned", .fromMode(0o700));
    try tmp.dir.createDir(io, "tmp/required_source", .fromMode(0o700));
    const abs = try tmp.dir.realPathFileAlloc(io, ".", testing.allocator);
    defer testing.allocator.free(abs);
    const root = try rootfs.Root.open(abs);
    defer root.close();
    const held = try rootfs.confine.open(root.fd, "tmp/owned", .dir, 0, true);
    defer _ = std.c.close(held);
    const scope = try OwnedDirectory.fromValidatedOwner(root, "tmp/owned", held);
    try root.rename(io, "tmp/owned", "tmp/retired", false);
    try tmp.dir.createDir(io, "tmp/owned", .fromMode(0o700));
    try tmp.dir.writeFile(io, .{ .sub_path = "tmp/owned/replacement.xsh", .data = "print 3\n" });

    var walker = try Walker.init(testing.allocator, io, root, ".", .{ .emit = .files, .exts = &.{"xsh"}, .owned_directory = scope });
    defer walker.deinit(testing.allocator, io);
    try testing.expectEqualStrings("tmp/owned/replacement.xsh", (try walker.next(testing.allocator, io)).?.path);
    try testing.expectEqual(null, try walker.next(testing.allocator, io));

    // Replay an actual buffered directory entry disappearing before descent.
    // The owned-scope option does not change ordinary ENOENT handling.
    var raced = try Walker.initSubtree(testing.allocator, io, root, "tmp", .{ .emit = .files, .exts = &.{"xsh"}, .owned_directory = scope });
    defer raced.deinit(testing.allocator, io);
    raced.started = true;
    try raced.push(testing.allocator, io, raced.start);
    try raced.drain(testing.allocator, io, &raced.stack.items[0]);
    try root.removeDir(io, "tmp/required_source");
    try testing.expectEqualStrings("tmp/owned/replacement.xsh", (try raced.next(testing.allocator, io)).?.path);
    try testing.expectError(error.DescendFailed, raced.next(testing.allocator, io));
    try testing.expectEqual(DiagnosticKind.open, raced.diagnostic.kind);
    try testing.expectEqualStrings("tmp/required_source", raced.diagnostic.path);
    try testing.expectEqual(error.FileNotFound, raced.diagnostic.cause.?);
}
