//! Core linter that parses Zig source and runs lint rules.

const std = @import("std");
const Io = std.Io;
const testing = std.testing;
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const print = std.debug.print;
const stdx = @import("stdx");
const Ast = std.zig.Ast;
const rules = @import("rules.zig");
const TypeResolver = @import("TypeResolver.zig");
const doc_comments = @import("doc_comments.zig");
const Config = @import("Config.zig");
const ModuleGraph = @import("ModuleGraph.zig");

const Linter = @This();

allocator: Allocator,
source: [:0]const u8,
path: []const u8,
tree: Ast,
diagnostics: std.ArrayList(Diagnostic),
seen_imports: std.StringHashMapUnmanaged(Ast.TokenIndex),
type_resolver: ?*TypeResolver,
module_path: ?[]const u8,
config: *const Config,
allocated_contexts: std.ArrayList([]const u8),
/// Backing storage for `Diagnostic.fixes` slices, freed at deinit.
allocated_fixes: std.ArrayList([]Fix),
/// `ziglint-ignore-start` / `ziglint-ignore-end` regions, built once per lint.
ignore_ranges: std.ArrayList(IgnoreRange),
/// Single-line `ziglint-ignore:` directives, built once per lint.
line_ignores: std.ArrayList(LineIgnore),
public_types: std.StringHashMapUnmanaged(void),
imported_types: std.StringHashMapUnmanaged(void),
import_bindings: std.StringHashMapUnmanaged(ImportInfo),
container_decls: std.ArrayList(ContainerDecl),
used_identifiers: std.StringHashMapUnmanaged(void),
parent_map: []Ast.Node.OptionalIndex,

const default_config: Config = .{};

const ImportInfo = struct {
    name_token: Ast.TokenIndex,
    /// Declaration node, so Z013 can delete the whole binding.
    node: Ast.Node.Index,
    is_pub: bool,
    is_discard: bool,
};

const ContainerDecl = struct {
    node: Ast.Node.Index,
    name_token: Ast.TokenIndex,
    is_import: bool,
};

/// Rule codes are used as bit positions in ignore masks.
const max_rule_mask_bits = 64;

/// Every rule's bit, for `ziglint-ignore: all`.
const all_rules_mask: u64 = blk: {
    var mask: u64 = 0;
    const info = @typeInfo(rules.Rule).@"enum";
    for (info.field_values) |value| {
        if (value >= max_rule_mask_bits) {
            @compileError("rule code does not fit in an ignore mask");
        }
        mask |= @as(u64, 1) << @intCast(value);
    }
    break :blk mask;
};

fn ruleMask(rule: rules.Rule) u64 {
    return @as(u64, 1) << @intCast(@backingInt(rule));
}

/// One `ziglint-ignore-start` ... `ziglint-ignore-end` region. `end` is
/// exclusive; a block with no end marker runs to the end of the file.
const IgnoreRange = struct {
    start: u32,
    end: u32,
    mask: u64,
};

/// A single-line `ziglint-ignore:` directive and the rules it names.
const LineIgnore = struct {
    line: u32,
    mask: u64,
};

const IgnoreKind = enum { line, start, end };

const IgnoreDirective = struct {
    kind: IgnoreKind,
    mask: u64,
};

/// A source edit that resolves a diagnostic. `start` and `end` are byte
/// offsets into the linter's source, and `start == end` is a pure insertion.
/// Replacement text is a static literal or owned by the linter, so it stays
/// valid until `deinit`.
pub const Fix = struct {
    start: u32,
    end: u32,
    replacement: []const u8,
};

// ast-grep-ignore: public-struct-field-default -- the reporter's record; omitted parts are empty
pub const Diagnostic = struct {
    path: []const u8,
    line: u32,
    column: u32,
    rule: rules.Rule,
    context: []const u8 = "",
    /// Edits that resolve this diagnostic, applied as a group. Empty when the
    /// rule has no mechanical fix. Ignored by the reporter; only `--fix` uses it.
    fixes: []const Fix = &.{},

    // ANSI escape codes
    const dim = "\x1b[2m";
    const cyan = "\x1b[36m";
    const yellow = "\x1b[33m";
    const reset = "\x1b[0m";

    fn precedes(_: void, lhs: Diagnostic, rhs: Diagnostic) bool {
        if (lhs.line != rhs.line) return lhs.line < rhs.line;
        return lhs.column < rhs.column;
    }

    pub fn write(self: Diagnostic, writer: *Io.Writer, use_color: bool, display_path: []const u8) !void {
        if (use_color) {
            try writer.print("{s}{s}{s}{s}:{s} {s}{s}{s}:{s}{s}{}{s}{s}:{s} ", .{
                yellow,
                self.rule.code(),
                reset,
                dim,
                reset,
                dim,
                display_path,
                reset,
                dim,
                cyan,
                self.line,
                reset,
                dim,
                reset,
            });
        } else {
            try writer.print("{s}: {s}:{}: ", .{
                self.rule.code(),
                display_path,
                self.line,
            });
        }
        try self.rule.writeMessage(writer, self.context, use_color);
        try writer.writeByte('\n');
    }
};

pub fn init(allocator: Allocator, source: [:0]const u8, path: []const u8, config: ?*const Config) Linter {
    return initLinter(allocator, source, path, null, null, config);
}

pub fn initWithSemantics(
    allocator: Allocator,
    source: [:0]const u8,
    path: []const u8,
    type_resolver: *TypeResolver,
    module_path: []const u8,
    config: ?*const Config,
) Linter {
    return initLinter(allocator, source, path, type_resolver, module_path, config);
}

/// Every field is written here and none carry a default, so a new field is a
/// decision at the constructor instead of a value that appears from nowhere
/// (house rule: a public struct names its constructor and requires its fields).
fn initLinter(
    allocator: Allocator,
    source: [:0]const u8,
    path: []const u8,
    type_resolver: ?*TypeResolver,
    module_path: ?[]const u8,
    config: ?*const Config,
) Linter {
    return .{
        .allocator = allocator,
        .source = source,
        .path = path,
        .tree = Ast.parse(allocator, source, .{}) catch unreachable,
        .diagnostics = .empty,
        .seen_imports = .empty,
        .type_resolver = type_resolver,
        .module_path = module_path,
        .config = config orelse &default_config,
        .allocated_contexts = .empty,
        .allocated_fixes = .empty,
        .ignore_ranges = .empty,
        .line_ignores = .empty,
        .public_types = .empty,
        .imported_types = .empty,
        .import_bindings = .empty,
        .container_decls = .empty,
        .used_identifiers = .empty,
        .parent_map = &.{},
    };
}

pub fn deinit(self: *Linter) void {
    for (self.allocated_contexts.items) |ctx| {
        self.allocator.free(ctx);
    }
    self.allocated_contexts.deinit(self.allocator);
    for (self.allocated_fixes.items) |fixes| self.allocator.free(fixes);
    self.allocated_fixes.deinit(self.allocator);
    self.ignore_ranges.deinit(self.allocator);
    self.line_ignores.deinit(self.allocator);
    self.tree.deinit(self.allocator);
    self.diagnostics.deinit(self.allocator);
    self.seen_imports.deinit(self.allocator);
    self.public_types.deinit(self.allocator);
    self.imported_types.deinit(self.allocator);
    self.import_bindings.deinit(self.allocator);
    self.container_decls.deinit(self.allocator);
    self.used_identifiers.deinit(self.allocator);
    if (self.parent_map.len > 0) {
        self.allocator.free(self.parent_map);
    }
    self.* = undefined;
}

pub fn lint(self: *Linter) void {
    self.buildIgnores();
    self.checkParseErrors();
    if (self.tree.errors.len > 0) return;

    self.buildParentMap();
    self.collectAllIdentifiers();
    self.buildPublicTypesMap();

    self.checkFileAsStruct();
    for (1..self.tree.nodes.len) |i| self.checkNode(@fromBackingInt(@intCast(i)));
    self.checkUnusedImports();
    self.checkUnusedDecls();

    std.mem.sort(Diagnostic, self.diagnostics.items, {}, Diagnostic.precedes);
}

/// Every rule that looks at one node starts here. The node table holds the
/// whole file, so no rule depends on a walk that knows the grammar.
fn checkNode(self: *Linter, node: Ast.Node.Index) void {
    switch (self.tree.nodeTag(node)) {
        .fn_decl => self.checkFnDecl(node),
        .simple_var_decl, .aligned_var_decl, .local_var_decl, .global_var_decl => self.checkVarDecl(node),
        .@"return" => self.checkReturn(node),
        .@"orelse",
        .bool_or,
        .bool_and,
        .equal_equal,
        .bang_equal,
        .less_than,
        .greater_than,
        .less_or_equal,
        .greater_or_equal,
        .bit_and,
        .bit_xor,
        .bit_or,
        .shl,
        .shl_sat,
        .shr,
        .add,
        .sub,
        .add_wrap,
        .sub_wrap,
        .add_sat,
        .sub_sat,
        .array_cat,
        .mul,
        .div,
        .mul_wrap,
        .mul_sat,
        .mod,
        .merge_error_sets,
        => self.checkAmbiguousOperators(node),
        .@"catch" => {
            self.checkAmbiguousOperators(node);
            self.checkCatchReturn(node);
            self.checkEmptyCatch(node);
        },
        .field_access => {
            self.checkInstanceDeclAccess(node);
            self.checkDeprecatedMember(node);
        },
        .call_one, .call_one_comma, .call, .call_comma => {
            self.checkDeprecatedCall(node);
            self.checkCallArgs(node);
            self.checkRedundantAsInCallArgs(node);
            self.checkCompoundAssert(node);
            self.checkPrintLiteralArgs(node);
            self.checkTestingExpect(node);
        },
        .array_init_one, .array_init_one_comma, .array_init, .array_init_comma => self.checkRedundantAsInArrayInit(node),
        .struct_init_one,
        .struct_init_one_comma,
        .struct_init_dot_two,
        .struct_init_dot_two_comma,
        .struct_init_dot,
        .struct_init_dot_comma,
        .struct_init,
        .struct_init_comma,
        => self.checkRedundantAsInStructInit(node),
        else => {},
    }
}

fn collectAllIdentifiers(self: *Linter) void {
    for (0..self.tree.nodes.len) |i| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
        const tag = self.tree.nodeTag(node);
        switch (tag) {
            .identifier, .enum_literal => {
                // `.init()` can reference a container declaration when the
                // result type is known, so its name counts just like `Type.init`.
                const name = self.tree.tokenSlice(self.tree.nodeMainToken(node));
                self.track(&self.used_identifiers, name);
            },
            .field_access => {
                // Walk field_access chain, tracking all field names and root identifier
                var current = node;
                while (self.tree.nodeTag(current) == .field_access) {
                    const data = self.tree.nodeData(current).node_and_token;
                    const field_name = self.tree.tokenSlice(data[1]);
                    self.track(&self.used_identifiers, field_name);
                    current = data[0];
                }
                if (self.tree.nodeTag(current) == .identifier) {
                    const name = self.tree.tokenSlice(self.tree.nodeMainToken(current));
                    self.track(&self.used_identifiers, name);
                }
            },
            else => {},
        }
    }
}

fn checkParseErrors(self: *Linter) void {
    for (self.tree.errors) |err| {
        var message: Io.Writer.Allocating = .init(self.allocator);
        defer message.deinit();
        self.tree.renderError(err, &message.writer) catch continue;

        const context = message.toOwnedSlice() catch continue;
        self.allocated_contexts.append(self.allocator, context) catch {
            self.allocator.free(context);
            continue;
        };

        var loc = self.tree.tokenLocation(0, err.token);
        loc.column += self.tree.errorOffset(err);
        self.report(loc, .Z003, context);
    }
}

fn checkUnusedImports(self: *Linter) void {
    var it = self.import_bindings.iterator();
    while (it.next()) |entry| {
        const name = entry.key_ptr.*;
        const info = entry.value_ptr.*;

        // Skip pub re-exports - they're intentionally exposed
        if (info.is_pub) continue;

        // Discarded imports `_ = @import(...)` are always unused
        if (info.is_discard) {
            const loc = self.tree.tokenLocation(0, info.name_token);
            self.reportWithFixes(loc, .Z013, name, self.declarationDeletionFixes(info.node));
            continue;
        }

        // Check if the bound name is used elsewhere
        if (!self.used_identifiers.contains(name)) {
            const loc = self.tree.tokenLocation(0, info.name_token);
            self.reportWithFixes(loc, .Z013, name, self.declarationDeletionFixes(info.node));
        }
    }
}

fn checkUnusedDecls(self: *Linter) void {
    if (!self.config.isRuleEnabled(.Z037)) return;

    for (self.container_decls.items) |decl| {
        if (decl.is_import) continue;
        if (self.isPublicDecl(decl.node) or self.isExportedDecl(decl.node)) continue;
        const name = self.tree.tokenSlice(decl.name_token);
        if (std.mem.eql(u8, name, "_")) continue;
        if (self.used_identifiers.contains(name)) continue;

        const loc = self.tree.tokenLocation(0, decl.name_token);
        self.report(loc, .Z037, name);
    }
}

/// The parent of a node is the innermost node whose tokens enclose it. Token
/// spans nest whatever the grammar allows, so a tag this file has never heard
/// of keeps its place in the chain.
fn buildParentMap(self: *Linter) void {
    const len = self.tree.nodes.len;
    self.parent_map = self.allocator.alloc(Ast.Node.OptionalIndex, len) catch return;
    @memset(self.parent_map, .none);

    const spans = self.allocator.alloc(Span, len - 1) catch return;
    defer self.allocator.free(spans);
    for (spans, 1..) |*span, i| {
        const node: Ast.Node.Index = @fromBackingInt(@intCast(i));
        span.* = .{ .first = self.tree.firstToken(node), .last = self.tree.lastToken(node), .node = node };
    }
    std.mem.sort(Span, spans, {}, Span.opensBefore);

    for (spans, 0..) |span, i| {
        // Climb from the previous span to the first one that is still open.
        var candidate: ?Ast.Node.Index = if (i == 0) null else spans[i - 1].node;
        while (candidate) |open| : (candidate = self.parent_map[@backingInt(open)].unwrap()) {
            if (self.tree.lastToken(open) >= span.last) break;
        }
        if (candidate) |parent| self.parent_map[@backingInt(span.node)] = parent.toOptional();
    }
}

const Span = struct {
    first: Ast.TokenIndex,
    last: Ast.TokenIndex,
    node: Ast.Node.Index,

    /// Outer spans come first. The parser appends a node after its children,
    /// so of two equal spans the later node is the outer one.
    fn opensBefore(_: void, lhs: Span, rhs: Span) bool {
        if (lhs.first != rhs.first) return lhs.first < rhs.first;
        if (lhs.last != rhs.last) return lhs.last > rhs.last;
        return @backingInt(lhs.node) > @backingInt(rhs.node);
    }
};

/// Find the enclosing container (struct/union/enum) for a given node
fn findEnclosingContainer(self: *Linter, start_node: Ast.Node.Index) Ast.Node.OptionalIndex {
    var current = start_node;

    while (true) {
        const parent_opt = self.parent_map[@backingInt(current)];
        const parent = parent_opt.unwrap() orelse return .none;
        const parent_tag = self.tree.nodeTag(parent);

        const is_container = switch (parent_tag) {
            .container_decl,
            .container_decl_trailing,
            .container_decl_two,
            .container_decl_two_trailing,
            .container_decl_arg,
            .container_decl_arg_trailing,
            .tagged_union,
            .tagged_union_trailing,
            .tagged_union_two,
            .tagged_union_two_trailing,
            .tagged_union_enum_tag,
            .tagged_union_enum_tag_trailing,
            => true,
            else => false,
        };

        if (is_container) {
            return parent.toOptional();
        }

        current = parent;
    }
}

fn checkFileAsStruct(self: *Linter) void {
    // Check if file has top-level fields (container fields at root level)
    var has_top_level_fields = false;
    for (self.tree.rootDecls()) |node| {
        const tag = self.tree.nodeTag(node);
        if (tag == .container_field_init or tag == .container_field) {
            has_top_level_fields = true;
            break;
        }
    }

    if (!has_top_level_fields) return;

    // File has top-level fields, check if filename is PascalCase
    const basename = Io.Dir.path.basename(self.path);
    const name = if (std.mem.endsWith(u8, basename, ".zig"))
        basename[0 .. basename.len - 4]
    else
        basename;

    if (!isPascalCase(name)) {
        self.report(.{ .line = 0, .column = 0, .line_start = 0, .line_end = 0 }, .Z009, basename);
    }
}

fn buildPublicTypesMap(self: *Linter) void {
    for (self.tree.rootDecls()) |node| {
        const tag = self.tree.nodeTag(node);
        switch (tag) {
            .simple_var_decl, .aligned_var_decl, .local_var_decl, .global_var_decl => {
                const var_decl = self.tree.fullVarDecl(node) orelse continue;
                const name_token = var_decl.ast.mut_token + 1;
                const name = self.tree.tokenSlice(name_token);

                // Track imported types (field access ending in PascalCase, e.g., std.mem.Allocator)
                if (self.isImportedType(var_decl)) {
                    self.track(&self.imported_types, name);
                    continue;
                }

                if (!self.isPublicDecl(node)) continue;
                if (!self.isTypeDecl(var_decl)) continue;

                self.track(&self.public_types, name);
            },
            else => {},
        }
    }
}

fn isImportedType(self: *Linter, var_decl: Ast.full.VarDecl) bool {
    const init_node = var_decl.ast.init_node.unwrap() orelse return false;

    // `Outer.Inner` rooted at a container declared in this file is a local
    // type, not an import. The resolver reports the path as a std_type and
    // the syntactic fallback sees a PascalCase field, so without this every
    // nested local type read as imported.
    if (self.fieldAccessRootsAtLocalContainer(init_node)) return false;

    // Use type resolver if available. Unresolved is not a negative answer:
    // the module graph resolves only std, builtin, and relative .zig
    // imports, so build-declared module names (@import("runtime")) and
    // unresolvable chains answer unknown — the syntactic check below must
    // still run for those.
    if (self.type_resolver) |resolver| {
        if (self.module_path) |mod_path| {
            const type_info = resolver.typeOf(mod_path, init_node);
            switch (type_info) {
                .type_type, .std_type => return true,
                // A user type is only an import when it lives in another
                // module. A local container decl resolves to a user_type
                // whose module_path is this file; calling that an import hid
                // every local alias to a private type from Z012.
                .user_type => |user| {
                    if (!std.mem.eql(u8, user.module_path, mod_path)) return true;
                },
                else => {},
            }
        }
    }

    // Fallback: check if it's a field access ending in PascalCase
    const tag = self.tree.nodeTag(init_node);
    return switch (tag) {
        .field_access => blk: {
            const data = self.tree.nodeData(init_node).node_and_token;
            const field_name = self.tree.tokenSlice(data[1]);
            break :blk isPascalCase(field_name);
        },
        else => false,
    };
}

/// Whether a function or variable declaration is `pub`, whatever stands
/// between that and its keyword (`pub inline fn`, `pub extern "c" var`).
fn isPublicDecl(self: *Linter, node: Ast.Node.Index) bool {
    if (self.tree.fullVarDecl(node)) |var_decl| return var_decl.visib_token != null;
    var buf: [1]Ast.Node.Index = undefined;
    const fn_proto = self.tree.fullFnProto(&buf, node) orelse return false;
    return fn_proto.visib_token != null;
}

fn isExportedDecl(self: *Linter, node: Ast.Node.Index) bool {
    var buf: [1]Ast.Node.Index = undefined;
    const token = if (self.tree.fullVarDecl(node)) |var_decl|
        var_decl.extern_export_token
    else if (self.tree.fullFnProto(&buf, node)) |fn_proto|
        fn_proto.extern_export_inline_token
    else
        null;
    return self.tree.tokenTag(token orelse return false) == .keyword_export;
}

fn isContainerScopedDecl(self: *Linter, node: Ast.Node.Index) bool {
    const parent = self.parent_map[@backingInt(node)].unwrap() orelse return true;
    return switch (self.tree.nodeTag(parent)) {
        .container_decl,
        .container_decl_trailing,
        .container_decl_two,
        .container_decl_two_trailing,
        .container_decl_arg,
        .container_decl_arg_trailing,
        .tagged_union,
        .tagged_union_trailing,
        .tagged_union_two,
        .tagged_union_two_trailing,
        .tagged_union_enum_tag,
        .tagged_union_enum_tag_trailing,
        => true,
        else => false,
    };
}

fn isTypeDecl(self: *Linter, var_decl: Ast.full.VarDecl) bool {
    const init_node = var_decl.ast.init_node.unwrap() orelse return false;
    return self.isTypeExpression(init_node);
}

fn isTypeExpression(self: *Linter, node: Ast.Node.Index) bool {
    const tag = self.tree.nodeTag(node);
    return switch (tag) {
        // Container types (struct, enum, union)
        .container_decl,
        .container_decl_trailing,
        .container_decl_two,
        .container_decl_two_trailing,
        .container_decl_arg,
        .container_decl_arg_trailing,
        .tagged_union,
        .tagged_union_trailing,
        .tagged_union_two,
        .tagged_union_two_trailing,
        .tagged_union_enum_tag,
        .tagged_union_enum_tag_trailing,
        => true,
        // Pointer types (e.g., *anyopaque, *T)
        .ptr_type_aligned,
        .ptr_type_sentinel,
        .ptr_type,
        .ptr_type_bit_range,
        => true,
        // Optional types (e.g., ?T)
        .optional_type => true,
        // Array types (e.g., [N]T)
        .array_type,
        .array_type_sentinel,
        => true,
        // Error union types (e.g., E!T)
        .error_union => true,
        // Error set declarations (e.g., error{A, B})
        .error_set_decl => true,
        // Error set merges (e.g., `frame.EncodeError || error{ Unexpected }`).
        // The parser emits merge_error_sets for every `||` between expressions,
        // including runtime booleans, so both operands must themselves be type
        // expressions to keep values out of public_types.
        .merge_error_sets => blk: {
            const data = self.tree.nodeData(node).node_and_node;
            break :blk self.isTypeExpression(data[0]) and self.isTypeExpression(data[1]);
        },
        // Function types
        .fn_proto,
        .fn_proto_multi,
        .fn_proto_one,
        .fn_proto_simple,
        => true,
        // Builtin type constructors
        .builtin_call_two, .builtin_call_two_comma, .builtin_call, .builtin_call_comma => blk: {
            const token = self.tree.tokenSlice(self.tree.nodeMainToken(node));
            break :blk TypeResolver.isTypeReturningBuiltin(token);
        },
        // Identifier referencing another type (type alias)
        .identifier => blk: {
            const name = self.tree.tokenSlice(self.tree.nodeMainToken(node));
            break :blk isPascalCase(name) or isBuiltinType(name);
        },
        // Labeled blocks (comptime type construction, e.g., `key: { break :key @Type(...); }`)
        .block_two, .block_two_semicolon, .block, .block_semicolon => true,
        // Switch expressions (comptime type selection, e.g., `switch (os) { .linux => T1, else => T2 }`)
        .@"switch", .switch_comma => true,
        // If expressions (comptime type selection)
        .@"if", .if_simple => true,
        // Generic type instantiation (e.g., ArrayList(T), HashMap(K, V))
        .call_one, .call_one_comma, .call, .call_comma => true,
        // Field access (e.g., std.AutoHashMapUnmanaged)
        .field_access => blk: {
            const data = self.tree.nodeData(node).node_and_token;
            const field_name = self.tree.tokenSlice(data[1]);
            break :blk isPascalCase(field_name);
        },
        else => false,
    };
}

fn isPrivateTypeRef(
    self: *Linter,
    name: []const u8,
    use_site: Ast.Node.Index,
    enclosing_container: Ast.Node.OptionalIndex,
) bool {
    if (self.isCallerNameableType(name, enclosing_container)) return false;
    // Zig aliases are transparent, so an alias that reduces to something the
    // caller can spell without the alias exposes no private type, whatever
    // its `pub` status: `const Code = u40` gives them nothing `u40` does not.
    return !self.aliasesCallerSpellable(name, use_site, enclosing_container, 0);
}

/// True when an outside caller can name this type without the alias in the
/// signature: it is a primitive, it is declared `pub` where it lives, or it
/// comes from another module.
fn isCallerNameableType(self: *Linter, name: []const u8, enclosing_container: Ast.Node.OptionalIndex) bool {
    if (!isPascalCase(name)) return true;
    if (isBuiltinType(name)) return true;
    if (self.public_types.contains(name)) return true;
    if (self.imported_types.contains(name)) return true;
    // Don't flag Self type (type matching filename for file-as-struct pattern)
    if (self.isSelfType(name)) return true;
    // A type pub in any enclosing container is nameable alongside this
    // function, and so is an enclosing container itself: self-referencing
    // methods like `fn send(self: *Connection)` are not private exposures.
    var container_opt = enclosing_container;
    while (container_opt.unwrap()) |container| {
        if (self.containerOwnName(container)) |own| {
            if (std.mem.eql(u8, own, name)) return true;
        }
        if (self.isThisAliasInContainer(name, container)) return true;
        if (self.isPublicInContainer(name, container.toOptional())) return true;
        container_opt = self.findEnclosingContainer(container);
    }
    return false;
}

/// True when `name` resolves to a declaration whose initializer is spelled
/// only with types an outside caller can name, directly or through other
/// aliases.
fn aliasesCallerSpellable(
    self: *Linter,
    name: []const u8,
    use_site: Ast.Node.Index,
    enclosing_container: Ast.Node.OptionalIndex,
    depth: usize,
) bool {
    if (self.isCallerNameableType(name, enclosing_container)) return true;
    // Alias chains are shallow; the cap stops a self-referential file from
    // spinning the linter on a cycle that the compiler would reject anyway.
    if (depth > 8) return false;
    const init_node = self.findTypeAliasInit(name, use_site, enclosing_container) orelse return false;
    return self.typeExprIsCallerSpellable(init_node, enclosing_container, depth + 1);
}

