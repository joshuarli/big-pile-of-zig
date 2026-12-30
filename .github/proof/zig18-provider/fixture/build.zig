const std = @import("std");
const tc = @import("c_translation");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const native = target.query.isNative();
    const translated = tc.add(b, .{
        .root_source_file = b.path("wrapper.h"),
        .target = target,
        .optimize = optimize,
        .link_system_libs = if (native) &.{.{ .name = "proof_provider", .options = .{ .use_pkg_config = .force } }} else &.{},
    });
    translated.defineCMacro("PROOF_FACTOR", "7");
    if (!native) translated.addIncludePath(b.path("provider/include"));

    const bare = translated.bareModule(true);
    const linked = translated.createModule();
    const archive_mod = b.createModule(.{
        .root_source_file = b.path("archive.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "c", .module = bare }},
    });
    const archive = b.addLibrary(.{ .name = "bare_probe", .root_module = archive_mod, .linkage = .static });
    b.installArtifact(archive);
    for ([_]struct { name: []const u8, mod: *std.Build.Module, bare: bool }{
        .{ .name = "linked-probe", .mod = linked, .bare = false },
        .{ .name = "bare-probe", .mod = bare, .bare = true },
    }) |arm| {
        const m = b.createModule(.{
            .root_source_file = b.path("main.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{.{ .name = "c", .module = arm.mod }},
        });
        if (!native) {
            m.addObjectFile(b.path("provider/lib/libproof_provider.a"));
        } else if (arm.bare) {
            m.linkSystemLibrary("proof_provider", .{ .use_pkg_config = .force });
        }
        const exe = b.addExecutable(.{ .name = arm.name, .root_module = m, .linkage = .static });
        b.installArtifact(exe);
    }
}
