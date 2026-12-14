//! End-to-end test for `build_configuration.collect`: it configures a real
//! project through `zig build --print-configuration-path`, reads the
//! configuration the compiler wrote, and checks the modules it finds.

const std = @import("std");
const build_configuration = @import("build_configuration.zig");
const test_project = @import("test_project.zig");

const TestError = error{TestFailed};

pub fn main(init: std.process.Init) !void {
    const arena = init.arena;
    const io = init.io;
    var args = try init.minimal.args.iterateAllocator(init.gpa);
    defer args.deinit();
    _ = args.skip();
    const zig_exe = args.next() orelse return error.MissingZigArgument;

    var root_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const root = root_buf[0..try std.process.currentPath(io, &root_buf)];
    const project_path = try arena.allocator().print("{s}/.zig-cache/zigdoc-e2e/collect", .{root});
    const cache_path = try arena.allocator().print("{s}/.zig-cache/zigdoc-e2e/cache", .{root});

    try test_project.create(io, project_path);
    defer test_project.remove(io, project_path);

    const project = try build_configuration.collect(io, arena, .{
        .zig_exe = zig_exe,
        .build_root = project_path,
        .cache_dir = cache_path,
    });

    const written = findModule(project.modules, "written") orelse
        return fail("no 'written' module", .{});
    try expect(written.generated, "'written' is not marked generated", .{});
    try expect(
        std.mem.endsWith(u8, written.root_path, "/root.zig"),
        "'written' root is {s}",
        .{written.root_path},
    );
    try expect(written.contents != null, "'written' has no source", .{});
    try expect(
        std.mem.find(u8, written.contents.?, "Answer") != null,
        "'written' source is not the fixture's",
        .{},
    );

    const options = findModule(project.modules, "build_options") orelse
        return fail("no 'build_options' module", .{});
    try expect(options.generated, "'build_options' is not marked generated", .{});
    try expect(options.contents != null, "'build_options' has no source", .{});
    try expect(
        std.mem.find(u8, options.contents.?, "zigdoc") != null,
        "'build_options' source is not the fixture's",
        .{},
    );

    const pending = findPending(project.pending, "run_written") orelse
        return fail("no pending 'run_written' module", .{});
    const step = pending.step orelse return fail("'run_written' names no step", .{});
    try expect(
        std.mem.startsWith(u8, step, "run exe gen"),
        "'run_written' names step {s}",
        .{step},
    );
}

fn findModule(modules: []const build_configuration.Module, name: []const u8) ?build_configuration.Module {
    for (modules) |module| {
        if (std.mem.eql(u8, module.name, name)) return module;
    }
    return null;
}

fn findPending(pending: []const build_configuration.Pending, name: []const u8) ?build_configuration.Pending {
    for (pending) |item| {
        if (std.mem.eql(u8, item.name, name)) return item;
    }
    return null;
}

fn fail(comptime format: []const u8, args: anytype) TestError {
    std.debug.print("test_collect: " ++ format ++ "\n", args);
    return error.TestFailed;
}

fn expect(condition: bool, comptime format: []const u8, args: anytype) TestError!void {
    if (!condition) return fail(format, args);
}
