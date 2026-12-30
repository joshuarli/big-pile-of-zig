const std = @import("std");

fn developmentMode(b: *std.Build) bool {
    if (comptime @hasDecl(std.Build, "root")) b.dependOnFileMetadata(b.path(".development"));
    const build_root = if (comptime @hasDecl(std.Build, "root")) b.root() else b.root;
    build_root.access(b.graph.io, ".development", .{}) catch return false;
    return true;
}

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const mod = b.addModule("json", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    if (!developmentMode(b)) return;

    const testingx_dep = b.lazyDependency("testingx", .{ .target = target });
    const test_runner: ?std.Build.Step.Compile.TestRunner = if (testingx_dep) |dep|
        .{ .path = dep.path("src/runner.zig"), .mode = .simple }
    else
        null;

    const test_step = b.step("test", "Run strict JSON, JSON Lines and XSH contract tests");

    const mod_tests = b.addTest(.{ .root_module = mod, .test_runner = test_runner });
    const run_mod_tests = b.addRunArtifact(mod_tests);
    run_mod_tests.setCwd(b.path("."));
    test_step.dependOn(&run_mod_tests.step);

    for ([_][]const u8{ "test/jsontestsuite.zig", "test/contract_cases.zig" }) |root_file| {
        const test_mod = b.createModule(.{
            .root_source_file = b.path(root_file),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "json", .module = mod }},
        });
        const tests = b.addTest(.{ .root_module = test_mod, .test_runner = test_runner });
        const run_tests = b.addRunArtifact(tests);
        run_tests.setCwd(b.path("."));
        test_step.dependOn(&run_tests.step);
    }

    const fuzz_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("test/fuzz.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "json", .module = mod }},
    }) });
    b.step("fuzz", "Run the fuzz targets over their seeds").dependOn(&b.addRunArtifact(fuzz_tests).step);
}
