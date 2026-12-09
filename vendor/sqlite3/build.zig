const std = @import("std");

/// Compile-time options for the vendored engine. Loadable extensions,
/// deprecated interfaces and shared cache are compiled out; double-quoted
/// string literals are refused unless a connection enables them. The rest of
/// the SQL surface matches the bundled engine of XSH 2c92eebef (rusqlite's
/// bundled build): LIKE on blobs keeps SQLite's default, and FTS3/4 with
/// parenthesized queries, FTS5, R*Tree, dbstat, STAT4 and soundex are
/// compiled in. Thread safety, journaling and synchronous writes keep
/// SQLite's defaults.
pub const c_flags = [_][]const u8{
    "-DSQLITE_THREADSAFE=1",
    "-DSQLITE_DQS=0",
    "-DSQLITE_OMIT_LOAD_EXTENSION",
    "-DSQLITE_OMIT_DEPRECATED",
    "-DSQLITE_OMIT_SHARED_CACHE",
    "-DSQLITE_DEFAULT_MEMSTATUS=0",
    "-DSQLITE_ENABLE_FTS3",
    "-DSQLITE_ENABLE_FTS3_PARENTHESIS",
    "-DSQLITE_ENABLE_FTS5",
    "-DSQLITE_ENABLE_RTREE",
    "-DSQLITE_ENABLE_DBSTAT_VTAB",
    "-DSQLITE_ENABLE_STAT4",
    "-DSQLITE_SOUNDEX",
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