fn typeExprIsCallerSpellable(
    self: *Linter,
    node: Ast.Node.Index,
    enclosing_container: Ast.Node.OptionalIndex,
    depth: usize,
) bool {
    if (depth > 8) return false;
    switch (self.tree.nodeTag(node)) {
        .identifier => {
            const name = self.tree.tokenSlice(self.tree.nodeMainToken(node));
            return self.aliasesCallerSpellable(name, node, enclosing_container, depth + 1);
        },
        .optional_type => {
            const child = self.tree.nodeData(node).node;
            return self.typeExprIsCallerSpellable(child, enclosing_container, depth + 1);
        },
        .ptr_type_aligned, .ptr_type_sentinel, .ptr_type, .ptr_type_bit_range => {
            const ptr = self.tree.fullPtrType(node) orelse return false;
            return self.typeExprIsCallerSpellable(ptr.ast.child_type, enclosing_container, depth + 1);
        },
        .array_type, .array_type_sentinel => {
            const arr = self.tree.fullArrayType(node) orelse return false;
            return self.typeExprIsCallerSpellable(arr.ast.elem_type, enclosing_container, depth + 1);
        },
        // `Outer.Inner` is spellable when both halves are; unknown paths
        // (import roots, calls) are not evidence either way, and the import
        // check has already had its say on those.
        .field_access => return self.fieldAccessIsCallerSpellable(node, enclosing_container, depth) orelse false,
        // A container literal is not spellable from outside, and an arbitrary
        // expression (`SomeFn()`, `@TypeOf(x)`) is not either.
        else => return false,
    }
}

/// Whether an outside caller can spell the field access `base.field`. Null
/// means the path does not resolve to a container declared in this file, so
/// the access is neither provably private nor provably nameable.
fn fieldAccessIsCallerSpellable(
    self: *Linter,
    node: Ast.Node.Index,
    enclosing_container: Ast.Node.OptionalIndex,
    depth: usize,
) ?bool {
    const container = self.fieldAccessContainer(node, enclosing_container) orelse return null;
    const data = self.tree.nodeData(node).node_and_token;
    const base_name = self.tree.tokenSlice(self.tree.nodeMainToken(data[0]));
    const field_name = self.tree.tokenSlice(data[1]);
    if (!self.aliasesCallerSpellable(base_name, node, enclosing_container, depth + 1)) return false;
    return self.isPublicInContainer(field_name, container.toOptional());
}

/// The container declaration a field access path points into, when its root
/// is an identifier naming a container declared in this file.
fn fieldAccessContainer(
    self: *Linter,
    node: Ast.Node.Index,
    enclosing_container: Ast.Node.OptionalIndex,
) ?Ast.Node.Index {
    if (self.tree.nodeTag(node) != .field_access) return null;
    const base = self.tree.nodeData(node).node_and_token[0];
    if (self.tree.nodeTag(base) != .identifier) return null;
    const base_name = self.tree.tokenSlice(self.tree.nodeMainToken(base));
    const init_node = self.findTypeAliasInit(base_name, node, enclosing_container) orelse return null;
    var members_buf: [2]Ast.Node.Index = undefined;
    if (self.getContainerMembers(init_node, &members_buf) == null) return null;
    return init_node;
}

/// True when a type alias initializer is a field access path (`Outer.Inner`)
/// rooted at a container declared in this file.
fn fieldAccessRootsAtLocalContainer(self: *Linter, init_node: Ast.Node.Index) bool {
    if (self.tree.nodeTag(init_node) != .field_access) return false;
    const base = self.tree.nodeData(init_node).node_and_token[0];
    if (self.tree.nodeTag(base) != .identifier) return false;
    const base_name = self.tree.tokenSlice(self.tree.nodeMainToken(base));
    const root_init = self.findTypeAliasInit(base_name, init_node, .none) orelse return false;
    var members_buf: [2]Ast.Node.Index = undefined;
    return self.getContainerMembers(root_init, &members_buf) != null;
}

/// Initializer of the declaration named `name`, searching blocks and
/// containers from the use site outward, then the file root. A nested function
/// cannot capture outer locals, but it can still use its container's declarations.
fn findTypeAliasInit(
    self: *Linter,
    name: []const u8,
    use_site: Ast.Node.Index,
    enclosing_container: Ast.Node.OptionalIndex,
) ?Ast.Node.Index {
    {
        var current = use_site;
        while (self.parent_map[@backingInt(current)].unwrap()) |parent| {
            switch (self.tree.nodeTag(parent)) {
                // Read the block's statements directly: a block has one child
                // per statement, so a fixed-size child list would stop finding
                // an alias past the eighth one.
                .block, .block_semicolon => {
                    var block_buf: [2]Ast.Node.Index = undefined;
                    const stmts = self.tree.blockStatements(&block_buf, parent) orelse continue;
                    if (self.findAliasIn(name, use_site, stmts)) |decl| return decl;
                },
                .block_two, .block_two_semicolon => {
                    const data = self.tree.nodeData(parent).opt_node_and_opt_node;
                    for ([_]?Ast.Node.Index{ data[0].unwrap(), data[1].unwrap() }) |maybe_stmt| {
                        const stmt = maybe_stmt orelse continue;
                        if (self.findAliasIn(name, use_site, &.{stmt})) |decl| return decl;
                    }
                },
                .fn_decl => {
                    if (self.findParamTypeNode(parent, name) != null) return null;
                    break;
                },
                else => {},
            }
            current = parent;
        }
    }

    var container_opt = enclosing_container;
    while (container_opt.unwrap()) |container| {
        var members_buf: [2]Ast.Node.Index = undefined;
        if (self.getContainerMembers(container, &members_buf)) |members| {
            for (members) |member| {
                const var_decl = self.tree.fullVarDecl(member) orelse continue;
                if (!std.mem.eql(u8, self.tree.tokenSlice(var_decl.ast.mut_token + 1), name)) continue;
                return var_decl.ast.init_node.unwrap();
            }
        }
        container_opt = self.findEnclosingContainer(container);
    }
    const var_decl = self.findTopLevelVarDecl(name) orelse return null;
    return var_decl.ast.init_node.unwrap();
}

/// The alias `name` in `statements` whose declaration precedes `use_site`.
/// Hoisting does not apply: a local alias is visible only after its line.
fn findAliasIn(
    self: *Linter,
    name: []const u8,
    use_site: Ast.Node.Index,
    statements: []const Ast.Node.Index,
) ?Ast.Node.Index {
    for (statements) |stmt| {
        const var_decl = self.tree.fullVarDecl(stmt) orelse continue;
        if (!std.mem.eql(u8, self.tree.tokenSlice(var_decl.ast.mut_token + 1), name)) continue;
        if (self.tree.nodeMainToken(stmt) > self.tree.nodeMainToken(use_site)) continue;
        return var_decl.ast.init_node.unwrap();
    }
    return null;
}

/// True when `name` is declared in `container` as `const name = @This()` —
/// an alias for the container itself, so references to it are container-self
/// references, not private-type exposures.
fn isThisAliasInContainer(self: *Linter, name: []const u8, container: Ast.Node.Index) bool {
    var members_buf: [2]Ast.Node.Index = undefined;
    const members = self.getContainerMembers(container, &members_buf) orelse return false;
    for (members) |member| {
        switch (self.tree.nodeTag(member)) {
            .simple_var_decl, .aligned_var_decl, .local_var_decl, .global_var_decl => {},
            else => continue,
        }
        const var_decl = self.tree.fullVarDecl(member) orelse continue;
        const name_token = var_decl.ast.mut_token + 1;
        if (!std.mem.eql(u8, self.tree.tokenSlice(name_token), name)) continue;
        const init_node = var_decl.ast.init_node.unwrap() orelse continue;
        switch (self.tree.nodeTag(init_node)) {
            .builtin_call_two, .builtin_call_two_comma, .builtin_call, .builtin_call_comma => {},
            else => continue,
        }
        if (std.mem.eql(u8, self.tree.tokenSlice(self.tree.nodeMainToken(init_node)), "@This")) return true;
    }
    return false;
}

/// Name of the decl a container belongs to (`const Foo = struct {...}` → Foo),
/// or null for anonymous containers.
fn containerOwnName(self: *Linter, container: Ast.Node.Index) ?[]const u8 {
    var parent = self.parent_map[@backingInt(container)].unwrap() orelse return null;
    // `const Foo = if (builtin.os.tag == .linux) struct {...} else struct {...};`
    while (self.tree.fullIf(parent) != null) parent = self.parent_map[@backingInt(parent)].unwrap() orelse return null;
    const var_decl = self.tree.fullVarDecl(parent) orelse return null;
    const name_token = var_decl.ast.mut_token + 1;
    return self.tree.tokenSlice(name_token);
}

/// Check if a type name is declared as `pub const` within the given container
fn isPublicInContainer(self: *Linter, name: []const u8, container_opt: Ast.Node.OptionalIndex) bool {
    const container = container_opt.unwrap() orelse return false;
    var members_buf: [2]Ast.Node.Index = undefined;
    const members = self.getContainerMembers(container, &members_buf) orelse return false;

    for (members) |member| {
        const tag = self.tree.nodeTag(member);
        switch (tag) {
            .simple_var_decl, .aligned_var_decl, .local_var_decl, .global_var_decl => {
                // Check if this is a pub declaration
                if (!self.isPublicDecl(member)) continue;

                // Check if the name matches
                const var_decl = self.tree.fullVarDecl(member) orelse continue;
                const name_token = var_decl.ast.mut_token + 1;
                const decl_name = self.tree.tokenSlice(name_token);
                if (std.mem.eql(u8, decl_name, name)) return true;
            },
            else => {},
        }
    }
    return false;
}

/// Get the member declarations of a container node.
///
/// For containers with at most two members, fullContainerDecl stores the
/// members in `buf`, so the returned slice points into it: the buffer must
/// outlive every use of the result. Keeping it inside this function handed
/// callers a dangling stack slice (CI crashed reading garbage node indices).
fn getContainerMembers(
    self: *Linter,
    node: Ast.Node.Index,
    buf: *[2]Ast.Node.Index,
) ?[]const Ast.Node.Index {
    // fullContainerDecl covers every container shape (struct, enum, union,
    // tagged union, with/without args), so member lookups cannot miss a
    // variant the way a hand-rolled tag switch can.
    const container = self.tree.fullContainerDecl(buf, node) orelse return null;
    return container.ast.members;
}

fn isSelfType(self: *Linter, name: []const u8) bool {
    const basename = Io.Dir.path.basename(self.path);
    const stem = if (std.mem.endsWith(u8, basename, ".zig"))
        basename[0 .. basename.len - 4]
    else
        basename;
    return std.mem.eql(u8, name, stem);
}

/// True for Zig primitives: the numbered types, the C ABI aliases, and the
/// special types (`type`, `anyerror`, `anyopaque`, ...).
fn isBuiltinType(name: []const u8) bool {
    const builtins = [_][]const u8{
        "u8",           "u16",          "u32",            "u64",      "u128",       "usize",
        "i8",           "i16",          "i32",            "i64",      "i128",       "isize",
        "f16",          "f32",          "f64",            "f80",      "f128",       "bool",
        "void",         "noreturn",     "type",           "anyerror", "anytype",    "anyframe",
        "anyopaque",    "comptime_int", "comptime_float", "c_char",   "c_short",    "c_ushort",
        "c_int",        "c_uint",       "c_long",         "c_ulong",  "c_longlong", "c_ulonglong",
        "c_longdouble", "c_void",
    };
    for (builtins) |b| {
        if (std.mem.eql(u8, name, b)) return true;
    }
    // Zig integers take any width, so the table above only covers the widths
    // that happen to be common. `u40` (a packed five-byte code, say) is just
    // as much a primitive as `u64`.
    return isArbitraryWidthInt(name);
}

/// True for `u`/`i` followed by one or more digits, the spelling Zig uses for
/// arbitrary-width integers.
fn isArbitraryWidthInt(name: []const u8) bool {
    if (name.len < 2) return false;
    if (name[0] != 'u' and name[0] != 'i') return false;
    for (name[1..]) |c| {
        if (!std.ascii.isDigit(c)) return false;
    }
    return true;
}

fn checkExposedPrivateType(self: *Linter, node: Ast.Node.Index) void {
    var buf: [1]Ast.Node.Index = undefined;
    const fn_proto = self.tree.fullFnProto(&buf, node) orelse return;

    if (!self.isPublicDecl(node)) return;

    // Find enclosing container (struct/union/enum) if any
    const enclosing_container = self.findEnclosingContainer(node);

    // A container inside a function is built from that function's parameters
    // and constants. No caller can name those, and none has to.
    var outer = node;
    while (self.parent_map[@backingInt(outer)].unwrap()) |parent| : (outer = parent) {
        if (self.tree.nodeTag(parent) == .fn_decl) return;
    }

    // A parameter used as a type (`comptime T: type`, `Int: anytype`) is the
    // caller's own.
    var generic_params: [16][]const u8 = undefined;
    var generic_count: usize = 0;
    var it = fn_proto.iterate(&self.tree);
    while (it.next()) |param| {
        if (generic_count == generic_params.len) break;
        generic_params[generic_count] = self.tree.tokenSlice(param.name_token orelse continue);
        generic_count += 1;
    }

    // Check return type
    if (fn_proto.ast.return_type.unwrap()) |ret_node| {
        self.checkTypeNodeForPrivateWithGenerics(ret_node, fn_proto, generic_params[0..generic_count], enclosing_container);
    }

    // Check parameter types
    var it2 = fn_proto.iterate(&self.tree);
    while (it2.next()) |param| {
        const type_node = param.type_expr orelse continue;
        // Skip generic parameters (comptime T: type)
        if (self.tree.nodeTag(type_node) == .identifier) {
            const type_name = self.tree.tokenSlice(self.tree.nodeMainToken(type_node));
            if (std.mem.eql(u8, type_name, "type")) continue;
        }
        self.checkTypeNodeForPrivateWithGenerics(type_node, fn_proto, generic_params[0..generic_count], enclosing_container);
    }
}

fn checkTypeNodeForPrivateWithGenerics(
    self: *Linter,
    type_node: Ast.Node.Index,
    fn_proto: Ast.full.FnProto,
    generic_params: []const []const u8,
    enclosing_container: Ast.Node.OptionalIndex,
) void {
    self.checkTypeNodeForPrivateImpl(type_node, fn_proto, generic_params, false, enclosing_container);
}

fn checkTypeNodeForPrivateImpl(
    self: *Linter,
    type_node: Ast.Node.Index,
    fn_proto: Ast.full.FnProto,
    generic_params: []const []const u8,
    is_error_position: bool,
    enclosing_container: Ast.Node.OptionalIndex,
) void {
    const tag = self.tree.nodeTag(type_node);

    switch (tag) {
        .identifier => {
            const type_name = self.tree.tokenSlice(self.tree.nodeMainToken(type_node));
            // Skip generic type parameters
            for (generic_params) |gp| {
                if (std.mem.eql(u8, type_name, gp)) return;
            }
            if (self.isPrivateTypeRef(type_name, type_node, enclosing_container)) {
                self.reportPrivateType(fn_proto, type_name, is_error_position);
            }
        },
        .optional_type => {
            const child = self.tree.nodeData(type_node).node;
            self.checkTypeNodeForPrivateImpl(child, fn_proto, generic_params, is_error_position, enclosing_container);
        },
        .error_union => {
            const data = self.tree.nodeData(type_node).node_and_node;
            self.checkTypeNodeForPrivateImpl(data[0], fn_proto, generic_params, true, enclosing_container);
            self.checkTypeNodeForPrivateImpl(data[1], fn_proto, generic_params, false, enclosing_container);
        },
        // Pointer types (e.g., *Hidden, []Hidden, [*]const Hidden)
        .ptr_type_aligned, .ptr_type_sentinel, .ptr_type, .ptr_type_bit_range => {
            if (self.tree.fullPtrType(type_node)) |ptr| {
                self.checkTypeNodeForPrivateImpl(ptr.ast.child_type, fn_proto, generic_params, is_error_position, enclosing_container);
            }
        },
        // Array types (e.g., [4]Hidden)
        .array_type, .array_type_sentinel => {
            if (self.tree.fullArrayType(type_node)) |arr| {
                self.checkTypeNodeForPrivateImpl(arr.ast.elem_type, fn_proto, generic_params, is_error_position, enclosing_container);
            }
        },
        // Qualified paths into a local container (`Outer.Inner`). Paths into
        // imports are left alone: their names arrive through imported_types.
        .field_access => {
            if (self.fieldAccessIsCallerSpellable(type_node, enclosing_container, 0) == false) {
                const field_token = self.tree.nodeData(type_node).node_and_token[1];
                self.reportPrivateType(fn_proto, self.tree.tokenSlice(field_token), is_error_position);
            }
        },
        else => {},
    }
}

fn reportPrivateType(self: *Linter, fn_proto: Ast.full.FnProto, type_name: []const u8, is_error: bool) void {
    const name_token = fn_proto.name_token orelse return;
    const loc = self.tree.tokenLocation(0, name_token);
    const rule: rules.Rule = if (is_error) .Z015 else .Z012;
    self.report(loc, rule, type_name);
}

fn checkFnDecl(self: *Linter, node: Ast.Node.Index) void {
    var buf: [1]Ast.Node.Index = undefined;
    const fn_proto = self.tree.fullFnProto(&buf, node) orelse return;

    const name_token = fn_proto.name_token orelse return;
    const name = self.tree.tokenSlice(name_token);
    self.trackContainerDecl(node, name_token, false);

    const returns_type = if (fn_proto.ast.return_type.unwrap()) |ret| blk: {
        break :blk self.tree.nodeTag(ret) == .identifier and
            std.mem.eql(u8, self.tree.tokenSlice(self.tree.nodeMainToken(ret)), "type");
    } else false;

    if (returns_type) {
        if (!isPascalCase(name)) {
            const loc = self.tree.tokenLocation(0, name_token);
            self.report(loc, .Z005, name);
        }
    }

    // Check for underscore prefix
    if (self.config.isRuleEnabled(.Z031) and hasUnderscorePrefix(name)) {
        const loc = self.tree.tokenLocation(0, name_token);
        self.report(loc, .Z031, name);
    }

    self.checkExposedPrivateType(node);
    self.checkDeinitUndefined(node, fn_proto);
}

fn checkDeinitUndefined(self: *Linter, node: Ast.Node.Index, fn_proto: Ast.full.FnProto) void {
    if (!self.config.isRuleEnabled(.Z030)) return;

    // Only check functions named "deinit"
    const name_token = fn_proto.name_token orelse return;
    const name = self.tree.tokenSlice(name_token);
    if (!std.mem.eql(u8, name, "deinit")) return;

    // Check if first parameter is a pointer type
    var param_it = fn_proto.iterate(&self.tree);
    const first_param = param_it.next() orelse return;
    const param_type = first_param.type_expr orelse return;
    if (!self.isPointerType(param_type)) return;

    // Get the parameter name (usually "self")
    const param_name = if (first_param.name_token) |t| self.tree.tokenSlice(t) else return;

    // Get function body
    const body_node = self.tree.nodeData(node).node_and_node[1];

    const has_deferred_invalidation = self.hasDeferSelfUndefined(body_node, param_name);
    const lifetime = self.analyzeReceiverLifetime(body_node, param_name, false);

    // A deferred write would run after the receiver's allocation is freed.
    if (lifetime.deferred_invalidation_after_destroy) {
        const loc = self.tree.tokenLocation(0, name_token);
        self.reportDeinitUndefined(loc, param_name, "deferred invalidation runs after receiver destruction");
        return;
    }

    if (lifetime.invalidation_after_destroy) {
        const loc = self.tree.tokenLocation(0, name_token);
        self.reportDeinitUndefined(loc, param_name, "invalidates receiver after destruction");
        return;
    }

    // `defer self.* = undefined;` handles every path that reaches the defer.
    if (has_deferred_invalidation) return;

    // Check for returns reached before this receiver is invalidated.
    if (self.hasUnsafeReturn(body_node, param_name, false)) {
        const loc = self.tree.tokenLocation(0, name_token);
        self.reportDeinitUndefined(loc, param_name, "has early return before invalidation");
        return;
    }

    // Destroying a heap-allocated receiver also ends its lifetime. Requiring an
    // invalidating write afterward would introduce a use-after-free.
    if (self.lastStatementIsSelfDestroy(body_node, param_name)) return;

    if (self.lastStatementIsSelfUndefined(body_node, param_name)) return;

    // None of the valid patterns found
    const loc = self.tree.tokenLocation(0, name_token);
    self.reportDeinitUndefined(loc, param_name, "");
}

fn reportDeinitUndefined(self: *Linter, loc: Ast.Location, param_name: []const u8, reason: []const u8) void {
    const context = self.allocator.print("{s}\x00{s}", .{ param_name, reason }) catch return;
    self.allocated_contexts.append(self.allocator, context) catch {
        self.allocator.free(context);
        return;
    };
    self.report(loc, .Z030, context);
}

fn isPointerType(self: *Linter, node: Ast.Node.Index) bool {
    const tag = self.tree.nodeTag(node);
    return switch (tag) {
        .ptr_type_aligned, .ptr_type_sentinel, .ptr_type, .ptr_type_bit_range => true,
        else => false,
    };
}

fn hasDeferSelfUndefined(self: *Linter, body_node: Ast.Node.Index, param_name: []const u8) bool {
    // Iterate through all nodes looking for defer
    var buf: [2]Ast.Node.Index = undefined;
    const stmts = self.tree.blockStatements(&buf, body_node) orelse return false;

    for (stmts) |stmt| {
        if (self.isDeferSelfUndefined(stmt, param_name)) return true;
    }
    return false;
}

fn isDeferSelfUndefined(self: *Linter, node: Ast.Node.Index, param_name: []const u8) bool {
    if (self.tree.nodeTag(node) != .@"defer") return false;
    return self.isSelfUndefinedAssign(self.tree.nodeData(node).node, param_name);
}

fn hasUnsafeReturn(self: *Linter, node: Ast.Node.Index, param_name: []const u8, invalidated_before: bool) bool {
    const tag = self.tree.nodeTag(node);
    if (tag == .@"return") return !invalidated_before;

    switch (tag) {
        .@"if", .if_simple => {
            const full_if = self.tree.fullIf(node) orelse return false;
            if (self.hasUnsafeReturn(full_if.ast.then_expr, param_name, invalidated_before)) return true;
            if (full_if.ast.else_expr.unwrap()) |else_node| {
                if (self.hasUnsafeReturn(else_node, param_name, invalidated_before)) return true;
            }
        },
        .block, .block_semicolon, .block_two, .block_two_semicolon => {
            var block_buf: [2]Ast.Node.Index = undefined;
            const block_stmts = self.tree.blockStatements(&block_buf, node) orelse return false;
            var invalidated = invalidated_before;
            for (block_stmts) |stmt| {
                if (self.hasUnsafeReturn(stmt, param_name, invalidated)) return true;
                if (self.isSelfUndefinedAssign(stmt, param_name) or self.isSelfDestroyCall(stmt, param_name)) {
                    invalidated = true;
                }
            }
        },
        else => {},
    }
    return false;
}

fn lastStatementIsSelfUndefined(self: *Linter, body_node: Ast.Node.Index, param_name: []const u8) bool {
    var buf: [2]Ast.Node.Index = undefined;
    const stmts = self.tree.blockStatements(&buf, body_node) orelse return false;
    if (stmts.len == 0) return false;

    const last_stmt = stmts[stmts.len - 1];
    return self.isSelfUndefinedAssign(last_stmt, param_name);
}

fn lastStatementIsSelfDestroy(self: *Linter, body_node: Ast.Node.Index, param_name: []const u8) bool {
    var buf: [2]Ast.Node.Index = undefined;
    const stmts = self.tree.blockStatements(&buf, body_node) orelse return false;
    if (stmts.len == 0) return false;

    return self.isSelfDestroyCall(stmts[stmts.len - 1], param_name);
}

const ReceiverLifetime = struct {
    can_fallthrough: bool = true,
    destroyed_on_fallthrough: bool = false,
    saw_destroy: bool = false,
    invalidation_after_destroy: bool = false,
    deferred_invalidation_after_destroy: bool = false,
};

fn analyzeReceiverLifetime(
    self: *Linter,
    node: Ast.Node.Index,
    param_name: []const u8,
    destroyed_before: bool,
) ReceiverLifetime {
    if (self.isSelfUndefinedAssign(node, param_name)) return .{
        .destroyed_on_fallthrough = destroyed_before,
        .invalidation_after_destroy = destroyed_before,
    };
    if (self.isSelfDestroyCall(node, param_name)) return .{
        .destroyed_on_fallthrough = true,
        .saw_destroy = true,
    };
    if (self.tree.nodeTag(node) == .@"return") return .{ .can_fallthrough = false };

    switch (self.tree.nodeTag(node)) {
        .@"if", .if_simple => {
            const full_if = self.tree.fullIf(node) orelse return .{};
            const then_result = self.analyzeReceiverLifetime(full_if.ast.then_expr, param_name, destroyed_before);
            const else_result = if (full_if.ast.else_expr.unwrap()) |else_node|
                self.analyzeReceiverLifetime(else_node, param_name, destroyed_before)
            else
                ReceiverLifetime{ .destroyed_on_fallthrough = destroyed_before };

            return .{
                .can_fallthrough = then_result.can_fallthrough or else_result.can_fallthrough,
                .destroyed_on_fallthrough = (then_result.can_fallthrough and then_result.destroyed_on_fallthrough) or
                    (else_result.can_fallthrough and else_result.destroyed_on_fallthrough),
                .saw_destroy = then_result.saw_destroy or else_result.saw_destroy,
                .invalidation_after_destroy = then_result.invalidation_after_destroy or
                    else_result.invalidation_after_destroy,
                .deferred_invalidation_after_destroy = then_result.deferred_invalidation_after_destroy or
                    else_result.deferred_invalidation_after_destroy,
            };
        },
        .block, .block_semicolon, .block_two, .block_two_semicolon => {
            var block_buf: [2]Ast.Node.Index = undefined;
            const block_stmts = self.tree.blockStatements(&block_buf, node) orelse return .{};
            var result: ReceiverLifetime = .{ .destroyed_on_fallthrough = destroyed_before };
            var has_deferred_invalidation = false;
            for (block_stmts) |stmt| {
                if (!result.can_fallthrough) break;
                if (self.isDeferSelfUndefined(stmt, param_name)) {
                    has_deferred_invalidation = true;
                    result.deferred_invalidation_after_destroy = result.deferred_invalidation_after_destroy or
                        result.destroyed_on_fallthrough;
                    continue;
                }
                const stmt_result = self.analyzeReceiverLifetime(stmt, param_name, result.destroyed_on_fallthrough);
                result.can_fallthrough = stmt_result.can_fallthrough;
                result.destroyed_on_fallthrough = stmt_result.destroyed_on_fallthrough;
                result.saw_destroy = result.saw_destroy or stmt_result.saw_destroy;
                result.invalidation_after_destroy = result.invalidation_after_destroy or
                    stmt_result.invalidation_after_destroy;
                result.deferred_invalidation_after_destroy = result.deferred_invalidation_after_destroy or
                    stmt_result.deferred_invalidation_after_destroy or
                    (has_deferred_invalidation and stmt_result.saw_destroy);
            }
            return result;
        },
        else => return .{ .destroyed_on_fallthrough = destroyed_before },
    }
}

