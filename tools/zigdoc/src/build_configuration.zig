//! The modules a Zig 0.17 build declares, read from the configuration the
//! compiler serializes for `zig build`.
//!
//! 0.17 replaced the build runner with that configuration, and a configuration
//! names a generated file by its step and an index, not by a path. The paths
//! are reachable without touching the project: `zig build --build-file` with a
//! wrapper that imports the project's `build.zig` sees
//! `b.graph.generated_files`, and the `--listen=-` protocol reports the paths
//! as the steps run. Both run the producing steps and need a file in the
//! project root. zigdoc takes the other trade: it reads the bytes a step
//! already writes into the configuration, which needs nothing to run and
//! leaves nothing behind, and it costs coverage. `WriteFile` and `Options`
//! roots resolve exactly; a root only a running step can produce is reported
//! as pending with the name of the step that owns it.

const std = @import("std");
const log = std.log.scoped(.build_configuration);
const Configuration = std.Build.Configuration;

/// One module a build declares: the name an `@import` uses, and the path of
/// its root source file. `generated` marks a root the build writes itself:
/// `contents` are then the bytes the configuration carries, and `root_path` is
/// a label for the file rather than a path on disk.
pub const Module = struct {
    name: []const u8,
    root_path: []const u8,
    generated: bool = false,
    generated_by: ?[]const u8 = null,
    contents: ?[]const u8 = null,
};

/// A module whose root source file only exists once a build step runs. The
/// configuration records the step that produces it; `step` is that step's name
/// when the step is one zigdoc can find, and null when it is not.
pub const Pending = struct {
    name: []const u8,
    step: ?[]const u8,
};

pub const Project = struct {
    modules: []const Module = &.{},
    pending: []const Pending = &.{},
};

pub const CollectOptions = struct {
    zig_exe: []const u8,
    /// The project to configure. Null is the current directory.
    build_root: ?[]const u8 = null,
    /// The compiler's local cache for the configure run. Null leaves the
    /// choice to the compiler.
    cache_dir: ?[]const u8 = null,
    /// The environment for the compiler. Null inherits the process's.
    environ_map: ?*const std.process.Environ.Map = null,
};

/// Reads the modules the `build.zig` in `options.build_root` declares, by
/// asking the compiler for its serialized configuration.
pub fn collect(io: std.Io, arena: *std.heap.ArenaAllocator, options: CollectOptions) !Project {
    const allocator = arena.allocator();

    var root_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const build_root = options.build_root orelse
        root_buf[0..try std.process.currentPath(io, &root_buf)];

    var argv: std.ArrayList([]const u8) = .empty;
    try argv.appendSlice(allocator, &.{ options.zig_exe, "build", "--print-configuration-path" });
    if (options.cache_dir) |cache_dir| {
        try argv.appendSlice(allocator, &.{ "--cache-dir", cache_dir });
    }

    const result = try std.process.run(allocator, io, .{
        .argv = argv.items,
        .cwd = .{ .path = build_root },
        .environ_map = options.environ_map,
    });

    if (!childExitedSuccessfully(result.term)) {
        log.err("Failed to configure build.zig", .{});
        return .{};
    }

    const config_path = std.mem.trim(u8, result.stdout, &std.ascii.whitespace);
    const absolute_config_path = if (std.Io.Dir.path.isAbsolute(config_path))
        config_path
    else
        try std.Io.Dir.path.join(allocator, &.{ build_root, config_path });

    const file = std.Io.Dir.cwd().openFile(io, absolute_config_path, .{}) catch |err| {
        log.err("Failed to open the build configuration {s}: {t}", .{ absolute_config_path, err });
        return .{};
    };
    defer file.close(io);

    const config = Configuration.loadFile(allocator, io, file) catch |err| {
        log.err("Failed to read the build configuration {s}: {t}", .{ absolute_config_path, err });
        return .{};
    };

    return collectFrom(allocator, &config, build_root);
}

/// Reads the modules a loaded configuration declares. Every compile step's
/// module graph is walked, so a module a step imports is reached however deeply
/// it is nested.
pub fn collectFrom(
    allocator: std.mem.Allocator,
    config: *const Configuration,
    build_root: []const u8,
) !Project {
    var collector: Collector = .empty;
    errdefer collector.deinit(allocator);

    for (config.steps) |*step| {
        const compile = step.extended.cast(config, Configuration.Step.Compile) orelse continue;
        try collectImports(allocator, config, build_root, compile.root_module, &collector);
    }

    return collector.toProject(allocator);
}

