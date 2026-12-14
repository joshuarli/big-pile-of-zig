const build_options = @import("build_options");
const std = @import("std");
const Walk = @import("Walk.zig");
const build_configuration = @import("build_configuration.zig");
const log = std.log.scoped(.zigdoc);

// The walk logs every std-lib import at `debug`, and an executable's default
// level is `debug`, so a plain run printed thousands of lines to stderr before
// the answer. Nothing else in the program logs. Set this to `.debug` to see the
// import trace again.
pub const std_options: std.Options = .{ .log_level = .warn };

const build_runner_0_14 = @embedFile("build_runner_0.14.zig");
const build_runner_0_15 = @embedFile("build_runner_0.15.zig");
const build_runner_0_16 = @embedFile("build_runner_0.16.zig");

const template_build_zig = @embedFile("templates/build.zig.template");
const template_main_zig = @embedFile("templates/main.zig.template");
const template_build_zig_zon = @embedFile("templates/build.zig.zon.template");
const template_agents_md = @embedFile("templates/AGENTS.md.template");
const template_gitignore = @embedFile("templates/.gitignore.template");

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const arena = init.arena;
    const io = init.io;
    const zig_override = init.environ_map.get("ZIGDOC_ZIG");
    const zig_exe = zig_override orelse "zig";

    var args = try init.minimal.args.iterateAllocator(gpa);
    defer args.deinit();
    _ = args.skip(); // skip program name

    const symbol = args.next();

    if (symbol == null) {
        try printUsage(io);
        return;
    }

    if (std.mem.eql(u8, symbol.?, "--help") or std.mem.eql(u8, symbol.?, "-h")) {
        try printUsage(io);
        return;
    }

    if (std.mem.eql(u8, symbol.?, "--dump-imports")) {
        try dumpImports(io, arena, zig_exe);
        return;
    }

    if (std.mem.eql(u8, symbol.?, "@init")) {
        try initProject(arena.allocator(), io);
        return;
    }

    Walk.init(arena.allocator(), io);
    Walk.Decl.init(arena.allocator());

    const zig_env_exe = zig_override orelse build_options.zig_exe;
    const std_dir_path = getStdDir(io, arena, zig_exe, zig_env_exe) catch |err| switch (err) {
        error.FileNotFound => {
            try std.Io.File.stderr().writeStreamingAll(io, "zigdoc: no 'zig' on PATH\n");
            std.process.exit(1);
        },
        else => return err,
    };

    // A module's source imports the standard library too, and that name has
    // to resolve to the compiler's tree rather than to a file beside it.
    Walk.std_dir = std_dir_path;

    // Only parse std library if the symbol names it. A module called `stdx`
    // starts with the same three letters and is not the standard library.
    if (isStdSymbol(symbol.?)) {
        try walkStdLib(io, arena, std_dir_path);

        // Register std/std.zig as the "std" module for @import("std")
        const std_file_index = Walk.files.getIndex("std/std.zig") orelse return error.StdNotFound;
        try Walk.modules.put(arena.allocator(), "std", @fromBackingInt(@intCast(std_file_index)));
    } else {
        // For non-std symbols, process build.zig to get imported modules
        try processBuildZig(io, arena, zig_exe);
    }

    try printDocs(arena.allocator(), io, symbol.?, std_dir_path);
}

fn isStdSymbol(symbol: []const u8) bool {
    if (!std.mem.startsWith(u8, symbol, "std")) return false;
    return symbol.len == 3 or symbol[3] == '.';
}

fn printUsage(io: std.Io) !void {
    var stdout_buf: [1024]u8 = undefined;
    var stdout_writer = std.Io.File.stdout().writer(io, &stdout_buf);
    try stdout_writer.interface.writeAll(
        \\Usage: zigdoc [options] <symbol>
        \\
        \\Show documentation for Zig standard library symbols and imported modules.
        \\
        \\zigdoc can access any module imported in your build.zig file, making it easy
        \\to view documentation for third-party dependencies alongside the standard library.
        \\
        \\Examples:
        \\  zigdoc std.ArrayList
        \\  zigdoc std.mem.Allocator
        \\  zigdoc std.http.Server
        \\  zigdoc vaxis.Window
        \\  zigdoc zeit.timezone.Posix
        \\
        \\Options:
        \\  -h, --help        Show this help message
        \\  --dump-imports    Dump module imports from build.zig as JSON
        \\
        \\Commands:
        \\  @init             Initialize a new Zig project with AGENTS.md
        \\
    );
    try stdout_writer.flush();
}

