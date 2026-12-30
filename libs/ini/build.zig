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

    const mod = b.addModule("ini", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    if (!(try developmentMode(b))) return;

    const test_step = b.step("test", "Run the ini donor, line-limit and XSH contract tests");
    const run_module_tests = b.addRunArtifact(b.addTest(.{ .root_module = mod }));
    run_module_tests.setCwd(b.path("."));
    test_step.dependOn(&run_module_tests.step);

    for ([_][]const u8{
        "src/test.zig",
        "test/line_limit.zig",
        "test/xsh_contract.zig",
    }) |file| {
        const test_mod = b.createModule(.{
            .root_source_file = b.path(file),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "ini", .module = mod }},
        });
        const run_tests = b.addRunArtifact(b.addTest(.{ .root_module = test_mod }));
        run_tests.setCwd(b.path("../.."));
        test_step.dependOn(&run_tests.step);
    }

    const fuzz_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("test/fuzz.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "ini", .module = mod }},
    }) });
    b.step("fuzz", "Run the fuzz targets over their seeds").dependOn(&b.addRunArtifact(fuzz_tests).step);
}
