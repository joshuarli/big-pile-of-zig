//! Verified, budgeted extraction into private staging.
//!
//! No entry is published until the TAR reader has consumed its end-of-archive
//! blocks and the outer decoder has verified its checksum. Failures remove the
//! stage, so a destination is either untouched or holds the whole extraction.
const std = @import("std");
const archive = @import("archive");
const compress = @import("compress");
const rootfs = @import("rootfs");
const budget_mod = @import("budget.zig");
const policy_mod = @import("policy.zig");

const Io = std.Io;
const Allocator = std.mem.Allocator;
const Root = rootfs.Root;
const Budget = budget_mod.Budget;
const Policy = policy_mod.Policy;
const TarReader = archive.tar.Reader;
const gzip = compress.gzip;
const max_depth = 64;
/// Linux resolves at most 40 symbolic links in one path and macOS 32.
const max_followed_links = 40;

pub const Error = error{
    UnsafeEntry,
    Corrupt,
    Truncated,
    Collision,
    LimitExceeded,
    Canceled,
    Unsupported,
    InvalidInput,
    IoFailed,
    OutOfMemory,
};

pub const Compression = enum { plain, gzip };

/// Where and how `extractFrom` publishes an archive read from a reader.
pub const Request = struct {
    root: Root,
    destination: []const u8,
    compression: Compression = .plain,
    policy: Policy = .{},
    budget: *Budget,
};

/// `Request` plus an archive already in memory, for `extract`.
pub const Options = struct {
    root: Root,
    destination: []const u8,
    archive: []const u8,
    compression: Compression = .plain,
    policy: Policy = .{},
    budget: *Budget,

    fn request(options: Options) Request {
        return .{
            .root = options.root,
            .destination = options.destination,
            .compression = options.compression,
            .policy = options.policy,
            .budget = options.budget,
        };
    }
};

/// Fixed scratch of one extraction, charged to `Limits.workspace_bytes`
/// before anything is staged: the TAR block buffer, the entry copy buffer,
/// the gzip decoder and its window, and the input buffer interposed for a
/// source whose own buffer is too small for the decoder. All of them are in
/// the call's frames whatever the compression.
const tar_buffer_len = 64 * 1024;
const copy_buffer_len = 64 * 1024;
const source_buffer_len = 4 * 1024;
pub const fixed_workspace: u64 = tar_buffer_len + copy_buffer_len + source_buffer_len +
    @sizeOf(gzip.Reader) + @sizeOf(gzip.Reader.Buffer);

/// The smallest source buffer `gzip.Reader` accepts.
const gzip_source_min = 3;

/// Forwards to a reader whose buffer is smaller than the decoder needs,
/// buffering through `source_buffer_len` bytes of extraction scratch.
const Buffered = struct {
    iface: Io.Reader,
    inner: *Io.Reader,

    fn init(buffered: *Buffered, inner: *Io.Reader, buffer: []u8) void {
        buffered.* = .{
            .iface = .{ .vtable = &.{ .stream = stream }, .buffer = buffer, .seek = 0, .end = 0 },
            .inner = inner,
        };
    }

    fn stream(reader: *Io.Reader, writer: *Io.Writer, limit: Io.Limit) Io.Reader.StreamError!usize {
        const self: *Buffered = @fieldParentPtr("iface", reader);
        return self.inner.stream(writer, limit);
    }
};

/// Charges every allocation of the TAR reader's extension headers and
/// sparse maps to the budget's workspace while it is live. A charge over the
/// limit fails the allocation; `mapError` then reports the recorded
/// `error.LimitExceeded`.
const Charged = struct {
    backing: Allocator,
    budget: *Budget,

    fn allocator(self: *Charged) Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };
    }

    fn alloc(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ret: usize) ?[*]u8 {
        const self: *Charged = @ptrCast(@alignCast(ctx));
        self.budget.chargeWorkspace(len) catch return null;
        return self.backing.rawAlloc(len, alignment, ret) orelse {
            self.budget.releaseWorkspace(len);
            return null;
        };
    }

    fn resize(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret: usize) bool {
        const self: *Charged = @ptrCast(@alignCast(ctx));
        if (new_len > memory.len) self.budget.chargeWorkspace(new_len - memory.len) catch return false;
        if (!self.backing.rawResize(memory, alignment, new_len, ret)) {
            if (new_len > memory.len) self.budget.releaseWorkspace(new_len - memory.len);
            return false;
        }
        if (new_len < memory.len) self.budget.releaseWorkspace(memory.len - new_len);
        return true;
    }

    fn remap(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret: usize) ?[*]u8 {
        const self: *Charged = @ptrCast(@alignCast(ctx));
        if (new_len > memory.len) self.budget.chargeWorkspace(new_len - memory.len) catch return null;
        const moved = self.backing.rawRemap(memory, alignment, new_len, ret) orelse {
            if (new_len > memory.len) self.budget.releaseWorkspace(new_len - memory.len);
            return null;
        };
        if (new_len < memory.len) self.budget.releaseWorkspace(memory.len - new_len);
        return moved;
    }

    fn free(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret: usize) void {
        const self: *Charged = @ptrCast(@alignCast(ctx));
        self.backing.rawFree(memory, alignment, ret);
        self.budget.releaseWorkspace(memory.len);
    }
};

