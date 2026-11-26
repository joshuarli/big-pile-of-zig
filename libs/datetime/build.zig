const std = @import("std");

fn developmentMode(b: *std.Build) !bool {
    b.root.access(b.graph.io, ".development", .{}) catch |err| switch (err) {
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
    const mod = b.addModule("datetime", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "zeit", .module = zeit_mod }},
    });

    if (!(try developmentMode(b))) return;

    const test_step = b.step("test", "Run zeit donor tests and datetime adapter tests");
    const donor_tests = b.addRunArtifact(b.addTest(.{ .root_module = zeit_mod }));
    test_step.dependOn(&donor_tests.step);
    const unit_tests = b.addRunArtifact(b.addTest(.{ .root_module = mod }));
    test_step.dependOn(&unit_tests.step);
}
