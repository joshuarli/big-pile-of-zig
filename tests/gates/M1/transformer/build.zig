const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const args = .{ .target = target, .optimize = optimize };

    const exe = b.addExecutable(.{
        .name = "m1-transformer-gate-consumer",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "csv", .module = b.dependency("csv", args).module("csv") },
                .{ .name = "json", .module = b.dependency("json", args).module("json") },
                .{ .name = "yaml", .module = b.dependency("yaml", args).module("yaml") },
            },
        }),
    });
    b.installArtifact(exe);
    const run = b.addRunArtifact(exe);
    b.step("run", "Run the M1 streaming transformer gate consumer").dependOn(&run.step);
}