/// The modules a build declares, de-duplicated. Several compile steps import
/// the same module under the same name, so a name and a root together are what
/// makes one entry; a pending module has no root, so its name alone does.
const Collector = struct {
    modules: std.ArrayList(Module) = .empty,
    pending: std.ArrayList(Pending) = .empty,
    /// A module imports another in turn, and two modules may import each other.
    visited: std.AutoHashMapUnmanaged(Configuration.Module.Index, void) = .empty,
    named: std.StringHashMapUnmanaged(void) = .empty,
    pending_named: std.StringHashMapUnmanaged(void) = .empty,

    const empty: Collector = .{};

    fn deinit(self: *Collector, allocator: std.mem.Allocator) void {
        self.modules.deinit(allocator);
        self.pending.deinit(allocator);
        self.visited.deinit(allocator);
        self.named.deinit(allocator);
        self.pending_named.deinit(allocator);
        self.* = undefined;
    }

    fn toProject(self: *Collector, allocator: std.mem.Allocator) !Project {
        return .{
            .modules = try self.modules.toOwnedSlice(allocator),
            .pending = try self.pending.toOwnedSlice(allocator),
        };
    }

    fn addModule(self: *Collector, allocator: std.mem.Allocator, module: Module) !void {
        const key = try std.mem.concat(allocator, u8, &.{ module.name, "\x00", module.root_path });
        const entry = try self.named.getOrPut(allocator, key);
        if (entry.found_existing) return;
        try self.modules.append(allocator, module);
    }

    fn addPending(self: *Collector, allocator: std.mem.Allocator, pending: Pending) !void {
        const entry = try self.pending_named.getOrPut(allocator, pending.name);
        if (entry.found_existing) return;
        try self.pending.append(allocator, pending);
    }
};

/// Walks one module's import table into `collector`, following each import in
/// turn. A module imported under two names registers both.
fn collectImports(
    allocator: std.mem.Allocator,
    config: *const Configuration,
    build_root: []const u8,
    module_index: Configuration.Module.Index,
    collector: *Collector,
) !void {
    const entry = try collector.visited.getOrPut(allocator, module_index);
    if (entry.found_existing) return;

    const module = module_index.get(config);
    const table = module.import_table.get(config);
    const names = table.imports.mal.items(.name);
    const indexes = table.imports.mal.items(.module);

    for (names, indexes) |name, index| {
        const imported = index.get(config);
        const import_name = name.slice(config);

        switch (moduleRoot(allocator, config, build_root, imported) orelse continue) {
            .file => |path| try collector.addModule(allocator, .{
                .name = import_name,
                .root_path = path,
            }),
            .generated => |generated| {
                // The index is the one part of a generated root that stays
                // unique when two steps write the same name, so it keeps one
                // module's bytes from standing in for another's.
                const root_path = try allocator.print("<generated>/{s}/{d}/{s}", .{
                    import_name,
                    @backingInt(generated.index),
                    generated.sub_path,
                });
                try collector.addModule(allocator, .{
                    .name = import_name,
                    .root_path = root_path,
                    .generated = true,
                    .generated_by = generated.step,
                    .contents = generated.contents,
                });
            },
            .pending => |step| try collector.addPending(allocator, .{
                .name = import_name,
                .step = step,
            }),
        }

        try collectImports(allocator, config, build_root, index, collector);
    }
}

/// What a module's root source file is, as far as the configuration knows.
const Root = union(enum) {
    /// A file on disk.
    file: []const u8,
    /// A file a `WriteFile` step writes, with the contents the configuration
    /// carries.
    generated: Generated,
    /// A file only its step can produce, named by the step when known.
    pending: ?[]const u8,

    const Generated = struct {
        contents: []const u8,
        sub_path: []const u8,
        index: Configuration.GeneratedFileIndex,
        step: ?[]const u8,
    };
};