fn isSelfDestroyCall(self: *Linter, node: Ast.Node.Index, param_name: []const u8) bool {
    var buf: [1]Ast.Node.Index = undefined;
    const call = self.tree.fullCall(&buf, node) orelse return false;
    if (call.ast.params.len != 1) return false;

    const fn_expr = call.ast.fn_expr;
    if (self.tree.nodeTag(fn_expr) != .field_access) return false;
    const field_access = self.tree.nodeData(fn_expr).node_and_token;
    if (!std.mem.eql(u8, self.tree.tokenSlice(field_access[1]), "destroy")) return false;

    const arg = call.ast.params[0];
    if (self.tree.nodeTag(arg) != .identifier) return false;
    return std.mem.eql(u8, self.tree.tokenSlice(self.tree.nodeMainToken(arg)), param_name);
}

fn isSelfUndefinedAssign(self: *Linter, node: Ast.Node.Index, param_name: []const u8) bool {
    if (self.tree.nodeTag(node) != .assign) return false;

    const assign_data = self.tree.nodeData(node).node_and_node;
    const lhs = assign_data[0];
    const rhs = assign_data[1];

    // LHS must be deref (self.*)
    if (self.tree.nodeTag(lhs) != .deref) return false;

    // The dereferenced expression must be the parameter name
    const deref_inner = self.tree.nodeData(lhs).node;
    if (self.tree.nodeTag(deref_inner) != .identifier) return false;
    const deref_name = self.tree.tokenSlice(self.tree.nodeMainToken(deref_inner));
    if (!std.mem.eql(u8, deref_name, param_name)) return false;

    // RHS must be undefined
    if (self.tree.nodeTag(rhs) != .identifier) return false;
    const rhs_name = self.tree.tokenSlice(self.tree.nodeMainToken(rhs));
    return std.mem.eql(u8, rhs_name, "undefined");
}

fn checkVarDecl(self: *Linter, node: Ast.Node.Index) void {
    const var_decl = self.tree.fullVarDecl(node) orelse return;

    const name_token = var_decl.ast.mut_token + 1;
    const name = self.tree.tokenSlice(name_token);
    self.trackImportBinding(node, var_decl, name_token);
    const is_import = if (self.import_bindings.get(name)) |info| info.name_token == name_token else false;
    self.trackContainerDecl(node, name_token, is_import);

    // Check for underscore prefix
    if (self.config.isRuleEnabled(.Z031) and hasUnderscorePrefix(name)) {
        const loc = self.tree.tokenLocation(0, name_token);
        self.report(loc, .Z031, name);
    }

    // Check that error sets are PascalCase
    if (var_decl.ast.init_node.unwrap()) |init_node| {
        if (self.tree.nodeTag(init_node) == .error_set_decl and !isPascalCase(name)) {
            const loc = self.tree.tokenLocation(0, name_token);
            self.report(loc, .Z014, name);
        }
    }

    self.checkDupeImport(var_decl, name_token, node);
    self.checkRedundantAsInVarDecl(var_decl);
}

fn checkRedundantAsInVarDecl(self: *Linter, var_decl: Ast.full.VarDecl) void {
    // Need both a type annotation and an init expression
    const type_node = var_decl.ast.type_node.unwrap() orelse return;
    const init_node = var_decl.ast.init_node.unwrap() orelse return;

    // Get the declared type name
    const decl_type_name = self.getTypeNodeName(type_node) orelse return;

    // Get the @as type from init expression
    const as_type_name = self.getAsTypeName(init_node) orelse return;

    // Compare types
    if (std.mem.eql(u8, decl_type_name, as_type_name)) {
        const loc = self.tree.tokenLocation(0, self.tree.nodeMainToken(init_node));
        self.reportWithFixes(loc, .Z018, as_type_name, self.redundantAsFixes(init_node));
    }
}

fn trackImportBinding(self: *Linter, node: Ast.Node.Index, var_decl: Ast.full.VarDecl, name_token: Ast.TokenIndex) void {
    const init_node = var_decl.ast.init_node.unwrap() orelse return;

    // Check if this is a @import call
    const main_token = self.tree.nodeMainToken(init_node);
    const builtin_name = self.tree.tokenSlice(main_token);
    if (!std.mem.eql(u8, builtin_name, "@import")) return;

    const name = self.tree.tokenSlice(name_token);
    const is_discard = std.mem.eql(u8, name, "_");
    const is_pub = self.isPublicDecl(node);

    self.import_bindings.put(self.allocator, name, .{
        .name_token = name_token,
        .node = node,
        .is_pub = is_pub,
        .is_discard = is_discard,
        // ziglint-ignore: Z026 -- import tracking must survive OOM mid-lint
    }) catch {};
}

fn trackContainerDecl(self: *Linter, node: Ast.Node.Index, name_token: Ast.TokenIndex, is_import: bool) void {
    if (!self.config.isRuleEnabled(.Z037)) return;
    if (!self.isContainerScopedDecl(node)) return;

    var current = node;
    while (self.parent_map[@backingInt(current)].unwrap()) |parent| {
        if (self.tree.nodeTag(parent) == .test_decl) return;
        current = parent;
    }

    const decl: ContainerDecl = .{
        .node = node,
        .name_token = name_token,
        .is_import = is_import,
    };
    // ziglint-ignore: Z026 -- declaration tracking must survive OOM mid-lint
    self.container_decls.append(self.allocator, decl) catch {};
}

fn checkDupeImport(self: *Linter, var_decl: Ast.full.VarDecl, name_token: Ast.TokenIndex, node: Ast.Node.Index) void {
    const init_node = var_decl.ast.init_node.unwrap() orelse return;

    // Check if this is a @import call
    const main_token = self.tree.nodeMainToken(init_node);
    const builtin_name = self.tree.tokenSlice(main_token);
    if (!std.mem.eql(u8, builtin_name, "@import")) return;

    // Get the import argument
    var buf: [2]Ast.Node.Index = undefined;
    const params = self.tree.builtinCallParams(&buf, init_node) orelse return;
    if (params.len == 0) return;

    const arg_token = self.tree.nodeMainToken(params[0]);
    const import_path = self.tree.tokenSlice(arg_token);

    // Check for duplicate
    if (self.seen_imports.get(import_path)) |_| {
        const loc = self.tree.tokenLocation(0, name_token);
        // Deleting the duplicate is only safe when nothing refers to its name;
        // a used second binding would leave dangling references.
        const name = self.tree.tokenSlice(name_token);
        const fixes: []const Fix = if (self.used_identifiers.contains(name))
            &.{}
        else
            self.declarationDeletionFixes(node);
        self.reportWithFixes(loc, .Z007, import_path, fixes);
    } else {
        // ziglint-ignore: Z026 -- import tracking must survive OOM mid-lint
        self.seen_imports.put(self.allocator, import_path, name_token) catch {};
    }
}

fn checkReturn(self: *Linter, node: Ast.Node.Index) void {
    const return_expr = self.tree.nodeData(node).opt_node.unwrap() orelse return;
    var fn_node = node;
    while (self.tree.nodeTag(fn_node) != .fn_decl) fn_node = self.parent_map[@backingInt(fn_node)].unwrap() orelse return;
    var buf: [1]Ast.Node.Index = undefined;
    var return_type = self.tree.fullFnProto(&buf, fn_node).?.ast.return_type.unwrap() orelse return;
    self.checkRedundantAsInReturn(return_expr, return_type);

    if (self.tree.nodeTag(return_type) == .error_union) return_type = self.tree.nodeData(return_type).node_and_node[1];
    if (self.tree.nodeTag(return_type) == .optional_type) return_type = self.tree.nodeData(return_type).node;
    self.checkRedundantType(return_expr, self.getNodeSource(return_type));
}

fn checkCatchReturn(self: *Linter, node: Ast.Node.Index) void {
    const data = self.tree.nodeData(node).node_and_node;
    const rhs = data[1];

    if (self.tree.nodeTag(rhs) != .@"return") return;

    // Must have a capture payload: `catch |err|`
    const catch_token = self.tree.nodeMainToken(node);
    const pipe_token = catch_token + 1;
    if (self.tree.tokenTag(pipe_token) != .pipe) return;

    const payload_token = pipe_token + 1;
    const payload_name = self.tree.tokenSlice(payload_token);

    // The return expression must be an identifier matching the payload
    const return_expr = self.tree.nodeData(rhs).opt_node.unwrap() orelse return;
    if (self.tree.nodeTag(return_expr) != .identifier) return;
    const return_name = self.tree.tokenSlice(self.tree.nodeMainToken(return_expr));

    if (!std.mem.eql(u8, payload_name, return_name)) return;

    const loc = self.tree.tokenLocation(0, catch_token);
    self.reportWithFixes(loc, .Z025, payload_name, self.catchReturnFixes(node, data[0]));
}

/// Z025's fix replaces the whole `catch |e| return e` tail with `try` in front
/// of the operand. Only operands that bind tighter than `try` qualify; moving
/// `try` inside a binary expression would change meaning.
fn catchReturnFixes(self: *Linter, node: Ast.Node.Index, operand: Ast.Node.Index) []const Fix {
    if (!bindsTighterThanTry(self.tree.nodeTag(operand))) return &.{};

    // `return foo() catch |e| return e` is `return foo()` when the error sets
    // agree and `return try foo()` when they do not, so the user picks.
    if (self.parent_map[@backingInt(node)].unwrap()) |parent| {
        if (self.tree.nodeTag(parent) == .@"return") return &.{};
    }

    const insert_at = self.tree.tokenStart(self.tree.firstToken(operand));
    const delete_from = self.nodeEndToken(operand);
    const delete_to = self.nodeEndToken(node);
    if (delete_to <= delete_from) return &.{};

    const edits = [2]Fix{
        .{ .start = @intCast(insert_at), .end = @intCast(insert_at), .replacement = "try " },
        .{ .start = @intCast(delete_from), .end = @intCast(delete_to), .replacement = "" },
    };
    return self.ownFixes(&edits);
}

/// Whether `try <expr>` parses as applying to the whole expression. Binary
/// operators, `orelse`, blocks and control flow all bind looser than `try`.
fn bindsTighterThanTry(tag: Ast.Node.Tag) bool {
    return switch (tag) {
        .identifier,
        .number_literal,
        .string_literal,
        .char_literal,
        .call,
        .call_comma,
        .call_one,
        .call_one_comma,
        .field_access,
        .array_access,
        .deref,
        .unwrap_optional,
        .grouped_expression,
        .builtin_call_two,
        .builtin_call_two_comma,
        .builtin_call,
        .builtin_call_comma,
        => true,
        else => false,
    };
}

fn checkEmptyCatch(self: *Linter, node: Ast.Node.Index) void {
    const data = self.tree.nodeData(node).node_and_node;
    const rhs = data[1];

    if (!self.isEmptyBlock(rhs)) return;

    // Cleanup has nobody to tell, except that a buffered writer's last flush is
    // where a full disk or a closed pipe shows: dropped, the output is cut short
    // and the program still reports success.
    if (self.isUnderDefer(node) and !self.isDeferredFlush(node, data[0])) return;

    const catch_token = self.tree.nodeMainToken(node);
    const loc = self.tree.tokenLocation(0, catch_token);
    self.report(loc, .Z026, "");
}

/// The operators as the partial precedence of Zig 0.18 groups them.
const OperatorGroup = enum {
    @"or",
    @"and",
    compare,
    @"orelse",
    @"catch",
    bit_or,
    bit_xor,
    bit_and,
    shift,
    additive,
    multiplicative,
    remainder,

    fn of(tag: Ast.Node.Tag) ?OperatorGroup {
        return switch (tag) {
            .bool_or => .@"or",
            .bool_and => .@"and",
            .equal_equal, .bang_equal, .less_than, .greater_than, .less_or_equal, .greater_or_equal => .compare,
            .@"orelse" => .@"orelse",
            .@"catch" => .@"catch",
            .bit_or => .bit_or,
            .bit_xor => .bit_xor,
            .bit_and => .bit_and,
            .shl, .shl_sat, .shr => .shift,
            .add, .sub, .add_wrap, .sub_wrap, .add_sat, .sub_sat, .array_cat => .additive,
            .mul, .div, .mul_wrap, .mul_sat, .merge_error_sets => .multiplicative,
            .mod => .remainder,
            else => null,
        };
    }

    /// Whether `inner` may be an operand of `outer` without parentheses.
    fn binds(outer: OperatorGroup, inner: OperatorGroup) bool {
        if (outer == inner) return switch (outer) {
            .compare, .shift, .remainder => false,
            else => true,
        };
        return switch (outer) {
            .@"or", .@"and" => switch (inner) {
                .@"or", .@"and", .@"orelse", .@"catch" => false,
                else => true,
            },
            .compare => switch (inner) {
                .bit_or, .bit_xor, .bit_and, .shift, .additive, .multiplicative, .remainder => true,
                else => false,
            },
            .additive => inner == .multiplicative or inner == .remainder,
            else => false,
        };
    }
};

/// Z039: an operand whose operator has no defined order against this one.
fn checkAmbiguousOperators(self: *Linter, node: Ast.Node.Index) void {
    const outer = OperatorGroup.of(self.tree.nodeTag(node)).?;
    const lhs, const rhs = self.tree.nodeData(node).node_and_node;
    for ([_]Ast.Node.Index{ lhs, rhs }) |operand| {
        const inner = OperatorGroup.of(self.tree.nodeTag(operand)) orelse continue;
        if (outer.binds(inner)) continue;
        const operator = self.tree.nodeMainToken(operand);
        const context = self.allocator.print("{s}\x00{s}", .{
            self.tree.tokenSlice(operator), self.tree.tokenSlice(self.tree.nodeMainToken(node)),
        }) catch return;
        self.trackContext(context);
        const start: u32 = @intCast(self.tree.tokenStart(self.tree.firstToken(operand)));
        const end: u32 = @intCast(self.nodeEndToken(operand));
        self.reportWithFixes(self.tree.tokenLocation(0, operator), .Z039, context, self.ownFixes(&.{
            .{ .start = start, .end = start, .replacement = "(" },
            .{ .start = end, .end = end, .replacement = ")" },
        }));
    }
}

fn checkInstanceDeclAccess(self: *Linter, node: Ast.Node.Index) void {
    const resolver = self.type_resolver orelse return;
    const mod_path = self.module_path orelse return;

    const data = self.tree.nodeData(node).node_and_token;
    const lhs_node = data[0];
    const field_token = data[1];
    const field_name = self.tree.tokenSlice(field_token);

    if (resolver.isTypeRef(mod_path, lhs_node)) return;

    const lhs_type = resolver.typeOf(mod_path, lhs_node);
    if (!resolver.isContainerLevelDecl(lhs_type, field_name)) return;

    const type_name = switch (lhs_type) {
        .user_type => |u| u.name,
        else => return,
    };

    const loc = self.tree.tokenLocation(0, field_token);
    const context = self.allocator.print("{s}\x00{s}", .{
        field_name, type_name,
    }) catch return;
    self.trackContext(context);
    self.report(loc, .Z027, context);
}

/// Z034: `writer.print("literal", .{})` performs no formatting. On an
/// `Io.Writer`, `writeAll` states the intent directly.
///
/// The receiver must resolve to `std.Io.Writer`. An unresolved receiver is
/// skipped: custom `print` methods (for example `std.json.Stringify.print`)
/// have the same call shape but no `writeAll` alternative.
fn checkPrintLiteralArgs(self: *Linter, node: Ast.Node.Index) void {
    if (!self.config.isRuleEnabled(.Z034)) return;

    var call_buf: [1]Ast.Node.Index = undefined;
    const call = self.tree.fullCall(&call_buf, node) orelse return;
    if (call.ast.params.len != 2) return;

    const callee = call.ast.fn_expr;
    if (self.tree.nodeTag(callee) != .field_access) return;
    const callee_data = self.tree.nodeData(callee).node_and_token;
    const method_token = callee_data[1];
    if (!std.mem.eql(u8, self.tree.tokenSlice(method_token), "print")) return;

    if (!self.isFormatlessStringLiteral(call.ast.params[0])) return;
    if (!self.isEmptyArgsTuple(call.ast.params[1])) return;
    if (!self.isIoWriterExpr(node, callee_data[0])) return;

    const loc = self.tree.tokenLocation(0, method_token);
    self.reportWithFixes(loc, .Z034, "", self.printLiteralFixes(method_token, call.ast.params));
}

/// Z034's fix renames the method and drops the args tuple in one edit set.
/// Doing only one of the two would leave a call that parses but is wrong, so
/// both edits ride on the same diagnostic.
fn printLiteralFixes(self: *Linter, method_token: Ast.TokenIndex, params: []const Ast.Node.Index) []const Fix {
    // `print` collapses escaped braces: `print("{{}}", .{})` writes `{}`, while
    // `writeAll("{{}}")` writes `{{}}`. Only a literal with no braces at all is
    // interchangeable.
    const literal = self.getNodeSource(params[0]);
    if (std.mem.findAny(u8, literal, "{}") != null) return &.{};

    const method_start = self.tree.tokenStart(method_token);
    const method_end = method_start + self.tree.tokenSlice(method_token).len;

    const args_start = self.nodeEndToken(params[0]);
    var args_end = self.nodeEndToken(params[1]);
    if (args_end <= args_start) return &.{};

    // Swallow a trailing comma after the args tuple, so a call written across
    // several lines collapses instead of keeping a dangling separator.
    var probe = args_end;
    while (probe < self.source.len and (self.source[probe] == ' ' or self.source[probe] == '\t')) probe += 1;
    if (probe < self.source.len and self.source[probe] == ',') args_end = probe + 1;

    const edits = [2]Fix{
        .{ .start = @intCast(method_start), .end = @intCast(method_end), .replacement = "writeAll" },
        .{ .start = @intCast(args_start), .end = @intCast(args_end), .replacement = "" },
    };
    return self.ownFixes(&edits);
}

/// Byte offset just past the last token of `node`.
fn nodeEndToken(self: *Linter, node: Ast.Node.Index) usize {
    const last = self.tree.lastToken(node);
    return self.tree.tokenStart(last) + self.tree.tokenSlice(last).len;
}

/// Returns true when the argument is a string literal with no format
/// placeholders. Doubled braces are literal braces, not placeholders.
fn isFormatlessStringLiteral(self: *Linter, node: Ast.Node.Index) bool {
    return switch (self.tree.nodeTag(node)) {
        .string_literal => blk: {
            const raw = self.tree.tokenSlice(self.tree.nodeMainToken(node));
            if (raw.len < 2) break :blk false;
            break :blk !hasFormatPlaceholder(raw[1 .. raw.len - 1], true);
        },
        .multiline_string_literal => blk: {
            const first = self.tree.firstToken(node);
            const last = self.tree.lastToken(node);
            var token = first;
            while (token <= last) : (token += 1) {
                const raw = self.tree.tokenSlice(token);
                // Multiline string bodies do not process backslash escapes.
                const body = if (std.mem.startsWith(u8, raw, "\\\\")) raw[2..] else raw;
                if (hasFormatPlaceholder(body, false)) break :blk false;
            }
            break :blk true;
        },
        else => false,
    };
}

fn hasFormatPlaceholder(raw: []const u8, escapes: bool) bool {
    var i: usize = 0;
    while (i < raw.len) {
        const c = raw[i];
        if (escapes and c == '\\') {
            i += 2;
            continue;
        }
        if ((c == '{' or c == '}') and i + 1 < raw.len and raw[i + 1] == c) {
            i += 2;
            continue;
        }
        if (c == '{' or c == '}') return true;
        i += 1;
    }
    return false;
}

/// `.{}` is an anonymous empty struct init. A named empty struct (`Foo{}`)
/// also works as an args tuple but is not what this rule targets.
fn isEmptyArgsTuple(self: *Linter, node: Ast.Node.Index) bool {
    var init_buf: [2]Ast.Node.Index = undefined;
    const struct_init = self.tree.fullStructInit(&init_buf, node) orelse return false;
    return struct_init.ast.fields.len == 0 and struct_init.ast.type_expr.unwrap() == null;
}

fn isIoWriterExpr(self: *Linter, use_site: Ast.Node.Index, expr: Ast.Node.Index) bool {
    const tag = self.tree.nodeTag(expr);
    switch (tag) {
        .identifier => {
            const name = self.tree.tokenSlice(self.tree.nodeMainToken(expr));
            const type_node = self.lookupScopedTypeNode(use_site, name) orelse return false;
            return self.isIoWriterType(type_node, use_site);
        },
        .address_of => {
            const inner = self.tree.nodeData(expr).node;
            return self.isIoWriterExpr(use_site, inner);
        },
        .field_access => {
            const data = self.tree.nodeData(expr).node_and_token;
            const field_name = self.tree.tokenSlice(data[1]);
            const field_type = self.lookupReceiverFieldType(use_site, data[0], field_name) orelse return false;
            return self.isIoWriterType(field_type, use_site);
        },
        else => return false,
    }
}

/// Finds a parameter or local declaration with an explicit type annotation.
/// Declarations are searched from the innermost block outward; a nested
/// function cannot capture outer locals, so the search stops there.
fn lookupScopedTypeNode(self: *Linter, use_site: Ast.Node.Index, name: []const u8) ?Ast.Node.Index {
    var current = use_site;
    while (true) {
        const parent = self.parent_map[@backingInt(current)].unwrap() orelse break;
        switch (self.tree.nodeTag(parent)) {
            .block, .block_semicolon => {
                var block_buf: [2]Ast.Node.Index = undefined;
                if (self.tree.blockStatements(&block_buf, parent)) |stmts| {
                    if (self.findVarDeclTypeIn(stmts, use_site, name)) |type_node| return type_node;
                }
            },
            .block_two, .block_two_semicolon => {
                const data = self.tree.nodeData(parent).opt_node_and_opt_node;
                if (data[0].unwrap()) |stmt| {
                    if (self.findVarDeclTypeIn(&.{stmt}, use_site, name)) |type_node| return type_node;
                }
                if (data[1].unwrap()) |stmt| {
                    if (self.findVarDeclTypeIn(&.{stmt}, use_site, name)) |type_node| return type_node;
                }
            },
            .fn_decl => {
                if (self.findParamTypeNode(parent, name)) |type_node| return type_node;
                break;
            },
            else => {},
        }
        current = parent;
    }

    return self.findTopLevelTypeNode(name);
}

fn findVarDeclTypeIn(self: *Linter, stmts: []const Ast.Node.Index, use_site: Ast.Node.Index, name: []const u8) ?Ast.Node.Index {
    for (stmts) |stmt| {
        const var_decl = self.tree.fullVarDecl(stmt) orelse continue;
        const name_token = var_decl.ast.mut_token + 1;
        if (!std.mem.eql(u8, self.tree.tokenSlice(name_token), name)) continue;
        // A declaration after the use cannot be the referent.
        if (self.tree.nodeMainToken(stmt) > self.tree.nodeMainToken(use_site)) continue;
        return var_decl.ast.type_node.unwrap();
    }
    return null;
}

fn findParamTypeNode(self: *Linter, fn_decl: Ast.Node.Index, name: []const u8) ?Ast.Node.Index {
    var proto_buf: [1]Ast.Node.Index = undefined;
    const fn_proto = self.tree.fullFnProto(&proto_buf, fn_decl) orelse return null;
    var it = fn_proto.iterate(&self.tree);
    while (it.next()) |param| {
        const name_token = param.name_token orelse continue;
        if (!std.mem.eql(u8, self.tree.tokenSlice(name_token), name)) continue;
        return param.type_expr;
    }
    return null;
}

fn findTopLevelTypeNode(self: *Linter, name: []const u8) ?Ast.Node.Index {
    const var_decl = self.findTopLevelVarDecl(name) orelse return null;
    return var_decl.ast.type_node.unwrap();
}

fn findTopLevelVarDecl(self: *Linter, name: []const u8) ?Ast.full.VarDecl {
    for (self.tree.rootDecls()) |decl| {
        const var_decl = self.tree.fullVarDecl(decl) orelse continue;
        const name_token = var_decl.ast.mut_token + 1;
        if (!std.mem.eql(u8, self.tree.tokenSlice(name_token), name)) continue;
        return var_decl;
    }
    return null;
}

/// Resolves `base.field` for `self.field` and for fields of a user type that
/// the current file declares. Standard-library field types are not resolved.
fn lookupReceiverFieldType(self: *Linter, use_site: Ast.Node.Index, base: Ast.Node.Index, field_name: []const u8) ?Ast.Node.Index {
    if (self.tree.nodeTag(base) != .identifier) return null;
    const base_name = self.tree.tokenSlice(self.tree.nodeMainToken(base));

    var container: Ast.Node.OptionalIndex = undefined;
    if (std.mem.eql(u8, base_name, "self") or std.mem.eql(u8, base_name, "Self")) {
        container = self.findEnclosingContainer(use_site);
    } else {
        const base_type = self.lookupScopedTypeNode(use_site, base_name) orelse return null;
        const unwrapped = self.stripTypeWrappers(base_type);
        if (self.tree.nodeTag(unwrapped) != .identifier) return null;
        const type_name = self.tree.tokenSlice(self.tree.nodeMainToken(unwrapped));
        container = (self.findTopLevelContainerDecl(type_name) orelse return null).toOptional();
    }
    var buf: [2]Ast.Node.Index = undefined;
    const members = if (container.unwrap()) |node|
        self.getContainerMembers(node, &buf) orelse return null
    else
        self.tree.rootDecls();
    return self.findContainerFieldTypeNode(members, field_name);
}

fn findTopLevelContainerDecl(self: *Linter, name: []const u8) ?Ast.Node.Index {
    const var_decl = self.findTopLevelVarDecl(name) orelse return null;
    return var_decl.ast.init_node.unwrap();
}

fn findContainerFieldTypeNode(self: *Linter, members: []const Ast.Node.Index, field_name: []const u8) ?Ast.Node.Index {
    for (members) |member| {
        const field = self.tree.fullContainerField(member) orelse continue;
        if (!std.mem.eql(u8, self.tree.tokenSlice(field.ast.main_token), field_name)) continue;
        return field.ast.type_expr.unwrap();
    }
    return null;
}

