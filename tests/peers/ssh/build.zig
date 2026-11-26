const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const ssh_dep = b.dependency("ssh", .{ .target = target, .optimize = optimize });
    const consumer = b.addExecutable(.{
        .name = "ssh-peer-consumer",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "ssh", .module = ssh_dep.module("ssh") },
                .{ .name = "sshz", .module = ssh_dep.module("ssh") },
            },
        }),
    });
    b.installArtifact(consumer);
}