fn initProject(allocator: std.mem.Allocator, io: std.Io) !void {
    const cwd = std.Io.Dir.cwd();

    // Check if project already exists
    if (cwd.access(io, "build.zig", .{})) |_| {
        std.debug.print("Error: build.zig already exists\n", .{});
        return error.ProjectExists;
    } else |_| {}

    // Get project name from current directory
    var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const cwd_path = path_buf[0..try std.process.currentPath(io, &path_buf)];
    const name = std.Io.Dir.path.basename(cwd_path);

    // Create src directory
    try cwd.createDir(io, "src", .default_dir);

    // Write files with substitutions
    try cwd.writeFile(io, .{
        .sub_path = "build.zig",
        .data = try substitute(allocator, template_build_zig, name),
    });
    try cwd.writeFile(io, .{
        .sub_path = "build.zig.zon",
        .data = try substitute(allocator, template_build_zig_zon, name),
    });
    try cwd.writeFile(io, .{ .sub_path = "src/main.zig", .data = template_main_zig });
    try cwd.writeFile(io, .{ .sub_path = "AGENTS.md", .data = template_agents_md });
    try cwd.writeFile(io, .{ .sub_path = ".gitignore", .data = template_gitignore });

    // Run zig build to get suggested fingerprint from error message
    const result = std.process.run(allocator, io, .{
        .argv = &.{ "zig", "build" },
    }) catch {
        std.debug.print("Initialized Zig project '{s}' (run 'zig build' to generate fingerprint)\n", .{name});
        return;
    };

    // Parse fingerprint from error: "suggested value: 0x..."
    if (std.mem.find(u8, result.stderr, "suggested value: ")) |start| {
        const fp_start = start + "suggested value: ".len;
        const fp_end = std.mem.findPos(u8, result.stderr, fp_start, "\n") orelse result.stderr.len;
        const fingerprint = result.stderr[fp_start..fp_end];

        // Read current build.zig.zon and insert fingerprint
        const zon_content = try cwd.readFileAlloc(io, "build.zig.zon", allocator, .limited(64 * 1024));
        const new_zon = try std.mem.replaceOwned(
            u8,
            allocator,
            zon_content,
            ".version = \"0.0.0\",",
            try allocator.print(".version = \"0.0.0\",\n    .fingerprint = {s},", .{fingerprint}),
        );
        try cwd.writeFile(io, .{ .sub_path = "build.zig.zon", .data = new_zon });
    }

    std.debug.print("Initialized Zig project '{s}'\n", .{name});
}

fn substitute(allocator: std.mem.Allocator, template: []const u8, name: []const u8) ![]const u8 {
    const sanitized = try sanitizeName(allocator, name);
    return std.mem.replaceOwned(u8, allocator, template, "{{name}}", sanitized);
}

fn sanitizeName(allocator: std.mem.Allocator, name: []const u8) ![]const u8 {
    const needs_prefix = name.len == 0 or std.ascii.isDigit(name[0]);
    const result = try allocator.alloc(u8, name.len + @intFromBool(needs_prefix));
    var index: usize = 0;

    if (needs_prefix) {
        result[index] = '_';
        index += 1;
    }

    for (name) |c| {
        result[index] = if (std.ascii.isAlphanumeric(c) or c == '_') c else '_';
        index += 1;
    }

    return result;
}

/// One module a build declares, as the 0.17 configuration reader or a build
/// runner found it. A generated root carries its contents rather than a file.
const ProjectModule = build_configuration.Module;

/// Modules whose root source file only exists once a build step runs. Zig
/// 0.17 records the step, not the path, so a lookup that misses can say what
/// produces the file.
var pending_modules: []const build_configuration.Pending = &.{};

/// The file a custom build runner is written to. The runner reads the build
/// graph instead of running it, which is how a 0.14 to 0.16 build is read.
const build_runner_path = ".zig-cache/zigdoc_build_runner.zig";

fn dumpImports(io: std.Io, arena: *std.heap.ArenaAllocator, zig_exe: []const u8) !void {
    std.Io.Dir.cwd().access(io, "build.zig", .{}) catch {
        std.debug.print("No build.zig found in current directory\n", .{});
        return error.NoBuildZig;
    };

    const project = try collectProjectModules(io, arena, zig_exe);

    var stdout_buf: [4096]u8 = undefined;
    var stdout_writer: std.Io.File.Writer = .init(.stdout(), io, &stdout_buf);
    const stdout = &stdout_writer.interface;
    defer stdout.flush() catch {};

    // One object of module names to root paths, whichever version found
    // them, so a caller does not care which path produced it. A generated
    // root is marked, and a module only a running step produces is listed
    // with the step that writes it.
    try build_configuration.writeJson(stdout, project);
}

const ZigEnv = struct {
    std_dir: []const u8,
};

fn childExitedSuccessfully(term: std.process.Child.Term) bool {
    return switch (term) {
        .exited => |code| code == 0,
        else => false,
    };
}

