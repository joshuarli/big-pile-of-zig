const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const args = .{ .target = target, .optimize = optimize };

    const exe = b.addExecutable(.{
        .name = "m2-unpacker-gate-consumer",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "archive", .module = b.dependency("archive", args).module("archive") },
                .{ .name = "compress", .module = b.dependency("compress", args).module("compress") },
                .{ .name = "extract", .module = b.dependency("extract", args).module("extract") },
                .{ .name = "rootfs", .module = b.dependency("rootfs", args).module("rootfs") },
                .{ .name = "zio", .module = b.dependency("zio", args).module("zio") },
            },
        }),
    });
    b.installArtifact(exe);
    const run = b.addRunArtifact(exe);
    b.step("run", "Run the M2 package unpacker gate consumer").dependOn(&run.step);
}