fn moduleRoot(
    allocator: std.mem.Allocator,
    config: *const Configuration,
    build_root: []const u8,
    module: Configuration.Module,
) ?Root {
    const lazy = module.root_source_file.unwrap() orelse return null;

    return switch (lazy.get(config)) {
        .source_path => |source| {
            const package_root = if (source.owner.get(config)) |package|
                package.root_path.slice(config)
            else
                build_root;
            const path = std.Io.Dir.path.join(allocator, &.{
                package_root,
                source.sub_path.slice(config),
            }) catch return null;
            return .{ .file = path };
        },
        .generated => |generated| {
            const sub_path = generated.sub_path.slice(config);
            // `up` moves the base above the step's directory, where the
            // configuration's file list says nothing about the result.
            if (generated.flags.up == 0) {
                if (writeFileSource(config, generated.index, sub_path)) |contents| {
                    return .{ .generated = .{
                        .contents = contents,
                        .sub_path = sub_path,
                        .index = generated.index,
                        .step = generatedFileOwner(config, generated.index),
                    } };
                }
                if (optionsSource(config, generated.index, sub_path)) |contents| {
                    return .{ .generated = .{
                        .contents = contents,
                        .sub_path = "options.zig",
                        .index = generated.index,
                        .step = generatedFileOwner(config, generated.index),
                    } };
                }
            }
            return .{ .pending = generatedFileOwner(config, generated.index) };
        },
        .relative => null,
    };
}

/// The bytes a `WriteFile` step writes to `sub_path` of its output directory,
/// straight out of the configuration. A step in `tmp` or `mutate` mode can be
/// changed by another step, so nothing is returned for it. A copy or a walked
/// directory that lands on `sub_path` replaces or shadows the embed, so that
/// file is rejected too; anything else the step writes does not touch it.
fn writeFileSource(
    config: *const Configuration,
    index: Configuration.GeneratedFileIndex,
    sub_path: []const u8,
) ?[]const u8 {
    const write_file = findWriteFile(config, index) orelse return null;
    if (write_file.flags.mode != .whole_cached) return null;

    for (write_file.copies.slice) |copy| {
        if (std.mem.eql(u8, copy.sub_path.slice(config), sub_path)) return null;
    }
    for (write_file.directories.slice) |directory| {
        var directory_path: []const u8 = directory.sub_path.slice(config);
        while (directory_path.len != 0 and std.Io.Dir.path.isSep(directory_path[directory_path.len - 1])) {
            directory_path = directory_path[0 .. directory_path.len - 1];
        }
        if (directory_path.len == 0) return null;
        if (!std.mem.startsWith(u8, sub_path, directory_path)) continue;
        if (sub_path.len == directory_path.len) return null;
        if (std.Io.Dir.path.isSep(sub_path[directory_path.len])) return null;
    }

    for (write_file.embeds.slice) |embed| {
        if (std.mem.eql(u8, embed.sub_path.slice(config), sub_path)) {
            return embed.contents.slice(config);
        }
    }
    return null;
}

/// The source an `Options` step writes, straight out of the configuration.
/// `options.zig` is the file's name in the step's output, and the root that
/// `createModule()` returns names the whole file, so its sub path is empty.
/// Files, directories, and untracked paths are appended as resolved path
/// constants that this route does not rebuild, so a step with any of them is
/// left pending.
fn optionsSource(
    config: *const Configuration,
    index: Configuration.GeneratedFileIndex,
    sub_path: []const u8,
) ?[]const u8 {
    if (sub_path.len != 0) return null;
    for (config.steps) |*step| {
        const options = step.extended.cast(config, Configuration.Step.Options) orelse continue;
        if (options.generated_file != index) continue;
        if (options.files.slice.len != 0) return null;
        if (options.directories.slice.len != 0) return null;
        if (options.untracked_paths.slice.len != 0) return null;
        return options.contents.slice(config);
    }
    return null;
}

fn findWriteFile(config: *const Configuration, index: Configuration.GeneratedFileIndex) ?Configuration.Step.WriteFile {
    for (config.steps) |*step| {
        const write_file = step.extended.cast(config, Configuration.Step.WriteFile) orelse continue;
        if (write_file.generated_directory == index) return write_file;
    }
    return null;
}