fn getZigVersion(io: std.Io, arena: *std.heap.ArenaAllocator, zig_exe: []const u8) !std.SemanticVersion {
    const version_result = try std.process.run(arena.allocator(), io, .{
        .argv = &.{ zig_exe, "version" },
    });

    if (!childExitedSuccessfully(version_result.term)) {
        return error.ZigVersionFailed;
    }

    const version_str = std.mem.trim(u8, version_result.stdout, &std.ascii.whitespace);
    return std.SemanticVersion.parse(version_str);
}

fn processBuildZig(io: std.Io, arena: *std.heap.ArenaAllocator, zig_exe: []const u8) !void {
    // Check if build.zig exists
    std.Io.Dir.cwd().access(io, "build.zig", .{}) catch {
        // No build.zig, nothing to do
        return;
    };

    const allocator = arena.allocator();
    const project = try collectProjectModules(io, arena, zig_exe);
    pending_modules = project.pending;

    for (project.modules) |module| {
        // Skip non-Zig files (fonts, images, etc.)
        if (!std.mem.endsWith(u8, module.root_path, ".zig")) continue;

        // A generated root comes from the configuration, and the walk writes
        // the terminator into the source, so it takes a copy it owns.
        const file_content = if (module.contents) |contents|
            try allocator.dupe(u8, contents)
        else
            std.Io.Dir.cwd().readFileAlloc(
                io,
                module.root_path,
                allocator,
                .limited(10 * 1024 * 1024),
            ) catch |err| {
                log.err("Failed to read module {s}: {t}", .{ module.name, err });
                continue;
            };

        const file_index = try Walk.addFile(module.root_path, file_content);
        try Walk.modules.put(allocator, module.name, file_index);
    }
}

/// Reads the modules a project's build declares, by whichever mechanism the
/// compiler on PATH provides.
fn collectProjectModules(
    io: std.Io,
    arena: *std.heap.ArenaAllocator,
    zig_exe: []const u8,
) !build_configuration.Project {
    const version = try getZigVersion(io, arena, zig_exe);
    if (version.major != 0) return error.UnsupportedZigVersion;

    // 0.17 split the build script from the build system and removed
    // `--build-runner` with it. What replaces it is the serialized
    // configuration: the compiler writes it, and `std.Build.Configuration`
    // reads it, for tools exactly like this one.
    if (version.minor >= 17) return build_configuration.collect(io, arena, .{ .zig_exe = zig_exe });
    if (version.minor < 14) return error.UnsupportedZigVersion;

    return .{ .modules = try collectBuildRunnerModules(io, arena, version, zig_exe) };
}

fn collectBuildRunnerModules(
    io: std.Io,
    arena: *std.heap.ArenaAllocator,
    version: std.SemanticVersion,
    zig_exe: []const u8,
) ![]const ProjectModule {
    const allocator = arena.allocator();

    const runner_src = switch (version.minor) {
        14 => build_runner_0_14,
        15 => build_runner_0_15,
        16 => build_runner_0_16,
        else => return error.UnsupportedZigVersion,
    };

    std.Io.Dir.cwd().createDir(io, ".zig-cache", .default_dir) catch |err| switch (err) {
        error.PathAlreadyExists => {},
        else => return err,
    };

    try std.Io.Dir.cwd().writeFile(io, .{
        .sub_path = build_runner_path,
        .data = runner_src,
    });

    const result = try std.process.run(allocator, io, .{
        .argv = &.{ zig_exe, "build", "--build-runner", build_runner_path },
    });

    if (!childExitedSuccessfully(result.term)) {
        log.err("Failed to analyze build.zig", .{});
        return &.{};
    }

    return parseBuildRunnerOutput(allocator, result.stdout);
}

fn parseBuildRunnerOutput(allocator: std.mem.Allocator, output: []const u8) ![]const ProjectModule {
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, output, .{});
    defer parsed.deinit();

    var modules: std.ArrayList(ProjectModule) = .empty;
    errdefer modules.deinit(allocator);

    const modules_obj = parsed.value.object.get("modules") orelse return modules.toOwnedSlice(allocator);
    var modules_iter = modules_obj.object.iterator();
    while (modules_iter.next()) |entry| {
        const module_data = entry.value_ptr.*.object;
        const root = module_data.get("root") orelse continue;
        if (root != .string) continue;

        try modules.append(allocator, .{
            .name = try allocator.dupe(u8, entry.key_ptr.*),
            .root_path = try allocator.dupe(u8, root.string),
        });

        // The modules this one imports are reachable under their own names.
        const imports_obj = module_data.get("imports") orelse continue;
        var imports_iter = imports_obj.object.iterator();
        while (imports_iter.next()) |import_entry| {
            const import_path = import_entry.value_ptr.*;
            if (import_path != .string) continue;
            try modules.append(allocator, .{
                .name = try allocator.dupe(u8, import_entry.key_ptr.*),
                .root_path = try allocator.dupe(u8, import_path.string),
            });
        }
    }

    return modules.toOwnedSlice(allocator);
}

