//! XSH's `diff.unified` and `patch.apply` contract, on parallax computation
//! and rootfs descriptors. Patches never name a host path: every lookup,
//! creation and publication goes through a root the caller owns.
const std = @import("std");
const parallax = @import("parallax");
const rootfs = @import("rootfs");
const Root = rootfs.Root;
const publication = rootfs.publication;
const Io = std.Io;
const Allocator = std.mem.Allocator;

pub const Error = error{
    OutOfMemory,
    Diff,
    DiffRead,
    DiffPath,
    Patch,
    Parse,
    Path,
    Escape,
    Root,
    Mode,
    Binary,
    Apply,
    Read,
    Write,
    Remove,
    CreateDir,
    PublishedNotDurable,
    Resource,
    Permission,
    ReadOnly,
    Io,
    InputTooLarge,
    Canceled,
};

/// The XSH error kind a failure maps to. A caller that prints or compares
/// error kinds sees the same names as the Rust implementation.
pub fn errorKind(err: anyerror) []const u8 {
    return switch (err) {
        error.Diff => "diff",
        error.DiffRead => "diff-read",
        error.DiffPath => "diff-path",
        error.Patch => "patch",
        error.Parse => "patch-parse",
        error.Path => "patch-path",
        error.Escape => "patch-escape",
        error.Root => "patch-root",
        error.Mode => "patch-mode",
        error.Binary => "patch-binary",
        error.Apply => "patch-apply",
        error.Read => "patch-read",
        error.Write => "patch-write",
        error.Remove => "patch-remove",
        error.CreateDir => "patch-create-dir",
        error.PublishedNotDurable => "patch-write",
        error.Resource, error.ReadOnly, error.Io => "patch-write",
        error.Permission => "patch-path",
        else => @errorName(err),
    };
}

pub const DiffOptions = struct {
    old_name: []const u8 = "original",
    new_name: []const u8 = "modified",
    algorithm: parallax.Algorithm = .myers,
    minimal: bool = false,
};

pub const DiffResult = struct {
    files: u64,
    hunks: u64,
    text: []u8,
};

fn diffError(err: anyerror) Error {
    return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.InputTooLarge => error.InputTooLarge,
        error.Canceled => error.Canceled,
        else => error.Diff,
    };
}

/// The unified patch as XSH's `diff.unified` prints it: the `---`/`+++`
/// headers and the git-identical body. `files` is one when there is a hunk.
/// `text` is allocated from `alloc`, owned by the caller, and is invalid
/// after `alloc` is freed. A failure leaves no partial output.
pub fn diffUnified(
    alloc: Allocator,
    old: []const u8,
    new: []const u8,
    context: i64,
    options: DiffOptions,
) Error!DiffResult {
    if (context < 0) return error.Diff;
    var differ: parallax.Differ = .init(alloc);
    defer differ.deinit();
    const d = differ.lines(old, new, .{
        .algorithm = options.algorithm,
        .minimal = options.minimal,
    }) catch |err| return diffError(err);
    const hunk_options: parallax.HunkOptions = .{ .context = std.math.lossyCast(u32, context) };
    var count: u64 = 0;
    var it = d.hunks(hunk_options);
    while (it.next(&.{}) != null) count += 1;
    var out: Io.Writer.Allocating = .init(alloc);
    errdefer out.deinit();
    if (count == 0) {
        out.writer.print("--- {s}\n+++ {s}\n", .{ options.old_name, options.new_name }) catch return error.OutOfMemory;
        return .{ .files = 0, .hunks = 0, .text = out.toOwnedSlice() catch return error.OutOfMemory };
    }
    parallax.writeUnified(&out.writer, d, .{
        .hunks = hunk_options,
        .files = .{ .old = options.old_name, .new = options.new_name },
    }, .{}) catch |err| return diffError(err);
    return .{
        .files = if (count == 0) 0 else 1,
        .hunks = count,
        .text = out.toOwnedSlice() catch return error.OutOfMemory,
    };
}

