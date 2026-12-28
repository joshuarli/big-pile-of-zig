//! Staged publication, ported from `pedronaugusto/airlock@8019c0e`.
//!
//! The staged bytes are created under an exclusive temporary name beside the
//! destination, written, synced, and then renamed into place. A fault before
//! the rename leaves the old destination; one after it leaves the new one.
//! The three publish policies decide what happens when the name is taken.
const std = @import("std");
const Root = @import("Rooted.zig").Root;
const Io = std.Io;

pub const Policy = enum {
    /// Rename over whatever holds the name.
    replace,
    /// Publish only when the name is free; otherwise refuse with
    /// `error.PathAlreadyExists` and keep the existing file.
    create,
    /// Publish only when the name is free; otherwise discard the staged file
    /// and report that the existing file was kept.
    keep,
};

pub const Options = struct {
    policy: Policy = .replace,
    permissions: Io.File.Permissions = .default_file,
    /// Reject a target that is not a regular file or absent, as XSH's
    /// `replace: "regular_or_absent"` does.
    require_regular_or_absent: bool = false,
    temp_prefix: []const u8 = ".tmp-",
    sync_file: bool = true,
    sync_dir: bool = true,
    diagnostics: ?*Diagnostics = null,
};

pub const Result = struct {
    published: bool,
    kept_existing: bool = false,
};

/// The cause hidden behind `error.PublishedNotDurable`: the directory
/// sync failed after the rename had already published the new bytes.
pub const Diagnostics = struct {
    cause: ?anyerror = null,
    cleanup_error: ?anyerror = null,
};

fn tempName(io: Io, prefix: []const u8, out: []u8) ![]const u8 {
    const prefix_len = prefix.len;
    if (prefix_len + 16 > out.len) return error.NameTooLong;
    @memcpy(out[0..prefix_len], prefix);
    var entropy: [8]u8 = undefined;
    io.random(&entropy);
    const digits = "0123456789abcdef";
    for (entropy, 0..) |byte, i| {
        out[prefix_len + i * 2] = digits[byte >> 4];
        out[prefix_len + i * 2 + 1] = digits[byte & 0xf];
    }
    return out[0 .. prefix_len + 16];
}

fn isRegular(io: Io, root: Root, path: []const u8) !bool {
    const info = try root.statNoFollow(io, path);
    return info.kind == .file;
}

/// Creates, fills and publishes one staged file. All I/O after the confined
/// parent open goes through `io`, so a fault injection layer sees every step.
pub fn writeFile(
    io: Io,
    root: Root,
    path: []const u8,
    bytes: []const u8,
    options: Options,
) !Result {
    const scoped = try root.parent(io, path, true);
    defer scoped.close(io);
    var temp_buf: [256]u8 = undefined;
    const temp = try tempName(io, options.temp_prefix, &temp_buf);

    var file = try scoped.dir.createFile(io, temp, .{
        .exclusive = true,
        .permissions = options.permissions,
        .truncate = true,
    });
    var open = true;
    var published = false;
    defer {
        if (open) file.close(io);
        if (!published) scoped.dir.deleteFile(io, temp) catch |err| {
            if (options.diagnostics) |diagnostics| diagnostics.cleanup_error = err;
        };
    }

    try file.writePositionalAll(io, bytes, 0);
    if (options.sync_file) try file.sync(io);
    file.close(io);
    open = false;

    const taken = blk: {
        _ = root.statNoFollow(io, path) catch |err| switch (err) {
            error.FileNotFound, error.NotDir => break :blk false,
            else => return err,
        };
        break :blk true;
    };
    if (taken) {
        switch (options.policy) {
            .replace => {
                if (options.require_regular_or_absent and !try isRegular(io, root, path))
                    return error.InvalidTarget;
            },
            .create => return error.PathAlreadyExists,
            .keep => return .{ .published = false, .kept_existing = true },
        }
    }

    if (options.policy == .replace) {
        try scoped.dir.rename(temp, scoped.dir, scoped.name, io);
    } else {
        scoped.dir.renamePreserve(temp, scoped.dir, scoped.name, io) catch |err| switch (err) {
            error.PathAlreadyExists => {
                if (options.policy == .keep) return .{ .published = false, .kept_existing = true };
                return error.PathAlreadyExists;
            },
            else => return err,
        };
    }
    published = true;

    if (options.sync_dir) {
        const dir_file: Io.File = .{ .handle = scoped.dir.handle, .flags = .{ .nonblocking = false } };
        dir_file.sync(io) catch |err| {
            if (options.diagnostics) |diagnostics| diagnostics.cause = err;
            return error.PublishedNotDurable;
        };
    }
    return .{ .published = true };
}

test {
    _ = Root;
}