fn getStdDir(io: std.Io, arena: *std.heap.ArenaAllocator, zig_exe: []const u8, zig_env_exe: []const u8) ![]const u8 {
    const version = try getZigVersion(io, arena, zig_exe);

    const is_pre_0_15 = version.order(.{ .major = 0, .minor = 15, .patch = 0 }) == .lt;

    const result = try std.process.run(arena.allocator(), io, .{
        .argv = &.{ zig_env_exe, "env" },
    });

    if (!childExitedSuccessfully(result.term)) {
        return error.ZigEnvFailed;
    }

    const stdout = try arena.allocator().dupeSentinel(u8, result.stdout, 0);

    if (is_pre_0_15) {
        const parsed = try std.json.parseFromSlice(
            ZigEnv,
            arena.allocator(),
            stdout,
            .{ .ignore_unknown_fields = true },
        );
        return parsed.value.std_dir;
    } else {
        var diagnostics: std.zon.parse.Diagnostics = undefined;
        const parsed = std.zon.parse.fromSlice(ZigEnv, .{
            .gpa = arena.allocator(),
            .arena = arena.allocator(),
            .source = stdout,
            .diagnostics = &diagnostics,
            .ignore_unknown_fields = true,
        }) catch |err| {
            diagnostics.log("zig env");
            return err;
        };
        return parsed.std_dir;
    }
}

fn walkStdLib(io: std.Io, arena: *std.heap.ArenaAllocator, std_dir_path: []const u8) !void {
    const allocator = arena.allocator();
    var dir = try std.Io.Dir.openDirAbsolute(io, std_dir_path, .{ .iterate = true });
    defer dir.close(io);

    var walker = try dir.walk(allocator);
    defer walker.deinit();

    while (try walker.next(io)) |entry| {
        if (entry.kind != .file) continue;
        if (!std.mem.endsWith(u8, entry.basename, ".zig")) continue;
        if (std.mem.endsWith(u8, entry.basename, "test.zig")) continue;

        const file_content = try entry.dir.readFileAllocOptions(
            io,
            entry.basename,
            allocator,
            .limited(10 * 1024 * 1024),
            .of(u8),
            null,
        );

        const file_name = try allocator.print("std/{s}", .{entry.path});

        _ = try Walk.addFile(file_name, file_content);
    }
}

fn printDeclInfo(
    allocator: std.mem.Allocator,
    stdout: anytype,
    decl: *Walk.Decl,
    symbol: []const u8,
    std_dir_path: []const u8,
) !void {
    const file_path = decl.file.path();
    const ast = decl.file.getAst();
    const info = decl.extraInfo();

    // Print header
    try stdout.print("Symbol: {s}\n", .{symbol});
    const full_path = try getFullPath(allocator, std_dir_path, file_path);
    defer allocator.free(full_path);

    // Get line number
    const token_starts = ast.tokens.items(.start);
    const main_token = ast.nodeMainToken(decl.ast_node);
    const byte_offset = token_starts[main_token];
    const loc = std.zig.findLineColumn(ast.source, byte_offset);

    try stdout.print("Location: {s}:{d}\n", .{ full_path, loc.line + 1 });

    // Follow aliases to the actual implementation
    var target_decl = decl;
    var category = decl.categorize();
    while (category == .alias) {
        const aliasee_index = category.alias;
        target_decl = aliasee_index.get();
        category = target_decl.categorize();

        var aliasee_fqn: std.ArrayList(u8) = .empty;
        defer aliasee_fqn.deinit(allocator);
        try target_decl.fqn(&aliasee_fqn);

        const aliasee_path = target_decl.file.path();
        const aliasee_full_path = try getFullPath(allocator, std_dir_path, aliasee_path);
        defer allocator.free(aliasee_full_path);

        // Get line number for alias target
        const target_ast = target_decl.file.getAst();
        const target_token_starts = target_ast.tokens.items(.start);
        const target_main_token = target_ast.nodeMainToken(target_decl.ast_node);
        const target_byte_offset = target_token_starts[target_main_token];
        const target_loc = std.zig.findLineColumn(target_ast.source, target_byte_offset);

        try stdout.print("Alias Target: {s}\n", .{aliasee_fqn.items});
        try stdout.print("Target Location: {s}:{d}\n", .{ aliasee_full_path, target_loc.line + 1 });
    }

    // Print category and signature
    try stdout.print("Category: {s}\n", .{@tagName(category)});
    const target_ast = target_decl.file.getAst();
    const target_node = target_decl.ast_node;
    try printSignature(stdout, target_ast, target_decl, category);

    // Print documentation
    // For file roots, always try to show container doc comments from the target
    const target_info = target_decl.extraInfo();
    const has_docs = if (target_ast.nodeTag(target_node) == .root)
        target_info.first_doc_comment.unwrap() != null
    else
        info.first_doc_comment.unwrap() != null or target_info.first_doc_comment.unwrap() != null;

    if (has_docs) {
        try stdout.writeAll("\nDocumentation:\n");
        if (target_ast.nodeTag(target_node) == .root) {
            if (target_info.first_doc_comment.unwrap()) |target_first_doc| {
                try printContainerDocComments(stdout, target_ast, target_first_doc);
            }
        } else {
            // For non-root nodes, prefer original docs, fallback to target
            if (info.first_doc_comment.unwrap()) |first_doc_comment| {
                try printDocComments(stdout, ast, first_doc_comment);
            } else if (target_info.first_doc_comment.unwrap()) |target_first_doc| {
                try printDocComments(stdout, target_ast, target_first_doc);
            }
        }
    }

    // Print members for namespaces, containers, and type functions
    const has_members = try printMembers(allocator, stdout, target_decl, category);

    // For type functions without members, show source code instead
    if (category == .type_function and !has_members) {
        try stdout.writeAll("\nSource:\n");
        try printSource(stdout, target_ast, target_node);
    }
}