fn stripTypeWrappers(self: *Linter, type_node: Ast.Node.Index) Ast.Node.Index {
    var node = type_node;
    while (true) {
        switch (self.tree.nodeTag(node)) {
            .ptr_type_aligned, .ptr_type_sentinel, .ptr_type, .ptr_type_bit_range => {
                const ptr = self.tree.fullPtrType(node) orelse return node;
                node = ptr.ast.child_type;
            },
            .optional_type => node = self.tree.nodeData(node).node,
            .error_union => node = self.tree.nodeData(node).node_and_node[0],
            else => return node,
        }
    }
}

fn isIoWriterType(self: *Linter, type_node: Ast.Node.Index, use_site: Ast.Node.Index) bool {
    const unwrapped = self.stripTypeWrappers(type_node);

    if (self.type_resolver) |resolver| {
        if (self.module_path) |mod_path| {
            const info = resolver.typeOf(mod_path, unwrapped);
            // Only a confirmed match short-circuits. Alias chains such as
            // `const Io = Io;` resolve to an incomplete path in the
            // resolver, so fall through to the syntactic alias walk.
            if (info == .std_type and std.mem.eql(u8, info.std_type.path, "Io.Writer")) {
                return true;
            }
        }
    }

    // Unit tests and files without semantic analysis use the syntactic path.
    return self.isIoWriterTypePath(unwrapped, use_site, 0);
}

/// Syntactic fallback for `std.Io.Writer`, including local aliases such as
/// `const Writer = std.Io.Writer;` and `const Io = Io;`.
fn isIoWriterTypePath(self: *Linter, node: Ast.Node.Index, use_site: Ast.Node.Index, depth: u8) bool {
    if (depth > 8) return false;
    switch (self.tree.nodeTag(node)) {
        .identifier => {
            const name = self.tree.tokenSlice(self.tree.nodeMainToken(node));
            const container = self.findEnclosingContainer(use_site);
            const alias_init = self.findTypeAliasInit(name, use_site, container) orelse return false;
            return self.isIoWriterTypePath(self.stripTypeWrappers(alias_init), alias_init, depth + 1);
        },
        .field_access => {
            const data = self.tree.nodeData(node).node_and_token;
            if (!std.mem.eql(u8, self.tree.tokenSlice(data[1]), "Writer")) return false;
            return self.isStdIoRef(data[0], use_site, depth + 1);
        },
        else => return false,
    }
}

fn isStdIoRef(self: *Linter, node: Ast.Node.Index, use_site: Ast.Node.Index, depth: u8) bool {
    if (depth > 8) return false;
    switch (self.tree.nodeTag(node)) {
        .identifier => {
            const name = self.tree.tokenSlice(self.tree.nodeMainToken(node));
            const container = self.findEnclosingContainer(use_site);
            if (self.findTypeAliasInit(name, use_site, container)) |alias_init| {
                return self.isStdIoRef(self.stripTypeWrappers(alias_init), alias_init, depth + 1);
            }
            // `Io.Writer` is the conventional alias for `std.Io.Writer`.
            return std.mem.eql(u8, name, "Io");
        },
        .field_access => {
            const data = self.tree.nodeData(node).node_and_token;
            if (!std.mem.eql(u8, self.tree.tokenSlice(data[1]), "Io")) return false;
            return self.isStdImportRef(data[0], use_site, depth + 1);
        },
        else => return false,
    }
}

fn isStdImportRef(self: *Linter, node: Ast.Node.Index, use_site: Ast.Node.Index, depth: u8) bool {
    if (depth > 8) return false;
    if (self.tree.nodeTag(node) != .identifier) return false;
    const name = self.tree.tokenSlice(self.tree.nodeMainToken(node));
    const container = self.findEnclosingContainer(use_site);
    if (self.findTypeAliasInit(name, use_site, container)) |alias_init| {
        return self.isStdImportCall(alias_init);
    }
    return std.mem.eql(u8, name, "std");
}

fn isStdImportCall(self: *Linter, node: Ast.Node.Index) bool {
    const tag = self.tree.nodeTag(node);
    if (tag != .builtin_call_two and tag != .builtin_call_two_comma) return false;
    const main_token = self.tree.nodeMainToken(node);
    if (!std.mem.eql(u8, self.tree.tokenSlice(main_token), "@import")) return false;

    var params_buf: [2]Ast.Node.Index = undefined;
    const params = self.tree.builtinCallParams(&params_buf, node) orelse return false;
    if (params.len != 1) return false;
    if (self.tree.nodeTag(params[0]) != .string_literal) return false;
    return std.mem.eql(u8, self.tree.tokenSlice(self.tree.nodeMainToken(params[0])), "\"std\"");
}

/// Z036: flag `std.testing.expect(...)` wrapping stdlib comparisons that have
/// dedicated `std.testing.expect*` assertions with richer failure output.
fn checkTestingExpect(self: *Linter, node: Ast.Node.Index) void {
    if (!self.config.isRuleEnabled(.Z036)) return;

    var call_buf: [1]Ast.Node.Index = undefined;
    const call = self.tree.fullCall(&call_buf, node) orelse return;
    if (call.ast.params.len != 1) return;
    if (!self.resolvesToStdPath(call.ast.fn_expr, &.{ "testing", "expect" }, 0)) return;

    const replacement = self.matchTestingExpectArg(call.ast.params[0]) orelse return;
    const loc = self.tree.tokenLocation(0, self.tree.lastToken(call.ast.fn_expr));
    self.report(loc, .Z036, replacement);
}

fn matchTestingExpectArg(self: *Linter, raw_arg: Ast.Node.Index) ?[]const u8 {
    var arg = raw_arg;
    while (self.tree.nodeTag(arg) == .grouped_expression) {
        arg = self.tree.nodeData(arg).node_and_token[0];
    }

    switch (self.tree.nodeTag(arg)) {
        .call_one, .call_one_comma, .call, .call_comma => {},
        else => return null,
    }

    var inner_buf: [1]Ast.Node.Index = undefined;
    const inner = self.tree.fullCall(&inner_buf, arg) orelse return null;

    for (rules.testing_expect_patterns) |pattern| {
        if (inner.ast.params.len != pattern.arity) continue;
        if (!self.matchesTestingExpectTypeArg(pattern.type_arg, inner.ast.params[0])) continue;
        if (!self.resolvesToStdPath(inner.ast.fn_expr, &.{ pattern.module, pattern.func }, 0)) continue;
        return pattern.id;
    }
    return null;
}

fn matchesTestingExpectTypeArg(
    self: *Linter,
    kind: rules.TestingExpectPattern.TypeArg,
    arg: Ast.Node.Index,
) bool {
    return switch (kind) {
        .none => true,
        .u8_only => self.isIdentifierNamed(arg, "u8"),
        .non_u8_runtime => !self.isIdentifierNamed(arg, "u8") and !self.isComptimeOnlyTypeIdent(arg),
        .non_comptime_float => !self.isIdentifierNamed(arg, "comptime_float"),
    };
}

fn isIdentifierNamed(self: *Linter, node: Ast.Node.Index, name: []const u8) bool {
    if (self.tree.nodeTag(node) != .identifier) return false;
    return std.mem.eql(u8, self.tree.tokenSlice(self.tree.nodeMainToken(node)), name);
}

fn isComptimeOnlyTypeIdent(self: *Linter, node: Ast.Node.Index) bool {
    if (self.tree.nodeTag(node) != .identifier) return false;
    const name = self.tree.tokenSlice(self.tree.nodeMainToken(node));
    return std.mem.eql(u8, name, "type") or
        std.mem.eql(u8, name, "comptime_int") or
        std.mem.eql(u8, name, "comptime_float");
}

fn resolvesToStdPath(self: *Linter, node: Ast.Node.Index, segments: []const []const u8, depth: u8) bool {
    if (depth > 8) return false;
    return switch (self.tree.nodeTag(node)) {
        .identifier => {
            const name = self.tree.tokenSlice(self.tree.nodeMainToken(node));
            const alias_init = self.findTypeAliasInit(name, node, self.findEnclosingContainer(node)) orelse return false;
            return self.resolvesToStdPath(alias_init, segments, depth + 1);
        },
        .field_access => {
            if (segments.len == 0) return false;
            const data = self.tree.nodeData(node).node_and_token;
            if (!std.mem.eql(u8, self.tree.tokenSlice(data[1]), segments[segments.len - 1])) return false;
            return self.resolvesToStdPath(data[0], segments[0 .. segments.len - 1], depth + 1);
        },
        else => segments.len == 0 and self.isStdImportCall(node),
    };
}

fn isEmptyBlock(self: *Linter, node: Ast.Node.Index) bool {
    const tag = self.tree.nodeTag(node);
    return switch (tag) {
        .block_two, .block_two_semicolon => {
            const block_data = self.tree.nodeData(node).opt_node_and_opt_node;
            return block_data[0] == .none and block_data[1] == .none;
        },
        .block, .block_semicolon => {
            var buf: [2]Ast.Node.Index = undefined;
            const stmts = self.tree.blockStatements(&buf, node) orelse return true;
            return stmts.len == 0;
        },
        else => false,
    };
}

fn isDeferredFlush(self: *Linter, node: Ast.Node.Index, operand: Ast.Node.Index) bool {
    const parent = self.parent_map[@backingInt(node)].unwrap() orelse return false;
    if (self.tree.nodeTag(parent) != .@"defer") return false;
    var buf: [1]Ast.Node.Index = undefined;
    const call = self.tree.fullCall(&buf, operand) orelse return false;
    if (self.tree.nodeTag(call.ast.fn_expr) != .field_access) return false;
    const name = self.tree.nodeData(call.ast.fn_expr).node_and_token[1];
    return std.mem.eql(u8, self.tree.tokenSlice(name), "flush");
}

fn isUnderDefer(self: *Linter, node: Ast.Node.Index) bool {
    var current = node;
    while (true) {
        const parent_opt = self.parent_map[@backingInt(current)];
        const parent = parent_opt.unwrap() orelse return false;
        const tag = self.tree.nodeTag(parent);
        if (tag == .@"defer" or tag == .@"errdefer") return true;
        current = parent;
    }
}

fn checkRedundantAsInReturn(self: *Linter, return_expr: Ast.Node.Index, return_type: Ast.Node.Index) void {
    const as_type_name = self.getAsTypeName(return_expr) orelse return;
    const fn_return_name = self.getTypeNodeName(return_type) orelse return;
    if (std.mem.eql(u8, as_type_name, fn_return_name)) {
        const loc = self.tree.tokenLocation(0, self.tree.nodeMainToken(return_expr));
        self.reportWithFixes(loc, .Z018, as_type_name, self.redundantAsFixes(return_expr));
    }
}

/// Removes the `@as(T, ...)` wrapper, keeping the value expression. Every site
/// that reports Z018 hands this a node whose value stands alone (an
/// initializer, a return value, a call argument, an element, a field value), so
/// dropping the wrapper cannot change how the value binds.
///
/// A multi-line `@as` gets no fix: deleting its brackets leaves the value on a
/// line of its own, which is not the shape anyone writes.
fn redundantAsFixes(self: *Linter, node: Ast.Node.Index) []const Fix {
    var buf: [2]Ast.Node.Index = undefined;
    const params = self.tree.builtinCallParams(&buf, node) orelse return &.{};
    if (params.len != 2) return &.{};

    const as_token = self.tree.nodeMainToken(node);
    const close = self.tree.lastToken(node);
    if (!std.mem.eql(u8, self.tree.tokenSlice(close), ")")) return &.{};

    const as_loc = self.tree.tokenLocation(0, as_token);
    const close_loc = self.tree.tokenLocation(0, close);
    if (as_loc.line != close_loc.line) return &.{};

    const prefix_start = self.tree.tokenStart(as_token);
    const value_start = self.tree.tokenStart(self.tree.firstToken(params[1]));
    const close_start = self.tree.tokenStart(close);
    if (value_start <= prefix_start or close_start < value_start) return &.{};

    const edits = [2]Fix{
        .{ .start = @intCast(prefix_start), .end = @intCast(value_start), .replacement = "" },
        .{ .start = @intCast(close_start), .end = @intCast(close_start + 1), .replacement = "" },
    };
    return self.ownFixes(&edits);
}

fn getAsTypeName(self: *Linter, node: Ast.Node.Index) ?[]const u8 {
    const tag = self.tree.nodeTag(node);
    if (tag != .builtin_call_two and tag != .builtin_call_two_comma and
        tag != .builtin_call and tag != .builtin_call_comma) return null;

    const main_token = self.tree.nodeMainToken(node);
    const builtin_name = self.tree.tokenSlice(main_token);
    if (!std.mem.eql(u8, builtin_name, "@as")) return null;

    var buf: [2]Ast.Node.Index = undefined;
    const params = self.tree.builtinCallParams(&buf, node) orelse return null;
    if (params.len < 1) return null;

    return self.getTypeNodeName(params[0]);
}

fn getTypeNodeName(self: *Linter, type_node: Ast.Node.Index) ?[]const u8 {
    const tag = self.tree.nodeTag(type_node);
    return switch (tag) {
        .identifier => self.tree.tokenSlice(self.tree.nodeMainToken(type_node)),
        else => null,
    };
}

fn checkRedundantAsInCallArgs(self: *Linter, node: Ast.Node.Index) void {
    var call_buf: [1]Ast.Node.Index = undefined;
    const call = self.tree.fullCall(&call_buf, node) orelse return;
    const params = call.ast.params;
    if (params.len == 0) return;

    // Resolve the called function's prototype and determine param offset
    const resolved = self.resolveCalledFnProto(call.ast.fn_expr) orelse return;
    const fn_tree = resolved.tree;
    var fn_buf: [1]Ast.Node.Index = undefined;
    const fn_proto = fn_tree.fullFnProto(&fn_buf, resolved.fn_node) orelse return;

    var it = fn_proto.iterate(fn_tree);
    var param_idx: usize = 0;

    if (resolved.has_receiver) _ = it.next();

    while (it.next()) |param| : (param_idx += 1) {
        if (param_idx >= params.len) break;
        const arg = params[param_idx];

        const as_type_name = self.getAsTypeName(arg) orelse continue;
        const type_node = param.type_expr orelse continue;
        const param_type_name = self.getTypeNodeNameFromTree(fn_tree, type_node) orelse continue;

        if (std.mem.eql(u8, as_type_name, param_type_name)) {
            const loc = self.tree.tokenLocation(0, self.tree.nodeMainToken(arg));
            self.reportWithFixes(loc, .Z018, as_type_name, self.redundantAsFixes(arg));
        }
    }
}

const ResolvedFnProto = struct {
    tree: *const Ast,
    fn_node: Ast.Node.Index,
    /// The call `value.method(...)` passes `value` as the first parameter;
    /// `Type.function(...)` and `module.function(...)` do not.
    has_receiver: bool,
};

fn resolveCalledFnProto(self: *Linter, callee_expr: Ast.Node.Index) ?ResolvedFnProto {
    const tag = self.tree.nodeTag(callee_expr);
    switch (tag) {
        .identifier => {
            const fn_name = self.tree.tokenSlice(self.tree.nodeMainToken(callee_expr));
            for (self.tree.rootDecls()) |decl_node| {
                if (self.tree.nodeTag(decl_node) != .fn_decl) continue;
                var buf: [1]Ast.Node.Index = undefined;
                const fn_proto = self.tree.fullFnProto(&buf, decl_node) orelse continue;
                const name_token = fn_proto.name_token orelse continue;
                if (std.mem.eql(u8, self.tree.tokenSlice(name_token), fn_name)) {
                    return .{ .tree = &self.tree, .fn_node = decl_node, .has_receiver = false };
                }
            }
        },
        .field_access => {
            const resolver = self.type_resolver orelse return null;
            const mod_path = self.module_path orelse return null;
            const data = self.tree.nodeData(callee_expr).node_and_token;
            const receiver_node = data[0];
            const method_name = self.tree.tokenSlice(data[1]);
            const receiver_type = resolver.typeOf(mod_path, receiver_node);
            const method_def = resolver.findMethodDef(receiver_type, method_name) orelse return null;
            const mod = resolver.graph.getModule(method_def.module_path) orelse return null;
            return .{
                .tree = &mod.tree,
                .fn_node = method_def.node,
                .has_receiver = !resolver.isTypeRef(mod_path, receiver_node),
            };
        },
        else => {},
    }
    return null;
}

fn checkRedundantAsInArrayInit(self: *Linter, node: Ast.Node.Index) void {
    var buf: [2]Ast.Node.Index = undefined;
    const array_init = self.tree.fullArrayInit(&buf, node) orelse return;
    const type_expr = array_init.ast.type_expr.unwrap() orelse return;

    // Get the element type from the array type expression
    const elem_type_name = self.getArrayElemTypeName(type_expr) orelse return;

    for (array_init.ast.elements) |elem| {
        const as_type_name = self.getAsTypeName(elem) orelse continue;
        if (std.mem.eql(u8, as_type_name, elem_type_name)) {
            const loc = self.tree.tokenLocation(0, self.tree.nodeMainToken(elem));
            self.reportWithFixes(loc, .Z018, as_type_name, self.redundantAsFixes(elem));
        }
    }
}

fn getArrayElemTypeName(self: *Linter, type_expr: Ast.Node.Index) ?[]const u8 {
    const type_tag = self.tree.nodeTag(type_expr);
    return switch (type_tag) {
        .array_type, .array_type_sentinel => {
            const array_type = self.tree.fullArrayType(type_expr) orelse return null;
            return self.getTypeNodeName(array_type.ast.elem_type);
        },
        else => null,
    };
}

fn getTypeNodeNameFromTree(_: *Linter, tree: *const Ast, type_node: Ast.Node.Index) ?[]const u8 {
    const tag = tree.nodeTag(type_node);
    return switch (tag) {
        .identifier => tree.tokenSlice(tree.nodeMainToken(type_node)),
        else => null,
    };
}

fn checkRedundantAsInStructInit(self: *Linter, node: Ast.Node.Index) void {
    var buf: [2]Ast.Node.Index = undefined;
    const struct_init = self.tree.fullStructInit(&buf, node) orelse return;
    if (struct_init.ast.fields.len == 0) return;

    // Determine the struct type name
    const struct_type_name = self.resolveStructInitTypeName(node, struct_init) orelse return;

    for (struct_init.ast.fields) |field_value| {
        const as_type_name = self.getAsTypeName(field_value) orelse continue;

        // Get field name: token before '=' before the value expression
        const value_main_token = self.tree.nodeMainToken(field_value);
        if (value_main_token < 2) continue;
        const field_name_token = value_main_token - 2;
        if (self.tree.tokenTag(field_name_token) != .identifier) continue;
        const field_name = self.tree.tokenSlice(field_name_token);

        const field_type_name = self.findContainerFieldType(struct_type_name, field_name) orelse continue;
        if (std.mem.eql(u8, as_type_name, field_type_name)) {
            const loc = self.tree.tokenLocation(0, self.tree.nodeMainToken(field_value));
            self.reportWithFixes(loc, .Z018, as_type_name, self.redundantAsFixes(field_value));
        }
    }
}

fn resolveStructInitTypeName(self: *Linter, node: Ast.Node.Index, struct_init: Ast.full.StructInit) ?[]const u8 {
    // Case 1: explicit type expression (e.g., Foo{ .x = 1 })
    if (struct_init.ast.type_expr.unwrap()) |type_expr| {
        return self.getTypeNodeName(type_expr);
    }

    // Case 2: anonymous init — walk parent_map to find type context
    const parent = self.parent_map[@backingInt(node)].unwrap() orelse return null;
    const parent_tag = self.tree.nodeTag(parent);
    switch (parent_tag) {
        .simple_var_decl, .aligned_var_decl, .local_var_decl, .global_var_decl => {
            const var_decl = self.tree.fullVarDecl(parent) orelse return null;
            const type_node = var_decl.ast.type_node.unwrap() orelse return null;
            return self.getTypeNodeName(type_node);
        },
        else => return null,
    }
}

fn findContainerFieldType(self: *Linter, struct_type_name: []const u8, field_name: []const u8) ?[]const u8 {
    return self.findContainerFieldTypeInTree(&self.tree, struct_type_name, field_name);
}

fn findContainerFieldTypeInTree(self: *Linter, tree: *const Ast, struct_type_name: []const u8, field_name: []const u8) ?[]const u8 {
    _ = self;
    for (tree.rootDecls()) |decl_node| {
        const tag = tree.nodeTag(decl_node);
        switch (tag) {
            .simple_var_decl, .aligned_var_decl, .local_var_decl, .global_var_decl => {
                const var_decl = tree.fullVarDecl(decl_node) orelse continue;
                const name_token = var_decl.ast.mut_token + 1;
                if (!std.mem.eql(u8, tree.tokenSlice(name_token), struct_type_name)) continue;
                const init_node = var_decl.ast.init_node.unwrap() orelse continue;

                var container_buf: [2]Ast.Node.Index = undefined;
                const container = tree.fullContainerDecl(&container_buf, init_node) orelse continue;
                for (container.ast.members) |member| {
                    const field = tree.fullContainerField(member) orelse continue;
                    if (!std.mem.eql(u8, tree.tokenSlice(field.ast.main_token), field_name)) continue;
                    const type_node = field.ast.type_expr.unwrap() orelse return null;
                    const field_type_tag = tree.nodeTag(type_node);
                    return switch (field_type_tag) {
                        .identifier => tree.tokenSlice(tree.nodeMainToken(type_node)),
                        else => null,
                    };
                }
            },
            else => {},
        }
    }
    return null;
}

fn checkCallArgs(self: *Linter, node: Ast.Node.Index) void {
    var call_buf: [1]Ast.Node.Index = undefined;
    const call = self.tree.fullCall(&call_buf, node) orelse return;
    const resolved = self.resolveCalledFnProto(call.ast.fn_expr) orelse return;

    var fn_buf: [1]Ast.Node.Index = undefined;
    const fn_proto = resolved.tree.fullFnProto(&fn_buf, resolved.fn_node) orelse return;
    var param_it = fn_proto.iterate(resolved.tree);
    if (resolved.has_receiver) _ = param_it.next();

    for (call.ast.params) |arg| {
        const param = param_it.next() orelse break;
        const param_type = param.type_expr orelse continue;

        // A generic parameter has no type to infer from, and an enum literal
        // there reads worse than its name.
        var struct_buf: [2]Ast.Node.Index = undefined;
        if (self.tree.fullStructInit(&struct_buf, arg) == null) continue;
        self.checkRedundantType(arg, getNodeSourceFromTree(resolved.tree, param_type));
    }
}

/// Z011 for `fn_name(...)`: a deprecated function of this file. Anything
/// reached through a type or a namespace is `checkDeprecatedMember`'s.
fn checkDeprecatedCall(self: *Linter, node: Ast.Node.Index) void {
    const resolver = self.type_resolver orelse return;
    const mod_path = self.module_path orelse return;
    var buf: [1]Ast.Node.Index = undefined;
    const callee = self.tree.fullCall(&buf, node).?.ast.fn_expr;
    if (self.tree.nodeTag(callee) != .identifier) return;
    const name_token = self.tree.nodeMainToken(callee);
    const def = resolver.findRootMethodDef(mod_path, self.tree.tokenSlice(name_token)) orelse return;
    _ = self.reportIfDeprecated(def, name_token);
}

/// Z011 for `namespace.name` and `value.name`, called or not. An alias of a
/// deprecated declaration (`const find = std.mem.indexOf;`) is reported where
/// it is declared, which is the line to change.
fn checkDeprecatedMember(self: *Linter, node: Ast.Node.Index) void {
    if (!self.config.isRuleEnabled(.Z011)) return;
    const resolver = self.type_resolver orelse return;
    const receiver, const name_token = self.tree.nodeData(node).node_and_token;
    const receiver_type = self.receiverType(receiver) orelse return;
    const name = self.tree.tokenSlice(name_token);
    const member = resolver.findMember(receiver_type, name) orelse return;
    if (self.reportIfDeprecated(member, name_token)) return;
    const def = resolver.findMethodDef(receiver_type, name) orelse return;
    _ = self.reportIfDeprecated(def, name_token);
}

/// Type of a member access's receiver. The resolver answers module-level names
/// and imports; a parameter, an annotated local and a field need the scope,
/// which only the linter maps: `b.lazyDependency(...)`, `self.gpa.dupeZ(...)`.
fn receiverType(self: *Linter, receiver_node: Ast.Node.Index) ?TypeResolver.TypeInfo {
    const resolver = self.type_resolver orelse return null;
    const mod_path = self.module_path orelse return null;

    const type_info = resolver.typeOf(mod_path, receiver_node);
    if (type_info != .unknown) return type_info;
    const type_node = switch (self.tree.nodeTag(receiver_node)) {
        .identifier => self.lookupScopedTypeNode(receiver_node, self.tree.tokenSlice(self.tree.nodeMainToken(receiver_node))),
        .field_access => blk: {
            const base, const field_token = self.tree.nodeData(receiver_node).node_and_token;
            break :blk self.lookupReceiverFieldType(receiver_node, base, self.tree.tokenSlice(field_token));
        },
        else => null,
    };
    return resolver.typeOf(mod_path, type_node orelse return null);
}

fn reportIfDeprecated(self: *Linter, decl: TypeResolver.Decl, name_token: Ast.TokenIndex) bool {
    const mod = self.type_resolver.?.graph.getModule(decl.module_path) orelse return false;
    const doc = doc_comments.getDocComment(self.allocator, &mod.tree, decl.node) orelse return false;
    defer self.allocator.free(doc);
    const announcement = deprecationLine(doc) orelse return false;

    const msg = self.allocator.print("'{s}' is deprecated: {s}", .{ self.tree.tokenSlice(name_token), announcement }) catch return false;
    self.trackContext(msg);
    self.report(self.tree.tokenLocation(0, name_token), .Z011, msg);
    return true;
}

/// The line of a doc comment that announces a deprecation. Prose that merely
/// mentions one does not start with the word, nor does the std idiom "Default
/// initialization of this struct is deprecated", which leaves the type current.
fn deprecationLine(doc: []const u8) ?[]const u8 {
    var lines = std.mem.splitScalar(u8, doc, '\n');
    while (lines.next()) |raw_line| {
        const line = std.mem.trim(u8, raw_line, " \t\r");
        if (std.ascii.startsWithIgnoreCase(line, "this function is deprecated")) return line;
        if (!std.ascii.startsWithIgnoreCase(line, "deprecated")) continue;
        const rest = line["deprecated".len..];
        if (rest.len == 0 or std.mem.findScalar(u8, ":;,.", rest[0]) != null or
            std.mem.startsWith(u8, rest, " in favor of ")) return line;
    }
    return null;
}

