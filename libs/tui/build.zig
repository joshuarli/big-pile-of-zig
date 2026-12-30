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

    const text = b.dependency("text", .{ .target = target, .optimize = optimize });
    const mod = b.addModule("tui", .{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "text", .module = text.module("text") }},
    });

    if (!(try developmentMode(b))) return;

    const test_step = b.step("test", "Run the unit tests and build the conformance suites");
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = mod })).step);

    // The suites check the renderer against the terminal they run in, so the
    // test step only builds them.
    const Suite = enum { kitty_graphics, text_sizing };
    const selected = b.option(Suite, "suite", "Conformance suite to run (default: kitty_graphics)") orelse .kitty_graphics;
    const conformance_step = b.step("conformance", "Run a conformance suite in this terminal");
    for (std.enums.values(Suite)) |suite| {
        const exe = b.addExecutable(.{
            .name = b.fmt("conformance-{t}", .{suite}),
            .root_module = b.createModule(.{
                .root_source_file = b.path(b.fmt("conformance/{t}.zig", .{suite})),
                .target = target,
                .optimize = optimize,
                .imports = &.{.{ .name = "tui", .module = mod }},
            }),
        });
        test_step.dependOn(&exe.step);
        if (suite != selected) continue;
        const run = b.addRunArtifact(exe);
        run.addPassthruArgs();
        conformance_step.dependOn(&run.step);
    }
}
