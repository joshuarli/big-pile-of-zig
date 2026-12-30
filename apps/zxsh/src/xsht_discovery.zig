const std = @import("std");
const ini = @import("ini").xsh;
const rootfs = @import("rootfs");
const walk = @import("walk").xsh;
const runner_scratch = @import("runner_scratch.zig");
const zxsh = @import("zxsh.zig");
const xsht_reference = @import("xsht_reference.zig");
const signature_policy = @import("command_signature.zig");
const applet = @import("command_applet_contract.zig");

const config_name = "xsht-config.ini";

pub const CheckedCommandSignature = struct {
    config: signature_policy.Signature,
    shape: union(enum) { flags: signature_policy.Flags, applet: applet.Contract },
};

pub const KeyedRules = struct {
    /// The file is judged as a module of the script that is checked, and
    /// whether it is a module at all.
    imported: bool = false,
    module: bool = false,
    collect_without_comprehensions: bool = false,
    /// Whether the check of the script has a finding that doesn't refuse it.
    check_noted: bool = false,
    /// How many it has that do. Needless parentheses don't count.
    check_failures: usize = 0,
    /// Whether `lint.prefer-guard` runs and `lint.boolean-guard` doesn't.
    guard_without_boolean: bool = false,
    item_shorthand: bool = false,
    proc_return: bool = false,
    declare_export_signature: bool = false,
    set_: bool = false,
    text_pattern: bool = false,
    private_effects: bool = false,
    env_string: bool = false,
    tempdir_scope: bool = false,
    line_width: usize = 120,
    test_file: bool = false,
    command_signatures: []const CheckedCommandSignature = &.{},
};
pub const Purpose = enum { scripts, formatting };