fn checkCompoundAssert(self: *Linter, node: Ast.Node.Index) void {
    var buf: [1]Ast.Node.Index = undefined;
    const call = self.tree.fullCall(&buf, node) orelse return;

    const fn_expr = call.ast.fn_expr;
    if (!self.isStdDebugAssert(fn_expr)) return;

    // Check if argument is a compound bool_and or bool_or
    if (call.ast.params.len == 0) return;
    const arg = call.ast.params[0];
    const arg_tag = self.tree.nodeTag(arg);

    // Only flag `and` - `assert(a or b)` is not equivalent to `assert(a); assert(b);`
    if (arg_tag != .bool_and) return;

    const loc = self.tree.tokenLocation(0, self.tree.nodeMainToken(node));
    self.report(loc, .Z016, "and");
}

fn isStdDebugAssert(self: *Linter, node: Ast.Node.Index) bool {
    if (self.isStdDebugAssertField(node)) return true;
    if (self.tree.nodeTag(node) != .identifier) return false;

    const name = self.tree.tokenSlice(self.tree.nodeMainToken(node));
    for (self.tree.rootDecls()) |decl| {
        const var_decl = self.tree.fullVarDecl(decl) orelse continue;
        const name_token = var_decl.ast.mut_token + 1;
        if (!std.mem.eql(u8, self.tree.tokenSlice(name_token), name)) continue;
        const init_node = var_decl.ast.init_node.unwrap() orelse return false;
        return self.isStdDebugAssertField(init_node);
    }
    return false;
}

fn isStdDebugAssertField(self: *Linter, node: Ast.Node.Index) bool {
    if (self.tree.nodeTag(node) != .field_access) return false;
    const assert_access = self.tree.nodeData(node).node_and_token;
    if (!std.mem.eql(u8, self.tree.tokenSlice(assert_access[1]), "assert")) return false;

    const debug_node = assert_access[0];
    if (self.tree.nodeTag(debug_node) != .field_access) return false;
    const debug_access = self.tree.nodeData(debug_node).node_and_token;
    if (!std.mem.eql(u8, self.tree.tokenSlice(debug_access[1]), "debug")) return false;

    return self.isStdImport(debug_access[0]);
}

fn isStdImport(self: *Linter, node: Ast.Node.Index) bool {
    if (self.tree.nodeTag(node) == .identifier) {
        const name = self.tree.tokenSlice(self.tree.nodeMainToken(node));
        for (self.tree.rootDecls()) |decl| {
            const var_decl = self.tree.fullVarDecl(decl) orelse continue;
            const name_token = var_decl.ast.mut_token + 1;
            if (!std.mem.eql(u8, self.tree.tokenSlice(name_token), name)) continue;
            const init_node = var_decl.ast.init_node.unwrap() orelse return false;
            return self.isDirectStdImport(init_node);
        }
        return false;
    }

    return self.isDirectStdImport(node);
}

fn isDirectStdImport(self: *Linter, node: Ast.Node.Index) bool {
    const main_token = self.tree.nodeMainToken(node);
    if (!std.mem.eql(u8, self.tree.tokenSlice(main_token), "@import")) return false;
    var buf: [2]Ast.Node.Index = undefined;
    const params = self.tree.builtinCallParams(&buf, node) orelse return false;
    if (params.len != 1) return false;
    return std.mem.eql(u8, self.tree.tokenSlice(self.tree.nodeMainToken(params[0])), "\"std\"");
}

/// Z010 where the result type is written `result_type`: `Type{ ... }` and
/// `Type.name` can drop the type only when it is that very one.
fn checkRedundantType(self: *Linter, node: Ast.Node.Index, result_type: []const u8) void {
    var buf: [2]Ast.Node.Index = undefined;
    const type_node, const rest = if (self.tree.fullStructInit(&buf, node)) |struct_init|
        .{ struct_init.ast.type_expr.unwrap() orelse return, self.tree.nodeMainToken(node) }
    else if (self.tree.nodeTag(node) == .field_access)
        .{ self.tree.nodeData(node).node_and_token[0], self.tree.nodeData(node).node_and_token[1] }
    else
        return;
    if (!std.mem.eql(u8, self.getNodeSource(type_node), result_type)) return;
    const start = self.tree.tokenStart(rest);
    const suffix = truncateExpr(self.source[start..self.nodeEndToken(node)]);
    const context = self.allocator.print(".{s}\x00{s}", .{ suffix, truncateExpr(self.getNodeSource(node)) }) catch return;
    self.trackContext(context);
    self.report(self.tree.tokenLocation(0, self.tree.nodeMainToken(type_node)), .Z010, context);
}

fn getNodeSource(self: *Linter, node: Ast.Node.Index) []const u8 {
    return getNodeSourceFromTree(&self.tree, node);
}

fn getNodeSourceFromTree(tree: *const Ast, node: Ast.Node.Index) []const u8 {
    const token_starts = tree.tokens.items(.start);
    const first_token = tree.firstToken(node);
    const last_token = tree.lastToken(node);
    const start = token_starts[first_token];
    const end = token_starts[last_token] + tree.tokenSlice(last_token).len;
    return tree.source[start..end];
}

/// One line of an expression, cut to a length a diagnostic can carry.
fn truncateExpr(expr: []const u8) []const u8 {
    const line = expr[0 .. std.mem.findScalar(u8, expr, '\n') orelse expr.len];
    return line[0..@min(line.len, 40)];
}

fn isPascalCase(name: []const u8) bool {
    if (name.len == 0) return false;
    if (name[0] < 'A' or name[0] > 'Z') return false;
    for (name) |c| {
        if (c == '_') return false;
    }
    return true;
}

/// Returns true if the identifier has an underscore prefix (but not just `_` or `__`).
fn hasUnderscorePrefix(name: []const u8) bool {
    if (name.len < 2) return false;
    if (name[0] != '_') return false;
    // Allow `__` double-underscore prefix (e.g., `__builtin`)
    if (name[1] == '_') return false;
    return true;
}

fn isIgnored(self: *Linter, line: usize, rule: rules.Rule) bool {
    const bit = ruleMask(rule);

    for (self.ignore_ranges.items) |range| {
        if (line >= range.start and line < range.end and (range.mask & bit) != 0) return true;
    }

    // Check inline directive on this line
    if (self.lineHasIgnore(line, bit)) return true;

    // Check preceding comment-only lines (walk back through consecutive comments)
    var check_line = line;
    while (check_line > 0) {
        check_line -= 1;
        const prev_line = self.getLineText(check_line);
        const trimmed = std.mem.trimStart(u8, prev_line, " \t");
        if (!std.mem.startsWith(u8, trimmed, "//")) break;
        if (self.lineHasIgnore(check_line, bit)) return true;
    }

    return false;
}

fn lineHasIgnore(self: *Linter, line: usize, bit: u64) bool {
    for (self.line_ignores.items) |entry| {
        if (entry.line == line and (entry.mask & bit) != 0) return true;
    }
    return false;
}

/// Collects ignore directives once per lint. This walks comment text itself
/// rather than raw lines, so a `ziglint-ignore` inside a string literal is not
/// mistaken for a directive.
fn buildIgnores(self: *Linter) void {
    var line: u32 = 0;

    // Depth per rule so nested blocks behave, and the start line of the
    // outermost block for each rule.
    var depth: [max_rule_mask_bits]u32 = @splat(0);
    var start: [max_rule_mask_bits]?u32 = @splat(null);

    var i: usize = 0;
    while (i < self.source.len) {
        switch (self.source[i]) {
            '"' => i = skipQuoted(self.source, i, '"'),
            '\'' => i = skipQuoted(self.source, i, '\''),
            '\\' => {
                // A multiline string line is string content to the end of the
                // line, including any `//` in it.
                if (i + 1 < self.source.len and self.source[i + 1] == '\\') {
                    while (i < self.source.len and self.source[i] != '\n') i += 1;
                } else i += 1;
            },
            '/' => {
                if (i + 1 >= self.source.len or self.source[i + 1] != '/') {
                    i += 1;
                    continue;
                }
                const comment_start = i;
                while (i < self.source.len and self.source[i] != '\n') i += 1;
                const directive = parseIgnoreDirective(self.source[comment_start..i]) orelse continue;
                switch (directive.kind) {
                    // ziglint-ignore: Z026 -- a dropped directive reports more, never less
                    .line => self.line_ignores.append(self.allocator, .{ .line = line, .mask = directive.mask }) catch {},
                    .start => openIgnoreBlock(&depth, &start, directive.mask, line),
                    .end => closeIgnoreBlock(self, &depth, &start, directive.mask, line),
                }
            },
            '\n' => {
                line += 1;
                i += 1;
            },
            else => i += 1,
        }
    }

    // A block that is never closed runs to the end of the file.
    closeIgnoreBlock(self, &depth, &start, all_rules_mask, line + 1);
}

/// Advances past a quoted literal. An unterminated literal stops at the newline
/// so the caller's line count stays honest.
fn skipQuoted(source: []const u8, start: usize, quote: u8) usize {
    var i = start + 1;
    while (i < source.len) {
        switch (source[i]) {
            '\\' => i += 2,
            '\n' => return i,
            else => {
                if (source[i] == quote) return i + 1;
                i += 1;
            },
        }
    }
    return source.len;
}

fn openIgnoreBlock(depth: *[max_rule_mask_bits]u32, start: *[max_rule_mask_bits]?u32, mask: u64, line: u32) void {
    var bits = mask;
    while (bits != 0) {
        const i = @ctz(bits);
        bits &= bits - 1;
        if (depth[i] == 0) start[i] = line;
        depth[i] += 1;
    }
}

/// Closes the listed rules and records a range for each that reaches depth 0,
/// so a nested block only ends when its outermost start is matched.
fn closeIgnoreBlock(
    self: *Linter,
    depth: *[max_rule_mask_bits]u32,
    start: *[max_rule_mask_bits]?u32,
    mask: u64,
    line: u32,
) void {
    var bits = mask;
    while (bits != 0) {
        const i = @ctz(bits);
        bits &= bits - 1;
        if (depth[i] == 0) continue;
        depth[i] -= 1;
        if (depth[i] != 0) continue;
        const begin = start[i] orelse continue;
        start[i] = null;
        if (line <= begin) continue;
        self.ignore_ranges.append(self.allocator, .{
            .start = begin,
            .end = line,
            .mask = @as(u64, 1) << @intCast(i),
            // ziglint-ignore: Z026 -- a dropped directive reports more, never less
        }) catch {};
    }
}

/// Parses a comment token such as `// ziglint-ignore: Z031`.
/// Returns null for any comment that is not a directive.
fn parseIgnoreDirective(comment: []const u8) ?IgnoreDirective {
    var text = std.mem.trimStart(u8, comment, "/");
    text = std.mem.trimStart(u8, text, "!");
    text = std.mem.trimStart(u8, text, " \t");

    // A bare start or end marker, like `zig fmt: off`, covers every rule. A
    // list that names no known rule silences nothing, so a typo cannot turn
    // into a blanket ignore.
    if (directiveList(text, "ziglint-ignore-start")) |list| {
        const mask = parseRuleMask(list, all_rules_mask);
        if (mask == 0) return null;
        return .{ .kind = .start, .mask = mask };
    }
    if (directiveList(text, "ziglint-ignore-end")) |list| {
        const mask = parseRuleMask(list, all_rules_mask);
        if (mask == 0) return null;
        return .{ .kind = .end, .mask = mask };
    }
    if (directiveList(text, "ziglint-ignore")) |list| {
        const mask = parseRuleMask(list, 0);
        if (mask == 0) return null;
        return .{ .kind = .line, .mask = mask };
    }
    return null;
}

/// Returns the text after `name`, with the optional `:` removed. Null when the
/// comment does not start with that directive name.
fn directiveList(text: []const u8, name: []const u8) ?[]const u8 {
    if (!std.mem.startsWith(u8, text, name)) return null;
    var rest = text[name.len..];
    rest = std.mem.trimStart(u8, rest, " \t");
    if (rest.len > 0 and rest[0] == ':') rest = rest[1..];
    return rest;
}

/// Reads a rule list separated by commas or whitespace. `all` means every rule,
/// and unknown names are ignored so a typo silences nothing. An empty list
/// yields `empty_mask`. The existing `-- rationale` delimiter ends selection;
/// words in the explanation are never rule selectors.
fn parseRuleMask(text: []const u8, empty_mask: u64) u64 {
    const trimmed = std.mem.trim(u8, text, " \t\r");
    if (trimmed.len == 0) return empty_mask;

    var mask: u64 = 0;
    var words = std.mem.tokenizeAny(u8, text, ", \t\r");
    while (words.next()) |word| {
        if (std.mem.eql(u8, word, "--")) break;
        if (std.ascii.eqlIgnoreCase(word, "all")) return all_rules_mask;
        if (stdx.enums.stringToEnum(rules.Rule, word)) |rule| mask |= ruleMask(rule);
    }
    return mask;
}

fn getLineText(self: *Linter, line: usize) []const u8 {
    const line_start = if (line == 0) 0 else blk: {
        var newlines: usize = 0;
        for (self.source, 0..) |c, i| {
            if (c == '\n') {
                newlines += 1;
                if (newlines == line) break :blk i + 1;
            }
        }
        break :blk self.source.len;
    };

    const line_end = for (self.source[line_start..], line_start..) |c, i| {
        if (c == '\n') break i;
    } else self.source.len;

    return self.source[line_start..line_end];
}

/// Copies a fix list into memory the linter frees at deinit.
fn ownFixes(self: *Linter, fixes: []const Fix) []const Fix {
    const owned = self.allocator.dupe(Fix, fixes) catch return &.{};
    self.allocated_fixes.append(self.allocator, owned) catch {
        self.allocator.free(owned);
        return &.{};
    };
    return owned;
}

/// Deletes a declaration that sits on its own lines, including the trailing
/// newline. A declaration that shares a line with other code gets no fix:
/// deleting part of a line is not a mechanical edit.
fn declarationDeletionFixes(self: *Linter, node: Ast.Node.Index) []const Fix {
    const first = self.tree.firstToken(node);
    const last = self.tree.lastToken(node);
    if (first > last) return &.{};

    const start = self.tree.tokenStart(first);
    var end = self.tree.tokenStart(last) + self.tree.tokenSlice(last).len;
    if (start >= end or end > self.source.len) return &.{};

    // For a variable declaration the last token is the initializer, so the
    // statement terminator sits just past it.
    var probe = end;
    while (probe < self.source.len and (self.source[probe] == ' ' or self.source[probe] == '\t')) probe += 1;
    if (probe < self.source.len and self.source[probe] == ';') end = probe + 1;

    var line_start = start;
    while (line_start > 0 and self.source[line_start - 1] != '\n') line_start -= 1;

    var line_end = end;
    while (line_end < self.source.len and self.source[line_end] != '\n') line_end += 1;

    for (self.source[line_start..start]) |c| {
        if (c != ' ' and c != '\t') return &.{};
    }
    for (self.source[end..line_end]) |c| {
        if (c != ' ' and c != '\t' and c != '\r') return &.{};
    }
    if (line_end < self.source.len) line_end += 1;

    const edits = [1]Fix{.{ .start = @intCast(line_start), .end = @intCast(line_end), .replacement = "" }};
    return self.ownFixes(&edits);
}

pub fn diagnosticCount(self: *const Linter, rule: rules.Rule) usize {
    var count: usize = 0;
    for (self.diagnostics.items) |d| {
        if (d.rule == rule) count += 1;
    }
    return count;
}

/// Void-map bookkeeping (seen identifiers, public/imported types). The lint
/// pass must survive OOM, so put failures are swallowed here, once.
fn track(self: *Linter, map: *std.StringHashMapUnmanaged(void), key: []const u8) void {
    // ziglint-ignore: Z026 -- bookkeeping must survive OOM mid-lint
    map.put(self.allocator, key, {}) catch {};
}

/// Diagnostic-context strings are freed at deinit; registering one must
/// survive OOM the same way.
fn trackContext(self: *Linter, context: []const u8) void {
    // ziglint-ignore: Z026 -- bookkeeping must survive OOM mid-lint
    self.allocated_contexts.append(self.allocator, context) catch {};
}

fn report(self: *Linter, loc: Ast.Location, rule: rules.Rule, context: []const u8) void {
    self.reportWithFixes(loc, rule, context, &.{});
}

fn reportWithFixes(self: *Linter, loc: Ast.Location, rule: rules.Rule, context: []const u8, fixes: []const Fix) void {
    // A file that does not parse is unchecked, whatever its comments ask for.
    if (rule != .Z003 and self.isIgnored(loc.line, rule)) return;

    const line: u32 = @intCast(loc.line + 1);
    const column: u32 = @intCast(loc.column + 1);

    // One diagnostic per rule, site, and subject. A signature that names the
    // same private type twice (`a: Hidden, b: Hidden`) reported the function
    // twice, which reads as two separate findings at one location.
    for (self.diagnostics.items) |existing| {
        if (existing.rule == rule and
            existing.line == line and
            existing.column == column and
            std.mem.eql(u8, existing.context, context)) return;
    }

    self.diagnostics.append(self.allocator, .{
        .path = self.path,
        .line = line,
        .column = column,
        .rule = rule,
        .context = context,
        .fixes = fixes,
        // ziglint-ignore: Z026 -- on OOM the diagnostic is dropped, not the pass
    }) catch {};
}

/// Lints `source` without semantics and checks the number of findings of each
/// rule that `expected` names, such as `.{ .Z007 = 1 }`.
fn expectFindings(comptime expected: anytype, source: [:0]const u8) !void {
    var linter: Linter = .init(testing.allocator, source, "test.zig", null);
    defer linter.deinit();
    linter.lint();
    inline for (@typeInfo(@TypeOf(expected)).@"struct".field_names) |name| {
        try testing.expectEqual(@as(usize, @field(expected, name)), linter.diagnosticCount(@field(rules.Rule, name)));
    }
}

test "Z003: detect parse error" {
    var linter: Linter = .init(testing.allocator, "const x = ", "test.zig", null);
    defer linter.deinit();
    linter.lint();
    try testing.expect(linter.diagnostics.items.len > 0);
    try testing.expectEqual(rules.Rule.Z003, linter.diagnostics.items[0].rule);
    try testing.expect(linter.diagnostics.items[0].context.len > 0);
}

test "Z003: valid code no parse error" {
    try expectFindings(.{ .Z003 = 0 }, "const x: u32 = 42;");
}

test "Z003: cannot be suppressed" {
    try expectFindings(.{ .Z003 = 1 }, "const x = ; // ziglint-ignore: Z003");
    try expectFindings(.{ .Z003 = 1 }, "// ziglint-ignore-start\nconst x = ;");
}

test "Z005: detect lowercase type function" {
    try expectFindings(.{ .Z005 = 1 }, "fn myType() type { return struct {}; }");
}

test "Z005: detect snake_case type function" {
    try expectFindings(.{ .Z005 = 1 }, "fn my_type() type { return struct {}; }");
}

test "Z005: allow PascalCase type function" {
    try expectFindings(.{ .Z005 = 0 }, "fn MyType() type { return struct {}; }");
}

test "Z005: allow PascalCase generic type function" {
    try expectFindings(.{ .Z005 = 0 }, "fn ArrayList(comptime T: type) type { return struct {}; }");
}

test "Z012: member-of-module type alias is imported, not private" {
    // `const Action = @import("actions.zig").Action;` — a file-local alias
    // to a type that is pub at its definition. 0.6.0 resolved the member
    // access to unknown and treated that as an authoritative "not
    // imported", flagging every pub fn using the alias (115 hits across
    // one migration alone).
    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();
    try tmp_dir.dir.writeFile(testing.io, .{
        .sub_path = "actions.zig",
        .data =
        \\pub const Action = struct { kind: u32 };
        ,
    });
    try tmp_dir.dir.writeFile(testing.io, .{
        .sub_path = "reducers.zig",
        .data =
        \\const Action = @import("actions.zig").Action;
        \\pub fn apply(action: Action) Action {
        \\    return action;
        \\}
        ,
    });
    const path = try tmp_dir.dir.realPathFileAlloc(testing.io, "reducers.zig", testing.allocator);
    defer testing.allocator.free(path);

    var graph = try ModuleGraph.init(testing.allocator, testing.io, path, null);
    defer graph.deinit();
    var resolver: TypeResolver = .init(testing.allocator, &graph);
    defer resolver.deinit();

    const source = try testing.allocator.dupeSentinel(u8, graph.getModule(path).?.source, 0);
    defer testing.allocator.free(source);

    var linter: Linter = .initWithSemantics(
        testing.allocator,
        source,
        path,
        &resolver,
        path,
        null,
    );
    defer linter.deinit();
    linter.lint();
    try testing.expectEqual(0, linter.diagnosticCount(.Z012));
}

test "Z012: bare module-name import falls back to syntax" {
    // `@import("runtime")` — a build-declared module name. The module
    // graph resolves only std, builtin, and relative .zig imports, so the
    // resolver answers unknown; the syntactic import check must still run.
    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();
    try tmp_dir.dir.writeFile(testing.io, .{
        .sub_path = "runtime.zig",
        .data =
        \\pub const address = struct {
        \\    pub const Address = struct { host: []const u8 };
        \\};
        ,
    });
    try tmp_dir.dir.writeFile(testing.io, .{
        .sub_path = "listen_port.zig",
        .data =
        \\const Address = @import("runtime").address.Address;
        \\pub fn reserve(address: *Address) void {
        \\    _ = address;
        \\}
        ,
    });
    const path = try tmp_dir.dir.realPathFileAlloc(testing.io, "listen_port.zig", testing.allocator);
    defer testing.allocator.free(path);

    var graph = try ModuleGraph.init(testing.allocator, testing.io, path, null);
    defer graph.deinit();
    var resolver: TypeResolver = .init(testing.allocator, &graph);
    defer resolver.deinit();

    const source = try testing.allocator.dupeSentinel(u8, graph.getModule(path).?.source, 0);
    defer testing.allocator.free(source);

    var linter: Linter = .initWithSemantics(
        testing.allocator,
        source,
        path,
        &resolver,
        path,
        null,
    );
    defer linter.deinit();
    linter.lint();
    try testing.expectEqual(0, linter.diagnosticCount(.Z012));
}

test "Z012: pub fn returning @Struct alias is ok" {
    try expectFindings(.{ .Z012 = 0 },
        \\pub const Fields = @Struct(.auto, null, &.{}, &.{}, &.{});
        \\pub fn get() Fields {}
    );
}

test "Z012: pub fn returning @Vector alias is ok" {
    try expectFindings(.{ .Z012 = 0 },
        \\pub const Chunk = @Vector(4, u8);
        \\pub fn get() Chunk {}
    );
}

test "Z012: pub fn returning Self = @This() is ok" {
    try expectFindings(.{ .Z012 = 0 },
        \\pub const Self = @This();
        \\pub fn get() Self {}
    );
}

test "Z012: pub fn returning @TypeOf alias is ok" {
    try expectFindings(.{ .Z012 = 0 },
        \\fn probe() u32 { return 1; }
        \\pub const Ret = @TypeOf(probe());
        \\pub fn get() Ret {}
    );
}

test "inline ignore: single rule" {
    try expectFindings(.{ .Z014 = 0 }, "fn foo() void { const my_err = error{A}; _ = my_err; } // ziglint-ignore: Z014");
}

test "inline ignore: rationale tokens cannot expand the rule list" {
    try expectFindings(.{ .Z014 = 0, .Z031 = 1 }, "fn _plain() void { const my_err = error{A}; _ = my_err; } // ziglint-ignore: Z014");
    try expectFindings(.{ .Z014 = 0, .Z031 = 1 }, "fn _reasonAll() void { const my_err = error{A}; _ = my_err; } // ziglint-ignore: Z014 -- all cases need this");
    try expectFindings(.{ .Z014 = 0, .Z031 = 1 }, "fn _reasonRule() void { const my_err = error{A}; _ = my_err; } // ziglint-ignore: Z014 -- does not change Z031");
    try expectFindings(.{ .Z014 = 0, .Z031 = 0 }, "fn _explicit() void { const my_err = error{A}; _ = my_err; } // ziglint-ignore: Z014 Z031 -- intentional");
    try expectFindings(.{ .Z014 = 0, .Z031 = 0 }, "fn _explicitAll() void { const my_err = error{A}; _ = my_err; } // ziglint-ignore: all -- intentional wildcard");
    try expectFindings(.{ .Z014 = 1, .Z031 = 1 }, "fn _empty() void { const my_err = error{A}; _ = my_err; } // ziglint-ignore: -- all cases need this");
}

test "inline ignore: range rationale neither opens nor closes unrelated rules" {
    try expectFindings(.{ .Z014 = 1, .Z031 = 2 },
        \\// ziglint-ignore-start: Z014 -- all nested messages
        \\fn _inside() void { const my_err = error{A}; _ = my_err; }
        \\// ziglint-ignore-end: Z014 -- all nested messages
        \\fn _outside() void { const my_err = error{A}; _ = my_err; }
    );
    try expectFindings(.{ .Z014 = 2, .Z031 = 1 },
        \\// ziglint-ignore-start: Z031
        \\// ziglint-ignore-start: Z014
        \\fn _both() void { const my_err = error{A}; _ = my_err; }
        \\// ziglint-ignore-end: Z014 -- do not change Z031
        \\fn _stillIgnored() void { const my_err = error{A}; _ = my_err; }
        \\// ziglint-ignore-end: Z031
        \\fn _after() void { const my_err = error{A}; _ = my_err; }
    );
}

test "inline ignore: multiple rules" {
    try expectFindings(.{ .Z031 = 0, .Z014 = 0 }, "fn _myFunc() void { const my_err = error{A}; _ = my_err; } // ziglint-ignore: Z031 Z014");
}

test "inline ignore: only ignores specified rule" {
    try expectFindings(.{ .Z031 = 1, .Z014 = 0 }, "fn _myFunc() void {} // ziglint-ignore: Z014");
}

test "inline ignore: multiline - only affects that line" {
    try expectFindings(.{ .Z031 = 1 },
        \\fn _myFunc() void {} // ziglint-ignore: Z031
        \\fn _anotherBad() void {}
    );
}

test "inline ignore: preceding line comment" {
    try expectFindings(.{ .Z031 = 0 },
        \\// ziglint-ignore: Z031
        \\fn _myFunc() void {}
    );
}