fn printDocs(allocator: std.mem.Allocator, io: std.Io, symbol: []const u8, std_dir_path: []const u8) !void {
    var stdout_buf: [4096]u8 = undefined;
    var stdout_writer = std.Io.File.stdout().writer(io, &stdout_buf);
    const stdout = &stdout_writer.interface;

    // Try hierarchical resolution first (e.g., "zeit.timezone.Posix")
    if (std.mem.find(u8, symbol, ".")) |_| {
        if (try Walk.resolveHierarchical(allocator, symbol)) |decl| {
            try printDeclInfo(allocator, stdout, decl, symbol, std_dir_path);
            try stdout.flush();
            return;
        }
    }

    // Search for matching declarations by FQN
    var found = false;
    for (Walk.decls.items) |*decl| {
        const file_path = decl.file.path();
        if (file_path.len == 0) continue;

        const ast = decl.file.getAst();
        if (ast.source.len == 0) continue;

        const info = decl.extraInfo();
        if (!info.is_pub) continue;

        var fqn_buf: std.ArrayList(u8) = .empty;
        defer fqn_buf.deinit(allocator);
        try decl.fqn(&fqn_buf);

        if (std.mem.eql(u8, fqn_buf.items, symbol)) {
            found = true;
            try printDeclInfo(allocator, stdout, decl, symbol, std_dir_path);
            break;
        }
    }

    if (!found) {
        try stdout.writeAll("Symbol not found: ");
        try stdout.print("'{s}'\n\n", .{symbol});

        // Provide helpful suggestions
        var parts = std.mem.splitScalar(u8, symbol, '.');
        const first_part = parts.next() orelse {
            try stdout.writeAll("Tip: Specify a symbol like 'std.ArrayList' or 'moduleName.Symbol'\n");
            try stdout.flush();
            std.process.exit(1);
        };

        // Check if the module exists
        const module_exists = blk: {
            for (Walk.decls.items) |*decl| {
                var fqn_buf: std.ArrayList(u8) = .empty;
                defer fqn_buf.deinit(allocator);
                try decl.fqn(&fqn_buf);
                if (std.mem.eql(u8, fqn_buf.items, first_part)) break :blk true;
            }
            break :blk false;
        };

        if (!module_exists) {
            if (findPendingModule(first_part)) |pending| {
                try printPendingModule(stdout, pending);
            } else {
                try stdout.print("Module '{s}' not found.\n", .{first_part});
                if (Walk.modules.count() > 0) {
                    try stdout.writeAll("\nAvailable modules:\n");
                    var iter = Walk.modules.iterator();
                    while (iter.next()) |entry| {
                        try stdout.print("  {s}\n", .{entry.key_ptr.*});
                    }
                }
            }
        } else {
            try stdout.print("Module '{s}' found, but could not find symbol '{s}'.\n", .{ first_part, symbol });
            try stdout.writeAll("Possible reasons:\n");
            try stdout.writeAll("  - The symbol is private (not marked with 'pub')\n");
            try stdout.writeAll("  - The symbol name is misspelled\n");
            try stdout.writeAll("  - The symbol is nested deeper than specified\n");
        }

        try stdout.flush();
        std.process.exit(1);
    }

    try stdout.flush();
}

/// A module the configuration names but cannot hand over: its root source
/// file is a step's output, and on 0.17 that file has no path until the step
/// runs.
fn findPendingModule(name: []const u8) ?build_configuration.Pending {
    for (pending_modules) |pending| {
        if (std.mem.eql(u8, pending.name, name)) return pending;
    }
    return null;
}

