const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const args = .{ .target = target, .optimize = optimize };
    // Every package in this closure resolves the tls dependency with the same
    // options, including trust's own dependency. Passing -Dcrypto explicitly
    // here would fork a second tls module and fail the file-ownership check.
    // The tls package's default backend is native, which is the one this gate
    // needs for the TLS 1.2 client.
    const tls_dep = b.dependency("tls", args);
    const http_dep = b.dependency("http", args);

    const exe = b.addExecutable(.{
        .name = "m3-downloader-gate-consumer",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "archive", .module = b.dependency("archive", args).module("archive") },
                .{ .name = "compress", .module = b.dependency("compress", args).module("compress") },
                .{ .name = "digest", .module = b.dependency("digest", args).module("digest") },
                .{ .name = "extract", .module = b.dependency("extract", args).module("extract") },
                .{ .name = "http", .module = http_dep.module("http") },
                .{ .name = "net", .module = b.dependency("net", args).module("net") },
                .{ .name = "rootfs", .module = b.dependency("rootfs", args).module("rootfs") },
                .{ .name = "stdx", .module = b.dependency("stdx", args).module("stdx") },
                .{ .name = "tls", .module = tls_dep.module("tls") },
                .{ .name = "tls_std", .module = tls_dep.module("tls_std") },
                .{ .name = "trust", .module = b.dependency("trust", args).module("trust") },
                .{ .name = "zio", .module = b.dependency("zio", args).module("zio") },
            },
        }),
    });
    b.installArtifact(exe);
    const run = b.addRunArtifact(exe);
    b.step("run", "Run the M3 downloader gate consumer").dependOn(&run.step);
}