test "inline ignore: preceding line only affects next line" {
    try expectFindings(.{ .Z031 = 1 },
        \\// ziglint-ignore: Z031
        \\fn _myFunc() void {}
        \\fn _anotherBad() void {}
    );
}

test "inline ignore: multiple preceding comment lines" {
    try expectFindings(.{ .Z031 = 0, .Z014 = 0 },
        \\// ziglint-ignore: Z031
        \\// ziglint-ignore: Z014
        \\fn _myFunc() void { const my_err = error{A}; _ = my_err; }
    );
}

test "inline ignore: multiple preceding with other comments" {
    try expectFindings(.{ .Z031 = 0, .Z014 = 0 },
        \\// ziglint-ignore: Z031
        \\// This function does something important
        \\// ziglint-ignore: Z014
        \\fn _myFunc() void { const my_err = error{A}; _ = my_err; }
    );
}

test "inline ignore: block suppresses everything inside" {
    try expectFindings(.{ .Z031 = 0 },
        \\// ziglint-ignore-start: Z031
        \\fn _badOne() void {}
        \\fn _badTwo() void {}
        \\// ziglint-ignore-end: Z031
    );
}

test "inline ignore: block does not extend past the end marker" {
    try expectFindings(.{ .Z031 = 1 },
        \\// ziglint-ignore-start: Z031
        \\fn _badOne() void {}
        \\// ziglint-ignore-end: Z031
        \\fn _badTwo() void {}
    );
}

test "inline ignore: unterminated block runs to the end of the file" {
    try expectFindings(.{ .Z031 = 0 },
        \\fn fine() void {}
        \\// ziglint-ignore-start: Z031
        \\fn _badOne() void {}
        \\fn _badTwo() void {}
    );
}

test "inline ignore: nested block closes only at the outer end" {
    try expectFindings(.{ .Z031 = 1 },
        \\// ziglint-ignore-start: Z031
        \\fn _badOne() void {}
        \\// ziglint-ignore-start: Z031
        \\fn _badTwo() void {}
        \\// ziglint-ignore-end: Z031
        \\fn _badThree() void {}
        \\// ziglint-ignore-end: Z031
        \\fn _badFour() void {}
    );
}

test "inline ignore: block accepts a rule list and all" {
    try expectFindings(.{ .Z031 = 0, .Z014 = 0 },
        \\// ziglint-ignore-start: Z031, Z014
        \\fn _badOne() void {}
        \\fn _badTwo() void { const my_err = error{A}; _ = my_err; }
        \\// ziglint-ignore-end: Z031, Z014
        \\// ziglint-ignore-start: all
        \\fn _badThree() void {}
        \\// ziglint-ignore-end: all
    );
}

test "inline ignore: a directive inside a string is not a directive" {
    try expectFindings(.{ .Z031 = 1 },
        \\fn f() void {
        \\    const s = "// ziglint-ignore: Z031";
        \\    _ = s;
        \\}
        \\fn _badName() void {}
    );
}

test "inline ignore: a directive inside a multiline string is not a directive" {
    try expectFindings(.{ .Z031 = 1 },
        \\fn f() void {
        \\    const s =
        \\        \\// ziglint-ignore: Z031
        \\    ;
        \\    _ = s;
        \\}
        \\fn _badName() void {}
    );
}

test "inline ignore: bare markers ignore every rule" {
    try expectFindings(.{ .Z031 = 1, .Z014 = 0 },
        \\// ziglint-ignore-start
        \\fn _badOne() void { const my_err = error{A}; _ = my_err; }
        \\// ziglint-ignore-end
        \\fn _badTwo() void {}
    );
}

test "inline ignore: an unknown rule silences nothing" {
    try expectFindings(.{ .Z031 = 1 },
        \\// ziglint-ignore-start: Z999
        \\fn _badOne() void {}
        \\// ziglint-ignore-end: Z999
    );
}

test "inline ignore: a bare single-line marker silences nothing" {
    try expectFindings(.{ .Z031 = 1 },
        \\fn _badOne() void {} // ziglint-ignore:
    );
}

test "Z007: duplicate import" {
    try expectFindings(.{ .Z007 = 1 },
        \\const std = @import("std");
        \\const std2 = @import("std");
        \\const x = std;
        \\const y = std2;
    );
}

test "Z007: different imports allowed" {
    try expectFindings(.{ .Z007 = 0 },
        \\const std = @import("std");
        \\const foo = @import("foo.zig");
        \\const x = std;
        \\const y = foo;
    );
}

test "Z007: multiple duplicates" {
    try expectFindings(.{ .Z007 = 2 },
        \\const std = @import("std");
        \\const std2 = @import("std");
        \\const std3 = @import("std");
        \\const x = std;
        \\const y = std2;
        \\const z = std3;
    );
}

test "Z009: file with top-level fields needs PascalCase name" {
    var linter: Linter = .init(testing.allocator, "foo: u32 = 0,", "my_module.zig", null);
    defer linter.deinit();
    linter.lint();
    try testing.expectEqual(1, linter.diagnostics.items.len);
    try testing.expectEqual(rules.Rule.Z009, linter.diagnostics.items[0].rule);
}

test "Z009: file with top-level fields and PascalCase name is ok" {
    var linter: Linter = .init(testing.allocator, "foo: u32 = 0,", "MyModule.zig", null);
    defer linter.deinit();
    linter.lint();
    try testing.expectEqual(0, linter.diagnostics.items.len);
}

test "Z009: file without top-level fields can be lowercase" {
    var linter: Linter = .init(testing.allocator, "const x: u32 = 0;", "main.zig", null);
    defer linter.deinit();
    linter.lint();
    try testing.expectEqual(0, linter.diagnosticCount(.Z009));
}

test "Z010: detect explicit struct in return" {
    try expectFindings(.{ .Z010 = 1 }, "fn foo() Foo { return Foo{}; }");
}

test "Z010: allow anonymous struct in return" {
    try expectFindings(.{ .Z010 = 0 }, "fn foo() Foo { return .{}; }");
}

test "Z010: detect explicit struct in function arg" {
    try expectFindings(.{ .Z010 = 1 }, "fn bar(x: Foo) void {} fn foo() void { bar(Foo{}); }");
}

test "Z010: allow anonymous struct in function arg" {
    try expectFindings(.{ .Z010 = 0 }, "fn bar(x: Foo) void {} fn foo() void { bar(.{}); }");
}

test "Z010: allow explicit struct in anytype function arg" {
    try expectFindings(.{ .Z010 = 0 },
        \\const Foo = struct {};
        \\fn consume(value: anytype) void { _ = value; }
        \\fn useFoo() void { consume(Foo{}); }
    );
}

test "Z010: allow explicit struct in generic function arg" {
    try expectFindings(.{ .Z010 = 0 },
        \\const Foo = struct {};
        \\fn consume(comptime T: type, value: T) void { _ = value; }
        \\fn useFoo() void { consume(Foo, Foo{}); }
    );
}

test "Z010: detect explicit enum in return" {
    try expectFindings(.{ .Z010 = 1 }, "fn foo() Mode { return Mode.fast; }");
}

test "Z010: allow merged error set members in return" {
    const source =
        \\pub const E = error{Oops} || error{};
        \\pub fn main() E!void {
        \\    return E.Oops;
        \\}
    ;
    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();
    try tmp_dir.dir.writeFile(testing.io, .{ .sub_path = "test.zig", .data = source });
    const path = try tmp_dir.dir.realPathFileAlloc(testing.io, "test.zig", testing.allocator);
    defer testing.allocator.free(path);

    var graph = try ModuleGraph.init(testing.allocator, testing.io, path, null);
    defer graph.deinit();
    var resolver: TypeResolver = .init(testing.allocator, &graph);
    defer resolver.deinit();

    var linter: Linter = .initWithSemantics(testing.allocator, source, path, &resolver, path, null);
    defer linter.deinit();
    linter.lint();
    try testing.expectEqual(0, linter.diagnosticCount(.Z010));
}

test "Z010: allow anonymous enum in return" {
    try expectFindings(.{ .Z010 = 0 }, "fn foo() Mode { return .fast; }");
}

test "Z010: allow field access on non-type (self.field)" {
    try expectFindings(.{ .Z010 = 0 }, "fn foo(self: *Self) u32 { return self.value; }");
}

/// A standard library with one deprecation of every shape the real one has.
const deprecated_std = [_][2][]const u8{
    .{
        "std.zig",
        \\pub const Build = @import("Build.zig");
        \\pub const Io = struct {
        \\    pub const path = fs.path;
        \\};
        \\/// Deprecated; use `lang`.
        \\pub const builtin = lang;
        \\pub const lang = @import("lang.zig");
        \\pub const fs = @import("fs.zig");
        \\pub const mem = @import("mem.zig");
        \\pub const zig = @import("zig.zig");
        \\/// Deprecated; use `List`.
        \\pub const OldList = List;
        \\/// Default initialization of this struct is deprecated; use `.empty` instead.
        \\pub fn List(comptime T: type) type {
        \\    return struct { items: []T };
        \\}
    },
    .{ "lang.zig", "pub const Mode = enum { debug };" },
    .{
        "Build.zig",
        \\/// Deprecated in favor of `dependencyLazy`.
        \\pub fn lazyDependency(b: *@This()) void { _ = b; }
    },
    .{
        "fs.zig",
        \\/// Deprecated, use `std.Io.path`.
        \\pub const path = @import("path.zig");
    },
    .{
        "path.zig",
        \\pub fn basename(path: []const u8) []const u8 { return path; }
        \\/// Deprecated in favor of `resolveAlloc`.
        \\pub fn resolve() void {}
    },
    .{
        "mem.zig",
        \\pub const Allocator = @import("Allocator.zig");
        \\/// Deprecated in favor of `find`.
        \\pub const indexOf = find;
        \\pub fn find() void {}
    },
    .{
        "Allocator.zig",
        \\/// Deprecated in favor of `dupeSentinel`
        \\/// Copies `m` to newly allocated memory.
        \\pub fn dupeZ(a: @This()) void { _ = a; }
    },
    .{
        "zig.zig",
        \\pub const Color = enum {
        \\    auto,
        \\    /// Deprecated: use fromEnvironment instead
        \\    pub fn get() Color { return .auto; }
        \\};
    },
};

test "Z011: uses of deprecated declarations" {
    const cases = [_]struct { usize, [:0]const u8 }{
        // Of this file: a function, a method, a type function in any type
        // position, and a method behind operators.
        .{ 1, "/// Deprecated: use b\nfn a() void {}\nfn c() void { a(); }" },
        .{ 1, "const A = struct {\n    /// Deprecated: use b\n    fn old(self: *A) bool { return self.x; }\n};\nfn c(a: *A, y: bool) void { _ = y and a.old(); }" },
        .{ 1, "const A = struct {\n    /// Deprecated: use b\n    fn old(self: *A) ?u8 { return self.x; }\n};\nfn c(a: *A) void { const x = a.old() orelse return; _ = x; }" },
        .{ 1, "const A = struct {\n    /// Deprecated: use b\n    fn old(self: *A) void { _ = self; }\n};\nconst a: *A = undefined;\nfn c() void { a.old(); }" },
        .{ 4, "/// Deprecated: use New\nfn Old(T: type) type { return T; }\nconst S = struct { f: Old(u8) };\nfn f(x: Old(u8)) ?Old(u8) { return x; }\nconst arr = [_]type{Old(u8)};" },
        .{ 1, "/// Deprecated: use New\nfn a() void {}\nconst b = a;\nfn c() void { b(); }" },
        .{ 0, "/// Takes a deprecated format.\nfn a() void {}\nfn c() void { a(); }" },
        // Of std: an alias, a type, a namespace, a value, each once.
        .{ 1, "const std = @import(\"std\");\nconst x = std.mem.indexOf();" },
        .{ 1, "const std = @import(\"std\");\nconst Old = std.OldList;\nconst x: Old(u8) = undefined;\nconst y: Old(u8) = undefined;" },
        .{ 1, "const std = @import(\"std\");\nconst x = std.fs.path.basename(\"a/b\");" },
        .{ 1, "const std = @import(\"std\");\nconst x = std.zig.Color.get();" },
        .{ 1, "const x: @import(\"std\").builtin.Mode = .debug;" },
        // Through an alias, a parameter, a local and a field.
        .{ 1, "const std = @import(\"std\");\nconst Io = std.Io;\nconst x = Io.path.resolve();" },
        .{ 1, "const std = @import(\"std\");\npub fn build(b: *std.Build) void { b.lazyDependency(); }" },
        .{ 1, "const mem = @import(\"std\").mem;\nfn f(g: mem.Allocator) void { const a: mem.Allocator = g; a.dupeZ(); }" },
        .{ 1, "const mem = @import(\"std\").mem;\ngpa: mem.Allocator,\nfn f(self: *@This()) void { self.gpa.dupeZ(); }" },
        // The replacement, the namespace's new home, and names that only look like std's.
        .{ 0, "const std = @import(\"std\");\nconst x = std.mem.find();\nconst y: std.List(u8) = undefined;\nconst z = std.Io.path.basename(\"a\");" },
        .{ 0, "const A = struct { b: B };\nconst B = struct { builtin: u8 };\nconst a: A = undefined;\nconst x = a.b.builtin;" },
    };

    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();
    try tmp_dir.dir.createDirPath(testing.io, "lib/std");
    for (deprecated_std) |file| {
        const sub_path = try Io.Dir.path.join(testing.allocator, &.{ "lib/std", file[0] });
        defer testing.allocator.free(sub_path);
        try tmp_dir.dir.writeFile(testing.io, .{ .sub_path = sub_path, .data = file[1] });
    }
    const zig_lib_path = try tmp_dir.dir.realPathFileAlloc(testing.io, "lib", testing.allocator);
    defer testing.allocator.free(zig_lib_path);

    for (cases) |case| {
        errdefer print("in:\n{s}\n", .{case[1]});
        try testing.expectEqual(case[0], try findingsWithStd(.Z011, case[1], tmp_dir.dir, zig_lib_path));
        try expectFindings(.{ .Z011 = 0 }, case[1]);
    }
}

test "deprecationLine finds the announcement and keeps a diagnostic to one line" {
    const announced = [_][2][]const u8{
        .{ "Deprecated in favor of `dupeSentinel`\nCopies `m` to newly allocated memory.", "Deprecated in favor of `dupeSentinel`" },
        .{ "Summary\nDeprecated in favor of X\nMore.", "Deprecated in favor of X" },
        .{ "deprecated; use X instead", "deprecated; use X instead" },
        .{ "This function is deprecated; use X", "This function is deprecated; use X" },
    };
    for (announced) |case| try testing.expectEqualStrings(case[1], deprecationLine(case[0]).?);
    const current = [_][]const u8{
        "This function is useful",
        "This function is not deprecated",
        "Handles deprecated data formats",
        "deprecation details",
        "deprecated values are kept for old readers",
        "Default initialization of this struct is deprecated; use `.empty` instead.",
    };
    for (current) |doc| try testing.expectEqual(null, deprecationLine(doc));
}

test "Z012: pub fn returning private type" {
    try expectFindings(.{ .Z012 = 1 },
        \\const Private = struct {};
        \\pub fn getPrivate() Private { return .{}; }
    );
}

test "Z012: pub fn accepting private type parameter" {
    try expectFindings(.{ .Z012 = 1 },
        \\const Private = struct {};
        \\pub fn usePrivate(p: Private) void { _ = p; }
    );
}

test "Z012: pub fn returning optional private type" {
    try expectFindings(.{ .Z012 = 1 },
        \\const Private = struct {};
        \\pub fn maybePrivate() ?Private { return null; }
    );
}

test "Z012: pub fn returning error union with private type" {
    try expectFindings(.{ .Z012 = 1 },
        \\const Private = struct {};
        \\pub fn getPrivateOrError() !Private {
        \\    if (false) return error.Fail;
        \\    return .{};
        \\}
    );
}

test "Z015: pub fn returning private error set" {
    try expectFindings(.{ .Z015 = 1 },
        \\const Oom = error{OutOfMemory};
        \\pub fn doThing() Oom!void {
        \\    return error.OutOfMemory;
        \\}
    );
}

test "Z015: pub error set merged with || is public" {
    // Composed error sets (`A || B || error{...}`) are pub const type decls;
    // they were never added to public_types, so every use read as private.
    try expectFindings(.{ .Z015 = 0 },
        \\const frame = @import("frame.zig");
        \\pub const ParseError = frame.EncodeError || error{ Unexpected };
        \\pub fn parse() ParseError!void {}
    );
}

test "Z015: pub error set merged from named aliases is public" {
    try expectFindings(.{ .Z015 = 0 },
        \\pub const AcceptError = error{ Bad };
        \\pub const FlightError = error{ Worse };
        \\pub const HandleError = AcceptError || FlightError;
        \\pub fn handle() HandleError!void {}
    );
}

test "Z015: runtime boolean || is not a type decl" {
    // A non-pub `||` expression of runtime values must not sneak into
    // public_types; the exposed set below is still private.
    try expectFindings(.{ .Z015 = 1 },
        \\const ready = true;
        \\const done = ready || false;
        \\const Set = error{Bad};
        \\pub fn f() Set!void {}
    );
}

test "Z012: pub fn returning public type is ok" {
    try expectFindings(.{ .Z012 = 0 },
        \\pub const Public = struct {};
        \\pub fn getPublic() Public { return .{}; }
    );
}

test "Z012: pub fn using pub type from enclosing struct is ok" {
    try expectFindings(.{ .Z012 = 0 },
        \\const Foo = struct {
        \\    pub const Inner = struct {};
        \\    pub fn a(i: Inner) void { _ = i; }
        \\    pub fn getInner() Inner { return .{}; }
        \\};
    );
}

test "Z012: pub fn using non-pub type from enclosing struct is error" {
    try expectFindings(.{ .Z012 = 1 },
        \\pub const Foo = struct {
        \\    const Inner = struct {};
        \\    pub fn a(i: Inner) void { _ = i; }
        \\};
    );
}

test "Z012: pub fn in nested container using outer pub types is ok" {
    // Methods of Connection.Io reference types pub in the *outer* container
    // (Connection, and Io itself); only the immediate container was searched.
    try expectFindings(.{ .Z012 = 0 },
        \\pub const Connection = struct {
        \\    pub const Config = struct { retries: u32 };
        \\    pub const Io = struct {
        \\        pub fn get(self: Io, cfg: Config) Config {
        \\            _ = self;
        \\            return cfg;
        \\        }
        \\    };
        \\};
    );
}

test "Z012: pub fn in nested container using outer non-pub type is error" {
    var linter: Linter = .init(testing.allocator,
        \\pub const Connection = struct {
        \\    const Hidden = struct {};
        \\    pub const Io = struct {
        \\        pub fn get(h: Hidden) Hidden {
        \\            return h;
        \\        }
        \\    };
        \\};
    , "test.zig", null);
    defer linter.deinit();
    linter.lint();
    // One diagnostic: the return and the parameter name the same type at the
    // same site, and reporting both reads as two separate findings.
    try testing.expectEqual(1, linter.diagnosticCount(.Z012));
}

test "Z012: pub fn exposing private type through pointer is error" {
    try expectFindings(.{ .Z012 = 1 },
        \\const Hidden = struct {};
        \\pub fn take(h: *Hidden) void { _ = h; }
    );
}

test "Z012: pub fn exposing private type through slice and array is error" {
    try expectFindings(.{ .Z012 = 2 },
        \\const Hidden = struct {};
        \\pub fn take(h: []Hidden) void { _ = h; }
        \\pub fn takeArr(h: [4]Hidden) void { _ = h; }
    );
}

test "Z012: self receiver pointer in non-pub container is ok" {
    try expectFindings(.{ .Z012 = 0 },
        \\const Foo = struct {
        \\    pub fn bar(self: *Foo) void { _ = self; }
        \\};
    );
}

test "Z012: non-pub container self reference by value is ok" {
    try expectFindings(.{ .Z012 = 0 },
        \\const Foo = struct {
        \\    pub fn bar(s: Foo) Foo { return s; }
        \\};
    );
}

test "Z012: pub fn in tagged union using sibling pub type is ok" {
    // getContainerMembers only handled struct-shaped containers, so types
    // pub inside a union(enum) were invisible to the ancestor search.
    try expectFindings(.{ .Z012 = 0 },
        \\pub const State = union(enum) {
        \\    idle,
        \\    pub const Close = struct { backend: bool = false };
        \\    pub fn extract(self: *const State) Close {
        \\        _ = self;
        \\        return .{};
        \\    }
        \\};
    );
}

test "Z012: a type the caller passes, and a container behind an if, are ok" {
    try expectFindings(.{ .Z012 = 0 }, "pub fn f(Int: anytype, max: Int) Int { return max; }");
    try expectFindings(.{ .Z012 = 0 }, "const A = if (linux) struct {\n    pub fn f(a: A) void { _ = a; }\n} else struct {};");
}

test "Z012: members of a container built inside a function are ok" {
    try expectFindings(.{ .Z012 = 0 }, "pub fn List(comptime T: type) type {\n    const Node = struct { x: T };\n    return struct {\n        pub fn f(t: T) ?*Node { _ = t; return null; }\n    };\n}");
}

test "Z012: Self alias of @This() in enclosing container is ok" {
    try expectFindings(.{ .Z012 = 0 },
        \\const Addr = struct {
        \\    const Self = @This();
        \\    port: u16,
        \\    pub fn format(self: Self) void { _ = self; }
        \\};
    );
}

test "getContainerMembers: members outlive the call" {
    // Regression: getContainerMembers kept the [2]Index buffer in its own
    // frame and returned a slice into it — a dangling slice once the frame
    // died. FullContainerDecl only backs <=2-member containers with the
    // caller's buffer, so this read garbage node indices on stacks where
    // the region was reused (CI crashed in nodeTag). Callers now own the
    // buffer; this test clobbers the callee's dead region and then reads
    // the members.
    var linter: Linter = .init(testing.allocator,
        \\const Foo = struct {
        \\    const Inner = struct {};
        \\    pub fn a(i: Inner) void { _ = i; }
        \\};
    , "test.zig", null);
    defer linter.deinit();
    linter.lint();

    // Foo's container is the root var decl's init node.
    const root_decl = linter.tree.rootDecls()[0];
    const var_decl = linter.tree.fullVarDecl(root_decl) orelse
        return error.TestUnexpectedResult;
    const container = var_decl.ast.init_node.unwrap() orelse
        return error.TestUnexpectedResult;

    var buf: [2]Ast.Node.Index = undefined;
    const members = linter.getContainerMembers(container, &buf) orelse
        return error.TestUnexpectedResult;
    try testing.expectEqual(@as(usize, 2), members.len);

    // Reuse the stack the callee's dead frame occupied.
    const junk: [4096]u8 = @splat(0xAA);
    std.mem.doNotOptimizeAway(junk[0]);

    for (members) |member| {
        // Must stay a real node: garbage reads panic out of bounds here.
        _ = linter.tree.nodeTag(member);
    }
    const first = linter.tree.fullVarDecl(members[0]) orelse
        return error.TestUnexpectedResult;
    try testing.expectEqualStrings(
        "Inner",
        linter.tree.tokenSlice(first.ast.mut_token + 1),
    );
}

test "Z012: pub fn returning builtin type is ok" {
    try expectFindings(.{ .Z012 = 0 },
        \\pub fn getValue() u32 { return 42; }
    );
}

test "Z012: pub fn returning pub alias of arbitrary-width int is ok" {
    // Zig integers take any width; `u40` is a primitive, so `Code` is a type
    // decl, not a private type the caller cannot name.
    try expectFindings(.{ .Z012 = 0 },
        \\pub const Code = u40;
        \\pub const Wire = [5]u8;
        \\pub fn pack(code: *const Wire) Code {
        \\    var value: u40 = 0;
        \\    for (code) |byte| value = (value << 8) | byte;
        \\    return value;
        \\}
    );
}

test "Z012: private alias of primitive is ok" {
    // Aliases are transparent: callers write `u7` and `f64` directly, so a
    // non-pub alias exposes nothing private.
    try expectFindings(.{ .Z012 = 0 },
        \\const Code = u40;
        \\const Wid = u7;
        \\const Real = f64;
        \\pub fn code() Code { return 0; }
        \\pub fn width() Wid { return 1; }
        \\pub fn scale() Real { return 1; }
    );
}

test "Z012: private alias wrapping a primitive is ok" {
    try expectFindings(.{ .Z012 = 0 },
        \\const Bytes = []const u8;
        \\const MaybeCode = ?u40;
        \\const Wire = *const [5]u8;
        \\pub fn read(b: Bytes) MaybeCode { _ = b; return 0; }
        \\pub fn wire() Wire { return undefined; }
    );
}

test "Z012: private alias of alias of primitive is ok" {
    try expectFindings(.{ .Z012 = 0 },
        \\const Code = u40;
        \\const Short = Code;
        \\pub fn code() Short { return 0; }
    );
}

test "Z012: alias inside struct to primitive is ok" {
    try expectFindings(.{ .Z012 = 0 },
        \\pub const Proto = struct {
        \\    const Wire = [5]u8;
        \\    const Code = u40;
        \\    pub fn pack(code: *const Wire) Code {
        \\        _ = code;
        \\        return 0;
        \\    }
        \\};
    );
}

test "Z012: private alias wrapping a private type is error" {
    // The wrapper is builtin-shaped, but the element type is not nameable by
    // callers, so the exposure is still real.
    try expectFindings(.{ .Z012 = 1 },
        \\const Hidden = struct {};
        \\const Wrapped = [2]Hidden;
        \\pub fn getWrapped() Wrapped { return undefined; }
    );
}

test "isArbitraryWidthInt recognises Zig integer spellings" {
    try testing.expect(isArbitraryWidthInt("u1"));
    try testing.expect(isArbitraryWidthInt("u40"));
    try testing.expect(isArbitraryWidthInt("i127"));
    try testing.expect(!isArbitraryWidthInt("u"));
    try testing.expect(!isArbitraryWidthInt("usize"));
    try testing.expect(!isArbitraryWidthInt("u8x"));
    try testing.expect(!isArbitraryWidthInt("f64"));
}

/// Lints `source` as `test.zig` with a module graph behind it, matching what
/// the CLI does. The semantic path answers differently from the syntactic
/// fallback for local aliases, so Z012 needs coverage on both.
fn lintWithSemantics(rule: rules.Rule, source: [:0]const u8) !usize {
    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();
    return findingsWithStd(rule, source, tmp_dir.dir, null);
}

