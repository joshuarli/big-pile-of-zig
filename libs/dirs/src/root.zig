//! Platform directory discovery.
//!
//! `known_folders` is the unmodified `ziglibs/known-folders` snapshot at
//! c7a8a1974ccf8b5b022ee7f4b13fd734cdd89ae1, ported to Zig 0.17.1.
const std = @import("std");

pub const known_folders = @import("known-folders");

/// Rust `directories` 6.0.0 naming and environment rules used by XSH.
pub const adapter = @import("adapter.zig");
pub const Options = adapter.Options;
pub const UserDir = adapter.UserDir;
pub const ProjectDir = adapter.ProjectDir;
pub const userPath = adapter.userPath;
pub const projectPath = adapter.projectPath;

test {
    _ = adapter;
}

test "known-folders resolves home from an injected environment" {
    const alloc = std.testing.allocator;

    var environ = std.process.Environ.Map.init(alloc);
    defer environ.deinit();
    try environ.put("HOME", "/probe/home");

    const path = (try known_folders.getPath(std.testing.io, alloc, &environ, .home)).?;
    defer alloc.free(path);
    try std.testing.expectEqualStrings("/probe/home", path);
}
