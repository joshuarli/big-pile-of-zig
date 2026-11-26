const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const args = .{ .target = target, .optimize = optimize };
    const tls_dep = b.dependency("tls", .{
        .target = target,
        .optimize = optimize,
        .crypto = .native,
    });
    const http_dep = b.dependency("http", .{
        .target = target,
        .optimize = optimize,
        .crypto = .native,
    });

    const exe = b.addExecutable(.{
        .name = "h2-tls-gate-consumer",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "http", .module = http_dep.module("http") },
                .{ .name = "stdx", .module = b.dependency("stdx", args).module("stdx") },
                .{ .name = "tls", .module = tls_dep.module("tls") },
                .{ .name = "tls_std", .module = tls_dep.module("tls_std") },
                .{ .name = "zio", .module = b.dependency("zio", args).module("zio") },
            },
        }),
    });
    b.installArtifact(exe);
    const run = b.addRunArtifact(exe);
    b.step("run", "Run the M0 h2-over-TLS gate consumer").dependOn(&run.step);
}