fn findingsWithStd(rule: rules.Rule, source: [:0]const u8, dir: Io.Dir, zig_lib_path: ?[]const u8) !usize {
    try dir.writeFile(testing.io, .{ .sub_path = "test.zig", .data = source });
    const path = try dir.realPathFileAlloc(testing.io, "test.zig", testing.allocator);
    defer testing.allocator.free(path);

    var graph = try ModuleGraph.init(testing.allocator, testing.io, path, zig_lib_path);
    defer graph.deinit();
    var resolver: TypeResolver = .init(testing.allocator, &graph);
    defer resolver.deinit();

    var linter: Linter = .initWithSemantics(testing.allocator, source, path, &resolver, path, null);
    defer linter.deinit();
    linter.lint();
    return linter.diagnosticCount(rule);
}

test "Z012: local alias of private type is flagged with semantics" {
    // The resolver answers `user_type` with this module's own path for a local
    // container decl. Reading that as an import excused every such alias.
    try testing.expectEqual(1, try lintWithSemantics(.Z012,
        \\const Hidden = struct {};
        \\const Alias = Hidden;
        \\pub fn getAlias() Alias { return .{}; }
    ));
}

test "Z012: local alias of pub type is ok with semantics" {
    try testing.expectEqual(0, try lintWithSemantics(.Z012,
        \\pub const Bar = struct { v: u8 };
        \\const Foo = Bar;
        \\pub fn getFoo() Foo { return .{ .v = 0 }; }
    ));
}

test "Z012: local alias of primitive is ok with semantics" {
    try testing.expectEqual(0, try lintWithSemantics(.Z012,
        \\const Code = u40;
        \\pub fn pack() Code { return 0; }
    ));
}

test "Z012: alias of nested private type is flagged with semantics" {
    // The resolver answers a field access on a user type as a std_type path,
    // which read as an import and excused the alias.
    try testing.expectEqual(1, try lintWithSemantics(.Z012,
        \\pub const Outer = struct {
        \\    const Inner = struct { v: u8 };
        \\};
        \\const Hidden = Outer.Inner;
        \\pub fn make() Hidden { return .{ .v = 0 }; }
    ));
}

test "Z012: alias of nested pub type is ok" {
    try expectFindings(.{ .Z012 = 0 },
        \\pub const Outer = struct {
        \\    pub const Pub = struct { v: u8 };
        \\};
        \\const Shown = Outer.Pub;
        \\pub fn make() Shown { return .{ .v = 0 }; }
    );
}

test "Z012: alias of nested private type is flagged" {
    try expectFindings(.{ .Z012 = 1 },
        \\pub const Outer = struct {
        \\    const Inner = struct { v: u8 };
        \\};
        \\const Hidden = Outer.Inner;
        \\pub fn make() Hidden { return .{ .v = 0 }; }
    );
}

test "Z012: nested private type in signature is flagged" {
    try expectFindings(.{ .Z012 = 1 },
        \\pub const Outer = struct {
        \\    const Inner = struct { v: u8 };
        \\};
        \\pub fn make() Outer.Inner { return .{ .v = 0 }; }
    );
}

test "Z012: nested pub type in signature is ok" {
    try expectFindings(.{ .Z012 = 0 },
        \\pub const Outer = struct {
        \\    pub const Pub = struct { v: u8 };
        \\};
        \\pub fn make() Outer.Pub { return .{ .v = 0 }; }
    );
}

test "Z012: nested pub type under a private root is flagged" {
    try expectFindings(.{ .Z012 = 1 },
        \\const Priv = struct {
        \\    pub const Pub = struct { v: u8 };
        \\};
        \\pub fn make() Priv.Pub { return .{ .v = 0 }; }
    );
}

test "Z012: qualified std path in signature stays clean" {
    try expectFindings(.{ .Z012 = 0 },
        \\const std = @import("std");
        \\pub fn dump(writer: std.fs.File.Writer) void { _ = writer; }
    );
}

test "Z012: alias of C ABI primitive is ok" {
    // `c_uint` is a primitive, so `UINT` names nothing private.
    try expectFindings(.{ .Z012 = 0 },
        \\pub const UINT = c_uint;
        \\pub fn setCp(cp: UINT) void { _ = cp; }
    );
}

test "Z012: one diagnostic per function, not per mention" {
    try expectFindings(.{ .Z012 = 1 },
        \\const Hidden = struct {};
        \\pub fn f(a: Hidden, b: Hidden) void { _ = a; _ = b; }
    );
}

test "Z012: non-pub fn returning private type is ok" {
    try expectFindings(.{ .Z012 = 0 },
        \\const Private = struct {};
        \\fn getPrivate() Private { return .{}; }
    );
}

test "Z012: generic parameter with comptime T: type is ok" {
    try expectFindings(.{ .Z012 = 0 },
        \\pub fn genericFn(comptime T: type) T { return undefined; }
    );
}

test "Z012: pub fn returning public pointer type alias is ok" {
    try expectFindings(.{ .Z012 = 0 },
        \\pub const Queue = *anyopaque;
        \\pub fn getMain() Queue { return undefined; }
    );
}

test "Z012: pub fn returning public comptime block type is ok" {
    try expectFindings(.{ .Z012 = 0 },
        \\pub const Key = key: { break :key u32; };
        \\pub fn getKey() Key { return 0; }
    );
}

test "Z012: pub fn returning public switch type alias is ok" {
    try expectFindings(.{ .Z012 = 0 },
        \\pub const MyType = switch (true) { true => u32, false => i32 };
        \\pub fn getValue() MyType { return 0; }
    );
}

test "Z012: pub fn returning public generic type instantiation is ok" {
    try expectFindings(.{ .Z012 = 0 },
        \\const std = @import("std");
        \\pub const MyList = std.ArrayList(u32);
        \\pub fn getList() MyList { return undefined; }
    );
}

test "Z012: pub fn returning public field access type alias is ok" {
    try expectFindings(.{ .Z012 = 0 },
        \\const std = @import("std");
        \\pub const Allocator = std.mem.Allocator;
        \\pub fn getAllocator() Allocator { return undefined; }
    );
}

test "Z012: pub fn returning public error set is ok" {
    try expectFindings(.{ .Z012 = 0 },
        \\pub const MyError = error{ OutOfMemory, InvalidInput };
        \\pub fn toInt(err: MyError) u32 { _ = err; return 0; }
    );
}

test "Z012: pub fn returning public if expression type is ok" {
    try expectFindings(.{ .Z012 = 0 },
        \\pub const MyType = if (true) u32 else i32;
        \\pub fn getValue() MyType { return 0; }
    );
}

test "Z013: detect unused import" {
    try expectFindings(.{ .Z013 = 1 },
        \\const foo = @import("foo.zig");
    );
}

test "Z013: import used via field access is ok" {
    try expectFindings(.{ .Z013 = 0 },
        \\const std = @import("std");
        \\const mem = std.mem;
    );
}

test "Z013: discarded import at root should warn" {
    try expectFindings(.{ .Z013 = 1 },
        \\const _ = @import("foo.zig");
    );
}

test "Z013: discarded import in test block is ok" {
    try expectFindings(.{ .Z013 = 0 },
        \\test {
        \\    _ = @import("foo.zig");
        \\}
    );
}

test "Z013: pub re-export is not unused" {
    try expectFindings(.{ .Z013 = 0 },
        \\pub const foo = @import("foo.zig");
    );
}

test "Z013: import used as identifier is ok" {
    try expectFindings(.{ .Z013 = 0 },
        \\const foo = @import("foo.zig");
        \\const bar = foo;
    );
}

test "Z014: detect snake_case error set" {
    try expectFindings(.{ .Z014 = 1 }, "const my_error = error{OutOfMemory};");
}

test "Z014: allow PascalCase error set" {
    try expectFindings(.{ .Z014 = 0 }, "const Oom = error{OutOfMemory};");
}

test "Z016: detect compound assert with and" {
    var linter: Linter = .init(testing.allocator,
        \\const std = @import("std");
        \\fn foo() void {
        \\    std.debug.assert(a and b);
        \\}
    , "test.zig", null);
    defer linter.deinit();
    linter.lint();
    var found = false;
    for (linter.diagnostics.items) |d| {
        if (d.rule == rules.Rule.Z016) {
            found = true;
            try testing.expectEqualStrings("and", d.context);
        }
    }
    try testing.expect(found);
}

test "Z016: assert with or is ok (different semantics)" {
    try expectFindings(.{ .Z016 = 0 },
        \\const assert = @import("std").debug.assert;
        \\fn foo() void {
        \\    assert(x or y);
        \\}
    );
}

test "Z016: simple assert is ok" {
    try expectFindings(.{ .Z016 = 0 },
        \\const std = @import("std");
        \\fn foo() void {
        \\    std.debug.assert(a);
        \\}
    );
}

test "Z016: user-defined assert is not rewritten" {
    try expectFindings(.{ .Z016 = 0 },
        \\fn assert(value: bool) void { _ = value; }
        \\fn check(a: bool, b: bool) void { assert(a and b); }
    );
}

test "Z016: user-defined assert method is not rewritten" {
    try expectFindings(.{ .Z016 = 0 },
        \\const Recorder = struct { fn assert(value: bool) void { _ = value; } };
        \\fn check(a: bool, b: bool) void { Recorder.assert(a and b); }
    );
}

test "Z016: detect std debug assert alias" {
    try expectFindings(.{ .Z016 = 1 },
        \\const assert = @import("std").debug.assert;
        \\fn check(a: bool, b: bool) void { assert(a and b); }
    );
}

test "Z025: detect catch return" {
    try expectFindings(.{ .Z025 = 1 },
        \\fn foo() !u32 {
        \\    return bar() catch |err| return err;
        \\}
    );
}

test "Z025: allow catch with different body" {
    try expectFindings(.{ .Z025 = 0 },
        \\fn foo() !u32 {
        \\    return bar() catch |err| {
        \\        log.err("{}", .{err});
        \\        return err;
        \\    };
        \\}
    );
}

test "Z025: allow catch without payload" {
    try expectFindings(.{ .Z025 = 0 },
        \\fn foo() !u32 {
        \\    return bar() catch return;
        \\}
    );
}

test "Z025: allow catch returning different value" {
    try expectFindings(.{ .Z025 = 0 },
        \\fn foo() !u32 {
        \\    return bar() catch |err| return error.Other;
        \\}
    );
}

test "Z025: detect catch return in assignment context" {
    try expectFindings(.{ .Z025 = 1 },
        \\fn foo() !u32 {
        \\    const x = bar() catch |err| return err;
        \\    return x;
        \\}
    );
}

test "Z025: allow catch with discard payload" {
    try expectFindings(.{ .Z025 = 0 },
        \\fn foo() !u32 {
        \\    return bar() catch |_| return error.Other;
        \\}
    );
}

test "Z025: no false positive on clean code" {
    try expectFindings(.{ .Z025 = 0 },
        \\fn foo() !u32 {
        \\    return try bar();
        \\}
    );
}

test "Z026: detect empty catch block" {
    try expectFindings(.{ .Z026 = 1 },
        \\fn foo() void {
        \\    bar() catch {};
        \\}
    );
}

test "Z026: detect empty catch with payload" {
    try expectFindings(.{ .Z026 = 1 },
        \\fn foo() void {
        \\    bar() catch |_| {};
        \\}
    );
}

test "Z026: allow catch in defer" {
    try expectFindings(.{ .Z026 = 0 },
        \\fn foo() void {
        \\    defer dir.deleteTree("tmp") catch {};
        \\    defer flush() catch {};
        \\    defer writer.flush() catch |err| log.warn("{t}", .{err});
        \\}
    );
}

test "Z026: a deferred flush loses output" {
    try expectFindings(.{ .Z026 = 2 },
        \\fn foo() void {
        \\    defer writer.flush() catch {};
        \\    defer file_writer.interface.flush() catch {};
        \\}
    );
}

test "parent map: every argument of a wide call has the call as its parent" {
    var linter: Linter = .init(testing.allocator,
        \\fn f() void {
        \\    g(1, 2, 3, 4, 5, 6, 7, 8, 9, 10);
        \\}
    , "test.zig", null);
    defer linter.deinit();
    linter.lint();

    var call: ?Ast.Node.Index = null;
    for (0..linter.tree.nodes.len) |i| {
        const candidate: Ast.Node.Index = @fromBackingInt(@intCast(i));
        switch (linter.tree.nodeTag(candidate)) {
            .call, .call_comma => call = candidate,
            else => {},
        }
    }
    const call_node = call orelse return error.NoCallInSource;

    var buf: [1]Ast.Node.Index = undefined;
    const full = linter.tree.fullCall(&buf, call_node).?;
    try testing.expectEqual(@as(usize, 10), full.ast.params.len);

    // The ninth and tenth arguments used to be dropped: ChildList held eight
    // and refused the rest without saying so.
    for (full.ast.params) |param| {
        try testing.expectEqual(call_node, linter.parent_map[@backingInt(param)].unwrap().?);
    }
}

test "Z026: allow catch in errdefer" {
    try expectFindings(.{ .Z026 = 0 },
        \\fn foo() void {
        \\    errdefer writer.flush() catch {};
        \\}
    );
}

test "Z026: allow non-empty catch" {
    try expectFindings(.{ .Z026 = 0 },
        \\fn foo() void {
        \\    bar() catch |err| {
        \\        log.err("{}", .{err});
        \\    };
        \\}
    );
}

test "Z026: allow catch with @panic" {
    try expectFindings(.{ .Z026 = 0 },
        \\fn foo() void {
        \\    bar() catch |err| {
        \\        @panic("unexpected");
        \\    };
        \\}
    );
}

test "Z026: allow catch with unreachable" {
    try expectFindings(.{ .Z026 = 0 },
        \\fn foo() void {
        \\    bar() catch |err| {
        \\        unreachable;
        \\    };
        \\}
    );
}

test "Z026: no false positive on clean code" {
    try expectFindings(.{ .Z026 = 0 },
        \\fn foo() void {
        \\    try bar();
        \\}
    );
}

test "Z026: detect multiple empty catches" {
    try expectFindings(.{ .Z026 = 2 },
        \\fn foo() void {
        \\    bar() catch {};
        \\    baz() catch {};
        \\}
    );
}

test "Z027: flag instance accessing const" {
    const source =
        \\const Foo = struct {
        \\    field: u32,
        \\    const bar = 42;
        \\};
        \\const instance: Foo = .{ .field = 0 };
        \\pub fn main() void {
        \\    _ = instance.bar;
        \\}
    ;

    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();

    try tmp_dir.dir.writeFile(testing.io, .{ .sub_path = "test.zig", .data = source });
    const path = try tmp_dir.dir.realPathFileAlloc(testing.io, "test.zig", testing.allocator);
    defer testing.allocator.free(path);

    var graph = try ModuleGraph.init(testing.allocator, testing.io, path, null);
    defer graph.deinit();

    var resolver: TypeResolver = .init(testing.allocator, &graph);
    defer resolver.deinit();

    var linter: Linter = .initWithSemantics(testing.allocator, source, path, &resolver, path, null);
    defer linter.deinit();

    linter.lint();

    var found = false;
    for (linter.diagnostics.items) |d| {
        if (d.rule == rules.Rule.Z027) {
            found = true;
            break;
        }
    }
    try testing.expect(found);
}

test "Z027: flag instance accessing static fn" {
    const source =
        \\const Foo = struct {
        \\    field: u32,
        \\    fn staticFn() void {}
        \\};
        \\const instance: Foo = .{ .field = 0 };
        \\pub fn main() void {
        \\    instance.staticFn();
        \\}
    ;

    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();

    try tmp_dir.dir.writeFile(testing.io, .{ .sub_path = "test.zig", .data = source });
    const path = try tmp_dir.dir.realPathFileAlloc(testing.io, "test.zig", testing.allocator);
    defer testing.allocator.free(path);

    var graph = try ModuleGraph.init(testing.allocator, testing.io, path, null);
    defer graph.deinit();

    var resolver: TypeResolver = .init(testing.allocator, &graph);
    defer resolver.deinit();

    var linter: Linter = .initWithSemantics(testing.allocator, source, path, &resolver, path, null);
    defer linter.deinit();

    linter.lint();

    var found = false;
    for (linter.diagnostics.items) |d| {
        if (d.rule == rules.Rule.Z027) {
            found = true;
            break;
        }
    }
    try testing.expect(found);
}

test "Z027: allow instance method call" {
    const source =
        \\const Foo = struct {
        \\    field: u32,
        \\    fn getField(self: *@This()) u32 {
        \\        return self.field;
        \\    }
        \\};
        \\const instance: Foo = .{ .field = 0 };
        \\pub fn main() void {
        \\    _ = instance.getField();
        \\}
    ;

    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();

    try tmp_dir.dir.writeFile(testing.io, .{ .sub_path = "test.zig", .data = source });
    const path = try tmp_dir.dir.realPathFileAlloc(testing.io, "test.zig", testing.allocator);
    defer testing.allocator.free(path);

    var graph = try ModuleGraph.init(testing.allocator, testing.io, path, null);
    defer graph.deinit();

    var resolver: TypeResolver = .init(testing.allocator, &graph);
    defer resolver.deinit();

    var linter: Linter = .initWithSemantics(testing.allocator, source, path, &resolver, path, null);
    defer linter.deinit();

    linter.lint();

    for (linter.diagnostics.items) |d| {
        if (d.rule == rules.Rule.Z027) {
            try testing.expect(false);
        }
    }
}

test "Z027: allow field access" {
    const source =
        \\const Foo = struct {
        \\    field: u32,
        \\};
        \\const instance: Foo = .{ .field = 0 };
        \\pub fn main() void {
        \\    _ = instance.field;
        \\}
    ;

    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();

    try tmp_dir.dir.writeFile(testing.io, .{ .sub_path = "test.zig", .data = source });
    const path = try tmp_dir.dir.realPathFileAlloc(testing.io, "test.zig", testing.allocator);
    defer testing.allocator.free(path);

    var graph = try ModuleGraph.init(testing.allocator, testing.io, path, null);
    defer graph.deinit();

    var resolver: TypeResolver = .init(testing.allocator, &graph);
    defer resolver.deinit();

    var linter: Linter = .initWithSemantics(testing.allocator, source, path, &resolver, path, null);
    defer linter.deinit();

    linter.lint();

    for (linter.diagnostics.items) |d| {
        if (d.rule == rules.Rule.Z027) {
            try testing.expect(false);
        }
    }
}

test "Z027: allow type-level access" {
    const source =
        \\const Foo = struct {
        \\    field: u32,
        \\    const bar = 42;
        \\};
        \\pub fn main() void {
        \\    _ = Foo.bar;
        \\}
    ;

    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();

    try tmp_dir.dir.writeFile(testing.io, .{ .sub_path = "test.zig", .data = source });
    const path = try tmp_dir.dir.realPathFileAlloc(testing.io, "test.zig", testing.allocator);
    defer testing.allocator.free(path);

    var graph = try ModuleGraph.init(testing.allocator, testing.io, path, null);
    defer graph.deinit();

    var resolver: TypeResolver = .init(testing.allocator, &graph);
    defer resolver.deinit();

    var linter: Linter = .initWithSemantics(testing.allocator, source, path, &resolver, path, null);
    defer linter.deinit();

    linter.lint();

    for (linter.diagnostics.items) |d| {
        if (d.rule == rules.Rule.Z027) {
            try testing.expect(false);
        }
    }
}

test "Z027: no warning without semantic context" {
    try expectFindings(.{ .Z027 = 0 },
        \\const Foo = struct {
        \\    const bar = 42;
        \\};
        \\const instance: Foo = .{};
        \\pub fn main() void {
        \\    _ = instance.bar;
        \\}
    );
}

test "Z027: allow method with Self receiver" {
    const source =
        \\const Foo = struct {
        \\    const Self = @This();
        \\    field: u32,
        \\    fn getField(self: *Self) u32 {
        \\        return self.field;
        \\    }
        \\};
        \\const instance: Foo = .{ .field = 0 };
        \\pub fn main() void {
        \\    _ = instance.getField();
        \\}
    ;

    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();

    try tmp_dir.dir.writeFile(testing.io, .{ .sub_path = "test.zig", .data = source });
    const path = try tmp_dir.dir.realPathFileAlloc(testing.io, "test.zig", testing.allocator);
    defer testing.allocator.free(path);

    var graph = try ModuleGraph.init(testing.allocator, testing.io, path, null);
    defer graph.deinit();

    var resolver: TypeResolver = .init(testing.allocator, &graph);
    defer resolver.deinit();

    var linter: Linter = .initWithSemantics(testing.allocator, source, path, &resolver, path, null);
    defer linter.deinit();

    linter.lint();

    for (linter.diagnostics.items) |d| {
        if (d.rule == rules.Rule.Z027) {
            try testing.expect(false);
        }
    }
}

test "Z027: allow method with named type receiver" {
    const source =
        \\const Foo = struct {
        \\    field: u32,
        \\    fn getField(self: *Foo) u32 {
        \\        return self.field;
        \\    }
        \\};
        \\const instance: Foo = .{ .field = 0 };
        \\pub fn main() void {
        \\    _ = instance.getField();
        \\}
    ;

    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();

    try tmp_dir.dir.writeFile(testing.io, .{ .sub_path = "test.zig", .data = source });
    const path = try tmp_dir.dir.realPathFileAlloc(testing.io, "test.zig", testing.allocator);
    defer testing.allocator.free(path);

    var graph = try ModuleGraph.init(testing.allocator, testing.io, path, null);
    defer graph.deinit();

    var resolver: TypeResolver = .init(testing.allocator, &graph);
    defer resolver.deinit();

    var linter: Linter = .initWithSemantics(testing.allocator, source, path, &resolver, path, null);
    defer linter.deinit();

    linter.lint();

    for (linter.diagnostics.items) |d| {
        if (d.rule == rules.Rule.Z027) {
            try testing.expect(false);
        }
    }
}

test "Z018: detect redundant @as in call arg" {
    try expectFindings(.{ .Z018 = 1 },
        \\fn foo(x: u32) void {
        \\    _ = x;
        \\}
        \\pub fn main() void {
        \\    foo(@as(u32, 1));
        \\}
    );
}

test "Z018: allow @as with different type in call arg" {
    try expectFindings(.{ .Z018 = 0 },
        \\fn foo(x: u32) void {
        \\    _ = x;
        \\}
        \\pub fn main() void {
        \\    foo(@as(u16, 1));
        \\}
    );
}

test "Z018: detect redundant @as in array init" {
    try expectFindings(.{ .Z018 = 1 },
        \\pub fn main() void {
        \\    const xs = [_]u32{@as(u32, 1)};
        \\    _ = xs;
        \\}
    );
}

test "Z018: allow @as with different type in array init" {
    try expectFindings(.{ .Z018 = 0 },
        \\pub fn main() void {
        \\    const xs = [_]u32{@as(u16, 1)};
        \\    _ = xs;
        \\}
    );
}

test "Z018: detect redundant @as in method call arg" {
    const source =
        \\const MyType = struct {
        \\    value: u32,
        \\    pub fn setValue(self: *@This(), v: u32) void {
        \\        self.value = v;
        \\    }
        \\};
        \\const instance: MyType = .{ .value = 0 };
        \\pub fn main() void {
        \\    instance.setValue(@as(u32, 42));
        \\}
    ;

    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();

    try tmp_dir.dir.writeFile(testing.io, .{ .sub_path = "test.zig", .data = source });
    const path = try tmp_dir.dir.realPathFileAlloc(testing.io, "test.zig", testing.allocator);
    defer testing.allocator.free(path);

    var graph = try ModuleGraph.init(testing.allocator, testing.io, path, null);
    defer graph.deinit();

    var resolver: TypeResolver = .init(testing.allocator, &graph);
    defer resolver.deinit();

    var linter: Linter = .initWithSemantics(testing.allocator, source, path, &resolver, path, null);
    defer linter.deinit();

    linter.lint();

    try testing.expectEqual(1, linter.diagnosticCount(.Z018));
}

test "Z018: multiple args with redundant @as" {
    try expectFindings(.{ .Z018 = 2 },
        \\fn bar(a: u32, b: u32) void {
        \\    _ = a;
        \\    _ = b;
        \\}
        \\pub fn main() void {
        \\    bar(@as(u32, 1), @as(u32, 2));
        \\}
    );
}

test "Z018: detect redundant @as in struct field init" {
    try expectFindings(.{ .Z018 = 1 },
        \\const Foo = struct {
        \\    x: u32,
        \\    y: u32,
        \\};
        \\pub fn main() void {
        \\    const f: Foo = .{ .x = @as(u32, 1), .y = 2 };
        \\    _ = f;
        \\}
    );
}

test "Z018: allow @as with different type in struct field init" {
    try expectFindings(.{ .Z018 = 0 },
        \\const Foo = struct {
        \\    x: u32,
        \\};
        \\pub fn main() void {
        \\    const f: Foo = .{ .x = @as(u16, 1) };
        \\    _ = f;
        \\}
    );
}

test "Z018: detect redundant @as in explicit struct init" {
    try expectFindings(.{ .Z018 = 1 },
        \\const Foo = struct {
        \\    x: u32,
        \\};
        \\pub fn main() void {
        \\    const f = Foo{ .x = @as(u32, 1) };
        \\    _ = f;
        \\}
    );
}

test "Z018: no false positive on clean call args" {
    try expectFindings(.{ .Z018 = 0 },
        \\fn foo(x: u32) void {
        \\    _ = x;
        \\}
        \\pub fn main() void {
        \\    foo(42);
        \\}
    );
}

test "Z018: skip unresolvable function call" {
    try expectFindings(.{ .Z018 = 0 },
        \\pub fn main() void {
        \\    unknown_fn(@as(u32, 1));
        \\}
    );
}

test "Z018: skip call with anytype param" {
    try expectFindings(.{ .Z018 = 0 },
        \\fn foo(x: anytype) void {
        \\    _ = x;
        \\}
        \\pub fn main() void {
        \\    foo(@as(u32, 1));
        \\}
    );
}

test "Z018: detect multiple redundant @as in array init" {
    try expectFindings(.{ .Z018 = 2 },
        \\pub fn main() void {
        \\    const xs = [_]u32{ @as(u32, 1), @as(u32, 2), 3 };
        \\    _ = xs;
        \\}
    );
}

test "Z018: skip array init without type annotation" {
    try expectFindings(.{ .Z018 = 0 },
        \\pub fn main() void {
        \\    const xs = .{ @as(u32, 1), @as(u32, 2) };
        \\    _ = xs;
        \\}
    );
}

test "Z018: detect in sized array init" {
    try expectFindings(.{ .Z018 = 2 },
        \\pub fn main() void {
        \\    const xs = [2]u32{ @as(u32, 1), @as(u32, 2) };
        \\    _ = xs;
        \\}
    );
}

