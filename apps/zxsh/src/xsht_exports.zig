const std = @import("std");
const ast = @import("ast.zig");
const diag = @import("diag.zig");
const lexer = @import("lexer.zig");
const parser = @import("parser.zig");
const zxsh = @import("zxsh.zig");
const Span = @import("source.zig").Span;
const Discovery = @import("xsht_discovery.zig").Discovery;

pub const Finding = struct {
    /// The absolute path of the file it is in.
    module: []const u8,
    source: zxsh.Source,
    diagnostic: diag.Diagnostic,
};

const ImportTarget = union(enum) {
    resolved: u32,
    unresolved,
};

const Module = struct {
    key: []const u8,
    path: []const u8,
    text: []const u8,
    source: zxsh.Source,
    program: ast.Program,
    aliases: std.StringHashMapUnmanaged(ImportTarget) = .empty,
    imports_ready: bool = false,
    test_file: bool,
    public_api: bool,
    enabled: bool,
};

const Declaration = struct {
    module: u32,
    name: []const u8,
    span: Span,
    members: []const []const u8,
    entry: bool,
    own_uses: usize = 0,
};

const RefStats = struct {
    production: usize = 0,
    test_uses: usize = 0,
};

const ModuleDecls = struct {
    by_name: std.StringHashMapUnmanaged(u32) = .empty,
    member_owner: std.StringHashMapUnmanaged(u32) = .empty,
    own_decls: std.StringHashMapUnmanaged(std.ArrayListUnmanaged(u32)) = .empty,
};

const Contract = struct {
    required: []const []const u8,
    names: []const []const u8,
};

const Context = struct {
    arena: std.mem.Allocator,
    modules: []const Module,
    declarations: *std.ArrayList(Declaration),
    decl_maps: []ModuleDecls,
    stats: []RefStats,
    unresolved_names: *std.StringHashMapUnmanaged(void),
    dynamically_loaded: *std.StringHashMapUnmanaged(void),
    module_index: u32,

    fn recordOwn(self: *Context, name: []const u8, offset: u32) error{OutOfMemory}!void {
        const list = self.decl_maps[self.module_index].own_decls.get(name) orelse return;
        for (list.items) |decl_index| {
            const decl = &self.declarations.items[decl_index];
            if (offset < decl.span.start or offset >= decl.span.end) decl.own_uses += 1;
        }
    }

    fn recordMember(self: *Context, alias: []const u8, member: []const u8) error{OutOfMemory}!void {
        const target = self.modules[self.module_index].aliases.get(alias) orelse return;
        switch (target) {
            .unresolved => try self.unresolved_names.put(self.arena, member, {}),
            .resolved => |target_index| {
                if (target_index == self.module_index) return;
                const maps = &self.decl_maps[target_index];
                const decl_index = maps.by_name.get(member) orelse maps.member_owner.get(member) orelse return;
                if (self.modules[self.module_index].test_file) {
                    self.stats[decl_index].test_uses += 1;
                } else {
                    self.stats[decl_index].production += 1;
                }
            },
        }
    }
};

