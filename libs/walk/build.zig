const std = @import("std");
const c_translation = @import("c_translation");
const builtin = @import("builtin");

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

    const dirent_mod = b.addModule("dirent", .{
        .root_source_file = b.path("src/walker/dirent.zig"),
        .target = target,
        .optimize = optimize,
    });

    const walker_mod = b.addModule("walker", .{
        .root_source_file = b.path("src/walker.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "dirent", .module = dirent_mod }},
    });

    const c_header = c_translation.add(b, .{
        .root_source_file = b.path("include/zlob.h"),
        .target = target,
        .optimize = optimize,
    });
    c_header.defineCMacro("__STDC_HOSTED__", "0");
    const header_mod = c_header.createModule();

    const flags_mod = b.addModule("zlob_flags", .{
        .root_source_file = b.path("src/flags.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "zlob_header", .module = header_mod }},
    });

    const core_mod = b.addModule("zlob_core", .{
        .root_source_file = b.path("src/zlob.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "walker", .module = walker_mod },
            .{ .name = "zlob_flags", .module = flags_mod },
            .{ .name = "dirent", .module = dirent_mod },
            .{ .name = "zlob_header", .module = header_mod },
        },
    });

    const public_mod = b.addModule("zlob", .{
        .root_source_file = b.path("src/lib.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "zlob", .module = core_mod },
            .{ .name = "zlob_flags", .module = flags_mod },
        },
    });

    const c_lib_mod = b.addModule("c_lib", .{
        .root_source_file = b.path("src/c_lib.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "zlob", .module = core_mod },
            .{ .name = "zlob_flags", .module = flags_mod },
            .{ .name = "zlob_header", .module = header_mod },
        },
    });

    const test_utils_mod = b.addModule("test_utils", .{
        .root_source_file = b.path("test/test_utils.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "zlob", .module = public_mod }},
    });

    const rootfs_dep = b.dependency("rootfs", .{ .target = target, .optimize = optimize });
    const zio_dep = b.dependency("zio", .{ .target = target, .optimize = optimize });

    const mod = b.addModule("walk", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "zlob", .module = public_mod },
            .{ .name = "zlob_core", .module = core_mod },
            .{ .name = "zlob_flags", .module = flags_mod },
            .{ .name = "rootfs", .module = rootfs_dep.module("rootfs") },
            .{ .name = "zio", .module = zio_dep.module("zio") },
        },
    });

    if (!(try developmentMode(b))) return;

    const test_step = b.step("test", "Run ported zlob tests and XSH walk contract cases");
    if (builtin.os.tag != .linux) {
        std.debug.print(
            "walk: SKIP tests/non_utf8_linux.zig on {s}: the recorded case needs a filename with invalid UTF-8 bytes; {s} cannot create one. It runs in the Linux Alpine lane.\n",
            .{ @tagName(builtin.os.tag), @tagName(builtin.os.tag) },
        );
    }

    const module_tests = b.addTest(.{ .root_module = mod });
    test_step.dependOn(&b.addRunArtifact(module_tests).step);

    const test_imports: []const std.Build.Module.Import = &.{
        .{ .name = "walk", .module = mod },
        .{ .name = "zlob", .module = public_mod },
        .{ .name = "zlob_core", .module = core_mod },
        .{ .name = "c_lib", .module = c_lib_mod },
        .{ .name = "test_utils", .module = test_utils_mod },
        .{ .name = "walker", .module = walker_mod },
        .{ .name = "zlob_flags", .module = flags_mod },
        .{ .name = "dirent", .module = dirent_mod },
        .{ .name = "rootfs", .module = rootfs_dep.module("rootfs") },
        .{ .name = "zio", .module = zio_dep.module("zio") },
    };

    for ([_][]const u8{
        "test/test_basic.zig",
        "test/test_walk.zig",
        "test/test_gitignore.zig",
        "test/test_gitignore_e2e.zig",
        "test/test_walker_paths.zig",
        "test/test_path_matcher.zig",
        "test/test_fnmatch.zig",
        "tests/xsh_contract.zig",
        "tests/git_compat.zig",
        "tests/api_test.zig",
        "tests/allocation_failure_test.zig",
        "tests/non_utf8_linux.zig",
        "src/walker.zig",
        "src/gitignore.zig",
        "src/fnmatch.zig",
        "src/pattern_context.zig",
    }) |file| {
        const test_mod = b.createModule(.{
            .root_source_file = b.path(file),
            .target = target,
            .optimize = optimize,
            .imports = test_imports,
        });
        const run = b.addRunArtifact(b.addTest(.{ .root_module = test_mod }));
        run.setCwd(b.path("."));
        test_step.dependOn(&run.step);
    }
}
