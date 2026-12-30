//! Translate-C module wiring for the libcrypto-family provider backends.
const std = @import("std");
const c_translation = @import("c_translation");
const Build = std.Build;
const crypto_libs = @import("crypto_libs.zig");
const mem = std.mem;

pub const Modules = struct {
    openssl_c: *Build.Module,
};

pub fn addModules(b: *Build, opts: struct {
    target: Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    libs: crypto_libs.Libraries,
}) Modules {
    const openssl_c = c_translation.add(b, .{
        .root_source_file = b.path("src/openssl_c.h"),
        .target = opts.target,
        .optimize = opts.optimize,
        .link_system_libs = if (opts.target.query.isNative()) &.{.{ .name = opts.libs.crypto }} else &.{},
    });
    openssl_c.defineCMacro("_FORTIFY_SOURCE", "0");
    linkCrypto(b, openssl_c, opts.libs.crypto, opts.target);
    return .{ .openssl_c = openssl_c.bareModule(true) };
}

/// Resolve headers through pkg-config on native targets. Non-native targets
/// spell out the include directory because translation does not link a library.
fn linkCrypto(b: *Build, tc: c_translation.Translation, module: []const u8, target: Build.ResolvedTarget) void {
    if (target.query.isNative()) return;
    const includedir = mem.trim(
        u8,
        b.run(&.{ "pkg-config", "--variable=includedir", module }),
        "\n\r ",
    );
    tc.addIncludePath(.{ .cwd_relative = includedir });
}