pub fn collectUnusedExports(
    arena: std.mem.Allocator,
    env: *const std.process.Environ.Map,
    discovery: *Discovery,
    files: []const []const u8,
    include_reduced_use: bool,
) ![]Finding {
    var modules: std.ArrayList(Module) = .empty;
    var module_index: std.StringHashMapUnmanaged(u32) = .empty;
    for (files) |path| {
        const node = try discovery.moduleGraph(env, path) orelse continue;
        if (!std.unicode.utf8ValidateSlice(node.file().text)) continue;
        const nodes = try node.closure(arena);
        for (nodes) |found| {
            const file = found.file();
            if (module_index.contains(file.absolute) or !std.unicode.utf8ValidateSlice(file.text)) continue;
            const source = try zxsh.Source.init(arena, file.display, file.text);
            var diagnostics: diag.List = .{ .arena = arena };
            const program = try parser.parse(arena, source, &diagnostics);
            const options = try discovery.exportOptions(file.display);
            const index: u32 = @intCast(modules.items.len);
            try module_index.put(arena, file.absolute, index);
            try modules.append(arena, .{
                .key = file.absolute,
                .path = file.display,
                .text = file.text,
                .source = source,
                .program = program,
                .test_file = options.test_file,
                .public_api = options.public_api,
                .enabled = options.enabled,
            });
        }
        for (nodes) |found| {
            const file = found.file();
            const current = module_index.get(file.absolute) orelse continue;
            const module = &modules.items[current];
            if (module.imports_ready) continue;
            module.imports_ready = true;
            var use_index: usize = 0;
            for (module.program.stmts) |stmt| {
                if (stmt.kind != .use) continue;
                if (use_index >= file.imports.len) break;
                const target = file.imports[use_index];
                use_index += 1;
                const alias = stmt.kind.use.alias;
                switch (target) {
                    .module => |imported| {
                        const target_index = module_index.get(node.project.files.items[imported].absolute) orelse continue;
                        try module.aliases.put(arena, alias, .{ .resolved = target_index });
                    },
                    .standard => {},
                    .missing, .read_error, .cycle => try module.aliases.put(arena, alias, .unresolved),
                }
            }
        }
    }

    const module_count = modules.items.len;
    const decl_maps = try arena.alloc(ModuleDecls, module_count);
    for (decl_maps) |*maps| maps.* = .{};
    const module_exports = try arena.alloc(std.StringHashMapUnmanaged(void), module_count);
    for (module_exports) |*exports| exports.* = .empty;
    var declarations: std.ArrayList(Declaration) = .empty;
    var contracts: std.ArrayList(Contract) = .empty;
    for (modules.items, 0..) |module, module_position| {
        for (module.program.stmts) |stmt| {
            if (stmt.kind == .type_decl) {
                if (stmt.kind.type_decl.value.module_contract) |contract| {
                    try collectContract(arena, &contracts, contract);
                }
            }
            var exported = false;
            var name: ?[]const u8 = null;
            var members: []const []const u8 = &.{};
            var entry = false;
            switch (stmt.kind) {
                .type_decl => |decl| {
                    exported = decl.exported;
                    if (exported) {
                        name = decl.name;
                        if (decl.value.variants) |variants| {
                            members = variants;
                        } else if (decl.value.error_variants.len != 0) {
                            const variants = try arena.alloc([]const u8, decl.value.error_variants.len);
                            for (decl.value.error_variants, variants) |variant, *slot| slot.* = variant.name;
                            members = variants;
                        }
                    }
                },
                .func => |func| {
                    exported = func.exported;
                    if (exported) {
                        name = func.name;
                        entry = func.kind == .proc and std.mem.eql(u8, func.name, "main");
                    }
                },
                .let => |binding| {
                    exported = binding.exported;
                    if (exported) name = binding.name;
                },
                else => {},
            }
            if (!exported) continue;
            const declared = name orelse continue;
            if (declared.len == 0 or declared[0] == '_') continue;
            const decl_index: u32 = @intCast(declarations.items.len);
            try declarations.append(arena, .{
                .module = @intCast(module_position),
                .name = declared,
                .span = stmt.span,
                .members = members,
                .entry = entry,
            });
            try module_exports[module_position].put(arena, declared, {});
            try decl_maps[module_position].by_name.put(arena, declared, decl_index);
            try appendOwnDecl(arena, &decl_maps[module_position], declared, decl_index);
            for (members) |member| {
                try appendOwnDecl(arena, &decl_maps[module_position], member, decl_index);
                if (member.len == 0 or member[0] == '_') continue;
                try decl_maps[module_position].member_owner.put(arena, member, decl_index);
            }
        }
    }

    const contract_exempt = try arena.alloc(std.StringHashMapUnmanaged(void), module_count);
    for (contract_exempt) |*exempt| exempt.* = .empty;
    for (contracts.items) |contract| {
        if (contract.required.len == 0) continue;
        for (module_exports, 0..) |exports, module_position| {
            var satisfies = true;
            for (contract.required) |required| {
                if (!exports.contains(required)) {
                    satisfies = false;
                    break;
                }
            }
            if (!satisfies) continue;
            for (contract.names) |name| try contract_exempt[module_position].put(arena, name, {});
        }
    }

    const stats = try arena.alloc(RefStats, declarations.items.len);
    @memset(stats, .{});
    var unresolved_names: std.StringHashMapUnmanaged(void) = .empty;
    var dynamically_loaded: std.StringHashMapUnmanaged(void) = .empty;
    for (modules.items, 0..) |module, module_position| {
        var context: Context = .{
            .arena = arena,
            .modules = modules.items,
            .declarations = &declarations,
            .decl_maps = decl_maps,
            .stats = stats,
            .unresolved_names = &unresolved_names,
            .dynamically_loaded = &dynamically_loaded,
            .module_index = @intCast(module_position),
        };
        try scanTokens(&context, module);
        try walkAny(&context, module.program.stmts, 0);
    }

    var findings: std.ArrayList(Finding) = .empty;
    for (declarations.items, 0..) |decl, decl_index| {
        const module = modules.items[decl.module];
        if (!module.enabled or module.public_api) continue;
        if (dynamically_loaded.contains(std.fs.path.basename(module.path))) continue;
        if (decl.entry) continue;
        if (contract_exempt[decl.module].contains(decl.name)) continue;
        if (unresolved_names.contains(decl.name)) continue;
        const reference = stats[decl_index];
        if (reference.production > 0) continue;
        var diagnostic: diag.Diagnostic = .{
            .severity = .warn,
            .code = "lint.unused-export",
            .message = undefined,
            .label = undefined,
            .span = decl.span,
            .primary_marker = '-',
        };
        if (reference.test_uses > 0) {
            if (!include_reduced_use) continue;
            diagnostic.severity = .note;
            diagnostic.message = try std.fmt.allocPrint(arena, "export `{s}` is used only by tests", .{decl.name});
            diagnostic.label = "only test modules reference this export";
        } else if (decl.own_uses > 0) {
            if (!include_reduced_use) continue;
            diagnostic.severity = .note;
            diagnostic.message = try std.fmt.allocPrint(arena, "export `{s}` is used only inside its module", .{decl.name});
            diagnostic.label = "no other module references this export";
        } else {
            diagnostic.message = try std.fmt.allocPrint(arena, "unused export `{s}`", .{decl.name});
            diagnostic.label = "no module references this export";
        }
        try findings.append(arena, .{ .module = module.key, .source = module.source, .diagnostic = diagnostic });
    }
    return findings.items;
}

