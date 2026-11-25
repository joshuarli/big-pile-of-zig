pub const Tier = enum {
    library,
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
    has_bench: bool = false,
    has_fuzz: bool = false,
    no_options: bool = false,
};

pub const packages = [_]Package{
    .{ .name = "aho-corasick", .dependency = "aho_corasick", .module = "aho-corasick", .has_bench = true },
    .{ .name = "bencode", .dependency = "bencode", .module = "bencode" },
    .{ .name = "cli", .dependency = "cli", .module = "cli" },
    .{ .name = "compress", .dependency = "compress", .module = "compress", .has_bench = true },
    .{ .name = "encoding", .dependency = "encoding", .module = "encoding", .has_fuzz = true },
    .{ .name = "fastmem", .dependency = "fastmem", .module = "fastmem", .has_bench = true },
    .{
        .name = "grpc",
        .dependency = "grpc",
        .module = "grpc",
        .crypto_option = true,
        .has_bench = true,
    },
    .{ .name = "html", .dependency = "html", .module = "html", .has_bench = true },
    .{ .name = "http", .dependency = "http", .module = "http", .crypto_option = true, .has_bench = true, .has_fuzz = true },
    .{ .name = "image", .dependency = "image", .module = "image", .has_bench = true, .has_fuzz = true },
    .{ .name = "json5", .dependency = "json5", .module = "json5" },
    .{ .name = "metrics", .dependency = "metrics", .module = "metrics", .has_bench = true },
    .{ .name = "pg", .dependency = "pg", .module = "pg", .has_bench = true, .has_fuzz = true },
    .{ .name = "protobuf", .dependency = "protobuf", .module = "protobuf", .has_bench = true },
    .{ .name = "quic", .dependency = "quic", .module = "quic-io", .crypto_option = true },
    .{ .name = "stdx", .dependency = "stdx", .module = "stdx", .has_bench = true, .has_fuzz = true },
    .{ .name = "testingx", .dependency = "testingx", .module = "testingx", .has_bench = true, .has_fuzz = true },
    .{ .name = "text", .dependency = "text", .module = "text", .has_bench = true },
    .{ .name = "tls", .dependency = "tls", .module = "tls", .crypto_option = true },
    .{ .name = "toml", .dependency = "toml", .module = "toml", .has_fuzz = true },
    .{ .name = "tracy", .dependency = "tracy", .module = "tracy" },
    .{ .name = "uring", .dependency = "uring", .module = "uring", .has_bench = true },
    .{ .name = "utf", .dependency = "utf", .module = "utf" },
    .{ .name = "websocket", .dependency = "websocket", .module = "websocket" },
    .{ .name = "ziglint", .dependency = "ziglint", .tier = .tool, .has_fuzz = true },
    .{ .name = "zigdoc", .dependency = "zigdoc", .tier = .tool },
    .{ .name = "docgen", .dependency = "docgen", .module = "docgen", .tier = .tool },
    .{ .name = "zio", .dependency = "zio", .module = "zio", .tier = .support_vendor },
    .{ .name = "ucd", .dependency = "ucd", .tier = .support_vendor, .has_test = false, .no_options = true },
};

pub fn find(name: []const u8) ?Package {
    for (packages) |pkg| {
        if (std.mem.eql(u8, pkg.name, name)) return pkg;
    }
    return null;
}

const std = @import("std");
