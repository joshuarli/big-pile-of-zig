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

    const mod = b.addModule("ini", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    if (!(try developmentMode(b))) return;

    const test_step = b.step("test", "Run the ini module and donor parser tests");
    const run_module_tests = b.addRunArtifact(b.addTest(.{ .root_module = mod }));
    run_module_tests.setCwd(b.path("."));
    test_step.dependOn(&run_module_tests.step);

    const donor_tests = b.createModule(.{
        .root_source_file = b.path("src/test.zig"),
        .target = target,
        .optimize = optimize,
    });
    const run_donor_tests = b.addRunArtifact(b.addTest(.{ .root_module = donor_tests }));
    run_donor_tests.setCwd(b.path("."));
    test_step.dependOn(&run_donor_tests.step);
}
