const std = @import("std");

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const compress = b.dependency("compress", .{
        .target = target,
        .optimize = optimize,
    }).module("compress");

    const puff_c = b.addTranslateC(.{
        .root_source_file = b.path("src/puff_c.h"),
        .target = target,
        .optimize = optimize,
    });
    puff_c.addIncludePath(b.path("donor/lib/puff"));
    const puff_module = b.createModule(.{
        .root_source_file = puff_c.getOutput(),
        .target = target,
        .optimize = optimize,
    });
    const puff_mod = b.createModule(.{
        .root_source_file = b.path("src/deflate_puff.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "compress", .module = compress },
            .{ .name = "puff_c", .module = puff_module },
        },
    });
    puff_mod.addIncludePath(b.path("donor/lib/puff"));
    puff_mod.addCSourceFile(.{
        .file = b.path("donor/lib/puff/puff.c"),
        .flags = &.{"-fno-sanitize=undefined"},
    });
    puff_mod.link_libc = true;
    const deflate_puff = b.addExecutable(.{ .name = "deflate-puff", .root_module = puff_mod });

    const zstd_mod = b.createModule(.{
        .root_source_file = b.path("src/zstd_compare.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "compress", .module = compress }},
    });
    const zstd_compare = b.addExecutable(.{ .name = "zstd-compare", .root_module = zstd_mod });

    const corpus_run = b.addSystemCommand(&.{"python3"});
    corpus_run.addFileArg(b.path("scripts/corpus_check.py"));
    corpus_run.addArg("--deflate-puff");
    corpus_run.addArtifactArg(deflate_puff);
    corpus_run.addArg("--zstd-compare");
    corpus_run.addArtifactArg(zstd_compare);
    corpus_run.addArg("--donor");
    corpus_run.addDirectoryArg(b.path("donor"));
    corpus_run.setCwd(b.path("../.."));

    const test_step = b.step("test", "Replay the imported differential harness corpus");
    test_step.dependOn(&corpus_run.step);

    const check_step = b.step("check", "Compile the ported differential harnesses");
    check_step.dependOn(&deflate_puff.step);
    check_step.dependOn(&zstd_compare.step);
}
