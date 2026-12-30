//! Build-only version bridge. Stable uses Zig's existing integrated translator.
//! The development compiler uses the exact official host translator package.
const std = @import("std");
const Build = std.Build;
const builtin_translate = @hasDecl(Build, "addTranslateC");
const Official = if (builtin_translate) void else @import("src/Translator.zig");

pub fn build(b: *Build) void {
    if (comptime builtin_translate) return;
    // Deliberately no consumer target options: configure one host translator.
    const donor = b.dependency("translate_c", .{ .optimize = .fast });
    b.installArtifact(donor.artifact("translate-c"));
    b.addNamedLazyPath("aro_resource_dir", donor.namedLazyPath("aro_resource_dir"));
    _ = b.addModule("c_builtins", .{ .root_source_file = donor.path("lib/c_builtins.zig") });
    _ = b.addModule("helpers", .{ .root_source_file = donor.path("lib/helpers.zig") });
}

pub const LinkSystemLib = struct {
    name: []const u8,
    options: Build.Module.LinkSystemLibraryOptions = .{},
};

pub const Options = struct {
    root_source_file: Build.LazyPath,
    target: Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    link_libc: bool = true,
    link_system_libs: []const LinkSystemLib = &.{},
};

pub const Translation = struct {
    inner: if (builtin_translate) *Build.Step.TranslateC else Official,
    owner: *Build,
    opts: Options,
    dep: if (builtin_translate) void else *Build.Dependency,

    pub fn defineCMacro(self: Translation, name: []const u8, value: []const u8) void {
        self.inner.defineCMacro(name, value);
    }

    pub fn addIncludePath(self: Translation, path: Build.LazyPath) void {
        self.inner.addIncludePath(path);
    }

    pub fn createModule(self: Translation) *Build.Module {
        if (comptime builtin_translate) return self.inner.createModule();
        return self.inner.mod;
    }

    /// A declaration-only module; no translated system-lib link objects.
    /// Keep both upstream helper imports on development Zig.
    pub fn bareModule(self: Translation, link_libc: ?bool) *Build.Module {
        const m = self.owner.createModule(.{
            .root_source_file = if (builtin_translate) self.inner.getOutput() else self.inner.output_file,
            .target = self.opts.target,
            .optimize = self.opts.optimize,
            .link_libc = link_libc,
        });
        if (comptime !builtin_translate) {
            m.addImport("c_builtins", self.dep.module("c_builtins"));
            m.addImport("helpers", self.dep.module("helpers"));
        }
        return m;
    }
};

pub fn add(b: *Build, opts: Options) Translation {
    if (comptime builtin_translate) {
        const t = b.addTranslateC(.{
            .root_source_file = opts.root_source_file,
            .target = opts.target,
            .optimize = opts.optimize,
            .link_libc = opts.link_libc,
        });
        for (opts.link_system_libs) |lib| t.linkSystemLibrary(lib.name, lib.options);
        return .{ .inner = t, .owner = b, .opts = opts, .dep = {} };
    } else {
        const dep = b.dependency("c_translation", .{});
        const libs = b.allocator.alloc(Official.LinkSystemLib, opts.link_system_libs.len) catch @panic("OOM");
        for (opts.link_system_libs, libs) |from, *to| to.* = .{ .name = from.name, .options = from.options };
        const t = Official.init(b, dep, .{
            .c_source_file = opts.root_source_file,
            .target = opts.target,
            .optimize = opts.optimize,
            .link_libc = opts.link_libc,
            .link_system_libs = libs,
            // Preserve the target's C char default rather than force unsigned.
            .char_signedness = null,
        });
        return .{ .inner = t, .owner = b, .opts = opts, .dep = dep };
    }
}