pub const Discovery = struct {
    arena: std.mem.Allocator,
    io: std.Io,
    err: *std.Io.Writer,
    cwd: []const u8,
    configs: std.StringHashMapUnmanaged(?ini.Document) = .empty,
    // Selected closed-leaf coverage admits only an unconfigured complete scope.
    unconfigured_only: bool = false,
    signature_configs: std.StringHashMapUnmanaged([]const signature_policy.Signature) = .empty,
    applet_contracts: std.StringHashMapUnmanaged(applet.Contract) = .empty,
    graph: ?zxsh.loader.Graph = null,

    pub fn init(arena: std.mem.Allocator, io: std.Io, err: *std.Io.Writer) !Discovery {
        return .{ .arena = arena, .io = io, .err = err, .cwd = try std.process.currentPathAlloc(io, arena) };
    }

    /// The file that `path` names and what it imports.
    pub fn moduleGraph(self: *Discovery, env: *const std.process.Environ.Map, path: []const u8) !?zxsh.loader.Graph.Node {
        if (self.graph == null) self.graph = .{ .arena = self.arena, .io = self.io, .cwd = self.cwd, .module_path = env.get("XSH_MODULE_PATH") };
        return self.graph.?.node(path);
    }

    fn config(self: *Discovery, directory: []const u8) !?ini.Document {
        if (self.configs.get(directory)) |cached| return cached;
        const path = try std.fs.path.join(self.arena, &.{ directory, config_name });
        if (self.unconfigured_only) {
            // Do not open a discovered config (including a symlink) merely to
            // reject it. The ordinary discovery path remains unchanged.
            if (std.Io.Dir.cwd().statFile(self.io, path, .{ .follow_symlinks = false })) |_| {
                return error.DiscoveryFailed;
            } else |failure| switch (failure) {
                error.FileNotFound => {
                    try self.configs.put(self.arena, directory, null);
                    return null;
                },
                else => return error.DiscoveryFailed,
            }
        }
        const text = std.Io.Dir.cwd().readFileAlloc(self.io, path, self.arena, .limited(1024 * 1024)) catch |failure| switch (failure) {
            error.FileNotFound => {
                try self.configs.put(self.arena, directory, null);
                return null;
            },
            error.OutOfMemory => return error.OutOfMemory,
            else => {
                try self.err.print("xsht: failed to read xsht-config.ini '{s}': {s}\n", .{ self.display(path), @errorName(failure) });
                return error.DiscoveryFailed;
            },
        };
        var failure: ini.Failure = .{};
        const doc = ini.decode(self.arena, text, .{ .failure = &failure }) catch |cause| switch (cause) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Encoding => {
                try self.err.print("xsht: failed to read xsht-config.ini '{s}': stream did not contain valid UTF-8\n", .{self.display(path)});
                return error.DiscoveryFailed;
            },
            else => {
                try self.err.print("xsht: invalid xsht-config.ini '{s}': {s}\n", .{ self.display(path), failure.message });
                return error.DiscoveryFailed;
            },
        };
        const signatures = try self.parseCommandSignatures(doc);
        if (signatures.len != 0) try self.signature_configs.put(self.arena, directory, signatures);
        try self.configs.put(self.arena, directory, doc);
        return doc;
    }

    /// Parse the external-command signature grammar with the existing INI
    /// decoder. Both check and lint must refuse malformed signature tables,
    /// not silently treat them as an absence of configured rules.
    fn parseCommandSignatures(self: *Discovery, doc: ini.Document) ![]const signature_policy.Signature {
        const prefix = "command-signature.";
        var names: std.ArrayList([]const u8) = .empty;
        for (doc.globals.keys()) |name| if (std.mem.startsWith(u8, name, prefix)) try names.append(self.arena, name);
        for (doc.sections.keys()) |name| if (std.mem.startsWith(u8, name, prefix)) try names.append(self.arena, name);
        std.mem.sort([]const u8, names.items, {}, struct {
            fn before(_: void, a: []const u8, b: []const u8) bool {
                return std.mem.lessThan(u8, a, b);
            }
        }.before);
        var signatures: std.ArrayList(signature_policy.Signature) = .empty;
        for (names.items) |section_name| {
            const section = doc.section(section_name) orelse {
                try self.err.print("xsht: xsht-config.ini [{s}] must be a section\n", .{section_name});
                return error.DiscoveryFailed;
            };
            const fields = try self.arena.alloc(signature_policy.Field, section.fields.count());
            for (section.fields.keys(), section.fields.values(), fields) |name, value, *field|
                field.* = .{ .name = name, .value = iniText(value) };
            switch (signature_policy.decode(section_name[prefix.len..], fields)) {
                .signature => |signature| try signatures.append(self.arena, signature),
                .problem => |problem| {
                    switch (problem) {
                        .missing => |key| try self.err.print("xsht: xsht-config.ini [{s}] requires '{s}'\n", .{ section_name, key }),
                        .invalid_complete => try self.err.print("xsht: xsht-config.ini [{s}] 'complete' must be true or false\n", .{section_name}),
                        .unknown_key => |key| try self.err.print("xsht: invalid xsht-config.ini [{s}] key '{s}'\n", .{ section_name, key }),
                        .applet_conflict => try self.err.print("xsht: xsht-config.ini [{s}] 'applet' replaces 'flags' and 'value-flags'\n", .{section_name}),
                    }
                    return error.DiscoveryFailed;
                },
            }
        }
        return signatures.items;
    }

    /// Explicit file checks need the same signature validation as discovery
    /// through a directory. Loading this config is also cached for lint.
    pub fn validateCommandSignatureConfig(self: *Discovery, path: []const u8) !void {
        const absolute = try std.fs.path.resolve(self.arena, &.{ self.cwd, path });
        _ = try self.configForAbsolute(absolute);
    }

    fn commandSignatures(self: *Discovery, env: *const std.process.Environ.Map, path: []const u8, only: []const []const u8) ![]const CheckedCommandSignature {
        const absolute = try std.fs.path.resolve(self.arena, &.{ self.cwd, path });
        const located = (try self.configForAbsolute(absolute)) orelse return &.{};
        const signatures = self.signature_configs.get(located.dir) orelse return &.{};
        var checked: std.ArrayList(CheckedCommandSignature) = .empty;
        for (signatures) |signature| {
            const selected = only.len == 0 or for (only) |rule| {
                if (std.mem.eql(u8, rule, signature.code())) break true;
            } else false;
            if (!selected) continue;
            const shape: @FieldType(CheckedCommandSignature, "shape") = switch (signature.shape) {
                .flags => |flags| .{ .flags = flags },
                .applet => |name| blk: {
                    // Reject the written path before normalization can remove a component.
                    if (std.mem.findScalar(u8, name, 0) != null) {
                        try self.err.print("xsht: [command-signature.{s}] applet: {s}\n", .{ signature.name, applet.nul_path_message });
                        return error.DiscoveryFailed;
                    }
                    const source = try std.fs.path.resolve(self.arena, &.{ located.dir, name });
                    if (self.applet_contracts.get(source)) |contract| break :blk .{ .applet = contract };
                    switch (try applet.load(self.arena, self.io, env, source)) {
                        .contract => |contract| {
                            try self.applet_contracts.put(self.arena, source, contract);
                            break :blk .{ .applet = contract };
                        },
                        .rejected => |reason| try self.err.print("xsht: [command-signature.{s}] applet: {s}\n", .{ signature.name, reason }),
                        .unsupported => |reason| try self.err.print("xsht: [command-signature.{s}] applet: zxsh.unsupported: {s}\n", .{ signature.name, reason }),
                    }
                    return error.DiscoveryFailed;
                },
            };
            try checked.append(self.arena, .{ .config = signature, .shape = shape });
        }
        return checked.items;
    }

    fn display(self: Discovery, path: []const u8) []const u8 {
        return relativeTo(self.cwd, path) orelse path;
    }

    fn excluded(self: *Discovery, root: []const u8, path: []const u8, purpose: Purpose) !bool {
        var dir = std.fs.path.dirname(path) orelse "/";
        while (true) {
            if (try self.config(dir)) |doc| {
                if (relativeTo(dir, path)) |local| {
                    if (matchesExcludes(doc.global("exclude"), local)) return true;
                    if (purpose == .formatting) {
                        if (doc.section("format")) |format| {
                            if (matchesExcludes(format.fields.get("exclude"), local)) return true;
                        }
                    }
                }
                if (relativeTo(root, dir) == null or std.mem.eql(u8, dir, root)) return false;
            }
            if (std.mem.eql(u8, dir, "/")) return false;
            dir = std.fs.path.dirname(dir) orelse "/";
        }
    }

    fn collect(self: *Discovery, directory: []const u8, purpose: Purpose, files: *std.ArrayList([]const u8), scope: ?runner_scratch.Context) !void {
        const absolute = try std.fs.path.resolve(self.arena, &.{ self.cwd, directory });
        const root = rootfs.Root.open(absolute) catch |failure| {
            try self.err.print("xsht: {s}: {s}\n", .{ directory, @errorName(failure) });
            return error.DiscoveryFailed;
        };
        defer root.close();
        const owned_directory: ?walk.OwnedDirectory = if (scope) |context| blk: {
            const relative = context.descendant(absolute) orelse break :blk null;
            if (!context.current(self.arena, self.io)) break :blk null;
            break :blk walk.OwnedDirectory.fromValidatedOwner(root, relative, context.fd) catch null;
        } else null;
        var walker = try walk.Walker.init(self.arena, self.io, root, directory, .{ .emit = .files, .exts = &.{"xsh"}, .owned_directory = owned_directory });
        defer walker.deinit(self.arena, self.io);
        while (walker.next(self.arena, self.io) catch |failure| {
            if (failure == error.OutOfMemory) return error.OutOfMemory;
            const cause = walker.diagnostic.cause orelse failure;
            try self.err.print("xsht: {s}: {s}\n", .{
                try std.fs.path.join(self.arena, &.{ directory, walker.diagnostic.path }),
                switch (cause) {
                    error.FileNotFound => "No such file or directory (os error 2)",
                    error.AccessDenied, error.PermissionDenied => "Permission denied (os error 13)",
                    else => @errorName(cause),
                },
            });
            return error.DiscoveryFailed;
        }) |entry| {
            if (entry.kind != .file) continue;
            const absolute_file = try std.fs.path.join(self.arena, &.{ absolute, entry.path });
            if (try self.excluded(absolute, absolute_file, purpose)) continue;
            try files.append(self.arena, try std.fs.path.join(self.arena, &.{ directory, entry.path }));
        }
    }

    /// Coverage is report scope, not a discovery exclusion. Only the config
    /// at the invocation root supplies these patterns; nested configs still
    /// participate in normal source discovery.
    pub fn coverageExcludes(self: *Discovery) ![]const u8 {
        const doc = (try self.config(self.cwd)) orelse return "";
        const coverage = doc.section("coverage") orelse return "";
        return iniText(coverage.fields.get("exclude")) orelse "";
    }

    pub fn scripts(self: *Discovery, paths: []const []const u8, purpose: Purpose) ![]const []const u8 {
        return self.scriptsWithScope(paths, purpose, null);
    }

    /// Only default coverage walking may use an authenticated invocation's
    /// retained strict-descendant scope. Explicit includes and paths use
    /// normal discovery, even when under that scope.
    pub fn coverageScripts(self: *Discovery, scope: ?runner_scratch.Context) ![]const []const u8 {
        return self.scriptsWithScope(&.{}, .scripts, scope);
    }

    fn scriptsWithScope(self: *Discovery, paths: []const []const u8, purpose: Purpose, scope: ?runner_scratch.Context) ![]const []const u8 {
        var files: std.ArrayList([]const u8) = .empty;
        if (paths.len == 0) {
            try self.collect(".", purpose, &files, scope);
            if (try self.config(self.cwd)) |doc| {
                var includes = std.mem.splitScalar(u8, iniText(doc.global("include")) orelse "", '\n');
                while (includes.next()) |include| {
                    if (include.len == 0) continue;
                    const root = if (std.fs.path.isAbsolutePosix(include)) include else try std.fs.path.join(self.arena, &.{ ".", include });
                    const stat = std.Io.Dir.cwd().statFile(self.io, root, .{}) catch |failure| switch (failure) {
                        error.FileNotFound => {
                            try self.err.print("xsht: configured include '{s}' does not exist\n", .{root});
                            return error.DiscoveryFailed;
                        },
                        else => return failure,
                    };
                    if (stat.kind == .directory) {
                        try self.collect(root, purpose, &files, null);
                    } else if (std.mem.eql(u8, std.fs.path.extension(root), ".xsh")) {
                        try files.append(self.arena, root);
                    }
                }
            }
            return files.items;
        }
        for (paths) |path| {
            const stat = std.Io.Dir.cwd().statFile(self.io, path, .{}) catch null;
            if (stat != null and stat.?.kind == .directory) {
                try self.collect(path, purpose, &files, null);
            } else {
                try files.append(self.arena, path);
            }
        }
        return files.items;
    }

    /// XSH refuses to run or list tests, however they are named, while a
    /// configured root does not exist.
    pub fn checkTestRoots(self: *Discovery) !void {
        const doc = (try self.config(self.cwd)) orelse return;
        const configured = iniText(doc.global("test_roots")) orelse return;
        var roots = std.mem.splitScalar(u8, configured, '\n');
        while (roots.next()) |raw| {
            const root = std.mem.trim(u8, raw, " \t\r");
            if (root.len == 0) continue;
            _ = std.Io.Dir.cwd().statFile(self.io, root, .{}) catch {
                try self.err.print("xsht: `test_roots` entry does not exist: {s}\n", .{root});
                return error.DiscoveryFailed;
            };
        }
    }

    pub fn testFiles(self: *Discovery) ![]const []const u8 {
        const doc = try self.config(self.cwd);
        const configured = if (doc) |found| iniText(found.global("test_roots")) else null;
        var roots = std.mem.splitScalar(u8, configured orelse "tests", '\n');
        var files: std.ArrayList([]const u8) = .empty;
        while (roots.next()) |raw| {
            const root = std.mem.trim(u8, raw, " \t\r");
            if (root.len == 0) continue;
            const stat = std.Io.Dir.cwd().statFile(self.io, root, .{}) catch |failure| switch (failure) {
                error.FileNotFound => continue,
                else => return failure,
            };
            if (stat.kind == .directory) {
                try self.collect(root, .scripts, &files, null);
            } else if (stat.kind == .file and std.mem.eql(u8, std.fs.path.extension(root), ".xsh")) {
                try files.append(self.arena, root);
            }
        }
        var seen: std.StringHashMapUnmanaged(void) = .empty;
        var count: usize = 0;
        for (files.items) |path| {
            if ((try seen.getOrPut(self.arena, path)).found_existing) continue;
            files.items[count] = path;
            count += 1;
        }
        return files.items[0..count];
    }

    fn nearestConfig(self: *Discovery, path: []const u8) !?ini.Document {
        const absolute = try std.fs.path.resolve(self.arena, &.{ self.cwd, path });
        const found = (try self.configForAbsolute(absolute)) orelse return null;
        return found.doc;
    }

    const LocatedConfig = struct { dir: []const u8, doc: ini.Document };

    fn configForAbsolute(self: *Discovery, absolute: []const u8) !?LocatedConfig {
        var dir = std.fs.path.dirname(absolute) orelse "/";
        while (true) {
            if (try self.config(dir)) |doc| return .{ .dir = dir, .doc = doc };
            if (std.mem.eql(u8, dir, "/")) return null;
            dir = std.fs.path.dirname(dir) orelse "/";
        }
    }

    pub fn filterLintFindings(self: *Discovery, source: zxsh.Source, findings: []zxsh.diag.Diagnostic) ![]zxsh.diag.Diagnostic {
        var kept: usize = 0;
        for (findings) |finding| {
            const path = source.pathAt(finding.span.start);
            const absolute = try std.fs.path.resolve(self.arena, &.{ self.cwd, path });
            if (try self.configForAbsolute(absolute)) |found| {
                if (found.doc.section(finding.code)) |rule| {
                    if (relativeTo(found.dir, absolute)) |local| {
                        if (matchesExcludes(rule.fields.get("exclude"), local)) continue;
                    }
                }
                if (std.mem.eql(u8, finding.code, "lint.dead-code") or std.mem.eql(u8, finding.code, "lint.unused-callable") or std.mem.eql(u8, finding.code, "lint.unused-export")) {
                    if (found.doc.section("dead-code")) |rule| {
                        if (relativeTo(found.dir, absolute)) |local| {
                            if (matchesExcludes(rule.fields.get("exclude"), local)) continue;
                        }
                    }
                }
            }
            findings[kept] = finding;
            kept += 1;
        }
        return findings[0..kept];
    }

    pub const ExportOptions = struct { test_file: bool, public_api: bool, enabled: bool };

    pub fn exportOptions(self: *Discovery, path: []const u8) !ExportOptions {
        const absolute = try std.fs.path.resolve(self.arena, &.{ self.cwd, path });
        const located = try self.configForAbsolute(absolute);
        const config_dir = if (located) |found| found.dir else self.cwd;
        const doc: ?ini.Document = if (located) |found| found.doc else null;
        const canonical_file = std.Io.Dir.cwd().realPathFileAlloc(self.io, absolute, self.arena) catch absolute;
        var roots: std.ArrayList([]const u8) = .empty;
        if (doc) |found| {
            if (iniText(found.global("test_roots"))) |configured| {
                var lines = std.mem.splitScalar(u8, configured, '\n');
                while (lines.next()) |raw| {
                    const root = std.mem.trim(u8, raw, " \t\r");
                    if (root.len != 0) try roots.append(self.arena, root);
                }
            }
        }
        if (roots.items.len == 0) try roots.append(self.arena, "tests");
        var test_file = false;
        for (roots.items) |root| {
            const joined = if (std.fs.path.isAbsolutePosix(root)) root else try std.fs.path.join(self.arena, &.{ config_dir, root });
            const absolute_root = try std.fs.path.resolve(self.arena, &.{ self.cwd, joined });
            const canonical_root = std.Io.Dir.cwd().realPathFileAlloc(self.io, absolute_root, self.arena) catch absolute_root;
            if (canonical_file.len == canonical_root.len and std.mem.eql(u8, canonical_file, canonical_root)) {
                test_file = true;
                break;
            }
            if (canonical_file.len > canonical_root.len and std.mem.startsWith(u8, canonical_file, canonical_root) and
                (std.mem.eql(u8, canonical_root, "/") or canonical_file[canonical_root.len] == '/'))
            {
                test_file = true;
                break;
            }
        }
        const relative = relativeTo(config_dir, absolute);
        var public_api = false;
        var enabled = true;
        if (doc) |found| {
            if (relative) |local| {
                if (found.section("dead-code")) |section| {
                    if (matchesExcludes(section.fields.get("public-api"), local)) public_api = true;
                    if (matchesExcludes(section.fields.get("exclude"), local)) enabled = false;
                }
                if (found.section("lint.unused-export")) |section| {
                    if (matchesExcludes(section.fields.get("exclude"), local)) enabled = false;
                }
            } else {
                public_api = false;
            }
        }
        return .{ .test_file = test_file, .public_api = public_api, .enabled = enabled };
    }

    pub fn lineWidth(self: *Discovery, path: []const u8) !usize {
        const doc = (try self.nearestConfig(path)) orelse return 120;
        return self.configLineWidth(doc);
    }

    fn configLineWidth(self: *Discovery, doc: ini.Document) !usize {
        const settings = doc.section("format") orelse return 120;
        const value = iniText(settings.fields.get("line-width")) orelse return 120;
        const width = std.fmt.parseInt(usize, value, 10) catch 0;
        if (width == 0) {
            try self.err.writeAll("xsht: invalid xsht-config.ini format.line-width: expected a positive integer\n");
            return error.DiscoveryFailed;
        }
        return width;
    }

    pub fn annotationClasses(self: *Discovery, path: []const u8) !?[]const u8 {
        const doc = (try self.nearestConfig(path)) orelse return null;
        const settings = doc.section("check") orelse return null;
        return iniText(settings.fields.get("annotate"));
    }

    pub fn lintKeyEnabled(self: *Discovery, path: []const u8, key: []const u8, default_value: bool) !bool {
        const doc = (try self.nearestConfig(path)) orelse return default_value;
        const settings = doc.section("lint") orelse return default_value;
        return switch (settings.fields.get(key) orelse return default_value) {
            .boolean => |enabled| enabled,
            .string => |value| std.mem.eql(u8, value, "true"),
            else => default_value,
        };
    }

    pub fn keyedRules(self: *Discovery, path: []const u8, only: []const []const u8) !KeyedRules {
        const selected = struct {
            fn has(rules: []const []const u8, code: []const u8) bool {
                for (rules) |rule| if (std.mem.eql(u8, rule, code)) return true;
                return false;
            }
        }.has;
        var rules: KeyedRules = .{
            .declare_export_signature = selected(only, "lint.declare-export-signature"),
            .guard_without_boolean = selected(only, "lint.prefer-guard") and !selected(only, "lint.boolean-guard"),
            .collect_without_comprehensions = selected(only, "lint.prefer-collect") and
                !selected(only, "lint.prefer-list-comp") and !selected(only, "lint.prefer-map-comp"),
            .item_shorthand = selected(only, "lint.prefer-item-shorthand") or try self.lintKeyEnabled(path, "prefer-item-shorthand", true),
            .set_ = selected(only, "lint.prefer-set") or try self.lintKeyEnabled(path, "prefer-set", false),
            .text_pattern = selected(only, "lint.prefer-text-pattern") or try self.lintKeyEnabled(path, "prefer-text-pattern", false),
            .private_effects = selected(only, "lint.prefer-inferred-private-effects") or try self.lintKeyEnabled(path, "prefer-inferred-private-effects", true),
            .env_string = selected(only, "lint.prefer-env-string") or try self.lintKeyEnabled(path, "prefer-env-string", true),
            .tempdir_scope = selected(only, "lint.prefer-tempdir-scope") or try self.lintKeyEnabled(path, "prefer-tempdir-scope", true),
        };
        rules.proc_return = !try self.annotateIncludesReturns(path) and
            (selected(only, "lint.prefer-inferred-proc-return") or try self.lintKeyEnabled(path, "prefer-inferred-proc-returns", false));
        rules.line_width = try self.lineWidth(path);
        rules.test_file = (try self.exportOptions(path)).test_file;

        return rules;
    }

    /// Load selected applet contracts only after the spelling repair's
    /// structural configuration preflight. The repair must be able to
    /// make the configured applet itself check cleanly.
    pub fn checkedKeyedRules(self: *Discovery, env: *const std.process.Environ.Map, path: []const u8, only: []const []const u8) !KeyedRules {
        var rules = try self.keyedRules(path, only);
        rules.command_signatures = try self.commandSignatures(env, path, only);
        return rules;
    }

    pub fn annotateIncludesReturns(self: *Discovery, path: []const u8) !bool {
        const doc = (try self.nearestConfig(path)) orelse return false;
        const settings = doc.section("check") orelse return false;
        const classes = iniText(settings.fields.get("annotate")) orelse return false;
        return switch (@import("xsht_annotate.zig").Policy.parse(classes, '\n')) {
            .valid => |policy| policy.returns,
            .unknown => |name| {
                try self.err.print("xsht: invalid xsht-config.ini check.annotate: unknown annotation class '{s}' (expected {s})\n", .{ name, @import("xsht_annotate.zig").expected_classes });
                return error.DiscoveryFailed;
            },
        };
    }

    pub fn inferPureReturns(self: *Discovery, path: []const u8) !bool {
        const doc = (try self.nearestConfig(path)) orelse return false;
        if (doc.section("check")) |settings| {
            if (iniText(settings.fields.get("annotate"))) |classes| {
                switch (@import("xsht_annotate.zig").Policy.parse(classes, '\n')) {
                    .valid => |policy| if (policy.returns) return false,
                    .unknown => |name| {
                        try self.err.print("xsht: invalid xsht-config.ini check.annotate: unknown annotation class '{s}' (expected {s})\n", .{ name, @import("xsht_annotate.zig").expected_classes });
                        return error.DiscoveryFailed;
                    },
                }
            }
        }
        const settings = doc.section("lint") orelse return false;
        return switch (settings.fields.get("prefer-inferred-pure-returns") orelse return false) {
            .boolean => |enabled| enabled,
            .string => |value| std.mem.eql(u8, value, "true"),
            else => false,
        };
    }

    fn validateLintConfig(self: *Discovery, doc: ini.Document) !void {
        _ = try self.configLineWidth(doc);
        for (doc.globals.keys()) |name| {
            if (!std.mem.startsWith(u8, name, "lint.")) continue;
            try self.err.print("xsht: xsht-config.ini [{s}] must be a section\n", .{name});
            return error.DiscoveryFailed;
        }
        for (doc.sections.keys()) |name| {
            if (std.mem.startsWith(u8, name, "lint.") and !xsht_reference.isLintRule(name)) {
                try self.err.print("xsht: xsht-config.ini [{s}] does not name a lint rule\n", .{name});
                return error.DiscoveryFailed;
            }
        }
    }

    pub fn validateCwdLintConfig(self: *Discovery) !void {
        if (try self.config(self.cwd)) |doc| try self.validateLintConfig(doc);
    }

    pub fn validateLintConfigs(self: *Discovery, source: zxsh.Source) !void {
        for (source.files) |file| {
            const doc = (try self.nearestConfig(file.path)) orelse continue;
            try self.validateLintConfig(doc);
        }
    }

    pub fn errorFamilyFiles(self: *Discovery, env: *const std.process.Environ.Map, roots: []const []const u8, only: []const []const u8) ![]const []const u8 {
        if (only.len == 0) return roots;
        for (only) |rule| {
            if (!std.mem.eql(u8, rule, "lint.prefer-implicit-message") and
                !std.mem.eql(u8, rule, "lint.positional-error-arguments") and
                !std.mem.eql(u8, rule, "lint.public-result-error")) return roots;
        }
        return self.withImports(env, roots);
    }

    /// `roots` with every module of the project that they import, before the
    /// scripts that import it.
    pub fn withImports(self: *Discovery, env: *const std.process.Environ.Map, roots: []const []const u8) ![]const []const u8 {
        var files: std.StringArrayHashMapUnmanaged([]const u8) = .empty;
        for (roots) |path| {
            const key = try self.canonical(path);
            if (files.contains(key)) continue;
            var scratch = std.heap.ArenaAllocator.init(self.arena);
            defer scratch.deinit();
            const text = std.Io.Dir.cwd().readFileAlloc(self.io, path, scratch.allocator(), .limited(zxsh.max_source_bytes)) catch |failure| switch (failure) {
                error.OutOfMemory => return error.OutOfMemory,
                else => {
                    try files.put(self.arena, key, path);
                    continue;
                },
            };
            const graph = try zxsh.loader.load(scratch.allocator(), self.io, self.cwd, path, text, env.get("XSH_MODULE_PATH"));
            if (graph == .loaded) for (graph.loaded.order) |id| {
                const file = graph.loaded.files[id];
                if (id == 0 or file.embedded != null or file.library != null or files.contains(file.absolute)) continue;
                try files.put(self.arena, try self.arena.dupe(u8, file.absolute), try self.arena.dupe(u8, file.import_path));
            };
            try files.put(self.arena, key, path);
        }
        return files.values();
    }

    pub fn lintRoots(self: *Discovery, env: *const std.process.Environ.Map, paths: []const []const u8, candidates: []const []const u8) ![]const []const u8 {
        if (candidates.len < 2) return candidates;
        var explicit: std.StringHashMapUnmanaged(void) = .empty;
        for (paths) |path| {
            const stat = std.Io.Dir.cwd().statFile(self.io, path, .{}) catch null;
            if (stat != null and stat.?.kind == .directory) continue;
            try explicit.put(self.arena, try self.canonical(path), {});
        }
        if (explicit.count() == candidates.len) return candidates;
        var indices: std.StringHashMapUnmanaged(usize) = .empty;
        const keys = try self.arena.alloc([]const u8, candidates.len);
        for (candidates, keys, 0..) |path, *key, index| {
            key.* = try self.canonical(path);
            try indices.put(self.arena, key.*, index);
        }
        const edges = try self.arena.alloc(std.ArrayList(usize), candidates.len);
        @memset(edges, .empty);
        const incoming = try self.arena.alloc(bool, candidates.len);
        @memset(incoming, false);
        for (candidates, edges) |path, *reached| {
            const node = try self.moduleGraph(env, path) orelse continue;
            for ((try node.closure(self.arena))[1..]) |imported| {
                const index = indices.get(imported.file().absolute) orelse continue;
                try reached.append(self.arena, index);
                incoming[index] = true;
            }
        }
        const reverse = try self.arena.alloc(std.ArrayList(usize), candidates.len);
        @memset(reverse, .empty);
        for (edges, 0..) |imports, index| {
            for (imports.items) |imported| try reverse[imported].append(self.arena, index);
        }

        const selected = try self.arena.alloc(bool, candidates.len);
        const covered = try self.arena.alloc(bool, candidates.len);
        @memset(covered, false);
        var pending: std.ArrayList(usize) = .empty;
        for (keys, incoming, selected, 0..) |key, inbound, *root, index| {
            root.* = !inbound or explicit.contains(key);
            if (!root.*) continue;
            try pending.append(self.arena, index);
            while (pending.pop()) |member| {
                if (covered[member]) continue;
                covered[member] = true;
                for (edges[member].items) |imported| {
                    if (!covered[imported]) try pending.append(self.arena, imported);
                }
            }
        }

        var order: std.ArrayList(usize) = .empty;
        const expanded = try self.arena.alloc(bool, candidates.len);
        @memset(expanded, false);
        const Frame = struct { node: usize, edge: usize };
        var stack: std.ArrayList(Frame) = .empty;
        for (0..candidates.len) |start| {
            if (expanded[start]) continue;
            expanded[start] = true;
            try stack.append(self.arena, .{ .node = start, .edge = 0 });
            while (stack.items.len != 0) {
                const top = &stack.items[stack.items.len - 1];
                if (top.edge < edges[top.node].items.len) {
                    const next = edges[top.node].items[top.edge];
                    top.edge += 1;
                    if (!expanded[next]) {
                        expanded[next] = true;
                        try stack.append(self.arena, .{ .node = next, .edge = 0 });
                    }
                } else {
                    try order.append(self.arena, top.node);
                    _ = stack.pop();
                }
            }
        }

        const unlabeled = std.math.maxInt(usize);
        const labels = try self.arena.alloc(usize, candidates.len);
        @memset(labels, unlabeled);
        var label_count: usize = 0;
        var at_order = order.items.len;
        pending.clearRetainingCapacity();
        while (at_order != 0) {
            at_order -= 1;
            const start = order.items[at_order];
            if (labels[start] != unlabeled) continue;
            labels[start] = label_count;
            try pending.append(self.arena, start);
            while (pending.pop()) |member| {
                for (reverse[member].items) |parent| {
                    if (labels[parent] != unlabeled) continue;
                    labels[parent] = label_count;
                    try pending.append(self.arena, parent);
                }
            }
            label_count += 1;
        }

        const representatives = try self.arena.alloc(usize, label_count);
        @memset(representatives, unlabeled);
        const label_covered = try self.arena.alloc(bool, label_count);
        @memset(label_covered, false);
        for (0..candidates.len) |index| {
            const label = labels[index];
            if (representatives[label] == unlabeled or std.mem.lessThan(u8, keys[index], keys[representatives[label]])) representatives[label] = index;
            if (covered[index]) label_covered[label] = true;
        }
        const blocked = try self.arena.alloc(bool, label_count);
        @memset(blocked, false);
        for (edges, 0..) |imports, index| {
            for (imports.items) |imported| {
                const source = labels[index];
                const target = labels[imported];
                if (source != target and !label_covered[source]) blocked[target] = true;
            }
        }
        for (0..label_count) |label| {
            if (!label_covered[label] and !blocked[label]) selected[representatives[label]] = true;
        }
        var roots: std.ArrayList([]const u8) = .empty;
        for (candidates, selected) |path, root| if (root) try roots.append(self.arena, path);
        return roots.items;
    }

    fn canonical(self: Discovery, path: []const u8) ![]const u8 {
        return std.Io.Dir.cwd().realPathFileAlloc(self.io, path, self.arena) catch |failure| switch (failure) {
            error.OutOfMemory => return error.OutOfMemory,
            else => std.fs.path.resolve(self.arena, &.{ self.cwd, path }),
        };
    }
};