pub const Report = struct {
    entries: u64 = 0,
    files: u64 = 0,
    bytes: u64 = 0,
};

const Metered = struct {
    iface: Io.Reader,
    inner: *Io.Reader,
    budget: *Budget,

    fn init(metered: *Metered, inner: *Io.Reader, budget: *Budget) void {
        metered.* = .{
            .iface = .{ .vtable = &vtable, .buffer = &.{}, .seek = 0, .end = 0 },
            .inner = inner,
            .budget = budget,
        };
    }

    const vtable: Io.Reader.VTable = .{ .stream = stream, .discard = discard };

    fn stream(reader: *Io.Reader, writer: *Io.Writer, limit: Io.Limit) Io.Reader.StreamError!usize {
        const self: *Metered = @fieldParentPtr("iface", reader);
        const count = try self.inner.stream(writer, limit);
        self.budget.chargeOutput(count) catch return error.ReadFailed;
        return count;
    }

    fn discard(reader: *Io.Reader, limit: Io.Limit) Io.Reader.Error!usize {
        const self: *Metered = @fieldParentPtr("iface", reader);
        const count = try self.inner.discard(limit);
        self.budget.chargeOutput(count) catch return error.ReadFailed;
        return count;
    }
};

fn mapError(budget: *Budget, failure: anyerror, decoder: ?*const gzip.Reader) Error {
    if (budget.failure) |budget_failure| {
        return switch (budget_failure) {
            error.LimitExceeded => error.LimitExceeded,
            error.Canceled => error.Canceled,
            else => error.IoFailed,
        };
    }
    return switch (failure) {
        error.UnsafeEntry => error.UnsafeEntry,
        error.Unsupported => error.Unsupported,
        error.InvalidInput => error.InvalidInput,
        error.Corrupt => error.Corrupt,
        error.Truncated => error.Truncated,
        error.Collision => error.Collision,
        error.LimitExceeded => error.LimitExceeded,
        error.Canceled => error.Canceled,
        error.OutOfMemory => error.OutOfMemory,
        error.Invalid => error.Corrupt,
        error.ReadFailed => if (decoder) |gzip_reader| switch (gzip_reader.err orelse return error.IoFailed) {
            error.ReadFailed => error.IoFailed,
            else => error.Corrupt,
        } else error.IoFailed,
        else => error.IoFailed,
    };
}

/// Extracts `options.archive` beneath `options.destination` in `options.root`.
///
/// The archive bytes are borrowed for the call; this is `extractFrom` over a
/// fixed reader and has the same publication and failure contract.
pub fn extract(io: Io, gpa: Allocator, options: Options) Error!Report {
    var input: Io.Reader = .fixed(options.archive);
    return extractFrom(io, gpa, options.request(), &input);
}