fn printPendingModule(stdout: anytype, pending: build_configuration.Pending) !void {
    if (pending.step) |step_name| {
        try stdout.print(
            "Module '{s}' is not resolved: the build step '{s}' produces its root source file.\n",
            .{ pending.name, step_name },
        );
    } else {
        try stdout.print(
            "Module '{s}' is not resolved: a build step produces its root source file.\n",
            .{pending.name},
        );
    }
    try stdout.writeAll(
        \\Zig 0.17's build configuration records the step, not the path of the file it
        \\writes. zigdoc reads the configuration and does not run the build, so a root
        \\the step writes into the configuration (`addWriteFiles`, `addOptions`)
        \\resolves, and one only a run step can produce is named here.
        \\
    );
}

fn printMembers(allocator: std.mem.Allocator, writer: anytype, decl: *const Walk.Decl, category: Walk.Category) !bool {
    switch (category) {
        .type_function, .namespace, .container => {
            var functions: std.ArrayList([]const u8) = .empty;
            defer functions.deinit(allocator);
            var type_functions: std.ArrayList([]const u8) = .empty;
            defer type_functions.deinit(allocator);
            var constants: std.ArrayList([]const u8) = .empty;
            defer constants.deinit(allocator);
            var types: std.ArrayList([]const u8) = .empty;
            defer types.deinit(allocator);
            const FieldInfo = struct {
                name: []const u8,
                type_str: []const u8,
                doc_comment: ?std.zig.Ast.TokenIndex,
            };
            var fields: std.ArrayList(FieldInfo) = .empty;
            defer fields.deinit(allocator);

            const ast = decl.file.getAst();

            if (category == .container) {
                const node = category.container;
                var buffer: [2]std.zig.Ast.Node.Index = undefined;
                if (ast.fullContainerDecl(&buffer, node)) |container_decl| {
                    for (container_decl.ast.members) |member| {
                        if (ast.fullContainerField(member)) |field| {
                            const name_token = field.ast.main_token;
                            if (ast.tokenTag(name_token) == .identifier) {
                                const field_name = ast.tokenSlice(name_token);

                                const type_str = if (field.ast.type_expr.unwrap()) |type_expr| blk: {
                                    const start_token = ast.firstToken(type_expr);
                                    const end_token = ast.lastToken(type_expr);
                                    const token_starts = ast.tokens.items(.start);
                                    const start_offset = token_starts[start_token];
                                    const end_offset = if (end_token + 1 < ast.tokens.len)
                                        token_starts[end_token + 1]
                                    else
                                        ast.source.len;
                                    break :blk std.mem.trim(
                                        u8,
                                        ast.source[start_offset..end_offset],
                                        &std.ascii.whitespace,
                                    );
                                } else "";

                                const first_doc = Walk.Decl.findFirstDocComment(ast, field.firstToken());

                                try fields.append(allocator, .{
                                    .name = field_name,
                                    .type_str = type_str,
                                    .doc_comment = first_doc.unwrap(),
                                });
                            }
                        }
                    }
                }
            }

            // Collect public members
            // Note: We iterate by index because calling categorize() can trigger file loading
            // which appends to Walk.decls.items, invalidating slice references
            var i: usize = 0;
            // Find the index of the target decl to avoid pointer comparison issues
            // (pointers can become invalid when Walk.decls.items is reallocated)
            const target_decl_idx: usize = blk: {
                for (Walk.decls.items, 0..) |*d, idx| {
                    if (d == decl) break :blk idx;
                }
                @panic("decl not found in Walk.decls.items");
            };

            var checked: usize = 0;
            var matched_parent: usize = 0;
            while (i < Walk.decls.items.len) : (i += 1) {
                const candidate = &Walk.decls.items[i];
                checked += 1;
                // Validate parent index before using it
                if (candidate.parent != .none) {
                    const pidx = @backingInt(candidate.parent);
                    if (pidx >= Walk.decls.items.len) {
                        continue; // Skip invalid parent
                    }
                    // Compare parent index instead of pointer to avoid stale pointer issues
                    if (pidx != target_decl_idx) {
                        continue;
                    }
                    matched_parent += 1;
                } else {
                    continue; // No parent
                }

                const member_info = candidate.extraInfo();
                if (!member_info.is_pub) continue;
                if (member_info.name.len == 0) continue;

                const member_cat = candidate.categorize();
                switch (member_cat) {
                    .function => try functions.append(allocator, member_info.name),
                    .type_function => try type_functions.append(allocator, member_info.name),
                    .namespace, .container => try types.append(allocator, member_info.name),
                    .alias => |alias_index| {
                        // Follow alias chain to get the final category
                        // Guard against invalid alias indices
                        const idx = @backingInt(alias_index);
                        if (alias_index == .none or idx >= Walk.decls.items.len) {
                            // Invalid alias, treat as constant
                            try constants.append(allocator, member_info.name);
                            continue;
                        }

                        var resolved_index = alias_index;
                        var hops: usize = 0;
                        var resolved_cat = resolved_index.get().categorize();
                        while (resolved_cat == .alias and hops < 64) : (hops += 1) {
                            const next_index = resolved_cat.alias;
                            const next_idx = @backingInt(next_index);
                            if (next_index == .none or next_idx >= Walk.decls.items.len) break;
                            resolved_index = next_index;
                            resolved_cat = resolved_index.get().categorize();
                        }
                        switch (resolved_cat) {
                            .namespace, .container => try types.append(allocator, member_info.name),
                            .function => try functions.append(allocator, member_info.name),
                            .type_function => try type_functions.append(allocator, member_info.name),
                            else => try constants.append(allocator, member_info.name),
                        }
                    },
                    .global_const => try constants.append(allocator, member_info.name),
                    else => {},
                }
            }

            var has_members = false;

            if (fields.items.len > 0) {
                try writer.writeAll("\nFields:\n");
                var prev_had_doc = false;
                for (fields.items) |field| {
                    if (prev_had_doc) try writer.writeAll("\n");
                    if (field.type_str.len > 0) {
                        try writer.print("  {s}: {s}\n", .{ field.name, field.type_str });
                    } else {
                        try writer.print("  {s}\n", .{field.name});
                    }
                    if (field.doc_comment) |first_doc| {
                        var token_idx = first_doc;
                        var has_any_docs = false;
                        while (ast.tokenTag(token_idx) == .doc_comment) : (token_idx += 1) {
                            const comment = ast.tokenSlice(token_idx);
                            try writer.print("      {s}\n", .{comment[3..]});
                            has_any_docs = true;
                        }
                        prev_had_doc = has_any_docs;
                    } else {
                        prev_had_doc = false;
                    }
                }
                has_members = true;
            }

            if (type_functions.items.len > 0) {
                try writer.writeAll("\nType Functions:\n");
                for (type_functions.items) |name| {
                    try writer.print("  {s}\n", .{name});
                }
                has_members = true;
            }

            if (types.items.len > 0) {
                try writer.writeAll("\nTypes:\n");
                for (types.items) |name| {
                    try writer.print("  {s}\n", .{name});
                }
                has_members = true;
            }

            if (functions.items.len > 0) {
                try writer.writeAll("\nFunctions:\n");
                for (functions.items) |name| {
                    try writer.print("  {s}\n", .{name});
                }
                has_members = true;
            }

            if (constants.items.len > 0) {
                try writer.writeAll("\nConstants:\n");
                for (constants.items) |name| {
                    try writer.print("  {s}\n", .{name});
                }
                has_members = true;
            }

            if (has_members) {
                try writer.writeAll("\n");
            }

            return has_members;
        },
        else => return false,
    }
}

