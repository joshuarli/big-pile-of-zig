const std = @import("std");

fn developmentMode(b: *std.Build) !bool {
    if (comptime @hasDecl(std.Build, "root")) b.dependOnFileMetadata(b.path(".development"));
    const build_root = if (comptime @hasDecl(std.Build, "root")) b.root() else b.root;
    build_root.access(b.graph.io, ".development", .{}) catch |err| switch (err) {
        error.FileNotFound => return false,
        else => return err,
    };
    return true;
}

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const aegis = b.addModule("aegis", .{
        .root_source_file = b.path("aegis.zig"),
        .target = target,
        .optimize = optimize,
    });
    const parallax = b.addModule("parallax", .{
        .root_source_file = b.path("src/parallax.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "aegis", .module = aegis }},
    });
    const rootfs = b.dependency("rootfs", .{ .target = target, .optimize = optimize }).module("rootfs");
    const mod = b.addModule("patch", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "parallax", .module = parallax },
            .{ .name = "rootfs", .module = rootfs },
            .{ .name = "aegis", .module = aegis },
        },
    });

    if (!(try developmentMode(b))) return;

    const test_step = b.step("test", "Run the ported donor corpora and patch unit cases");
    var test_imports: std.ArrayList(std.Build.Module.Import) = .empty;
    try test_imports.append(b.allocator, .{ .name = "parallax", .module = parallax });
    try test_imports.append(b.allocator, .{ .name = "corpus", .module = b.createModule(.{
        .root_source_file = b.path("src/testing/corpus.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    for ([_]struct { name: []const u8, path: []const u8 }{
        .{ .name = "diff.corpus", .path = "testdata/git-2.55/diff.corpus" },
        .{ .name = "unified.corpus", .path = "testdata/git-2.55/unified.corpus" },
        .{ .name = "merge.corpus", .path = "testdata/git-2.55/merge.corpus" },
        .{ .name = "function.corpus", .path = "testdata/git-2.55/function.corpus" },
        .{ .name = "markers.corpus", .path = "testdata/git-2.55/markers.corpus" },
        .{ .name = "patch.corpus", .path = "testdata/gnu-patch-2.8/patch.corpus" },
        .{ .name = "reversed.corpus", .path = "testdata/gnu-patch-2.8/reversed.corpus" },
    }) |fixture| {
        try test_imports.append(b.allocator, .{ .name = fixture.name, .module = b.createModule(.{
            .root_source_file = b.path(fixture.path),
            .target = target,
            .optimize = optimize,
        }) });
    }
    for ([_][]const u8{ "donor_git_test.zig", "donor_patch_test.zig" }) |file| {
        const t = b.addTest(.{
            .root_module = b.createModule(.{
                .root_source_file = b.path(b.fmt("tests/{s}", .{file})),
                .target = target,
                .optimize = optimize,
                .imports = test_imports.items,
            }),
        });
        t.root_module.link_libc = target.result.os.tag == .linux;
        test_step.dependOn(&b.addRunArtifact(t).step);
    }
    const unit = b.addTest(.{ .root_module = mod });
    unit.root_module.link_libc = target.result.os.tag == .linux;
    const unit_run = b.addRunArtifact(unit);
    unit_run.setCwd(b.path("../.."));
    unit_run.has_side_effects = true;
    test_step.dependOn(&unit_run.step);

    const semantics = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/semantics_test.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "patch", .module = mod }},
        }),
    });
    semantics.root_module.link_libc = target.result.os.tag == .linux;
    const semantics_run = b.addRunArtifact(semantics);
    semantics_run.setCwd(b.path("../.."));
    semantics_run.has_side_effects = true;
    test_step.dependOn(&semantics_run.step);

    const contract = b.createModule(.{
        .root_source_file = b.path("../../tests/xsh-contract/contract.zig"),
        .target = target,
        .optimize = optimize,
    });
    const replay = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/xsh_contract.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "patch", .module = mod },
                .{ .name = "contract", .module = contract },
            },
        }),
    });
    replay.root_module.link_libc = target.result.os.tag == .linux;
    const replay_run = b.addRunArtifact(replay);
    replay_run.setCwd(b.path("../.."));
    replay_run.has_side_effects = true;
    test_step.dependOn(&replay_run.step);

    const fuzz_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("tests/fuzz.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "patch", .module = mod }},
    }) });
    b.step("fuzz", "Run the fuzz targets over their seeds").dependOn(&b.addRunArtifact(fuzz_tests).step);
}