/// Extracts the archive read from `source` beneath `request.destination` in
/// `request.root`.
///
/// `source` is borrowed for the call and read incrementally: each entry is
/// staged as its bytes arrive, and the archive is never held in memory. On
/// success the TAR end-of-archive blocks and, for gzip, the member trailer
/// have been consumed. On failure the reader's position is unspecified; a
/// failure of `source` itself is `error.IoFailed`, and an early end is
/// `error.Truncated`.
///
/// All internal allocations come from `gpa` and are released before
/// returning. The fixed scratch in `fixed_workspace` and the TAR reader's
/// live header allocations are charged to the budget's workspace while the
/// call runs; entry names retained for collision and hard-link checks are
/// charged to the index budget instead. Each concurrent extraction has its
/// own scratch, so N concurrent calls use N times that workspace.
///
/// The destination is untouched on `error.UnsafeEntry`, `error.Corrupt`,
/// `error.Truncated`, `error.Collision`, `error.LimitExceeded`,
/// `error.Canceled`, `error.Unsupported` or a failure of `source`: nothing is
/// published until the whole archive has been read and validated. A fresh
/// destination is published by one rename, and a fault after that rename
/// leaves the complete new tree. An existing directory is merged entry by
/// entry, and a merge that stops puts back what it changed. A fault while the
/// replaced entries are removed after it leaves the new tree. Nothing else may
/// change the destination during the call. What can't be put back then stays
/// in a `.xsh-extract-*.old` directory in the destination.
///
/// `request.budget` must outlive the call and may be reused for a later
/// extraction after its counters are reset by the caller.
pub fn extractFrom(io: Io, gpa: Allocator, request: Request, source: *Io.Reader) Error!Report {
    request.budget.chargeWorkspace(fixed_workspace) catch |err| return mapError(request.budget, err, null);
    defer request.budget.releaseWorkspace(fixed_workspace);
    var source_buffer: [source_buffer_len]u8 = undefined;
    var buffered: Buffered = undefined;
    var decoder_storage: gzip.Reader = undefined;
    var decoder_buffer: gzip.Reader.Buffer = undefined;
    const decoded: *Io.Reader = if (request.compression == .gzip) blk: {
        const input: *Io.Reader = if (source.buffer.len < gzip_source_min) input: {
            Buffered.init(&buffered, source, &source_buffer);
            break :input &buffered.iface;
        } else source;
        decoder_storage = gzip.Reader.init(input, &decoder_buffer);
        break :blk &decoder_storage.reader;
    } else source;
    const decoder: ?*const gzip.Reader = if (request.compression == .gzip) &decoder_storage else null;
    return extractInner(io, gpa, request, decoded) catch |err| return mapError(request.budget, err, decoder);
}

fn extractInner(io: Io, gpa: Allocator, options: Request, decoded: *Io.Reader) !Report {
    try options.budget.checkpoint();
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const arena_alloc = arena.allocator();

    try rootfs.confine.validate(options.destination);
    const slash = std.mem.lastIndexOfScalar(u8, options.destination, '/');
    const parent_path = if (slash) |at| if (at == 0) "" else options.destination[0..at] else "";

    var target_root = options.root;
    var stage_anchor = options.root;
    var owns_target = false;
    var stage_name_buffer: [64]u8 = undefined;
    const stage_name = try makeStageName(io, &stage_name_buffer);
    const stage_rel = try std.fs.path.join(arena_alloc, &.{ parent_path, stage_name });
    var stage_rel_from_anchor: []const u8 = stage_rel;
    var created: std.ArrayList([]const u8) = .empty;
    var published = false;
    defer {
        if (!published) {
            removeTree(io, .{ .handle = stage_anchor.fd }, stage_rel_from_anchor) catch {};
            var index = created.items.len;
            while (index > 0) {
                index -= 1;
                var parent: Io.Dir = .{ .handle = options.root.fd };
                parent.deleteDir(io, created.items[index]) catch {};
            }
        }
        if (owns_target) Root.close(target_root);
    }

    var existing = false;
    if (options.root.statNoFollow(io, options.destination)) |info| {
        if (info.kind != .directory) return error.Collision;
        existing = true;
        const fd = try rootfs.confine.open(options.root.fd, options.destination, .dir, 0, false);
        target_root = .{ .fd = fd };
        owns_target = true;
        stage_anchor = target_root;
    } else |err| switch (err) {
        error.FileNotFound => {
            if (parent_path.len != 0) {
                var parts = std.mem.splitScalar(u8, parent_path, '/');
                var buffer: [std.fs.max_path_bytes]u8 = undefined;
                var used: usize = 0;
                while (parts.next()) |part| {
                    if (part.len == 0) continue;
                    if (used != 0) {
                        buffer[used] = '/';
                        used += 1;
                    }
                    if (used + part.len > buffer.len) return error.NameTooLong;
                    @memcpy(buffer[used..][0..part.len], part);
                    used += part.len;
                    const candidate = buffer[0..used];
                    _ = options.root.statNoFollow(io, candidate) catch |stat_err| switch (stat_err) {
                        error.FileNotFound => {
                            try created.append(arena_alloc, try arena_alloc.dupe(u8, candidate));
                            continue;
                        },
                        else => return stat_err,
                    };
                }
                try options.root.mkdir(io, parent_path, true, 0o755);
            }
        },
        else => return err,
    }

    stage_rel_from_anchor = if (existing) stage_name else stage_rel;
    var scoped = try stage_anchor.parent(io, stage_rel_from_anchor, true);
    defer scoped.close(io);
    try scoped.dir.createDir(io, scoped.name, std.Io.File.Permissions.fromMode(0o700));
    const stage_fd = try rootfs.confine.open(stage_anchor.fd, stage_rel_from_anchor, .dir, 0, true);
    const stage_root = Root{ .fd = stage_fd };
    defer Root.close(stage_root);

    var metered: Metered = undefined;
    Metered.init(&metered, decoded, options.budget);
    var tar_buffer: [tar_buffer_len]u8 = undefined;
    var charged: Charged = .{ .backing = gpa, .budget = options.budget };
    var reader = TarReader.init(charged.allocator(), &metered.iface, &tar_buffer, .{});
    defer reader.deinit();

    var state = State{
        .io = io,
        .gpa = arena_alloc,
        .root = stage_root,
        .policy = options.policy,
        .budget = options.budget,
        .seen = std.StringHashMap(void).init(arena_alloc),
        .files = std.StringHashMap(void).init(arena_alloc),
        .target = if (existing) target_root else null,
        .stage_name = stage_name,
        .scratch = charged.allocator(),
    };

    while (true) {
        try options.budget.checkpoint();
        const maybe_entry = reader.next() catch |err| {
            if (options.budget.failure != null) return options.budget.failure.?;
            return err;
        };
        const entry = maybe_entry orelse break;
        try state.apply(entry, reader.contents());
    }
    if (options.budget.failure) |failure| return failure;
    try options.budget.checkpoint();

    try state.stageLinks();
    try state.finishDirectories();
    if (existing) {
        const old_name = try std.fmt.allocPrint(arena_alloc, "{s}.old", .{stage_name});
        var merge: Merge = .{ .io = io, .gpa = arena_alloc, .budget = options.budget, .collision = options.policy.collision, .stage = stage_root, .target = target_root, .old = old_name };
        try merge.checkConflicts("", 0);
        merge.directory("") catch |err| {
            // What could not go back stays there.
            if (merge.undo()) try removeTree(io, .{ .handle = target_root.fd }, old_name);
            return err;
        };
        try removeTree(io, .{ .handle = target_root.fd }, old_name);
    } else {
        var destination_parent = try options.root.parent(io, options.destination, true);
        defer destination_parent.close(io);
        try destination_parent.dir.renamePreserve(scoped.name, destination_parent.dir, destination_parent.name, io);
        published = true;
    }
    return state.report;
}

