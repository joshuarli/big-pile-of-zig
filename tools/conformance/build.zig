const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const expect_module = b.addModule("expect", .{
        .root_source_file = b.path("expect/port/src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });

    const judge_test = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("sideeye/port/judge.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const expect_test = b.addTest(.{ .root_module = expect_module });

    const test_step = b.step("test", "Run ported judge and expect tests");
    test_step.dependOn(&b.addRunArtifact(judge_test).step);
    test_step.dependOn(&b.addRunArtifact(expect_test).step);

    const judge_exe = b.addExecutable(.{
        .name = "conformance-judge",
        .root_module = b.createModule(.{
            .root_source_file = b.path("sideeye/port/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const pty_exe = b.addExecutable(.{
        .name = "pty-consumer",
        .root_module = b.createModule(.{
            .root_source_file = b.path("consumer/pty.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    const atomic_exe = b.addExecutable(.{
        .name = "atomic-consumer",
        .root_module = b.createModule(.{
            .root_source_file = b.path("consumer/atomic_write.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    const pty_cases_exe = b.addExecutable(.{
        .name = "pty-cases",
        .root_module = b.createModule(.{
            .root_source_file = b.path("drivers/pty_cases.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{.{ .name = "expect", .module = expect_module }},
        }),
    });

    for ([_]*std.Build.Step.Compile{ judge_exe, pty_exe, atomic_exe, pty_cases_exe }) |exe|
        b.installArtifact(exe);

    const conformance = b.step("conformance", "Build the external conformance drivers and run their tests");
    conformance.dependOn(test_step);
    conformance.dependOn(b.getInstallStep());
}
