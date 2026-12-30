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

    const tls = b.dependency("tls", .{ .target = target, .optimize = optimize });
    const mod = b.addModule("trust", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "tls", .module = tls.module("tls") }},
    });

    if (!(try developmentMode(b))) return;

    const imports: []const std.Build.Module.Import = &.{
        .{ .name = "trust", .module = mod },
        .{ .name = "tls", .module = tls.module("tls") },
    };

    const test_step = b.step("test", "Run trust unit and recorded XSH contract cases");
    const run_module_tests = b.addRunArtifact(b.addTest(.{ .root_module = mod }));
    test_step.dependOn(&run_module_tests.step);

    const check_step = b.step("check", "Compile the trust test roots without running them");
    var test_roots: []const []const u8 = &.{ "tests/trust_test.zig", "tests/xsh_contract.zig" };
    if (target.result.os.tag == .macos) {
        test_roots = &.{ "tests/trust_test.zig", "tests/xsh_contract.zig", "tests/macos_test.zig" };
    }
    for (test_roots) |file| {
        const test_mod = b.createModule(.{
            .root_source_file = b.path(file),
            .target = target,
            .optimize = optimize,
            .imports = imports,
        });
        const artifact = b.addTest(.{ .root_module = test_mod });
        check_step.dependOn(&artifact.step);
        const run = b.addRunArtifact(artifact);
        run.setCwd(b.path("../.."));
        run.has_side_effects = true;
        test_step.dependOn(&run.step);
    }

    const sanitizer_step = b.step("test-sanitizer", "Run trust's abandoned-job tests under ThreadSanitizer");
    const sanitizer_mod = b.createModule(.{
        .root_source_file = b.path("tests/macos_test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = imports,
        .sanitize_thread = true,
    });
    const sanitizer_run = b.addRunArtifact(b.addTest(.{ .root_module = sanitizer_mod }));
    sanitizer_run.setCwd(b.path("../.."));
    sanitizer_run.has_side_effects = true;
    sanitizer_step.dependOn(&sanitizer_run.step);

    const fuzz_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("tests/fuzz.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "trust", .module = mod }},
    }) });
    b.step("fuzz", "Run the fuzz targets over their seeds").dependOn(&b.addRunArtifact(fuzz_tests).step);
}