pub const ApplyOptions = struct {
    /// Leading path components to remove from each patch path, as GNU
    /// patch's `-p`. A section with fewer components is refused.
    strip_components: usize = 0,
    /// Permit a create, rename or copy to replace an existing regular file.
    overwrite: bool = false,
    /// Read `diff --git`, mode, rename and copy headers. With false, only
    /// the unified `---`/`+++` names decide the operation.
    git_headers: bool = true,
    /// Receives XSH's message for the failure `apply` returns.
    failure: ?*Failure = null,
};

/// XSH's message for a failed `apply`. `hunk` is the 1-based hunk that did
/// not apply, for `error.Apply`; `message` is static text for the rest, or
/// empty when the failure is a host error the caller describes.
pub const Failure = struct {
    message: []const u8 = "",
    hunk: ?usize = null,
};

fn fail(options: ApplyOptions, err: Error, message: []const u8) Error {
    if (options.failure) |failure| failure.* = .{ .message = message };
    return err;
}

pub const ApplyResult = struct {
    files: u64,
    hunks: u64,
};

const MaxFileBytes = 64 * 1024 * 1024;

fn parseIntMode(value: []const u8) Error!Mode {
    const parsed = std.fmt.parseInt(u32, value, 8) catch return error.Parse;
    return switch (parsed) {
        0o100644 => .regular,
        0o100755 => .executable,
        0o120000 => .symlink,
        0o160000 => .gitlink,
        else => error.Parse,
    };
}

const Mode = enum { regular, executable, symlink, gitlink };

fn bits(mode: Mode) std.posix.mode_t {
    return switch (mode) {
        .regular => 0o644,
        .executable => 0o755,
        else => 0o644,
    };
}

const Operation = enum { create, delete, modify, rename, copy };

const FileOp = struct {
    operation: Operation,
    source: []const u8,
    target: []const u8,
    new_mode: ?Mode = null,
};

fn gitPaths(line: []const u8) ?[2][]const u8 {
    const rest = line["diff --git ".len..];
    var best: ?struct { at: usize, suffix: usize } = null;
    for (rest, 0..) |byte, i| {
        if (byte != ' ') continue;
        const left = rest[0..i];
        const right = rest[i + 1 ..];
        if (left.len == 0 or right.len == 0) continue;
        var suffix: usize = 0;
        while (suffix < left.len and suffix < right.len and
            left[left.len - 1 - suffix] == right[right.len - 1 - suffix]) : (suffix += 1)
        {}
        if (best == null or suffix > best.?.suffix) best = .{ .at = i, .suffix = suffix };
    }
    const found = best orelse return null;
    return .{ rest[0..found.at], rest[found.at + 1 ..] };
}

fn fileOperation(file: parallax.patch.File, git_headers: bool) Error!FileOp {
    var old_mode: ?Mode = null;
    var new_mode: ?Mode = null;
    var rename_from: ?[]const u8 = null;
    var rename_to: ?[]const u8 = null;
    var copy_from: ?[]const u8 = null;
    var copy_to: ?[]const u8 = null;
    var diff_paths: ?[2][]const u8 = null;
    var binary = false;
    for (file.header) |line| {
        if (std.mem.startsWith(u8, line, "diff --git ")) {
            if (git_headers) diff_paths = gitPaths(line);
        } else if (std.mem.startsWith(u8, line, "old mode ")) {
            old_mode = try parseIntMode(line["old mode ".len..]);
        } else if (std.mem.startsWith(u8, line, "new mode ")) {
            new_mode = try parseIntMode(line["new mode ".len..]);
        } else if (std.mem.startsWith(u8, line, "new file mode ")) {
            new_mode = try parseIntMode(line["new file mode ".len..]);
        } else if (std.mem.startsWith(u8, line, "deleted file mode ")) {
            old_mode = try parseIntMode(line["deleted file mode ".len..]);
        } else if (std.mem.startsWith(u8, line, "rename from ")) {
            rename_from = line["rename from ".len..];
        } else if (std.mem.startsWith(u8, line, "rename to ")) {
            rename_to = line["rename to ".len..];
        } else if (std.mem.startsWith(u8, line, "copy from ")) {
            copy_from = line["copy from ".len..];
        } else if (std.mem.startsWith(u8, line, "copy to ")) {
            copy_to = line["copy to ".len..];
        } else if (std.mem.startsWith(u8, line, "Binary files ") or
            std.mem.startsWith(u8, line, "GIT binary patch"))
        {
            binary = true;
        }
    }
    if (binary) return error.Binary;
    if (old_mode == .symlink or old_mode == .gitlink or
        new_mode == .symlink or new_mode == .gitlink) return error.Mode;

    if (git_headers and rename_from != null and rename_to != null)
        return .{ .operation = .rename, .source = rename_from.?, .target = rename_to.?, .new_mode = new_mode };
    if (git_headers and copy_from != null and copy_to != null)
        return .{ .operation = .copy, .source = copy_from.?, .target = copy_to.?, .new_mode = new_mode };
    const old_name = file.old_name orelse if (diff_paths) |p| p[0] else null;
    const new_name = file.new_name orelse if (diff_paths) |p| p[1] else null;
    if (old_name != null and std.mem.eql(u8, old_name.?, "/dev/null")) {
        const target = new_name orelse return error.Parse;
        return .{ .operation = .create, .source = "", .target = target, .new_mode = new_mode };
    }
    if (new_name != null and std.mem.eql(u8, new_name.?, "/dev/null")) {
        const source = old_name orelse return error.Parse;
        return .{ .operation = .delete, .source = source, .target = "", .new_mode = new_mode };
    }
    if (old_name != null and new_name != null)
        return .{ .operation = .modify, .source = old_name.?, .target = new_name.?, .new_mode = new_mode };
    return error.Parse;
}

