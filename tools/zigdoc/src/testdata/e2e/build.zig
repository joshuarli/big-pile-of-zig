const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // A module whose root `addWriteFiles` writes.
    const write_files = b.addWriteFiles();
    const written_root = write_files.add("root.zig",
        \\//! Written by the fixture's build script.
        \\pub const Answer = struct {
        \\    pub const value = 42;
        \\};
        \\
    );
    const written = b.createModule(.{
        .root_source_file = written_root,
        .target = target,
        .optimize = optimize,
    });

    // A module whose root `addOptions` writes.
    const options = b.addOptions();
    options.addOption([]const u8, "name", "zigdoc");
    const build_options = options.createModule();

    // A module whose root only a run step produces.
    const generator = b.addExecutable(.{
        .name = "gen",
        .root_module = b.createModule(.{
            .root_source_file = b.path("gen.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const run = b.addRunArtifact(generator);
    const run_root = run.addOutputFileArg("root.zig");
    const run_written = b.createModule(.{
        .root_source_file = run_root,
        .target = target,
        .optimize = optimize,
    });

    const exe = b.addExecutable(.{
        .name = "fixture",
        .root_module = b.createModule(.{
            .root_source_file = b.path("main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "written", .module = written },
                .{ .name = "build_options", .module = build_options },
                .{ .name = "run_written", .module = run_written },
            },
        }),
    });
    b.installArtifact(exe);
}