fn makeStageName(io: Io, buffer: []u8) ![]const u8 {
    var entropy: [8]u8 = undefined;
    io.random(&entropy);
    const prefix = ".xsh-extract-";
    if (buffer.len < prefix.len + 16) return error.NameTooLong;
    @memcpy(buffer[0..prefix.len], prefix);
    const digits = "0123456789abcdef";
    for (entropy, 0..) |byte, index| {
        buffer[prefix.len + index * 2] = digits[byte >> 4];
        buffer[prefix.len + index * 2 + 1] = digits[byte & 0xf];
    }
    return buffer[0 .. prefix.len + 16];
}

const State = struct {
    io: Io,
    gpa: Allocator,
    root: Root,
    policy: Policy,
    budget: *Budget,
    seen: std.StringHashMap(void),
    files: std.StringHashMap(void),
    /// The symbolic links to stage, with their targets. They are created after
    /// their check, so a killed extraction leaves none that leads out.
    links: std.array_hash_map.String([]const u8) = .empty,
    /// Whether the links are created, so that the stage has them.
    links_staged: bool = false,
    /// The modes that directories get when everything is staged: until then a
    /// read-only one has to take its members.
    modes: std.array_hash_map.String(u32) = .empty,
    /// The destination, when it exists already.
    target: ?Root,
    stage_name: []const u8,
    /// For what is freed again before the end, charged to the workspace.
    scratch: Allocator,
    report: Report = .{},

    fn apply(self: *State, entry: archive.Entry, contents: *Io.Reader) !void {
        try self.budget.checkpoint();
        const full = try policy_mod.normalize(self.gpa, entry.name);
        if (!policy_mod.selected(self.policy, full)) return;
        if (full.len <= self.policy.strip_components) return;
        const components = full[self.policy.strip_components..];
        try self.budget.countEntry();
        try self.budget.chargeIndex(entry.name.len +| entry.link.len +| 64);
        self.report.entries += 1;

        const path = try std.fs.path.join(self.gpa, components);
        switch (entry.kind) {
            .directory => try self.directory(path, entry),
            .file => try self.file(path, entry, contents),
            .symlink => try self.symlink(path, entry),
            .hardlink => try self.hardlink(path, entry),
            .fifo, .character_device, .block_device, .other => return error.Unsupported,
        }
    }

    fn mark(self: *State, path: []const u8) !bool {
        const replacing = self.seen.contains(path);
        if (replacing and self.policy.collision == .refuse) return error.Collision;
        try self.seen.put(path, {});
        return replacing;
    }

    fn ensureParents(self: *State, path: []const u8) !void {
        const slash = std.mem.lastIndexOfScalar(u8, path, '/') orelse return;
        if (slash == 0) return;
        var parts = std.mem.splitScalar(u8, path[0..slash], '/');
        var buffer: [std.fs.max_path_bytes]u8 = undefined;
        var used: usize = 0;
        while (parts.next()) |part| {
            if (part.len == 0) continue;
            if (used != 0) {
                buffer[used] = '/';
                used += 1;
            }
            if (used + part.len > buffer.len) return error.NameTooLong;
            @memcpy(buffer[used..][0..part.len], part);
            used += part.len;
            const prefix = buffer[0..used];
            if (self.links.contains(prefix)) return error.UnsafeEntry;
            const info = self.root.statNoFollow(self.io, prefix) catch |err| switch (err) {
                error.FileNotFound => {
                    try self.root.mkdir(self.io, prefix, false, 0o700);
                    continue;
                },
                else => return err,
            };
            if (info.kind != .directory) return error.UnsafeEntry;
        }
    }

    /// Makes room for a file or a link. A directory never gives way to one.
    fn prepareLeaf(self: *State, path: []const u8) !void {
        try self.ensureParents(path);
        const replacing = try self.mark(path);
        if (replacing and self.links.swapRemove(path)) return;
        const info = self.root.statNoFollow(self.io, path) catch |err| switch (err) {
            error.FileNotFound => return,
            else => return err,
        };
        if (info.kind == .directory or !replacing) return error.Collision;
        try self.root.unlink(self.io, path);
        _ = self.files.remove(path);
    }

    fn directory(self: *State, path: []const u8, entry: archive.Entry) !void {
        try self.ensureParents(path);
        const mode = policy_mod.permissionBits(self.policy, entry.mode orelse 0o755);
        if (self.links.contains(path)) {
            if (self.policy.collision != .replace) return error.Collision;
            _ = self.links.swapRemove(path);
        }
        const exists = if (self.root.statNoFollow(self.io, path)) |info| exists: {
            if (info.kind == .directory) break :exists true;
            if (self.policy.collision != .replace) return error.Collision;
            try self.root.unlink(self.io, path);
            _ = self.files.remove(path);
            break :exists false;
        } else |err| switch (err) {
            error.FileNotFound => false,
            else => return err,
        };
        _ = try self.mark(path);
        if (!exists) try self.root.mkdir(self.io, path, false, 0o700);
        try self.modes.put(self.gpa, path, mode);
    }

    fn file(self: *State, path: []const u8, entry: archive.Entry, contents: *Io.Reader) !void {
        try self.budget.declareEntrySize(entry.size);
        try self.prepareLeaf(path);
        var scoped = try self.root.parent(self.io, path, true);
        defer scoped.close(self.io);
        var output = try scoped.dir.createFile(self.io, scoped.name, .{
            .exclusive = true,
            .truncate = true,
            .permissions = std.Io.File.Permissions.fromMode(0o600),
        });
        defer output.close(self.io);

        var buffer: [copy_buffer_len]u8 = undefined;
        var offset: u64 = 0;
        while (true) {
            try self.budget.checkpoint();
            const count = contents.readSliceShort(&buffer) catch |err| {
                if (self.budget.failure != null) return self.budget.failure.?;
                return err;
            };
            if (count == 0) break;
            try output.writePositionalAll(self.io, buffer[0..count], offset);
            offset += count;
            self.report.bytes += count;
        }
        const mode = policy_mod.permissionBits(self.policy, entry.mode orelse 0o644);
        try output.setPermissions(self.io, std.Io.File.Permissions.fromMode(@intCast(mode)));
        try self.files.put(path, {});
        self.report.files += 1;
    }

    fn symlink(self: *State, path: []const u8, entry: archive.Entry) !void {
        if (entry.link.len == 0) return error.UnsafeEntry;
        switch (self.policy.links) {
            .refuse => return error.UnsafeEntry,
            .contained => {
                const full = try policy_mod.normalize(self.gpa, entry.name);
                if (full.len > self.policy.strip_components) {
                    try policy_mod.contained(full[self.policy.strip_components..], entry.link);
                }
            },
            .verbatim => {},
        }
        if (std.mem.indexOfScalar(u8, entry.link, 0) != null) return error.UnsafeEntry;
        try self.prepareLeaf(path);
        try self.links.put(self.gpa, path, try self.gpa.dupe(u8, entry.link));
    }

    fn hardlink(self: *State, path: []const u8, entry: archive.Entry) !void {
        if (self.policy.links == .refuse) return error.UnsafeEntry;
        const full_target = try policy_mod.normalize(self.gpa, entry.link);
        if (full_target.len <= self.policy.strip_components) return error.UnsafeEntry;
        const target = try std.fs.path.join(self.gpa, full_target[self.policy.strip_components..]);
        if (!self.files.contains(target)) return error.UnsafeEntry;
        const info = self.root.statNoFollow(self.io, target) catch return error.UnsafeEntry;
        if (info.kind != .file) return error.UnsafeEntry;
        try self.prepareLeaf(path);
        var source = try self.root.parent(self.io, target, true);
        defer source.close(self.io);
        var destination = try self.root.parent(self.io, path, true);
        defer destination.close(self.io);
        try source.dir.hardLink(source.name, destination.dir, destination.name, self.io, .{});
        try self.files.put(path, {});
    }

    /// Checks where the links lead, and then creates them.
    fn stageLinks(self: *State) !void {
        if (self.policy.links == .contained) try self.checkLinks();
        for (self.links.keys(), self.links.values()) |path, target| {
            try self.budget.checkpoint();
            try self.root.symLink(self.io, target, path);
        }
        self.links_staged = true;
        if (self.policy.links == .verbatim) return;
        // On a file system that ignores letter case, a created link can answer
        // to another name too.
        try self.checkLinks();
        if (self.policy.collision == .replace) if (self.target) |target| {
            if (try self.replacesLink(target)) try self.checkKeptLinks(target);
        };
    }

    fn checkLinks(self: *State) !void {
        for (self.links.keys()) |path| {
            try self.budget.checkpoint();
            if (try self.follow(.published, path) != .inside) return error.UnsafeEntry;
        }
    }

    /// Whether a link of the destination gives way to anything but the same
    /// link.
    fn replacesLink(self: *State, target: Root) !bool {
        var pending: std.ArrayList([]const u8) = .empty;
        try pending.append(self.gpa, "");
        while (pending.pop()) |directory_path| {
            for (try readChildren(self.io, self.root, directory_path, self.gpa)) |child| {
                try self.budget.checkpoint();
                const path = try joinPath(self.gpa, directory_path, child.name);
                const existing = target.statNoFollow(self.io, path) catch |err| switch (err) {
                    error.FileNotFound => continue,
                    else => return err,
                };
                switch (existing.kind) {
                    .sym_link => {
                        if (child.kind != .sym_link) return true;
                        const old = try self.linkTarget(self.gpa, target, path);
                        if (!std.mem.eql(u8, old, try self.linkTarget(self.gpa, self.root, path))) return true;
                    },
                    .directory => if (child.kind == .directory) try pending.append(self.gpa, path),
                    else => {},
                }
            }
        }
        return false;
    }

    /// Refuses when a link that stays in the destination would lead further
    /// out than it does now.
    fn checkKeptLinks(self: *State, target: Root) !void {
        var pending: std.ArrayList([]const u8) = .empty;
        try pending.append(self.gpa, "");
        while (pending.pop()) |directory_path| {
            for (try readChildren(self.io, target, directory_path, self.gpa)) |child| {
                try self.budget.checkpoint();
                if (directory_path.len == 0 and std.mem.eql(u8, child.name, self.stage_name)) continue;
                const path = try joinPath(self.gpa, directory_path, child.name);
                switch (child.kind) {
                    .directory => try pending.append(self.gpa, path),
                    .sym_link => {
                        const after = try self.follow(.published, path);
                        if (after != .inside and @intFromEnum(after) > @intFromEnum(try self.follow(.current, path))) return error.UnsafeEntry;
                    },
                    else => {},
                }
            }
        }
    }

    /// Where a link leads, from safe to unsafe.
    const Lead = enum {
        inside,
        /// Its target has `..` after a name that is not a directory. A later
        /// extraction could put a link there.
        unknown,
        outside,
    };

    /// The destination as it is, or as it will be after the extraction.
    const Tree = enum { current, published };

    fn follow(self: *State, tree: Tree, link: []const u8) !Lead {
        // What one link needs is given back before the next one.
        var arena: std.heap.ArenaAllocator = .init(self.scratch);
        defer arena.deinit();
        const scratch = arena.allocator();
        var pending: std.ArrayList([]const u8) = .empty;
        try pushParts(scratch, &pending, link);
        var reached: std.ArrayList(u8) = .empty;
        var followed: usize = 0;
        while (pending.pop()) |part| {
            if (part.len == 0 or std.mem.eql(u8, part, ".")) continue;
            const parent = reached.items.len;
            if (std.mem.eql(u8, part, "..")) {
                if (parent == 0) return .outside;
                reached.shrinkRetainingCapacity(std.mem.lastIndexOfScalar(u8, reached.items, '/') orelse 0);
                continue;
            }
            try self.budget.checkpoint();
            if (parent != 0) try reached.append(scratch, '/');
            try reached.appendSlice(scratch, part);
            switch (try self.node(scratch, tree, reached.items)) {
                .directory => {},
                // Nothing is below a name that is not a directory.
                .other => {
                    while (pending.pop()) |rest| if (std.mem.eql(u8, rest, "..")) return .unknown;
                    return .inside;
                },
                .link => |target| {
                    // Only a link that was in the destination can be absolute.
                    if (target.len != 0 and target[0] == '/') return .outside;
                    followed += 1;
                    if (followed > max_followed_links) return .inside;
                    reached.shrinkRetainingCapacity(parent);
                    try pushParts(scratch, &pending, target);
                },
            }
        }
        return .inside;
    }

    /// Pushes a path's parts so that the first is popped first.
    fn pushParts(gpa: Allocator, pending: *std.ArrayList([]const u8), path: []const u8) !void {
        var parts = std.mem.splitBackwardsScalar(u8, path, '/');
        while (parts.next()) |part| try pending.append(gpa, part);
    }

    const Node = union(enum) { directory, link: []const u8, other };

    /// What path is in tree. A staged member comes before what the
    /// destination has.
    fn node(self: *State, gpa: Allocator, tree: Tree, path: []const u8) !Node {
        if (tree == .published) {
            if (!self.links_staged) if (self.links.get(path)) |target| return .{ .link = target };
            if (try self.nodeIn(gpa, self.root, path)) |found| return found;
        }
        if (self.target) |target| if (try self.nodeIn(gpa, target, path)) |found| return found;
        return .other;
    }

    fn nodeIn(self: *State, gpa: Allocator, root: Root, path: []const u8) !?Node {
        const info = root.statNoFollow(self.io, path) catch |err| switch (err) {
            // The destination can have a link where the stage has a directory.
            error.FileNotFound, error.NotDir, error.SymLinkLoop, error.NameTooLong => return null,
            // What macOS answers for a missing parent.
            error.BadPathName => return null,
            else => return err,
        };
        return switch (info.kind) {
            .directory => .directory,
            .sym_link => .{ .link = try self.linkTarget(gpa, root, path) },
            else => .other,
        };
    }

    fn linkTarget(self: *State, gpa: Allocator, root: Root, path: []const u8) ![]const u8 {
        var buffer: [std.fs.max_path_bytes]u8 = undefined;
        return gpa.dupe(u8, try root.readLink(self.io, path, &buffer));
    }

    /// Sets the modes of the new directories, a directory before its parent.
    fn finishDirectories(self: *State) !void {
        const Deeper = struct {
            keys: []const []const u8,

            pub fn lessThan(order: @This(), left: usize, right: usize) bool {
                return std.mem.countScalar(u8, order.keys[left], '/') > std.mem.countScalar(u8, order.keys[right], '/');
            }
        };
        self.modes.sort(Deeper{ .keys = self.modes.keys() });
        for (self.modes.keys(), self.modes.values()) |path, mode| {
            try self.budget.checkpoint();
            var scoped = try self.root.parent(self.io, path, true);
            defer scoped.close(self.io);
            var dir = try scoped.dir.openDir(self.io, scoped.name, .{ .iterate = true, .follow_symlinks = false });
            defer dir.close(self.io);
            try dir.setPermissions(self.io, .fromMode(@intCast(mode)));
        }
    }
};

