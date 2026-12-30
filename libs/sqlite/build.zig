const std = @import("std");

fn developmentMode(b: *std.Build) !bool {
    if (comptime @hasDecl(std.Build, "root")) b.dependOnFileMetadata(b.path(".development"));
    const build_root = if (comptime @hasDecl(std.Build, "root")) b.root() else b.root;
    build_root.access(b.graph.io, ".development", .{}) catch |err| switch (err) {
        error.FileNotFound => return false,
        else => return err,
    };
    return true;
}

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const engine = b.dependency("sqlite3", .{ .target = target, .optimize = optimize });

    const sqlite = b.addModule("sqlite", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    sqlite.linkLibrary(engine.artifact("sqlite3"));

    if (!(try developmentMode(b))) return;

    const test_filter = b.option([]const u8, "filter", "Run only tests whose name matches this substring");
    const test_step = b.step("test", "Run the sqlite wrapper tests");
    const check_step = b.step("check", "Compile the sqlite tests without running them");
    for ([_][]const u8{ "src/root.zig", "tests/connection.zig" }) |root| {
        const tests = b.addTest(.{
            .root_module = b.createModule(.{
                .root_source_file = b.path(root),
                .target = target,
                .optimize = optimize,
                .link_libc = true,
                .imports = &.{.{ .name = "sqlite", .module = sqlite }},
            }),
            .filters = if (test_filter) |filter| &.{filter} else &.{},
        });
        tests.root_module.linkLibrary(engine.artifact("sqlite3"));
        check_step.dependOn(&tests.step);
        const run = b.addRunArtifact(tests);
        run.has_side_effects = true;
        test_step.dependOn(&run.step);
    }

    const fuzz_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("tests/fuzz.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "sqlite", .module = sqlite }},
    }) });
    b.step("fuzz", "Run the fuzz targets over their seeds").dependOn(&b.addRunArtifact(fuzz_tests).step);
}
