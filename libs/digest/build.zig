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

    // The one exported module: no runtime, no other first-party dependencies,
    // so a consumer's fetch graph stops here.
    const mod = b.addModule("digest", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    if (!(try developmentMode(b))) return;

    const test_step = b.step("test", "Run digest vectors and recorded XSH cases");

    const run_module_tests = b.addRunArtifact(b.addTest(.{ .root_module = mod }));
    test_step.dependOn(&run_module_tests.step);

    for ([_][]const u8{ "tests/vectors_test.zig", "tests/xsh_test.zig" }) |file| {
        const test_mod = b.createModule(.{
            .root_source_file = b.path(file),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "digest", .module = mod }},
        });
        const run_tests = b.addRunArtifact(b.addTest(.{ .root_module = test_mod }));
        // Cases live at the repository root, outside this package, and the
        // dependency's test step starts in libs/digest.
        run_tests.setCwd(b.path("../.."));
        test_step.dependOn(&run_tests.step);
    }

    const fuzz_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("tests/fuzz.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "digest", .module = mod }},
    }) });
    b.step("fuzz", "Run the fuzz targets over their seeds").dependOn(&b.addRunArtifact(fuzz_tests).step);
}
