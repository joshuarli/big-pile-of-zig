const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const args = .{ .target = target, .optimize = optimize };
    const process = b.dependency("process", args).module("process");
    const zio = b.dependency("zio", args).module("zio");

    const root = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "process", .module = process },
            .{ .name = "zio", .module = zio },
        },
    });
    const exe = b.addExecutable(.{ .name = "zxsh", .root_module = root });
    b.installArtifact(exe);

    const tool = b.addExecutable(.{ .name = "zxsht", .root_module = b.createModule(.{
        .root_source_file = b.path("src/main_xsht.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "process", .module = process },
            .{ .name = "zio", .module = zio },
        },
    }) });
    b.installArtifact(tool);

    const tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/tests.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "process", .module = process },
            .{ .name = "zio", .module = zio },
        },
    }) });
    b.step("test", "Run zxsh unit tests").dependOn(&b.addRunArtifact(tests).step);
}
