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

    const archive = b.dependency("archive", .{ .target = target, .optimize = optimize });
    const compress = b.dependency("compress", .{ .target = target, .optimize = optimize });
    const rootfs = b.dependency("rootfs", .{ .target = target, .optimize = optimize });
    const mod = b.addModule("extract", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "archive", .module = archive.module("archive") },
            .{ .name = "compress", .module = compress.module("compress") },
            .{ .name = "rootfs", .module = rootfs.module("rootfs") },
        },
    });

    if (!(try developmentMode(b))) return;

    const test_step = b.step("test", "Run verified extraction, fault and recorded XSH cases");
    const unit = b.addTest(.{ .root_module = mod });
    const unit_run = b.addRunArtifact(unit);
    unit_run.setCwd(b.path("../.."));
    unit_run.has_side_effects = true;
    test_step.dependOn(&unit_run.step);

    const shakedown = b.dependency("shakedown", .{ .target = target, .optimize = optimize });
    const zio = b.dependency("zio", .{ .target = target, .optimize = optimize });
    const contract = b.createModule(.{
        .root_source_file = b.path("../../tests/xsh-contract/contract.zig"),
        .target = target,
        .optimize = optimize,
    });
    const test_imports: []const std.Build.Module.Import = &.{
        .{ .name = "extract", .module = mod },
        .{ .name = "archive", .module = archive.module("archive") },
        .{ .name = "compress", .module = compress.module("compress") },
        .{ .name = "rootfs", .module = rootfs.module("rootfs") },
        .{ .name = "shakedown", .module = shakedown.module("shakedown") },
        .{ .name = "zio", .module = zio.module("zio") },
        .{ .name = "contract", .module = contract },
    };
    for ([_][]const u8{ "tests/fault_test.zig", "tests/xsh_contract.zig", "tests/stream_test.zig", "tests/merge_test.zig" }) |file| {
        const t = b.addTest(.{
            .root_module = b.createModule(.{
                .root_source_file = b.path(file),
                .target = target,
                .optimize = optimize,
                .imports = test_imports,
            }),
        });
        const run = b.addRunArtifact(t);
        run.setCwd(b.path("../.."));
        run.has_side_effects = true;
        test_step.dependOn(&run.step);
    }

    const fuzz_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("tests/fuzz.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "extract", .module = mod },
            .{ .name = "archive", .module = archive.module("archive") },
        },
    }) });
    b.step("fuzz", "Run the fuzz targets over their seeds").dependOn(&b.addRunArtifact(fuzz_tests).step);
}