fn cleanPath(alloc: Allocator, raw: []const u8, strip: usize, options: ApplyOptions) Error![]u8 {
    var rest = raw;
    for (0..strip) |_| {
        const slash = std.mem.findScalar(u8, rest, '/') orelse return fail(options, error.Path, "empty patch path");
        rest = rest[slash + 1 ..];
    }
    if (rest.len == 0) return fail(options, error.Path, "empty patch path");
    if (std.Io.Dir.path.isAbsolute(rest)) return fail(options, error.Path, "invalid patch path");
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(alloc);
    var parts = std.mem.splitScalar(u8, rest, '/');
    while (parts.next()) |part| {
        if (part.len == 0 or std.mem.eql(u8, part, ".")) continue;
        if (std.mem.eql(u8, part, "..")) return fail(options, error.Path, "invalid patch path");
        try out.appendSlice(alloc, part);
        try out.append(alloc, '/');
    }
    if (out.items.len == 0) return fail(options, error.Path, "empty patch path");
    out.items.len -= 1;
    return out.toOwnedSlice(alloc);
}

fn mapConfine(err: anyerror) Error {
    return switch (err) {
        // cleanPath has already rejected absolute and climbing paths, so a
        // bad name from a strict confined open is a symlink in an ancestor.
        error.BadPathName, error.SymLinkLoop => error.Escape,
        error.FileNotFound, error.PathAlreadyExists, error.IsDir, error.NotDir => error.Path,
        error.SystemResources, error.ProcessFdQuotaExceeded, error.SystemFdQuotaExceeded => error.Resource,
        error.AccessDenied => error.Permission,
        error.ReadOnlyFileSystem => error.ReadOnly,
        error.FileSystem, error.Unexpected => error.Io,
        error.OutOfMemory => error.OutOfMemory,
        else => error.Io,
    };
}

/// The confinement failure `err`, with Rust's host message for the
/// missing-file cases XSH reports by errno.
fn confined(options: ApplyOptions, err: anyerror) Error {
    const message = switch (err) {
        error.FileNotFound => "No such file or directory (os error 2)",
        error.NotDir => "Not a directory (os error 20)",
        else => return mapConfine(err),
    };
    return fail(options, mapConfine(err), message);
}

fn readRegular(alloc: Allocator, io: Io, root: Root, path: []const u8, options: ApplyOptions) Error![]u8 {
    const fd = rootfs.confine.open(root.fd, path, .read, 0, true) catch |err| return confined(options, err);
    var file: Io.File = .{ .handle = fd, .flags = .{ .nonblocking = false } };
    defer file.close(io);
    const info = file.stat(io) catch return error.Read;
    if (info.kind != .file) return fail(options, error.Path, "target is not a file");
    var buffer: [8192]u8 = undefined;
    var reader = file.reader(io, &buffer);
    return reader.interface.allocRemaining(alloc, .limited(MaxFileBytes)) catch |err| switch (err) {
        error.StreamTooLong => error.InputTooLarge,
        error.OutOfMemory => error.OutOfMemory,
        else => error.Read,
    };
}