fn relativeTo(directory: []const u8, path: []const u8) ?[]const u8 {
    if (std.mem.eql(u8, directory, path)) return ".";
    if (std.mem.eql(u8, directory, "/")) return if (path[0] == '/') path[1..] else null;
    if (path.len <= directory.len or path[directory.len] != '/' or !std.mem.startsWith(u8, path, directory)) return null;
    return path[directory.len + 1 ..];
}

fn iniText(value: ?ini.Value) ?[]const u8 {
    return switch (value orelse return null) {
        .string => |text| text,
        else => null,
    };
}

fn matchesExcludes(value: ?ini.Value, path: []const u8) bool {
    return matchesExclusionPatterns(iniText(value) orelse return false, path);
}

pub fn matchesExclusionPatterns(patterns: []const u8, path: []const u8) bool {
    if (patterns.len == 0) return false;
    var matches = std.mem.splitScalar(u8, patterns, '\n');
    while (matches.next()) |pattern| {
        if (matchPath(pattern, path)) return true;
    }
    return false;
}

fn matchPath(pattern: []const u8, path: []const u8) bool {
    var pat = std.mem.splitScalar(u8, pattern, '/');
    var components = std.mem.splitScalar(u8, path, '/');
    var retry_pattern: ?@TypeOf(pat) = null;
    var retry_path = components;
    while (true) {
        const part = pat.next();
        if (part != null and std.mem.eql(u8, part.?, "**")) {
            if (pat.peek() == null) return true;
            retry_pattern = pat;
            retry_path = components;
            continue;
        }
        const component = components.next();
        if (part == null and component == null) return true;
        if (part != null and component != null and matchSegment(part.?, component.?)) continue;
        pat = retry_pattern orelse return false;
        _ = retry_path.next() orelse return false;
        components = retry_path;
    }
}

