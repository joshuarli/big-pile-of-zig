const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const args = .{ .target = target, .optimize = optimize };
    const tls_dep = b.dependency("tls", .{
        .target = target,
        .optimize = optimize,
        .crypto = .openssl,
        .@"crypto-approved-only" = true,
    });
    const tracy_dep = b.dependency("tracy", .{
        .target = target,
        .optimize = optimize,
        .enable = true,
        .enable_on_demand = true,
        .only_localhost = true,
    });
    const exe = b.addExecutable(.{
        .name = "consumer",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "aho-corasick", .module = b.dependency("aho_corasick", args).module("aho-corasick") },
                .{ .name = "bencode", .module = b.dependency("bencode", args).module("bencode") },
                .{ .name = "fastmem", .module = b.dependency("fastmem", args).module("fastmem") },
                .{ .name = "pg", .module = b.dependency("pg", args).module("pg") },
                .{ .name = "quic-io", .module = b.dependency("quic", args).module("quic-io") },
                .{ .name = "stdx", .module = b.dependency("stdx", args).module("stdx") },
                .{ .name = "tracy", .module = tracy_dep.module("tracy") },
            },
        }),
    });
    const stdx_probe = b.addExecutable(.{
        .name = "consumer-stdx-probe",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/stdx_probe.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "stdx", .module = b.dependency("stdx", args).module("stdx") },
            },
        }),
    });
    b.step("stdx-probe", "Compile stdx without its development dependency").dependOn(&stdx_probe.step);

    b.installArtifact(exe);
    const run = b.addRunArtifact(exe);
    b.step("run", "Run the native consumer proof").dependOn(&run.step);

    const tls_exe = b.addExecutable(.{
        .name = "consumer-tls-config",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/tls_config.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "tls", .module = tls_dep.module("tls") },
                .{ .name = "tls_nonblocking", .module = tls_dep.module("tls_nonblocking") },
                .{ .name = "tls_std", .module = tls_dep.module("tls_std") },
            },
        }),
    });
    b.step("tls-config", "Compile tls with consumer-selected options").dependOn(&tls_exe.step);

    const cross_target = b.resolveTargetQuery(.{
        .cpu_arch = .x86_64,
        .os_tag = .linux,
        .abi = .musl,
    });
    const cross_fastmem = b.dependency("fastmem", .{
        .target = cross_target,
        .optimize = optimize,
    }).module("fastmem");
    const cross_exe = b.addExecutable(.{
        .name = "consumer-fastmem-linux-x86_64",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/cross_fastmem.zig"),
            .target = cross_target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "fastmem", .module = cross_fastmem },
            },
        }),
    });
    b.step("cross-fastmem", "Compile fastmem for x86_64 Linux").dependOn(&cross_exe.step);

    const zio_exe = b.addExecutable(.{
        .name = "consumer-zio-cancel",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/zio_cancel.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "zio", .module = b.dependency("zio", args).module("zio") },
            },
        }),
    });
    const zio_run = b.addRunArtifact(zio_exe);
    b.step("zio-cancel", "Run a cancelled zio task group in the external consumer").dependOn(&zio_run.step);
}
