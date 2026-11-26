const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const args = .{ .target = target, .optimize = optimize };

    const exe = b.addExecutable(.{
        .name = "m4-remote-runner-gate-consumer",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "ssh", .module = b.dependency("ssh", args).module("ssh") },
                .{ .name = "zio", .module = b.dependency("zio", args).module("zio") },
            },
        }),
    });
    b.installArtifact(exe);
    const run = b.addRunArtifact(exe);
    b.step("run", "Run the M4 remote runner gate consumer").dependOn(&run.step);
}
