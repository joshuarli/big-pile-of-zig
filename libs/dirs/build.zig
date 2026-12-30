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

    const known_folders_mod = b.addModule("known-folders", .{
        .root_source_file = b.path("known-folders.zig"),
        .target = target,
        .optimize = optimize,
    });
    const mod = b.addModule("dirs", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "known-folders", .module = known_folders_mod }},
    });

    if (!(try developmentMode(b))) return;

    const test_step = b.step("test", "Run dirs unit and XSH contract cases");
    const run_tests = b.addRunArtifact(b.addTest(.{ .root_module = mod }));
    test_step.dependOn(&run_tests.step);

    const contract_mod = b.createModule(.{
        .root_source_file = b.path("tests/xsh_contract.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "dirs", .module = mod }},
    });
    const contract_run = b.addRunArtifact(b.addTest(.{ .root_module = contract_mod }));
    contract_run.setCwd(b.path("../.."));
    contract_run.has_side_effects = true;
    test_step.dependOn(&contract_run.step);
}
