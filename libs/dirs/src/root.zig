//! Platform directory discovery.
//!
//! `known_folders` is the unmodified `ziglibs/known-folders` snapshot at
//! c7a8a1974ccf8b5b022ee7f4b13fd734cdd89ae1, ported to Zig 0.17.1.
const std = @import("std");

pub const known_folders = @import("known-folders");

test "known-folders resolves home from an injected environment" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var environ = std.process.Environ.Map.init(alloc);
    defer environ.deinit();
    try environ.put("HOME", "/probe/home");

    const path = try known_folders.getPath(std.testing.io, alloc, &environ, .home);
    if (path) |value| try std.testing.expectEqualStrings("/probe/home", value);
}