fn ensureParents(io: Io, root: Root, path: []const u8) Error!void {
    const slash = std.mem.findScalarLast(u8, path, '/') orelse return;
    const parent = path[0..slash];
    if (parent.len == 0) return;
    if (root.statNoFollow(io, parent)) |info| {
        return switch (info.kind) {
            .directory => {},
            .sym_link => error.Escape,
            else => error.Path,
        };
    } else |err| switch (err) {
        error.FileNotFound, error.NotDir => {
            root.mkdir(io, parent, true, 0o777) catch |e| return mapConfine(e);
        },
        else => return mapConfine(err),
    }
}

fn targetState(io: Io, root: Root, path: []const u8) Error!enum { absent, regular, other } {
    const info = root.statNoFollow(io, path) catch |err| switch (err) {
        error.FileNotFound, error.NotDir => return .absent,
        else => return mapConfine(err),
    };
    return switch (info.kind) {
        .file => .regular,
        .sym_link => error.Escape,
        else => .other,
    };
}

fn writeOutput(
    io: Io,
    root: Root,
    path: []const u8,
    bytes: []const u8,
    mode: std.posix.mode_t,
    replace: bool,
) Error!void {
    switch (try targetState(io, root, path)) {
        .absent => {},
        .regular => if (!replace) return error.Path,
        .other => return error.Path,
    }
    try ensureParents(io, root, path);
    const result = publication.writeFile(io, root, path, bytes, .{
        .policy = if (replace) .replace else .create,
        .permissions = Io.File.Permissions.fromMode(mode),
        .require_regular_or_absent = true,
        .temp_prefix = ".xsh-patch-",
    }) catch |err| return switch (err) {
        error.PathAlreadyExists, error.FileNotFound, error.NotDir => error.Path,
        error.InvalidTarget => error.Escape,
        error.PublishedNotDurable => error.PublishedNotDurable,
        error.AccessDenied => error.Permission,
        error.ReadOnlyFileSystem => error.ReadOnly,
        error.SystemResources => error.Resource,
        else => error.Write,
    };
    if (!result.published) return error.Path;
}

fn removeOutput(io: Io, root: Root, path: []const u8) Error!void {
    root.unlink(io, path) catch |err| return mapConfine(err);
}

fn patchedBytes(alloc: Allocator, base: []const u8, file: parallax.patch.File, options: ApplyOptions) Error![]u8 {
    var out: Io.Writer.Allocating = .init(alloc);
    errdefer out.deinit();
    const results = alloc.alloc(parallax.patch.HunkResult, file.hunks.len) catch return error.OutOfMemory;
    defer alloc.free(results);
    parallax.patch.apply(alloc, &out.writer, base, file, .{ .rejects = .fail }, results) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            if (options.failure) |failure| failure.* = .{ .hunk = for (results, 0..) |result, index| {
                if (result == .rejected) break index + 1;
            } else null };
            return error.Apply;
        },
    };
    return out.toOwnedSlice() catch return error.OutOfMemory;
}

/// Open a root by host path and apply one patch under it. The anchor is
/// opened with no symlink following in one operation, so a swap between a
/// check and the open cannot redirect the root. The root is closed before
/// returning; `apply` on an already opened `Root` is the form that lets a
/// caller keep the descriptor across operations.
pub fn applyPath(
    alloc: Allocator,
    io: Io,
    path: []const u8,
    text: []const u8,
    options: ApplyOptions,
) Error!ApplyResult {
    const parent_path = std.Io.Dir.path.dirname(path) orelse ".";
    const leaf = std.Io.Dir.path.basename(path);
    if (leaf.len == 0) return error.Root;
    const parent_fd = rootfs.confine.openRoot(parent_path) catch return error.Root;
    defer _ = std.posix.system.close(parent_fd);
    const fd = rootfs.confine.open(parent_fd, leaf, .dir, 0, true) catch return error.Root;
    var root = Root{ .fd = fd };
    defer root.close();
    var file: Io.File = .{ .handle = fd, .flags = .{ .nonblocking = false } };
    const info = file.stat(io) catch return error.Root;
    if (info.kind != .directory) return error.Root;
    return apply(alloc, io, root, text, options);
}