/// Moves the stage into a destination that exists. The links were checked for
/// the whole result, and a part of it can hold one that leads outside, so the
/// caller undoes a merge that stops.
const Merge = struct {
    io: Io,
    gpa: Allocator,
    budget: *Budget,
    collision: policy_mod.Collision,
    stage: Root,
    target: Root,
    /// The directory in the destination for what is replaced, each entry at
    /// its own path.
    old: []const u8,
    has_old: bool = false,
    done: std.ArrayList(Step) = .empty,

    /// One change of the destination: what had the name path went to aside,
    /// or without that a staged entry got the name.
    const Step = struct { path: []const u8, aside: ?[]const u8 = null };

    fn checkConflicts(self: *Merge, relative: []const u8, depth: usize) !void {
        if (depth > max_depth) return error.UnsafeEntry;
        for (try readChildren(self.io, self.stage, relative, self.gpa)) |child| {
            try self.budget.checkpoint();
            const path = try joinPath(self.gpa, relative, child.name);
            const existing = self.target.statNoFollow(self.io, path) catch |err| switch (err) {
                error.FileNotFound => continue,
                else => return err,
            };
            if (child.kind == .directory and existing.kind == .directory) {
                try self.checkConflicts(path, depth + 1);
            } else if (self.collision == .refuse or existing.kind == .directory) return error.Collision;
        }
    }

    fn directory(self: *Merge, relative: []const u8) !void {
        for (try readChildren(self.io, self.stage, relative, self.gpa)) |child| {
            try self.budget.checkpoint();
            const path = try joinPath(self.gpa, relative, child.name);
            if (self.target.statNoFollow(self.io, path)) |existing| {
                if (child.kind == .directory and existing.kind == .directory) {
                    try self.directory(path);
                    continue;
                }
                if (self.collision == .refuse or existing.kind == .directory) return error.Collision;
                const aside = try joinPath(self.gpa, self.old, path);
                if (!self.has_old) try self.target.mkdir(self.io, self.old, false, 0o700);
                self.has_old = true;
                if (relative.len != 0) try self.target.mkdir(self.io, try joinPath(self.gpa, self.old, relative), true, 0o700);
                try self.done.ensureUnusedCapacity(self.gpa, 1);
                try self.target.rename(self.io, path, aside, false);
                self.done.appendAssumeCapacity(.{ .path = path, .aside = aside });
            } else |err| if (err != error.FileNotFound) return err;
            try self.done.ensureUnusedCapacity(self.gpa, 1);
            try move(self.io, self.stage, self.target, path);
            self.done.appendAssumeCapacity(.{ .path = path });
        }
    }

    /// Puts back what the merge changed, and says whether all of it went. It
    /// allocates nothing, because the merge may have stopped for want of
    /// memory.
    fn undo(self: *Merge) bool {
        var all = true;
        while (self.done.pop()) |step| {
            const result = if (step.aside) |aside|
                self.target.rename(self.io, aside, step.path, false)
            else
                move(self.io, self.target, self.stage, step.path);
            result catch {
                all = false;
            };
        }
        return all;
    }

    /// Moves path from one root to the same path in the other.
    fn move(io: Io, from: Root, to: Root, path: []const u8) !void {
        const source = try from.parent(io, path, true);
        defer source.close(io);
        const dest = try to.parent(io, path, true);
        defer dest.close(io);
        try source.dir.renamePreserve(source.name, dest.dir, dest.name, io);
    }
};