test "Z018: skip struct init without known type" {
    try expectFindings(.{ .Z018 = 0 },
        \\pub fn main() void {
        \\    const f = .{ .x = @as(u32, 1) };
        \\    _ = f;
        \\}
    );
}

test "Z018: detect multiple redundant @as in struct fields" {
    try expectFindings(.{ .Z018 = 2 },
        \\const Foo = struct {
        \\    x: u32,
        \\    y: u32,
        \\};
        \\pub fn main() void {
        \\    const f: Foo = .{ .x = @as(u32, 1), .y = @as(u32, 2) };
        \\    _ = f;
        \\}
    );
}

test "Z018: skip struct field with unknown type in container" {
    try expectFindings(.{ .Z018 = 0 },
        \\pub fn main() void {
        \\    const f: UnknownType = .{ .x = @as(u32, 1) };
        \\    _ = f;
        \\}
    );
}

test "Z018: mixed match and mismatch in call args" {
    try expectFindings(.{ .Z018 = 1 },
        \\fn foo(a: u32, b: u16) void {
        \\    _ = a;
        \\    _ = b;
        \\}
        \\pub fn main() void {
        \\    foo(@as(u32, 1), @as(u32, 2));
        \\}
    );
}

test "Z030: detect missing self.* = undefined in deinit" {
    try expectFindings(.{ .Z030 = 1 },
        \\const Foo = struct {
        \\    a: u32,
        \\    fn deinit(self: *Foo) void {
        \\        _ = self;
        \\    }
        \\};
    );
}

test "Z030: declaration-line contract leaves unrelated diagnostics active" {
    try expectFindings(.{ .Z030 = 3, .Z031 = 1 },
        \\const std = @import("std");
        \\const Terminal = struct {
        \\    terminated: bool,
        \\    fn deinit(self: *Terminal) void { self.terminated = true; } fn _adjacent() void {} // ziglint-ignore: Z030 -- terminal state fixture
        \\};
        \\const NotAnnotated = struct {
        \\    fn deinit(self: *NotAnnotated) void {
        \\        _ = self;
        \\    }
        \\};
        \\const AfterDestroy = struct {
        \\    fn deinit(self: *AfterDestroy, a: std.mem.Allocator) void {
        \\        a.destroy(self);
        \\        self.* = undefined;
        \\    }
        \\};
        \\const DeferredAfterDestroy = struct {
        \\    fn deinit(self: *DeferredAfterDestroy, a: std.mem.Allocator) void {
        \\        defer self.* = undefined;
        \\        a.destroy(self);
        \\    }
        \\};
    );
}

test "Z030: allow deinit with self.* = undefined at end" {
    try expectFindings(.{ .Z030 = 0 },
        \\const Foo = struct {
        \\    a: u32,
        \\    fn deinit(self: *Foo) void {
        \\        self.a = 0;
        \\        self.* = undefined;
        \\    }
        \\};
    );
}

test "Z030: allow deinit that destroys self" {
    try expectFindings(.{ .Z030 = 0 },
        \\const Foo = struct {
        \\    fn deinit(self: *Foo, allocator: Allocator) void {
        \\        allocator.destroy(self);
        \\    }
        \\};
    );
}

test "Z030: allow invalidation before destroying self" {
    try expectFindings(.{ .Z030 = 0 },
        \\const Foo = struct {
        \\    fn deinit(self: *Foo, allocator: Allocator) void {
        \\        self.* = undefined;
        \\        allocator.destroy(self);
        \\    }
        \\};
    );
}

test "Z030: reject invalidation after destroying self" {
    try expectFindings(.{ .Z030 = 1 },
        \\const Foo = struct {
        \\    fn deinit(self: *Foo, allocator: Allocator) void {
        \\        allocator.destroy(self);
        \\        self.* = undefined;
        \\    }
        \\};
    );
}

test "Z030: reject deferred invalidation when destroying self" {
    try expectFindings(.{ .Z030 = 1 },
        \\const Foo = struct {
        \\    fn deinit(self: *Foo, allocator: Allocator) void {
        \\        defer self.* = undefined;
        \\        allocator.destroy(self);
        \\    }
        \\};
    );
}

test "Z030: reject deferred invalidation when statements follow self destruction" {
    try expectFindings(.{ .Z030 = 1 },
        \\const Foo = struct {
        \\    fn deinit(self: *Foo, allocator: Allocator) void {
        \\        defer self.* = undefined;
        \\        allocator.destroy(self);
        \\        cleanup();
        \\    }
        \\};
    );
}

test "Z030: reject deferred invalidation with self destruction in nested branch" {
    try expectFindings(.{ .Z030 = 1 },
        \\const Foo = struct {
        \\    fn deinit(self: *Foo, allocator: Allocator, condition: bool) void {
        \\        if (condition) {
        \\            defer self.* = undefined;
        \\            allocator.destroy(self);
        \\            return;
        \\        }
        \\        allocator.destroy(self);
        \\    }
        \\};
    );
}

test "Z030: reject invalidation after conditional self destruction" {
    try expectFindings(.{ .Z030 = 1 },
        \\const Foo = struct {
        \\    fn deinit(self: *Foo, allocator: Allocator, condition: bool) void {
        \\        if (condition) allocator.destroy(self);
        \\        self.* = undefined;
        \\    }
        \\};
    );
}

test "Z030: allow return after branch destroys self" {
    try expectFindings(.{ .Z030 = 0 },
        \\const Foo = struct {
        \\    fn deinit(self: *Foo, allocator: Allocator, condition: bool) void {
        \\        if (condition) {
        \\            allocator.destroy(self);
        \\            return;
        \\        }
        \\        allocator.destroy(self);
        \\    }
        \\};
    );
}

test "Z030: allow deinit with defer self.* = undefined" {
    try expectFindings(.{ .Z030 = 0 },
        \\const Foo = struct {
        \\    a: u32,
        \\    fn deinit(self: *Foo) void {
        \\        defer self.* = undefined;
        \\        cleanup();
        \\    }
        \\};
    );
}

test "Z030: detect early return without defer" {
    try expectFindings(.{ .Z030 = 1 },
        \\const Foo = struct {
        \\    a: u32,
        \\    fn deinit(self: *Foo) void {
        \\        if (self.a == 0) return;
        \\        self.* = undefined;
        \\    }
        \\};
    );
}

test "Z030: allow early return with defer" {
    try expectFindings(.{ .Z030 = 0 },
        \\const Foo = struct {
        \\    a: u32,
        \\    fn deinit(self: *Foo) void {
        \\        defer self.* = undefined;
        \\        if (self.a == 0) return;
        \\        cleanup();
        \\    }
        \\};
    );
}

test "Z030: allow early return after branch invalidation" {
    try expectFindings(.{ .Z030 = 0 },
        \\const Foo = struct {
        \\    a: u32,
        \\    fn deinit(self: *Foo) void {
        \\        if (self.a == 0) {
        \\            self.* = undefined;
        \\            return;
        \\        }
        \\        self.* = undefined;
        \\    }
        \\};
    );
}

test "Z030: skip non-pointer receiver deinit" {
    try expectFindings(.{ .Z030 = 0 },
        \\const Foo = struct {
        \\    a: u32,
        \\    fn deinit(self: Foo) void {
        \\        _ = self;
        \\    }
        \\};
    );
}

test "Z030: skip non-deinit functions" {
    try expectFindings(.{ .Z030 = 0 },
        \\const Foo = struct {
        \\    a: u32,
        \\    fn close(self: *Foo) void {
        \\        _ = self;
        \\    }
        \\};
    );
}

test "Z030: handle different self parameter names" {
    try expectFindings(.{ .Z030 = 0 },
        \\const Foo = struct {
        \\    a: u32,
        \\    fn deinit(s: *Foo) void {
        \\        s.* = undefined;
        \\    }
        \\};
    );
}

test "Z030: diagnostic uses receiver parameter name" {
    var linter: Linter = .init(testing.allocator,
        \\const Foo = struct {
        \\    fn deinit(value: *Foo) void { _ = value; }
        \\};
    , "test.zig", null);
    defer linter.deinit();
    linter.lint();
    try testing.expectEqual(1, linter.diagnosticCount(.Z030));
    for (linter.diagnostics.items) |diagnostic| {
        if (diagnostic.rule == .Z030) {
            try testing.expectEqualStrings("value\x00", diagnostic.context);
        }
    }
}

test "Z031: detect underscore prefix in function" {
    try expectFindings(.{ .Z031 = 1 }, "fn _privateFunc() void {}");
}

test "Z031: detect underscore prefix in variable" {
    try expectFindings(.{ .Z031 = 1 }, "const _privateVar: u32 = undefined;");
}

test "Z031: allow single underscore discard" {
    try expectFindings(.{ .Z031 = 0 }, "const _ = 42;");
}

test "Z031: allow double underscore prefix" {
    try expectFindings(.{ .Z031 = 0 }, "const __builtin = 42;");
}

test "Z031: allow normal names" {
    try expectFindings(.{ .Z031 = 0 }, "fn myFunc() void {}");
}

test "Z034: detect print with literal and empty args" {
    try expectFindings(.{ .Z034 = 1 },
        \\const std = @import("std");
        \\fn render(writer: *std.Io.Writer) std.Io.Writer.Error!void {
        \\    try writer.print("hello\n", .{});
        \\}
    );
}

test "Z034: detect multiline literal" {
    try expectFindings(.{ .Z034 = 1 },
        \\const std = @import("std");
        \\fn render(writer: *std.Io.Writer) std.Io.Writer.Error!void {
        \\    try writer.print(
        \\        \\hello
        \\        \\world
        \\    , .{});
        \\}
    );
}

test "Z034: detect escaped braces" {
    try expectFindings(.{ .Z034 = 1 },
        \\const std = @import("std");
        \\fn render(writer: *std.Io.Writer) std.Io.Writer.Error!void {
        \\    try writer.print("{{}}", .{});
        \\}
    );
}

test "Z034: detect Io alias" {
    try expectFindings(.{ .Z034 = 1 },
        \\const std = @import("std");
        \\const Io = std.Io;
        \\fn render(writer: *Io.Writer) !void {
        \\    try writer.print("hello", .{});
        \\}
    );
}

test "Z034: detect top-level typed writer" {
    try expectFindings(.{ .Z034 = 1 },
        \\const std = @import("std");
        \\var out: *std.Io.Writer = undefined;
        \\fn render() !void {
        \\    try out.print("hello", .{});
        \\}
    );
}

test "Z034: detect self.writer field" {
    try expectFindings(.{ .Z034 = 1 },
        \\const std = @import("std");
        \\const Renderer = struct {
        \\    writer: *std.Io.Writer,
        \\    fn render(self: *Renderer) !void {
        \\        try self.writer.print("hello", .{});
        \\    }
        \\};
    );
}

test "Z034: allow format placeholders" {
    try expectFindings(.{ .Z034 = 0 },
        \\const std = @import("std");
        \\fn render(writer: *std.Io.Writer) !void {
        \\    try writer.print("{s}", .{"x"});
        \\}
    );
}

test "Z034: allow non-empty args" {
    try expectFindings(.{ .Z034 = 0 },
        \\const std = @import("std");
        \\fn render(writer: *std.Io.Writer) !void {
        \\    try writer.print("hello", .{1});
        \\}
    );
}

test "Z034: allow writeAll" {
    try expectFindings(.{ .Z034 = 0 },
        \\const std = @import("std");
        \\fn render(writer: *std.Io.Writer) !void {
        \\    try writer.writeAll("hello");
        \\}
    );
}

test "Z034: allow std.debug.print" {
    try expectFindings(.{ .Z034 = 0 },
        \\const std = @import("std");
        \\fn render() void {
        \\    std.debug.print("hello", .{});
        \\}
    );
}

test "Z034: allow non-writer print method" {
    try expectFindings(.{ .Z034 = 0 },
        \\const std = @import("std");
        \\fn render(stringify: *std.json.Stringify) !void {
        \\    try stringify.print("hello", .{});
        \\}
    );
}

test "Z034: allow anytype receiver" {
    try expectFindings(.{ .Z034 = 0 },
        \\fn render(writer: anytype) !void {
        \\    try writer.print("hello", .{});
        \\}
    );
}

test "Z034: detect call in switch prong" {
    try expectFindings(.{ .Z034 = 2 },
        \\const std = @import("std");
        \\fn render(writer: *std.Io.Writer, value: u32) !void {
        \\    switch (value) {
        \\        1 => try writer.print("one", .{}),
        \\        else => try writer.print("other", .{}),
        \\    }
        \\}
    );
}

test "Z034: detect annotated local writer" {
    try expectFindings(.{ .Z034 = 1 },
        \\const std = @import("std");
        \\fn render() !void {
        \\    var writer: *std.Io.Writer = undefined;
        \\    try writer.print("hello", .{});
        \\}
    );
}

test "Z034: detect local writer alias" {
    try expectFindings(.{ .Z034 = 1 },
        \\const std = @import("std");
        \\fn render() !void {
        \\    const Writer = std.Io.Writer;
        \\    var writer: *Writer = undefined;
        \\    try writer.print("hello", .{});
        \\}
    );
}

test "Z034: alias declared past the eighth statement still resolves" {
    // The block walk used to read its statements through an eight-slot child
    // list, so the alias below was invisible and the rule went quiet.
    try expectFindings(.{ .Z034 = 1 },
        \\const std = @import("std");
        \\fn render() !void {
        \\    const a0 = 0;
        \\    const a1 = 1;
        \\    const a2 = 2;
        \\    const a3 = 3;
        \\    const a4 = 4;
        \\    const a5 = 5;
        \\    const a6 = 6;
        \\    const a7 = 7;
        \\    const a8 = 8;
        \\    const Writer = std.Io.Writer;
        \\    var writer: *Writer = undefined;
        \\    try writer.print("hello", .{});
        \\}
    );
}

test "Z034: local binding shadows writer alias" {
    try expectFindings(.{ .Z034 = 0 },
        \\const std = @import("std");
        \\const Writer = std.Io.Writer;
        \\fn render() !void {
        \\    const Writer = struct {};
        \\    var writer: *Writer = undefined;
        \\    try writer.print("hello", .{});
        \\}
    );
}

test "Z036: detect expect(std.mem.startsWith(u8, ...))" {
    var linter: Linter = .init(testing.allocator,
        \\const std = @import("std");
        \\test "startsWith" {
        \\    const actual: []const u8 = "hello";
        \\    try std.testing.expect(std.mem.startsWith(u8, actual, "he"));
        \\}
    , "test.zig", null);
    defer linter.deinit();
    linter.lint();
    try testing.expectEqual(1, linter.diagnosticCount(.Z036));
    try testing.expectEqualStrings("startsWith", linter.diagnostics.items[0].context);
}

test "Z036: detect expect(std.mem.endsWith(u8, ...))" {
    var linter: Linter = .init(testing.allocator,
        \\const std = @import("std");
        \\test "endsWith" {
        \\    const actual: []const u8 = "hello";
        \\    try std.testing.expect(std.mem.endsWith(u8, actual, "lo"));
        \\}
    , "test.zig", null);
    defer linter.deinit();
    linter.lint();
    try testing.expectEqual(1, linter.diagnosticCount(.Z036));
    try testing.expectEqualStrings("endsWith", linter.diagnostics.items[0].context);
}

test "Z036: detect expect(std.mem.eql(u8, ...))" {
    var linter: Linter = .init(testing.allocator,
        \\const std = @import("std");
        \\test "eql u8" {
        \\    const actual: []const u8 = "hello";
        \\    try std.testing.expect(std.mem.eql(u8, actual, "hello"));
        \\}
    , "test.zig", null);
    defer linter.deinit();
    linter.lint();
    try testing.expectEqual(1, linter.diagnosticCount(.Z036));
    try testing.expectEqualStrings("eql_u8", linter.diagnostics.items[0].context);
}

test "Z036: detect expect(std.mem.eql(T, ...)) for non-u8 slices" {
    var linter: Linter = .init(testing.allocator,
        \\const std = @import("std");
        \\test "eql slice" {
        \\    const a = [_]u32{ 1, 2 };
        \\    try std.testing.expect(std.mem.eql(u32, &a, &.{ 1, 2 }));
        \\}
    , "test.zig", null);
    defer linter.deinit();
    linter.lint();
    try testing.expectEqual(1, linter.diagnosticCount(.Z036));
    try testing.expectEqualStrings("eql_slice", linter.diagnostics.items[0].context);
}

test "Z036: detect expect(std.meta.eql(...))" {
    var linter: Linter = .init(testing.allocator,
        \\const std = @import("std");
        \\test "meta eql" {
        \\    try std.testing.expect(std.meta.eql(1, 1));
        \\}
    , "test.zig", null);
    defer linter.deinit();
    linter.lint();
    try testing.expectEqual(1, linter.diagnosticCount(.Z036));
    try testing.expectEqualStrings("meta_eql", linter.diagnostics.items[0].context);
}

test "Z036: detect expect(std.math.approxEqAbs/Rel(...))" {
    var linter: Linter = .init(testing.allocator,
        \\const std = @import("std");
        \\test "approx" {
        \\    const x: f64 = 1.0;
        \\    try std.testing.expect(std.math.approxEqAbs(f64, x, 1.0, 1e-6));
        \\    try std.testing.expect(std.math.approxEqRel(f64, x, 1.0, 1e-6));
        \\}
    , "test.zig", null);
    defer linter.deinit();
    linter.lint();
    try testing.expectEqual(2, linter.diagnosticCount(.Z036));
    try testing.expectEqualStrings("approxEqAbs", linter.diagnostics.items[0].context);
    try testing.expectEqualStrings("approxEqRel", linter.diagnostics.items[1].context);
}

test "Z036: detect through top-level aliases" {
    try expectFindings(.{ .Z036 = 2 },
        \\const std = @import("std");
        \\const testing = std.testing;
        \\const expect = testing.expect;
        \\const mem = std.mem;
        \\const startsWith = mem.startsWith;
        \\
        \\test "aliases" {
        \\    const actual: []const u8 = "hello";
        \\    try testing.expect(mem.eql(u8, actual, "hello"));
        \\    try expect(startsWith(u8, actual, "he"));
        \\}
    );
}

test "Z036: detect through local alias" {
    var linter: Linter = .init(testing.allocator,
        \\const std = @import("std");
        \\test "local alias" {
        \\    const mem = std.mem;
        \\    try std.testing.expect(mem.eql(u8, "a", "a"));
        \\}
    , "test.zig", null);
    defer linter.deinit();
    linter.lint();
    try testing.expectEqual(1, linter.diagnosticCount(.Z036));
    try testing.expectEqualStrings("eql_u8", linter.diagnostics.items[0].context);
}

test "Z036: local binding shadows top-level alias" {
    try expectFindings(.{ .Z036 = 0 },
        \\const std = @import("std");
        \\const mem = std.mem;
        \\
        \\test "local mem shadows the alias" {
        \\    const mem = struct {
        \\        fn eql(a: u8, b: u8, c: u8) bool {
        \\            return a == b and b == c;
        \\        }
        \\    };
        \\    try std.testing.expect(mem.eql(1, 1, 1));
        \\}
    );
}

test "Z036: detect parenthesized argument" {
    try expectFindings(.{ .Z036 = 1 },
        \\const std = @import("std");
        \\test "grouped" {
        \\    const actual: []const u8 = "hello";
        \\    try std.testing.expect((std.mem.eql(u8, actual, "hello")));
        \\}
    );
}

test "Z036: allow negated comparisons and compound expressions" {
    try expectFindings(.{ .Z036 = 0 },
        \\const std = @import("std");
        \\test "allowed" {
        \\    const actual: []const u8 = "hello";
        \\    try std.testing.expect(!std.mem.startsWith(u8, actual, "x"));
        \\    try std.testing.expect(!std.mem.endsWith(u8, actual, "x"));
        \\    try std.testing.expect(!std.mem.eql(u8, actual, "x"));
        \\    try std.testing.expect(!std.meta.eql(actual.len, 0));
        \\    try std.testing.expect(std.mem.startsWith(u8, actual, "h") or std.mem.endsWith(u8, actual, "o"));
        \\}
    );
}

test "Z036: allow non-u8 startsWith and endsWith" {
    try expectFindings(.{ .Z036 = 0 },
        \\const std = @import("std");
        \\test "non-u8" {
        \\    const nums = [_]u32{ 1, 2, 3 };
        \\    try std.testing.expect(std.mem.startsWith(u32, &nums, &.{ 1, 2 }));
        \\    try std.testing.expect(std.mem.endsWith(u32, &nums, &.{ 2, 3 }));
        \\}
    );
}

test "Z036: allow comptime-only slice and float types" {
    try expectFindings(.{ .Z036 = 0 },
        \\const std = @import("std");
        \\test "comptime-only" {
        \\    comptime {
        \\        try std.testing.expect(std.mem.eql(type, &.{u8}, &.{u8}));
        \\        try std.testing.expect(std.mem.eql(comptime_int, &.{1}, &.{1}));
        \\        try std.testing.expect(std.math.approxEqAbs(comptime_float, 1.0, 1.0, 0.1));
        \\    }
        \\}
    );
}

test "Z036: ignore custom expect and mem" {
    try expectFindings(.{ .Z036 = 0 },
        \\const std = @import("std");
        \\const custom = @import("custom.zig");
        \\
        \\fn check(expect: anytype, actual: []const u8) !void {
        \\    try expect(std.mem.eql(u8, actual, "hello"));
        \\}
        \\
        \\test "custom" {
        \\    const actual: []const u8 = "hello";
        \\    try custom.expect(std.mem.eql(u8, actual, "hello"));
        \\    try std.testing.expect(custom.eql(u8, actual, "hello"));
        \\}
    );
}

test "Z036: allow specific std.testing assertions" {
    try expectFindings(.{ .Z036 = 0 },
        \\const std = @import("std");
        \\test "good" {
        \\    const actual: []const u8 = "hello";
        \\    try std.testing.expectStringStartsWith(actual, "he");
        \\    try std.testing.expectStringEndsWith(actual, "lo");
        \\    try std.testing.expectEqualStrings("hello", actual);
        \\}
    );
}

test "Z037: detect unused top-level declarations" {
    try expectFindings(.{ .Z037 = 3 },
        \\const unused = 42;
        \\var counter: u32 = 0;
        \\fn helper() void {}
        \\pub fn main() void {}
    );
}

test "Z037: detect unused container members" {
    try expectFindings(.{ .Z037 = 3 },
        \\const Foo = struct {
        \\    const unused = 1;
        \\    var state: u32 = 0;
        \\    fn helper() void {}
        \\    const used = 2;
        \\    fn called() void {}
        \\};
        \\pub fn main() void {
        \\    _ = Foo.used;
        \\    Foo.called();
        \\}
    );
}

test "Z037: allow used declarations" {
    try expectFindings(.{ .Z037 = 0 },
        \\const answer = 42;
        \\var calls: u32 = 0;
        \\fn helper() void { calls += 1; }
        \\pub fn main() void {
        \\    _ = answer;
        \\    helper();
        \\}
    );
}

test "Z037: allow public and exported declarations" {
    try expectFindings(.{ .Z037 = 0 },
        \\pub const visible = 42;
        \\pub var state: u32 = 0;
        \\pub fn main() void {}
        \\export fn entry() void {}
    );
}

test "Z037: allow every spelling of a public or exported declaration" {
    try expectFindings(.{ .Z037 = 1 },
        \\pub inline fn a() void {}
        \\pub extern "c" fn b() void;
        \\pub threadlocal var c: u8 = 0;
        \\export fn d() void {}
        \\inline fn unused() void {}
    );
}

test "Z037: direct export argument counts as a use" {
    try expectFindings(.{ .Z037 = 0 },
        \\fn entry() void {}
        \\comptime {
        \\    @export(entry, .{ .name = "entry" });
        \\}
    );
}

test "Z037: declarations in test blocks are excluded" {
    try expectFindings(.{ .Z037 = 0 },
        \\test "example" {
        \\    const Foo = struct {
        \\        const unused = 1;
        \\        fn helper() void {}
        \\    };
        \\    _ = Foo;
        \\}
    );
}

test "Z037: unused imports stay with Z013" {
    try expectFindings(.{ .Z013 = 1, .Z037 = 0 },
        \\const unused = @import("unused.zig");
    );
}

test "Z037: inferred container member call counts as a use" {
    try expectFindings(.{ .Z037 = 0 },
        \\const Foo = struct {
        \\    fn init() Foo { return .{}; }
        \\};
        \\fn make() Foo { return .init(); }
        \\pub fn main() void { _ = make(); }
    );
}

test "Z037: equal names in different containers are separate declarations" {
    try expectFindings(.{ .Z037 = 2 },
        \\const A = struct { const hidden = 1; };
        \\const B = struct { const hidden = 2; };
        \\pub fn main() void {
        \\    _ = A;
        \\    _ = B;
        \\}
    );
}

test "Z039: operators without a defined order" {
    // The first ten are what the 0.18 language reference, its release note
    // and the parser's own test cases name.
    const ambiguous = [_][:0]const u8{
        "const x = a orelse b == c;",
        "const x = a orelse b() catch c;",
        "const x = 1 % 2 % 3;",
        "const x = 1 % 2 / 3;",
        "const x = 1 << 2 << 3;",
        "const x = a & b | c;",
        "const x = a << b | c;",
        "const x = 1 + 2 * 3 & 4;",
        "const x = 1 or 2 catch 3;",
        "const x = 1 and 2 == 3 or 4;",
        "const x = a << b + c;",
        "const x = a orelse b + c;",
        "const x = a * b % c;",
        "const x = try a orelse b != c;",
    };
    for (ambiguous) |source| try expectFindings(.{ .Z039 = 1 }, source);

    const defined = [_][:0]const u8{
        "const x = a + b * c - d / e;",
        "const x = 1 + 2 % 3;",
        "const x = a % b == c;",
        "const x = a & b == c and d << e != f;",
        "const x = a & b & c;",
        "const x = a or b or c == d;",
        "const x = a orelse b orelse c;",
        "const x = a catch b catch c;",
        "const x = (a orelse b) == c;",
        "const x = a orelse (b == c);",
        "const x = a orelse if (b == c) d else e;",
        "const x = -a * !b + try c;",
        "const x = f(a == b) orelse c[d + e];",
        "const x = A || B || C;",
        "const x = a ++ b ++ c;",
    };
    for (defined) |source| try expectFindings(.{ .Z039 = 0 }, source);
}