fn matchSegment(pattern: []const u8, segment: []const u8) bool {
    var p: usize = 0;
    var s: usize = 0;
    var star: ?usize = null;
    var retry: usize = 0;
    while (s < segment.len) {
        if (p < pattern.len) {
            if (pattern[p] == '*') {
                p += 1;
                star = p;
                retry = s;
                continue;
            }
            if (pattern[p] == segment[s]) {
                p += 1;
                s += 1;
                continue;
            }
        }
        p = star orelse return false;
        retry += 1;
        s = retry;
    }
    while (p < pattern.len and pattern[p] == '*') : (p += 1) {}
    return p == pattern.len;
}

test "owned scope skips only default coverage descent and never explicit sources" {
    if (comptime !runner_scratch.available) return error.SkipZigTest;
    const testing = std.testing;
    var memory: std.heap.ArenaAllocator = .init(testing.allocator);
    defer memory.deinit();
    const allocator = memory.allocator();
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const io = testing.io;
    const cwd = try tmp.dir.realPathFileAlloc(io, ".", allocator);
    const root = try rootfs.Root.open(cwd);
    defer root.close();
    const private = try walk.PrivateScope.create(allocator, io, root);
    defer private.close(allocator);
    const path = try std.fs.path.join(allocator, &.{ cwd, private.name });
    const context = try runner_scratch.Context.fromOwned(allocator, io, path, private.held, private.identity.device, private.identity.inode);
    const inner = try std.fs.path.join(allocator, &.{ path, "inner.xsh" });
    const lookalike = "xsh-run-00000000000000000000000000000000";
    try tmp.dir.createDir(io, lookalike, .fromMode(0o700));
    try tmp.dir.writeFile(io, .{ .sub_path = "ordinary.xsh", .data = "print 1\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = lookalike ++ "/unobserved.xsh", .data = "print 2\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = lookalike ++ "/xsht-config.ini", .data = "[coverage]\nexclude = unobserved.xsh\n" });
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = inner, .data = "print 3\n" });

    var err: std.Io.Writer.Allocating = .init(testing.allocator);
    defer err.deinit();
    var discovery: Discovery = .{ .arena = allocator, .io = io, .err = &err.writer, .cwd = cwd };
    const defaults = try discovery.coverageScripts(context);
    try testing.expectEqual(@as(usize, 2), defaults.len);
    try testing.expectEqualStrings("", try discovery.coverageExcludes());
    for (defaults) |file| try testing.expect(std.mem.endsWith(u8, file, "ordinary.xsh") or std.mem.endsWith(u8, file, "unobserved.xsh"));
    // Other commands and an explicit nested root retain the whole inventory.
    const ordinary = try discovery.scripts(&.{}, .scripts);
    try testing.expectEqual(@as(usize, 3), ordinary.len);
    var nested: Discovery = .{ .arena = allocator, .io = io, .err = &err.writer, .cwd = path };
    const nested_files = try nested.coverageScripts(context);
    try testing.expectEqual(@as(usize, 1), nested_files.len);
    try testing.expect(std.mem.endsWith(u8, nested_files[0], "inner.xsh"));

    // Root config remains authoritative even for a file inside the scope.
    const include = try std.fmt.allocPrint(allocator, "include = {s}\n[coverage]\nexclude = ordinary.xsh\n", .{inner});
    try tmp.dir.writeFile(io, .{ .sub_path = "xsht-config.ini", .data = include });
    var explicit: Discovery = .{ .arena = allocator, .io = io, .err = &err.writer, .cwd = cwd };
    const with_include = try explicit.coverageScripts(context);
    try testing.expectEqual(@as(usize, 3), with_include.len);
    try testing.expectEqualStrings("ordinary.xsh", try explicit.coverageExcludes());
    try testing.expect(for (with_include) |file| {
        if (std.mem.eql(u8, file, inner)) break true;
    } else false);
    const missing = try std.fmt.allocPrint(allocator, "include = {s}/missing.xsh\n", .{path});
    try tmp.dir.writeFile(io, .{ .sub_path = "xsht-config.ini", .data = missing });
    var invalid: Discovery = .{ .arena = allocator, .io = io, .err = &err.writer, .cwd = cwd };
    try testing.expectError(error.DiscoveryFailed, invalid.coverageScripts(context));
}