fn joinPath(gpa: Allocator, base: []const u8, name: []const u8) ![]const u8 {
    return if (base.len == 0) name else std.mem.concat(gpa, u8, &.{ base, "/", name });
}

const Child = struct { name: []const u8, kind: Io.File.Kind };

/// The entries of a directory, which is not reached through a link.
fn readChildren(io: Io, root: Root, path: []const u8, gpa: Allocator) ![]Child {
    const scoped = try root.parent(io, if (path.len == 0) "." else path, true);
    defer scoped.close(io);
    var dir = try scoped.dir.openDir(io, scoped.name, .{ .iterate = true, .follow_symlinks = false });
    defer dir.close(io);
    var children: std.ArrayList(Child) = .empty;
    var iterator = dir.iterate();
    while (try iterator.next(io)) |entry| {
        try children.append(gpa, .{ .name = try gpa.dupe(u8, entry.name), .kind = try childKind(io, dir, entry) });
    }
    return children.items;
}

/// What an entry of dir is. Some file systems don't tell with its name.
fn childKind(io: Io, dir: Io.Dir, entry: Io.Dir.Entry) !Io.File.Kind {
    if (entry.kind != .unknown) return entry.kind;
    return (try dir.statFile(io, entry.name, .{ .follow_symlinks = false })).kind;
}

/// Removes a file or directory tree; a missing path is already removed.
fn removeTree(io: Io, dir: Io.Dir, path: []const u8) !void {
    var nested = dir.openDir(io, path, .{ .iterate = true, .follow_symlinks = false }) catch |err| {
        if (err == error.FileNotFound) return;
        try dir.deleteFile(io, path);
        return;
    };
    defer nested.close(io);
    var iterator = nested.iterate();
    while (try iterator.next(io)) |entry| {
        if (try childKind(io, nested, entry) == .directory) {
            // The archive's mode can keep its owner out.
            try nested.setFilePermissions(io, entry.name, .fromMode(0o700), .{});
            try removeTree(io, nested, entry.name);
        } else {
            try nested.deleteFile(io, entry.name);
        }
    }
    try dir.deleteDir(io, path);
}

test {
    _ = budget_mod;
    _ = policy_mod;
}