fn appendOwnDecl(arena: std.mem.Allocator, maps: *ModuleDecls, name: []const u8, decl_index: u32) error{OutOfMemory}!void {
    var list = try maps.own_decls.getOrPut(arena, name);
    if (!list.found_existing) list.value_ptr.* = .empty;
    try list.value_ptr.append(arena, decl_index);
}

fn collectContract(arena: std.mem.Allocator, contracts: *std.ArrayList(Contract), contract: ast.ModuleContract) error{OutOfMemory}!void {
    var required: std.ArrayList([]const u8) = .empty;
    var names: std.ArrayList([]const u8) = .empty;
    for (contract.methods) |method| {
        try names.append(arena, method.name);
        try required.append(arena, method.name);
    }
    for (contract.values) |value| {
        try names.append(arena, value.name);
        if (!value.optional) try required.append(arena, value.name);
    }
    try contracts.append(arena, .{
        .required = try required.toOwnedSlice(arena),
        .names = try names.toOwnedSlice(arena),
    });
}

fn scanTokens(context: *Context, module: Module) error{OutOfMemory}!void {
    var use_spans: std.ArrayList(Span) = .empty;
    for (module.program.stmts) |stmt| {
        if (stmt.kind == .use) try use_spans.append(context.arena, stmt.span);
    }
    var tokens: std.ArrayList(lexer.Token) = .empty;
    var scan = lexer.Lexer.init(module.text, 0, @intCast(module.text.len));
    while (true) {
        const token = scan.next();
        if (token.tag == .eof) break;
        try tokens.append(context.arena, token);
    }
    var hyphenated: u32 = 0;
    for (tokens.items, 0..) |token, position| {
        const start = token.span.start;
        if (token.tag != .ident or start < hyphenated) continue;
        // A word with a hyphen, as `check-ignore`, is one name.
        var end = token.span.end;
        while (end < module.text.len and (module.text[end] == '-' or module.text[end] == '_' or std.ascii.isAlphanumeric(module.text[end]))) end += 1;
        if (end != token.span.end) {
            hyphenated = end;
            continue;
        }
        var in_use = false;
        for (use_spans.items) |span| {
            if (start >= span.start and start < span.end) {
                in_use = true;
                break;
            }
        }
        if (in_use) continue;
        const name = module.text[token.span.start..token.span.end];
        const previous = if (position > 0) tokens.items[position - 1] else null;
        const next = if (position + 1 < tokens.items.len) tokens.items[position + 1] else null;
        const qualified_member = previous != null and previous.?.tag == .dot;
        if (!qualified_member and (next == null or next.?.tag != .colon)) {
            try context.recordOwn(name, start);
        }
        if (next == null or next.?.tag != .dot) continue;
        if (position + 2 >= tokens.items.len) continue;
        const member_token = tokens.items[position + 2];
        if (member_token.tag != .ident) continue;
        const member = module.text[member_token.span.start..member_token.span.end];
        try context.recordMember(name, member);
    }
}