/// Apply a unified or git patch through rooted descriptors. A hunk that
/// does not apply fails before any file is published; earlier file sections
/// in the same patch stay published, as in XSH.
pub fn apply(
    alloc: Allocator,
    io: Io,
    root: Root,
    text: []const u8,
    options: ApplyOptions,
) Error!ApplyResult {
    var parsed = parallax.patch.parse(alloc, text, .{}) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return fail(options, error.Parse, "invalid patch"),
    };
    defer parsed.deinit();
    if (parsed.files.len == 0) return fail(options, error.Parse, "error parsing patches at byte 0: no valid patches found");
    var files: u64 = 0;
    var hunks: u64 = 0;
    for (parsed.files) |file| {
        const op = fileOperation(file, options.git_headers) catch |err| return fail(options, err, switch (err) {
            error.Binary => "binary patches are not supported",
            error.Mode => "unsupported file mode",
            else => "invalid patch",
        });
        const source = if (op.operation == .create)
            try alloc.dupe(u8, "")
        else
            try cleanPath(alloc, op.source, options.strip_components, options);
        defer alloc.free(source);
        const target = if (op.operation == .delete)
            try alloc.dupe(u8, "")
        else
            try cleanPath(alloc, op.target, options.strip_components, options);
        defer alloc.free(target);
        hunks += file.hunks.len;

        switch (op.operation) {
            .create => {
                if ((try targetState(io, root, target)) != .absent and !options.overwrite) return fail(options, error.Path, "target exists");
                const bytes = try patchedBytes(alloc, "", file, options);
                defer alloc.free(bytes);
                try writeOutput(io, root, target, bytes, if (op.new_mode) |m| bits(m) else 0o644, options.overwrite);
            },
            .delete => {
                const base = try readRegular(alloc, io, root, source, options);
                defer alloc.free(base);
                const bytes = try patchedBytes(alloc, base, file, options);
                defer alloc.free(bytes);
                if (bytes.len != 0) return fail(options, error.Apply, "delete patch leaves file content");
                try removeOutput(io, root, source);
            },
            .modify => {
                const previous = root.statNoFollow(io, source) catch |err| return confined(options, err);
                if (previous.kind == .sym_link) return fail(options, error.Escape, "symlink target");
                if (previous.kind != .file) return fail(options, error.Path, "target is not a file");
                const base = try readRegular(alloc, io, root, source, options);
                defer alloc.free(base);
                const bytes = try patchedBytes(alloc, base, file, options);
                defer alloc.free(bytes);
                const mode: std.posix.mode_t = if (op.new_mode) |m| bits(m) else @as(std.posix.mode_t, @intCast(previous.permissions.toMode() & 0o7777));
                const in_place = std.mem.eql(u8, source, target);
                if (!in_place and (try targetState(io, root, target)) != .absent and !options.overwrite) return fail(options, error.Path, "target exists");
                try writeOutput(io, root, target, bytes, mode, in_place or options.overwrite);
                if (!in_place) try removeOutput(io, root, source);
            },
            .rename, .copy => {
                const previous = root.statNoFollow(io, source) catch |err| return confined(options, err);
                if (previous.kind == .sym_link) return fail(options, error.Escape, "symlink target");
                if (previous.kind != .file) return fail(options, error.Path, "target is not a file");
                const base = try readRegular(alloc, io, root, source, options);
                defer alloc.free(base);
                const bytes = try patchedBytes(alloc, base, file, options);
                defer alloc.free(bytes);
                if ((try targetState(io, root, target)) != .absent and !options.overwrite) return fail(options, error.Path, "target exists");
                const mode: std.posix.mode_t = if (op.new_mode) |m| bits(m) else @as(std.posix.mode_t, @intCast(previous.permissions.toMode() & 0o7777));
                try writeOutput(io, root, target, bytes, mode, options.overwrite);
                if (op.operation == .rename) try removeOutput(io, root, source);
            },
        }
        files += 1;
    }
    return .{ .files = files, .hunks = hunks };
}

test {
    _ = rootfs;
}
