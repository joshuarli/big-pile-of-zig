//! End-to-end test for the command: it builds a real project with generated
//! module roots, runs the installed `zigdoc` against it, and checks the module
//! dump and the pending message.

const std = @import("std");
const test_project = @import("test_project.zig");

const TestError = error{TestFailed};

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const arena = init.arena;
    const io = init.io;

    var args = try init.minimal.args.iterateAllocator(gpa);
    defer args.deinit();
    _ = args.skip();
    const zigdoc = args.next() orelse return error.MissingZigdocArgument;

    var cwd_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const cwd = cwd_buf[0..try std.process.currentPath(io, &cwd_buf)];
    // The build runner passes the artifact relative to the directory it starts
    // the test in, and the child runs in the project directory, so the path has
    // to be absolute before the child sees it.
    const zigdoc_path = if (std.Io.Dir.path.isAbsolute(zigdoc))
        zigdoc
    else
        try std.Io.Dir.path.join(arena.allocator(), &.{ cwd, zigdoc });

    const project_path = try arena.allocator().print("{s}/.zig-cache/zigdoc-e2e/cli", .{cwd});
    const cache_path = try arena.allocator().print("{s}/.zig-cache/zigdoc-e2e/cache", .{cwd});

    try test_project.create(io, project_path);
    defer test_project.remove(io, project_path);

    try init.environ_map.put("ZIG_LOCAL_CACHE_DIR", cache_path);

    // The dump and a symbol lookup must see the same modules.
    const dump = std.process.run(arena.allocator(), io, .{
        .argv = &.{ zigdoc_path, "--dump-imports" },
        .cwd = .{ .path = project_path },
        .environ_map = init.environ_map,
    }) catch |err| {
        std.debug.print(
            "test_cli: could not run {s} in {s} from {s}: {t}\n",
            .{ zigdoc_path, project_path, cwd, err },
        );
        return err;
    };
    if (!exitedSuccessfully(dump.term)) {
        std.debug.print(
            "test_cli: zigdoc --dump-imports failed\nstdout:\n{s}\nstderr:\n{s}\n",
            .{ dump.stdout, dump.stderr },
        );
        return error.TestFailed;
    }

    const parsed = try std.json.parseFromSlice(std.json.Value, arena.allocator(), dump.stdout, .{});
    defer parsed.deinit();
    const modules = parsed.value.object.get("modules") orelse
        return fail("dump has no modules: {s}", .{dump.stdout});

    const written = modules.object.get("written") orelse
        return fail("dump has no 'written' module: {s}", .{dump.stdout});
    const written_root = try rootObject(written, "'written'");
    try expect(
        std.mem.eql(u8, stringField(written_root, "kind") orelse "", "generated"),
        "'written' root is not generated",
        .{},
    );
    const written_label = stringField(written_root, "label") orelse
        return fail("'written' has no label", .{});
    try expect(
        std.mem.startsWith(u8, written_label, "<generated>/written/"),
        "'written' label is {s}",
        .{written_label},
    );
    const written_by = stringField(written_root, "by") orelse
        return fail("'written' has no by", .{});
    try expect(
        std.mem.startsWith(u8, written_by, "WriteFile"),
        "'written' is by {s}",
        .{written_by},
    );

    const options = modules.object.get("build_options") orelse
        return fail("dump has no 'build_options' module: {s}", .{dump.stdout});
    const options_root = try rootObject(options, "'build_options'");
    try expect(
        std.mem.eql(u8, stringField(options_root, "kind") orelse "", "generated"),
        "'build_options' root is not generated",
        .{},
    );

    const pending = modules.object.get("run_written") orelse
        return fail("dump has no 'run_written' module: {s}", .{dump.stdout});
    const pending_root = try rootObject(pending, "'run_written'");
    try expect(
        std.mem.eql(u8, stringField(pending_root, "kind") orelse "", "pending"),
        "'run_written' root is not pending",
        .{},
    );
    const pending_by = stringField(pending_root, "by") orelse
        return fail("'run_written' has no by", .{});
    try expect(
        std.mem.startsWith(u8, pending_by, "run exe gen"),
        "'run_written' names step {s}",
        .{pending_by},
    );

    const lookup = std.process.run(arena.allocator(), io, .{
        .argv = &.{ zigdoc_path, "run_written.Answer" },
        .cwd = .{ .path = project_path },
        .environ_map = init.environ_map,
    }) catch |err| {
        std.debug.print(
            "test_cli: could not run {s} in {s} from {s}: {t}\n",
            .{ zigdoc_path, project_path, cwd, err },
        );
        return err;
    };
    const exit_code = switch (lookup.term) {
        .exited => |code| code,
        else => return fail("zigdoc run_written.Answer did not exit: {t}", .{lookup.term}),
    };
    try expect(exit_code == 1, "pending lookup exit code is {d}", .{exit_code});
    try expect(
        std.mem.find(u8, lookup.stdout, "is not resolved") != null,
        "pending lookup has no explanation: {s}",
        .{lookup.stdout},
    );
    try expect(
        std.mem.find(u8, lookup.stdout, "run exe gen (root.zig)") != null,
        "pending lookup does not name the step: {s}",
        .{lookup.stdout},
    );
}

fn rootObject(module_value: std.json.Value, comptime name: []const u8) TestError!std.json.ObjectMap {
    const root = module_value.object.get("root") orelse
        return fail("{s} has no root", .{name});
    return switch (root) {
        .object => |object| object,
        else => fail("{s} root is not an object", .{name}),
    };
}

fn stringField(object: std.json.ObjectMap, name: []const u8) ?[]const u8 {
    const value = object.get(name) orelse return null;
    return switch (value) {
        .string => |string| string,
        else => null,
    };
}

fn exitedSuccessfully(term: std.process.Child.Term) bool {
    return switch (term) {
        .exited => |code| code == 0,
        else => false,
    };
}

fn fail(comptime format: []const u8, args: anytype) TestError {
    std.debug.print("test_cli: " ++ format ++ "\n", args);
    return error.TestFailed;
}

fn expect(condition: bool, comptime format: []const u8, args: anytype) TestError!void {
    if (!condition) return fail(format, args);
}
