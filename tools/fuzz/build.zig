const std = @import("std");

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const compress = b.dependency("compress", .{
        .target = target,
        .optimize = optimize,
    }).module("compress");

    const harness_mod = b.createModule(.{
        .root_source_file = b.path("src/decode_harness.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "compress", .module = compress }},
    });
    const harness = b.addExecutable(.{
        .name = "decode-harness",
        .root_module = harness_mod,
    });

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
    const corpus_step = b.step("donor-corpus", "Replay the imported donor corpus through the ported differential harnesses");
    corpus_step.dependOn(&corpus_run.step);

    const harness_tests = b.addTest(.{ .root_module = harness_mod });
    const run_harness_tests = b.addRunArtifact(harness_tests);
    const test_step = b.step("test", "Run harness tests, donor corpus and the planted-defect detection test");
    test_step.dependOn(&run_harness_tests.step);
    test_step.dependOn(corpus_step);

    const planted_test = b.addSystemCommand(&.{"python3"});
    planted_test.addFileArg(b.path("scripts/test_planted_defect.py"));
    planted_test.addArtifactArg(harness);
    planted_test.addArgs(&.{ "--rounds", "12", "--seed", "0x4242505a" });
    planted_test.setCwd(b.path("../.."));
    test_step.dependOn(&planted_test.step);

    const check_step = b.step("check", "Compile the fuzz harness and its tests");
    check_step.dependOn(&harness.step);
    check_step.dependOn(&harness_tests.step);

    const rounds = b.option(usize, "rounds", "Mutation rounds per codec in the fuzz lane") orelse 160;
    const seed = b.option([]const u8, "seed", "Seed for the deterministic mutation campaign") orelse "0x4242505a57";
    const fuzz_run = b.addSystemCommand(&.{"python3"});
    fuzz_run.addFileArg(b.path("scripts/differential.py"));
    fuzz_run.addArg("--harness");
    fuzz_run.addArtifactArg(harness);
    fuzz_run.addArgs(&.{ "--rounds", b.fmt("{d}", .{rounds}), "--seed", seed });
    fuzz_run.setCwd(b.path("../.."));
    const fuzz_step = b.step("fuzz", "Differential codec fuzz lane against independent references");
    fuzz_step.dependOn(&fuzz_run.step);
}