fn walkAny(context: *Context, value: anytype, depth: u32) error{OutOfMemory}!void {
    std.debug.assert(depth <= 4096);
    const T = @TypeOf(value);
    switch (@typeInfo(T)) {
        .pointer => |pointer| switch (pointer.size) {
            .one => {
                if (T == *ast.Expr or T == *const ast.Expr) {
                    try visitExpr(context, value, depth + 1);
                } else {
                    try walkAny(context, value.*, depth + 1);
                }
            },
            .slice => if (pointer.child != u8) for (value) |item| try walkAny(context, item, depth + 1),
            else => {},
        },
        .optional => if (value) |child| try walkAny(context, child, depth + 1),
        .@"struct" => |structure| inline for (structure.field_names) |field| try walkAny(context, @field(value, field), depth + 1),
        .@"union" => |info| if (info.tag_type != null) switch (value) {
            inline else => |child| try walkAny(context, child, depth + 1),
        },
        else => {},
    }
}

fn visitExpr(context: *Context, expr: *const ast.Expr, depth: u32) error{OutOfMemory}!void {
    std.debug.assert(depth <= 4096);
    switch (expr.kind) {
        .name => |name| try context.recordOwn(name, expr.span.start),
        .field => |field| {
            if (field.target.kind == .name) {
                try context.recordMember(field.target.kind.name, field.name);
            } else {
                try visitExpr(context, field.target, depth + 1);
            }
        },
        .method => |method| {
            if (method.receiver.kind == .name) {
                if (std.mem.eql(u8, method.receiver.kind.name, "module") and std.mem.eql(u8, method.name, "load")) {
                    if (method.args.len != 0 and method.args[0].kind == .path) {
                        const filename = std.fs.path.basename(method.args[0].kind.path);
                        if (filename.len != 0) try context.dynamically_loaded.put(context.arena, filename, {});
                    }
                }
                try context.recordMember(method.receiver.kind.name, method.name);
            } else {
                try visitExpr(context, method.receiver, depth + 1);
            }
            for (method.args) |arg| try visitExpr(context, arg, depth + 1);
            for (method.named) |arg| try visitExpr(context, arg.value, depth + 1);
            if (method.conversion_target) |target| try visitTypeExpr(context, target, depth + 1);
        },
        .call => |call| {
            try context.recordOwn(call.callee, call.callee_span.start);
            for (call.args) |arg| try visitExpr(context, arg, depth + 1);
            for (call.named) |arg| try visitExpr(context, arg.value, depth + 1);
        },
        // Rust reads a key as a name too.
        .record => |fields| for (fields) |field| {
            if (field.path_tail.len == 0) try context.recordOwn(field.name, field.name_span.start);
            try visitExpr(context, field.value, depth + 1);
        },
        .fstring, .fpath => |parts| {
            for (parts) |part| switch (part) {
                .expr => |child| try visitExpr(context, child, depth + 1),
                .dollar_name => |dollar| try context.recordOwn(dollar.name, dollar.span.start),
                else => {},
            };
        },
        else => try walkAny(context, expr.kind, depth + 1),
    }
}

fn visitTypeExpr(context: *Context, ty: *const ast.TypeExpr, depth: u32) error{OutOfMemory}!void {
    std.debug.assert(depth <= 4096);
    if (ty.module) |alias| try context.recordMember(alias, ty.name);
    for (ty.args) |arg| try visitTypeExpr(context, arg, depth + 1);
}