fn getFullPath(allocator: std.mem.Allocator, std_dir_path: []const u8, file_path: []const u8) ![]const u8 {
    // If already an absolute path, return as-is
    if (std.Io.Dir.path.isAbsolute(file_path)) {
        return allocator.dupe(u8, file_path);
    }

    // For "std/..." paths, prepend std_dir_path
    if (std.mem.startsWith(u8, file_path, "std/")) {
        const relative_path = file_path[4..]; // Remove "std/" prefix
        return std.Io.Dir.path.join(allocator, &.{ std_dir_path, relative_path });
    }

    // A module's own files are absolute paths, and a generated root is a
    // `<generated>/...` label; neither belongs under the standard library.
    return allocator.dupe(u8, file_path);
}

fn printSignature(writer: anytype, ast: *const std.zig.Ast, _: *const Walk.Decl, category: Walk.Category) !void {
    switch (category) {
        .function, .type_function => |node| {
            var buf: [1]std.zig.Ast.Node.Index = undefined;
            const fn_proto = ast.fullFnProto(&buf, node) orelse return;

            const start_token = fn_proto.firstToken();
            // For function declarations, stop at the body (don't include '{' and beyond)
            // Find the end of the function prototype
            var end_token = start_token;
            var paren_depth: i32 = 0;
            var found_return_type = false;
            var token_idx = start_token;

            while (token_idx < ast.tokens.len) : (token_idx += 1) {
                const tag = ast.tokenTag(token_idx);

                if (tag == .l_paren) paren_depth += 1;
                if (tag == .r_paren) paren_depth -= 1;

                // Once we've closed all parens, we're past the parameter list
                if (paren_depth == 0 and found_return_type) {
                    end_token = token_idx;
                    break;
                }

                // Track when we've seen the return type (after closing parens)
                if (paren_depth == 0 and tag == .r_paren) {
                    found_return_type = true;
                }

                end_token = token_idx;

                // Stop before function body
                if (tag == .l_brace) {
                    end_token = token_idx - 1;
                    break;
                }
            }

            try writer.writeAll("Signature: ");
            token_idx = start_token;
            var prev_tag: std.zig.Token.Tag = .invalid;
            while (token_idx <= end_token) : (token_idx += 1) {
                const tag = ast.tokenTag(token_idx);
                if (tag == .doc_comment) continue;

                const token_slice = ast.tokenSlice(token_idx);

                // Skip trailing comma before closing paren
                if (tag == .comma) {
                    const next_token = token_idx + 1;
                    if (next_token <= end_token and ast.tokenTag(next_token) == .r_paren) {
                        continue;
                    }
                }

                // Add spacing rules for better readability
                if (token_idx > start_token) {
                    const needs_space = switch (prev_tag) {
                        .comma => true,
                        .colon => true, // Space after colon
                        .keyword_pub, .keyword_fn, .keyword_const, .keyword_var, .keyword_comptime => true,
                        .asterisk, .l_bracket, .question_mark, .period => false, // No space after *, [, ?, .
                        .r_bracket => tag != .identifier and
                            tag != .keyword_const and
                            tag != .keyword_var, // Space after ] except before type name
                        else => switch (tag) {
                            .l_paren, .r_paren, .r_bracket, .comma, .semicolon => false,
                            .colon, .period => false, // No space before : or .
                            .l_bracket, .asterisk => false, // No space before [ or *
                            else => prev_tag != .l_paren,
                        },
                    };
                    if (needs_space) try writer.writeAll(" ");
                }

                try writer.writeAll(token_slice);
                prev_tag = tag;
            }
            try writer.writeAll("\n");
        },
        .global_const, .global_variable => |node| {
            const var_decl = ast.fullVarDecl(node) orelse return;
            const start_token = var_decl.firstToken();
            const end_token = ast.lastToken(node);

            try writer.writeAll("Declaration: ");
            var token_idx = start_token;
            var prev_tag: std.zig.Token.Tag = .invalid;
            while (token_idx <= end_token) : (token_idx += 1) {
                const tag = ast.tokenTag(token_idx);
                if (tag == .doc_comment) continue;

                const token_slice = ast.tokenSlice(token_idx);

                // Add spacing rules
                if (token_idx > start_token) {
                    const needs_space = switch (prev_tag) {
                        .colon, .equal => true,
                        .keyword_pub, .keyword_const, .keyword_var, .keyword_comptime => true,
                        else => switch (tag) {
                            .colon, .equal, .semicolon => false,
                            else => true,
                        },
                    };
                    if (needs_space) try writer.writeAll(" ");
                }

                try writer.writeAll(token_slice);
                prev_tag = tag;
            }
            try writer.writeAll("\n");
        },
        .container => |node| {
            if (ast.nodeTag(node) == .root) {
                try writer.writeAll("Type: struct (file root)\n");
            } else {
                const main_token = ast.nodeMainToken(node);
                const container_kind = ast.tokenSlice(main_token);
                try writer.print("Type: {s}\n", .{container_kind});
            }
        },
        .namespace => |node| {
            if (ast.nodeTag(node) == .root) {
                try writer.writeAll("Type: namespace (file root)\n");
            } else {
                try writer.writeAll("Type: namespace (struct)\n");
            }
        },
        else => {},
    }
}

