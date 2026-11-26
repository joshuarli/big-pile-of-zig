pub const Edge = struct {
    name: []const u8,
    deps: []const []const u8,
    optional_deps: []const []const u8 = &.{},
};

pub const edges = [_]Edge{
    .{ .name = "aho-corasick", .deps = &.{"testingx"} },
    .{ .name = "archive", .deps = &.{"testingx"} },
    .{ .name = "bencode", .deps = &.{"stdx", "testingx"} },
    .{ .name = "cli", .deps = &.{"testingx"} },
    .{ .name = "compress", .deps = &.{"fastmem", "testingx"} },
    .{ .name = "digest", .deps = &.{} },
    .{ .name = "encoding", .deps = &.{"testingx", "utf"} },
    .{ .name = "fastmem", .deps = &.{} },
    .{ .name = "grpc", .deps = &.{"http", "protobuf", "compress", "tls", "testingx", "stdx", "zio"} },
    .{ .name = "html", .deps = &.{"testingx"} },
    .{
        .name = "http",
        .deps = &.{"testingx", "tls", "cli", "stdx"},
        .optional_deps = &.{"quic"},
    },
    .{ .name = "image", .deps = &.{"testingx", "compress"} },
    .{ .name = "json5", .deps = &.{"testingx"} },
    .{ .name = "metrics", .deps = &.{"testingx"} },
    .{ .name = "pg", .deps = &.{"testingx", "stdx"} },
    .{ .name = "protobuf", .deps = &.{"testingx", "stdx"} },
    .{ .name = "quic", .deps = &.{"tls"} },
    .{ .name = "shakedown", .deps = &.{"zio"} },
    .{ .name = "stdx", .deps = &.{"testingx"} },
    .{ .name = "testingx", .deps = &.{} },
    .{ .name = "text", .deps = &.{"ucd", "testingx"} },
    .{ .name = "tls", .deps = &.{"stdx", "testingx"} },
    .{ .name = "toml", .deps = &.{"testingx"} },
    .{ .name = "tracy", .deps = &.{"testingx"} },
    .{ .name = "uring", .deps = &.{"testingx"} },
    .{ .name = "utf", .deps = &.{"testingx"} },
    .{ .name = "websocket", .deps = &.{"http", "testingx"} },
    .{ .name = "ziglint", .deps = &.{} },
    .{ .name = "zigdoc", .deps = &.{"ziglint"} },
    .{ .name = "docgen", .deps = &.{"cli", "stdx", "testingx"} },
};

pub const third_party = [_][]const u8{ "zio", "ucd" };
