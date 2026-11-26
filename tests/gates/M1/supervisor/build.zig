const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const args = .{ .target = target, .optimize = optimize };

    const exe = b.addExecutable(.{
        .name = "m1-supervisor-gate-consumer",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "process", .module = b.dependency("process", args).module("process") },
                .{ .name = "zio", .module = b.dependency("zio", args).module("zio") },
            },
        }),
    });
    b.installArtifact(exe);
    const run = b.addRunArtifact(exe);
    b.step("run", "Run the M1 process supervisor gate consumer").dependOn(&run.step);
}
