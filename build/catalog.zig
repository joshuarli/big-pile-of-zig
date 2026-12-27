pub const Tier = enum {
    library,
    app,
    tool,
    support_vendor,
};

pub const Package = struct {
    name: []const u8,
    dependency: []const u8,
    module: ?[]const u8 = null,
    tier: Tier = .library,
    crypto_option: bool = false,
    has_test: bool = true,
    bench: enum { none, portable, linux } = .none,
    /// The package's step that runs its fuzz targets.
    fuzz: ?[]const u8 = null,
    no_options: bool = false,
    /// Directory of the first-party sources, relative to the package root.
    src: []const u8 = "src",
    /// The ziglint rules this package does not meet yet. Lint applies every
    /// rule to every package but these, so the lists only shrink.
    lint_debt: []const []const u8 = &.{},
};

pub const packages = [_]Package{
    .{ .name = "aho-corasick", .dependency = "aho_corasick", .module = "aho-corasick", .bench = .portable },
    .{ .name = "archive", .dependency = "archive", .module = "archive", .fuzz = "fuzz" },
    .{ .name = "bencode", .dependency = "bencode", .module = "bencode" },
    .{ .name = "cli", .dependency = "cli", .module = "cli" },
    .{ .name = "compress", .dependency = "compress", .module = "compress", .bench = .portable, .fuzz = "fuzz" },
    .{ .name = "cpio", .dependency = "cpio", .module = "cpio", .fuzz = "fuzz" },
    .{ .name = "crypto", .dependency = "crypto", .module = "crypto", .crypto_option = true, .bench = .portable, .fuzz = "fuzz" },
    .{ .name = "csv", .dependency = "csv", .module = "csv", .fuzz = "fuzz" },
    .{ .name = "datetime", .dependency = "datetime", .module = "datetime", .fuzz = "fuzz" },
    .{ .name = "dirs", .dependency = "dirs", .module = "dirs" },
    .{ .name = "digest", .dependency = "digest", .module = "digest", .fuzz = "fuzz" },
    .{ .name = "encoding", .dependency = "encoding", .module = "encoding", .fuzz = "fuzz-zig" },
    .{ .name = "extract", .dependency = "extract", .module = "extract", .fuzz = "fuzz", .lint_debt = &.{"Z011"} },
    .{ .name = "fastmem", .dependency = "fastmem", .module = "fastmem", .bench = .linux, .fuzz = "fuzz" },
    .{ .name = "fuzz", .dependency = "fuzz", .tier = .tool, .fuzz = "fuzz" },
    .{
        .name = "grpc",
        .dependency = "grpc",
        .module = "grpc",
        .crypto_option = true,
        .bench = .portable,
        .fuzz = "fuzz",
    },
    .{ .name = "html", .dependency = "html", .module = "html", .bench = .portable, .fuzz = "fuzz" },
    .{ .name = "http", .dependency = "http", .module = "http", .crypto_option = true, .bench = .portable, .fuzz = "fuzz" },
    .{ .name = "image", .dependency = "image", .module = "image", .bench = .portable, .fuzz = "fuzz-zig" },
    .{ .name = "ini", .dependency = "ini", .module = "ini", .fuzz = "fuzz" },
    .{ .name = "json", .dependency = "json", .module = "json", .fuzz = "fuzz" },
    .{ .name = "json5", .dependency = "json5", .module = "json5", .fuzz = "fuzz" },
    .{ .name = "metrics", .dependency = "metrics", .module = "metrics", .bench = .portable },
    .{ .name = "net", .dependency = "net", .module = "net" },
    .{ .name = "patch", .dependency = "patch", .module = "patch", .fuzz = "fuzz" },
    .{ .name = "pg", .dependency = "pg", .module = "pg", .bench = .portable, .fuzz = "fuzz" },
    .{ .name = "posix-regex", .dependency = "posix_regex", .module = "posix-regex", .fuzz = "fuzz", .lint_debt = &.{"Z011"} },
    .{ .name = "process", .dependency = "process", .module = "process", .bench = .portable, .lint_debt = &.{ "Z011", "Z039" } },
    .{ .name = "protobuf", .dependency = "protobuf", .module = "protobuf", .bench = .portable, .fuzz = "fuzz" },
    .{ .name = "quic", .dependency = "quic", .module = "quic-io", .crypto_option = true, .fuzz = "fuzz" },
    .{ .name = "rootfs", .dependency = "rootfs", .module = "rootfs", .bench = .portable },
    .{ .name = "sqlite", .dependency = "sqlite", .module = "sqlite", .fuzz = "fuzz" },
    .{ .name = "shakedown", .dependency = "shakedown", .module = "shakedown" },
    .{ .name = "sigv4", .dependency = "sigv4", .module = "sigv4", .bench = .portable, .fuzz = "fuzz" },
    .{ .name = "regex", .dependency = "regex", .module = "regex", .fuzz = "fuzz", .lint_debt = &.{"Z011"} },
    .{ .name = "ssh", .dependency = "ssh", .module = "ssh", .fuzz = "fuzz", .lint_debt = &.{ "Z010", "Z011", "Z012", "Z030", "Z036", "Z037" } },
    .{ .name = "stdx", .dependency = "stdx", .module = "stdx", .bench = .portable, .fuzz = "fuzz", .lint_debt = &.{ "Z011", "Z030", "Z036", "Z039" } },
    .{ .name = "sys", .dependency = "sys", .module = "sys" },
    .{ .name = "testingx", .dependency = "testingx", .module = "testingx", .bench = .portable, .fuzz = "fuzz" },
    .{ .name = "text", .dependency = "text", .module = "text", .bench = .portable },
    .{ .name = "tls", .dependency = "tls", .module = "tls", .crypto_option = true, .fuzz = "fuzz" },
    .{ .name = "toml", .dependency = "toml", .module = "toml", .fuzz = "fuzz" },
    .{ .name = "tracy", .dependency = "tracy", .module = "tracy" },
    .{ .name = "trust", .dependency = "trust", .module = "trust", .fuzz = "fuzz" },
    .{ .name = "tui", .dependency = "tui", .module = "tui" },
    .{ .name = "uring", .dependency = "uring", .module = "uring" },
    .{ .name = "utf", .dependency = "utf", .module = "utf" },
    .{ .name = "walk", .dependency = "walk", .module = "walk" },
    .{ .name = "websocket", .dependency = "websocket", .module = "websocket", .fuzz = "fuzz" },
    .{ .name = "yaml", .dependency = "yaml", .module = "yaml", .fuzz = "fuzz" },
    .{ .name = "ziglint", .dependency = "ziglint", .tier = .tool },
    .{ .name = "zigdoc", .dependency = "zigdoc", .tier = .tool },
    .{ .name = "zzdoc", .dependency = "zzdoc", .tier = .tool, .src = "." },
    .{ .name = "zxsh", .dependency = "zxsh", .tier = .app, .lint_debt = &.{ "Z009", "Z011", "Z012", "Z013", "Z016", "Z026", "Z030", "Z036", "Z037", "Z039" } },
    .{ .name = "docgen", .dependency = "docgen", .module = "docgen", .tier = .tool },
    .{ .name = "zio", .dependency = "zio", .module = "zio", .tier = .support_vendor },
    .{ .name = "sqlite3", .dependency = "sqlite3", .tier = .support_vendor, .has_test = false },
    .{ .name = "ucd", .dependency = "ucd", .tier = .support_vendor, .has_test = false, .no_options = true },
};

pub fn find(name: []const u8) ?Package {
    for (packages) |pkg| {
        if (std.mem.eql(u8, pkg.name, name)) return pkg;
    }
    return null;
}

const std = @import("std");