fn printDocComments(writer: anytype, ast: *const std.zig.Ast, first_token: std.zig.Ast.TokenIndex) !void {
    var token_index = first_token;
    while (ast.tokenTag(token_index) == .doc_comment) : (token_index += 1) {
        const comment = ast.tokenSlice(token_index);
        try writer.print(" {s}\n", .{comment[3..]});
    }
}

fn printContainerDocComments(writer: anytype, ast: *const std.zig.Ast, first_token: std.zig.Ast.TokenIndex) !void {
    var token_index = first_token;
    while (ast.tokenTag(token_index) == .container_doc_comment) : (token_index += 1) {
        const comment = ast.tokenSlice(token_index);
        try writer.print(" {s}\n", .{comment[3..]});
    }
}

fn printSource(writer: anytype, ast: *const std.zig.Ast, node: std.zig.Ast.Node.Index) !void {
    const token_starts = ast.tokens.items(.start);
    const start_token = ast.firstToken(node);
    const end_token = ast.lastToken(node);

    const start_offset = token_starts[start_token];
    const end_offset = if (end_token + 1 < ast.tokens.len)
        token_starts[end_token + 1]
    else
        ast.source.len;

    const source_text = ast.source[start_offset..end_offset];

    // Print each line with indentation
    var lines = std.mem.splitScalar(u8, source_text, '\n');
    while (lines.next()) |line| {
        try writer.print("  {s}\n", .{line});
    }
}

test {
    _ = @import("test_symbol_resolution.zig");
    _ = @import("test_build_configuration.zig");
}
