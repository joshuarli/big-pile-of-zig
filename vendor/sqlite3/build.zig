const std = @import("std");

/// Compile-time options for the vendored engine. Loadable extensions,
/// deprecated interfaces and shared cache are compiled out; double-quoted
/// string literals are refused. Thread safety, journaling and synchronous
/// writes keep SQLite's defaults.
pub const c_flags = [_][]const u8{
    "-DSQLITE_THREADSAFE=1",
    "-DSQLITE_DQS=0",
    "-DSQLITE_OMIT_LOAD_EXTENSION",
    "-DSQLITE_OMIT_DEPRECATED",
    "-DSQLITE_OMIT_SHARED_CACHE",
    "-DSQLITE_DEFAULT_MEMSTATUS=0",
    "-DSQLITE_LIKE_DOESNT_MATCH_BLOBS",
};

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const module = b.createModule(.{
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    module.addCSourceFile(.{ .file = b.path("src/sqlite3.c"), .flags = &c_flags });
    module.addIncludePath(b.path("src"));
    const lib = b.addLibrary(.{ .name = "sqlite3", .linkage = .static, .root_module = module });
    lib.installHeader(b.path("src/sqlite3.h"), "sqlite3.h");
    b.installArtifact(lib);
}
