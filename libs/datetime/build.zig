const std = @import("std");
const c_translation = @import("c_translation");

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

    const zeit_mod = b.addModule("zeit", .{
        .root_source_file = b.path("src/zeit.zig"),
        .target = target,
        .optimize = optimize,
    });
    const host_c_step = c_translation.add(b, .{
        .root_source_file = b.path("src/host_c.h"),
        .target = target,
        .optimize = optimize,
    });
    const host_c = host_c_step.createModule();
    const mod = b.addModule("datetime", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "zeit", .module = zeit_mod },
            .{ .name = "host_c", .module = host_c },
        },
    });
    mod.addCSourceFile(.{
        .file = b.path("src/long_double.c"),
        .flags = &.{ "-std=c11", "-O2" },
    });

    if (!(try developmentMode(b))) return;

    const test_step = b.step("test", "Run zeit donor tests and datetime adapter tests");
    const donor_tests = b.addRunArtifact(b.addTest(.{ .root_module = zeit_mod }));
    test_step.dependOn(&donor_tests.step);
    const unit_tests = b.addRunArtifact(b.addTest(.{ .root_module = mod }));
    test_step.dependOn(&unit_tests.step);

    for ([_][]const u8{ "tests/calendar_tests.zig", "tests/platform_tests.zig" }) |file| {
        const test_mod = b.createModule(.{
            .root_source_file = b.path(file),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "datetime", .module = mod }},
        });
        test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = test_mod })).step);
    }

    const contract_mod = b.createModule(.{
        .root_source_file = b.path("tests/xsh_contract.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "datetime", .module = mod }},
    });
    const contract_run = b.addRunArtifact(b.addTest(.{ .root_module = contract_mod }));
    contract_run.setCwd(b.path("../.."));
    contract_run.has_side_effects = true;
    test_step.dependOn(&contract_run.step);

    const fuzz_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("tests/fuzz.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "datetime", .module = mod }},
    }) });
    b.step("fuzz", "Run the fuzz targets over their seeds").dependOn(&b.addRunArtifact(fuzz_tests).step);
}