/// The name of the step that produces a generated file, scanned out of the
/// configuration. A step the walker does not know has no name here, and the
/// caller says only that a step produces the file.
fn generatedFileOwner(config: *const Configuration, index: Configuration.GeneratedFileIndex) ?[]const u8 {
    for (config.steps) |*step| {
        switch (step.extended.tag(config)) {
            .write_file => {
                const write_file = step.extended.cast(config, Configuration.Step.WriteFile) orelse continue;
                if (write_file.generated_directory == index) return step.name.slice(config);
            },
            .options => {
                const options = step.extended.cast(config, Configuration.Step.Options) orelse continue;
                if (options.generated_file == index) return step.name.slice(config);
            },
            .config_header => {
                const header = step.extended.cast(config, Configuration.Step.ConfigHeader) orelse continue;
                if (header.generated_dir == index) return step.name.slice(config);
            },
            .obj_copy => {
                const obj_copy = step.extended.cast(config, Configuration.Step.ObjCopy) orelse continue;
                if (obj_copy.output_file == index) return step.name.slice(config);
            },
            .translate_c => {
                const translate_c = step.extended.cast(config, Configuration.Step.TranslateC) orelse continue;
                if (translate_c.output_file == index) return step.name.slice(config);
            },
            .find_program => {
                const find_program = step.extended.cast(config, Configuration.Step.FindProgram) orelse continue;
                if (find_program.found_path == index) return step.name.slice(config);
            },
            .run => {
                const run = step.extended.cast(config, Configuration.Step.Run) orelse continue;
                if (run.captured_stdout.value) |stream| {
                    if (stream.generated_file == index) return step.name.slice(config);
                }
                if (run.captured_stderr.value) |stream| {
                    if (stream.generated_file == index) return step.name.slice(config);
                }
                for (run.args.slice) |arg_index| {
                    const arg = arg_index.get(config);
                    const generated = arg.generated.value orelse continue;
                    if (generated == index) return step.name.slice(config);
                }
            },
            else => {},
        }
    }
    return null;
}

/// The module table as JSON. Each module's `root` says what it is: a source
/// path, a generated file's label and the step that writes it, or a pending
/// root and the step that produces it. A name several compile steps import
/// is printed once, the module the symbol table keeps, so the dump and a
/// symbol lookup list the same modules.
pub fn writeJson(writer: anytype, project: Project) !void {
    try writer.writeAll("{\n  \"modules\": {\n");
    var first = true;
    for (project.modules, 0..) |module, index| {
        if (!isLastModule(project.modules, index)) continue;
        if (!first) try writer.writeAll(",\n");
        first = false;
        try writer.writeAll("    ");
        try writeJsonString(writer, module.name);
        try writer.writeAll(": {\n      \"root\": {\n");
        if (module.generated) {
            try writer.writeAll("        \"kind\": \"generated\",\n        \"label\": ");
            try writeJsonString(writer, module.root_path);
        } else {
            try writer.writeAll("        \"kind\": \"source\",\n        \"path\": ");
            try writeJsonString(writer, module.root_path);
        }
        if (module.generated) {
            try writer.writeAll(",\n        \"by\": ");
            try writeOptionalJsonString(writer, module.generated_by);
        }
        try writer.writeAll("\n      }\n    }");
    }
    for (project.pending) |pending| {
        if (hasModule(project.modules, pending.name)) continue;
        if (!first) try writer.writeAll(",\n");
        first = false;
        try writer.writeAll("    ");
        try writeJsonString(writer, pending.name);
        try writer.writeAll(": {\n      \"root\": {\n        \"kind\": \"pending\",\n        \"by\": ");
        try writeOptionalJsonString(writer, pending.step);
        try writer.writeAll("\n      }\n    }");
    }
    try writer.writeAll("\n  }\n}\n");
}

/// A module name can be imported by several compile steps with different
/// roots. `Walk.modules` keeps the last one, so the dump prints only that one.
fn isLastModule(modules: []const Module, index: usize) bool {
    for (modules[index + 1 ..]) |later| {
        if (std.mem.eql(u8, later.name, modules[index].name)) return false;
    }
    return true;
}

fn hasModule(modules: []const Module, name: []const u8) bool {
    for (modules) |module| {
        if (std.mem.eql(u8, module.name, name)) return true;
    }
    return false;
}

fn writeOptionalJsonString(writer: anytype, value: ?[]const u8) !void {
    if (value) |string| {
        try writeJsonString(writer, string);
    } else {
        try writer.writeAll("null");
    }
}

fn writeJsonString(writer: anytype, value: []const u8) !void {
    try writer.writeByte('"');
    for (value) |byte| {
        switch (byte) {
            '"' => try writer.writeAll("\\\""),
            '\\' => try writer.writeAll("\\\\"),
            '\n' => try writer.writeAll("\\n"),
            '\r' => try writer.writeAll("\\r"),
            '\t' => try writer.writeAll("\\t"),
            else => {
                if (byte < 0x20) {
                    try writer.print("\\u{x:0>4}", .{byte});
                } else {
                    try writer.writeByte(byte);
                }
            },
        }
    }
    try writer.writeByte('"');
}

fn childExitedSuccessfully(term: std.process.Child.Term) bool {
    return switch (term) {
        .exited => |code| code == 0,
        else => false,
    };
}
