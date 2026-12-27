//! Type resolver for semantic analysis.
//!
//! Resolves expression types using ZIR data combined with AST analysis.
//! Tracks variable declarations, follows field access chains, and resolves
//! function return types.

const std = @import("std");
const testing = std.testing;
const Io = std.Io;
const Allocator = std.mem.Allocator;
const print = std.debug.print;
const Ast = std.zig.Ast;
const Zir = std.zig.Zir;
const ModuleGraph = @import("ModuleGraph.zig");

const TypeResolver = @This();

allocator: Allocator,
graph: *ModuleGraph,
/// TypeInfos owned by pointer, slice, and optional children. Method lookup
/// unwraps them, so they must name the pointee instead of being null.
owned_types: std.ArrayList(*TypeInfo),
/// The paths that `std_type` values and `std_containers` borrow.
std_paths: std.StringHashMapUnmanaged(void),
std_containers: std.StringHashMapUnmanaged(?Container),

pub const TypeInfo = union(enum) {
    /// A primitive type like u32, bool, void
    primitive: Primitive,
    /// A type from the standard library (std.fs.File, etc.)
    std_type: StdType,
    /// A user-defined type from the current module or imports
    user_type: UserType,
    /// The special 'type' type (for type aliases and comptime type values)
    type_type,
    /// A function type
    function: FunctionType,
    /// A pointer to another type
    pointer: PointerType,
    /// An optional type
    optional: OptionalType,
    /// An error union type
    error_union: ErrorUnionType,
    /// An error set type (error{A, B, C})
    error_set,
    /// A slice type
    slice: SliceType,
    /// An array type
    array: ArrayType,
    /// Type could not be resolved
    unknown,

    pub const Primitive = enum {
        void,
        bool,
        u8,
        u16,
        u32,
        u64,
        u128,
        usize,
        i8,
        i16,
        i32,
        i64,
        i128,
        isize,
        f16,
        f32,
        f64,
        f128,
        comptime_int,
        comptime_float,
        noreturn,
        anyopaque,
    };

    pub const StdType = struct {
        path: []const u8,
    };

    pub const UserType = struct {
        module_path: []const u8,
        name: []const u8,
    };

    pub const FunctionType = struct {
        return_type: ?*const TypeInfo,
    };

    pub const PointerType = struct {
        child: ?*const TypeInfo,
        is_const: bool,
    };

    pub const OptionalType = struct {
        child: ?*const TypeInfo,
    };

    pub const ErrorUnionType = struct {
        payload: ?*const TypeInfo,
    };

    pub const SliceType = struct {
        child: ?*const TypeInfo,
    };

    pub const ArrayType = struct {
        child: ?*const TypeInfo,
        len: ?usize,
    };
};

pub fn init(allocator: Allocator, graph: *ModuleGraph) TypeResolver {
    return .{
        .allocator = allocator,
        .graph = graph,
        .owned_types = .empty,
        .std_paths = .empty,
        .std_containers = .empty,
    };
}

/// A declaration and the module that holds it.
pub const Decl = struct {
    module_path: []const u8,
    node: Ast.Node.Index,
};

/// What a namespace or type name stands for: `node` is a container
/// declaration, or `.root` for a whole file.
const Container = Decl;

pub fn deinit(self: *TypeResolver) void {
    for (self.owned_types.items) |info| self.allocator.destroy(info);
    self.owned_types.deinit(self.allocator);
    self.std_containers.deinit(self.allocator);
    var paths = self.std_paths.keyIterator();
    while (paths.next()) |path| self.allocator.free(path.*);
    self.std_paths.deinit(self.allocator);
    self.* = undefined;
}

/// Keeps `info` alive for the resolver's lifetime and hands out a pointer to
/// it. TypeInfo children are optional pointers, and the resolver owns them.
fn ownType(self: *TypeResolver, info: TypeInfo) ?*const TypeInfo {
    const ptr = self.allocator.create(TypeInfo) catch return null;
    ptr.* = info;
    self.owned_types.append(self.allocator, ptr) catch {
        self.allocator.destroy(ptr);
        return null;
    };
    return ptr;
}

/// Resolves the type of an AST node within a module.
pub fn typeOf(self: *TypeResolver, module_path: []const u8, node: Ast.Node.Index) TypeInfo {
    const mod = self.graph.getModule(module_path) orelse return .unknown;
    return self.resolveNodeType(&mod.tree, node, module_path);
}

/// The member `name` of a type or namespace, as declared: an alias is not
/// followed, because the alias itself may carry the deprecation.
pub fn findMember(self: *TypeResolver, receiver_type: TypeInfo, name: []const u8) ?Decl {
    const container = self.containerOf(receiver_type) orelse return null;
    const mod = self.graph.getModule(container.module_path) orelse return null;
    var buf: [2]Ast.Node.Index = undefined;
    const node = findDecl(&mod.tree, containerMembers(&mod.tree, container.node, &buf), name) orelse return null;
    return .{ .module_path = mod.path, .node = node };
}

/// The function behind member `name`, through aliases like
/// `pub const indexOf = find;`.
pub fn findMethodDef(self: *TypeResolver, receiver_type: TypeInfo, name: []const u8) ?Decl {
    var member = self.findMember(receiver_type, name) orelse return null;
    // Alias chains are short; the cap ends one that loops.
    for (0..8) |_| {
        const tree = &(self.graph.getModule(member.module_path) orelse return null).tree;
        const var_decl = tree.fullVarDecl(member.node) orelse return member;
        const init_node = var_decl.ast.init_node.unwrap() orelse return null;
        if (tree.nodeTag(init_node) != .identifier) return null;
        member = self.findMember(receiver_type, tree.tokenSlice(tree.nodeMainToken(init_node))) orelse return null;
    }
    return null;
}

/// The function `name` declared at the root of a module.
pub fn findRootMethodDef(self: *TypeResolver, module_path: []const u8, name: []const u8) ?Decl {
    return self.findMethodDef(.{ .user_type = .{ .module_path = module_path, .name = ".zig" } }, name);
}

fn containerOf(self: *TypeResolver, type_info: TypeInfo) ?Container {
    switch (type_info) {
        // `self: *Foo` is the usual receiver shape, and pointers and optionals
        // are transparent for member lookup.
        .pointer => |p| return self.containerOf((p.child orelse return null).*),
        .optional => |o| return self.containerOf((o.child orelse return null).*),
        .user_type => |u| {
            const mod = self.graph.getModule(u.module_path) orelse return null;
            if (std.mem.endsWith(u8, u.name, ".zig")) return .{ .module_path = mod.path, .node = .root };
            const decl = findDecl(&mod.tree, mod.tree.rootDecls(), u.name) orelse return null;
            const init_node = (mod.tree.fullVarDecl(decl) orelse return null).ast.init_node.unwrap() orelse return null;
            if (isContainerDecl(mod.tree.nodeTag(init_node))) return .{ .module_path = mod.path, .node = init_node };
            // What is left is `const Self = @This();` at the file's root.
            return .{ .module_path = mod.path, .node = .root };
        },
        .std_type => |s| return self.stdContainer(s.path),
        else => return null,
    }
}

/// Walks `fs.path` from std.zig, loading the files on the way.
fn stdContainer(self: *TypeResolver, path: []const u8) ?Container {
    if (self.std_containers.get(path)) |known| return known;
    const found = self.findStdContainer(path);
    // ziglint-ignore: Z026 -- without the entry the next lookup walks again
    self.std_containers.put(self.allocator, path, found) catch {};
    return found;
}

fn findStdContainer(self: *TypeResolver, path: []const u8) ?Container {
    if (path.len == 0) {
        const lib_path = self.graph.zig_lib_path orelse return null;
        const std_path = Io.Dir.path.join(self.allocator, &.{ lib_path, "std", "std.zig" }) catch return null;
        defer self.allocator.free(std_path);
        self.graph.addModulePublic(std_path);
        const mod = self.graph.getModule(std_path) orelse return null;
        return .{ .module_path = mod.path, .node = .root };
    }
    const dot = std.mem.findScalarLast(u8, path, '.');
    const parent: TypeInfo = .{ .std_type = .{ .path = path[0 .. dot orelse 0] } };
    const member = self.findMember(parent, path[if (dot) |i| i + 1 else 0..]) orelse return null;
    const tree = &(self.graph.getModule(member.module_path) orelse return null).tree;
    const init_node = (tree.fullVarDecl(member.node) orelse return null).ast.init_node.unwrap() orelse return null;
    if (isContainerDecl(tree.nodeTag(init_node))) return .{ .module_path = member.module_path, .node = init_node };
    return switch (self.typeOf(member.module_path, init_node)) {
        .user_type => |u| self.containerOf(.{ .user_type = u }),
        else => null,
    };
}

fn containerMembers(tree: *const Ast, node: Ast.Node.Index, buf: *[2]Ast.Node.Index) []const Ast.Node.Index {
    if (node == .root) return tree.rootDecls();
    const container = tree.fullContainerDecl(buf, node) orelse return &.{};
    return container.ast.members;
}

/// The constant, variable or function called `name` among `members`.
fn findDecl(tree: *const Ast, members: []const Ast.Node.Index, name: []const u8) ?Ast.Node.Index {
    for (members) |member| {
        var buf: [1]Ast.Node.Index = undefined;
        const name_token = if (tree.fullVarDecl(member)) |var_decl|
            var_decl.ast.mut_token + 1
        else if (tree.fullFnProto(&buf, member)) |fn_proto|
            fn_proto.name_token orelse continue
        else
            continue;
        if (std.mem.eql(u8, tree.tokenSlice(name_token), name)) return member;
    }
    return null;
}

/// Returns true if the given node evaluates to a type rather than an instance.
/// Distinguishes `const Foo = struct{...}` (type) from `const obj: Foo = .{}` (instance).
pub fn isTypeRef(self: *TypeResolver, module_path: []const u8, node: Ast.Node.Index) bool {
    const mod = self.graph.getModule(module_path) orelse return false;
    return self.nodeIsTypeRef(&mod.tree, node, module_path);
}

/// Returns true if field_name is a container-level declaration (const, non-method fn)
/// in the given type, rather than a struct field.
pub fn isContainerLevelDecl(self: *TypeResolver, receiver_type: TypeInfo, field_name: []const u8) bool {
    if (receiver_type != .user_type) return false;
    const member = self.findMember(receiver_type, field_name) orelse return false;
    const tree = &(self.graph.getModule(member.module_path) orelse return false).tree;
    var buf: [1]Ast.Node.Index = undefined;
    const fn_proto = tree.fullFnProto(&buf, member.node) orelse return true;
    return !fnHasReceiver(tree, fn_proto, receiver_type.user_type.name);
}

fn fnHasReceiver(tree: *const Ast, fn_proto: Ast.full.FnProto, container_name: []const u8) bool {
    var it = fn_proto.iterate(tree);
    const first_param = it.next() orelse return false;
    const type_node = first_param.type_expr orelse return false;
    return isReceiverType(tree, type_node, container_name);
}

fn isReceiverType(tree: *const Ast, node: Ast.Node.Index, container_name: []const u8) bool {
    return switch (tree.nodeTag(node)) {
        .builtin_call_two, .builtin_call_two_comma => std.mem.eql(u8, tree.tokenSlice(tree.nodeMainToken(node)), "@This"),
        .ptr_type_aligned, .ptr_type_sentinel, .ptr_type, .ptr_type_bit_range => blk: {
            const ptr_type = tree.fullPtrType(node) orelse break :blk false;
            break :blk isReceiverType(tree, ptr_type.ast.child_type, container_name);
        },
        .identifier => blk: {
            const name = tree.tokenSlice(tree.nodeMainToken(node));
            if (std.mem.eql(u8, name, "Self") or std.mem.eql(u8, name, container_name)) break :blk true;
            // `const Conn = @This();` at the root of Conn.zig.
            const decl = findDecl(tree, tree.rootDecls(), name) orelse break :blk false;
            const init_node = (tree.fullVarDecl(decl) orelse break :blk false).ast.init_node.unwrap() orelse break :blk false;
            break :blk std.mem.eql(u8, tree.tokenSlice(tree.nodeMainToken(init_node)), "@This");
        },
        else => false,
    };
}

fn resolveNodeType(self: *TypeResolver, tree: *const Ast, node: Ast.Node.Index, module_path: []const u8) TypeInfo {
    const tag = tree.nodeTag(node);

    return switch (tag) {
        .identifier => self.resolveIdentifier(tree, node, module_path),
        .field_access => self.resolveFieldAccess(tree, node, module_path),
        .builtin_call_two, .builtin_call_two_comma, .builtin_call, .builtin_call_comma => self.resolveBuiltinCall(tree, node, module_path),
        .call_one, .call_one_comma, .call, .call_comma => self.resolveFunctionCall(tree, node, module_path),
        .number_literal => self.resolveNumberLiteral(tree, node),
        .string_literal, .multiline_string_literal => .{ .slice = .{ .child = &.{ .primitive = .u8 } } },
        .char_literal => .{ .primitive = .u8 },
        .unreachable_literal => .{ .primitive = .noreturn },
        .simple_var_decl, .aligned_var_decl, .local_var_decl, .global_var_decl => self.resolveVarDecl(tree, node, module_path),
        .fn_decl => self.resolveFnDecl(tree, node, module_path),
        .optional_type => .{ .optional = .{ .child = self.ownType(self.resolveNodeType(tree, tree.nodeData(node).node, module_path)) } },
        .ptr_type_aligned, .ptr_type_sentinel, .ptr_type, .ptr_type_bit_range => self.resolvePtrType(tree, node, module_path),
        .error_union => .{ .error_union = .{ .payload = null } },
        .error_set_decl, .merge_error_sets => .error_set,
        .array_type, .array_type_sentinel => .{ .array = .{ .child = null, .len = null } },
        else => .unknown,
    };
}

fn resolveIdentifier(self: *TypeResolver, tree: *const Ast, node: Ast.Node.Index, module_path: []const u8) TypeInfo {
    const main_token = tree.nodeMainToken(node);
    const name = tree.tokenSlice(main_token);

    if (resolvePrimitiveType(name)) |prim| {
        return .{ .primitive = prim };
    }

    if (std.mem.eql(u8, name, "type")) {
        return .type_type;
    }

    if (std.mem.eql(u8, name, "true") or std.mem.eql(u8, name, "false")) {
        return .{ .primitive = .bool };
    }

    if (std.mem.eql(u8, name, "null")) {
        return .unknown;
    }

    if (std.mem.eql(u8, name, "undefined")) {
        return .unknown;
    }

    if (self.resolveRootDecl(tree, name, module_path)) |decl_type| {
        return decl_type;
    }

    return .unknown;
}

fn resolvePrimitiveType(name: []const u8) ?TypeInfo.Primitive {
    const primitives = std.StaticStringMap(TypeInfo.Primitive).initComptime(.{
        .{ "void", .void },
        .{ "bool", .bool },
        .{ "u8", .u8 },
        .{ "u16", .u16 },
        .{ "u32", .u32 },
        .{ "u64", .u64 },
        .{ "u128", .u128 },
        .{ "usize", .usize },
        .{ "i8", .i8 },
        .{ "i16", .i16 },
        .{ "i32", .i32 },
        .{ "i64", .i64 },
        .{ "i128", .i128 },
        .{ "isize", .isize },
        .{ "f16", .f16 },
        .{ "f32", .f32 },
        .{ "f64", .f64 },
        .{ "f128", .f128 },
        .{ "comptime_int", .comptime_int },
        .{ "comptime_float", .comptime_float },
        .{ "noreturn", .noreturn },
        .{ "anyopaque", .anyopaque },
    });
    return primitives.get(name);
}

fn resolveVarDecl(self: *TypeResolver, tree: *const Ast, node: Ast.Node.Index, module_path: []const u8) TypeInfo {
    const var_decl = tree.fullVarDecl(node) orelse return .unknown;
    const name_token = var_decl.ast.mut_token + 1;
    const name = tree.tokenSlice(name_token);
    return self.resolveVarDeclWithName(tree, node, module_path, name);
}

fn resolveVarDeclWithName(self: *TypeResolver, tree: *const Ast, node: Ast.Node.Index, module_path: []const u8, decl_name: []const u8) TypeInfo {
    const var_decl = tree.fullVarDecl(node) orelse return .unknown;

    if (var_decl.ast.type_node.unwrap()) |type_node| {
        return self.resolveNodeType(tree, type_node, module_path);
    }

    if (var_decl.ast.init_node.unwrap()) |init_node| {
        const init_tag = tree.nodeTag(init_node);
        if (isContainerDecl(init_tag)) {
            return .{ .user_type = .{ .module_path = module_path, .name = decl_name } };
        }
        // Check for @This() - treat as a user type alias for the current module
        if (init_tag == .builtin_call_two or init_tag == .builtin_call_two_comma) {
            const main_token = tree.nodeMainToken(init_node);
            const builtin_name = tree.tokenSlice(main_token);
            if (std.mem.eql(u8, builtin_name, "@This")) {
                return .{ .user_type = .{ .module_path = module_path, .name = decl_name } };
            }
        }
        return self.resolveNodeType(tree, init_node, module_path);
    }

    return .unknown;
}

fn isContainerDecl(tag: Ast.Node.Tag) bool {
    return switch (tag) {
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

fn resolveFnDecl(_: *TypeResolver, tree: *const Ast, node: Ast.Node.Index, _: []const u8) TypeInfo {
    var buf: [1]Ast.Node.Index = undefined;
    const fn_proto = tree.fullFnProto(&buf, node) orelse return .unknown;

    if (fn_proto.ast.return_type.unwrap()) |ret_type| {
        const ret_tag = tree.nodeTag(ret_type);
        if (ret_tag == .identifier) {
            const ret_name = tree.tokenSlice(tree.nodeMainToken(ret_type));
            if (std.mem.eql(u8, ret_name, "type")) {
                return .type_type;
            }
        }
    }

    return .{ .function = .{ .return_type = null } };
}

fn resolveFieldAccess(self: *TypeResolver, tree: *const Ast, node: Ast.Node.Index, module_path: []const u8) TypeInfo {
    const lhs_node, const field_token = tree.nodeData(node).node_and_token;
    const field_name = tree.tokenSlice(field_token);
    switch (self.resolveNodeType(tree, lhs_node, module_path)) {
        .std_type => |s| {
            const path = self.stdPath(s.path, field_name) orelse return .unknown;
            return .{ .std_type = .{ .path = path } };
        },
        // A ".zig" name marks a module import: resolve the member through the
        // module's root decls. A member of a named type answers unknown.
        .user_type => |u| if (std.mem.endsWith(u8, u.name, ".zig")) {
            const mod = self.graph.getModule(u.module_path) orelse return .unknown;
            return self.resolveRootDecl(&mod.tree, field_name, u.module_path) orelse .unknown;
        },
        else => {},
    }
    return .unknown;
}

/// `parent.name` in memory the resolver owns, one copy per path.
fn stdPath(self: *TypeResolver, parent: []const u8, name: []const u8) ?[]const u8 {
    if (parent.len == 0) return name;
    var buf: [256]u8 = undefined;
    const path = std.mem.print(&buf, "{s}.{s}", .{ parent, name }) catch return null;
    const entry = self.std_paths.getOrPut(self.allocator, path) catch return null;
    if (!entry.found_existing) entry.key_ptr.* = self.allocator.dupe(u8, path) catch {
        self.std_paths.removeByPtr(entry.key_ptr);
        return null;
    };
    return entry.key_ptr.*;
}

/// Builtin calls whose result is a type.
///
/// Single source of truth for every builtin-type question: Linter's
/// syntactic checks (the public-types map) and
/// resolveBuiltinCall below all read this list. Verified against the 0.16
/// compiler by probing each name: @Int, @Pointer, @Struct, @Enum, @Union,
/// @Tuple, @Fn, @FieldType, and @EnumLiteral all exist and return types,
/// while @Type was removed in 0.16 (kept here so pre-0.16 code lints clean)
/// and @Float was never accepted. @typeInfo returns a std.builtin.Type
/// value, not a type, so it must stay out of this list.
pub fn isTypeReturningBuiltin(name: []const u8) bool {
    const builtins = [_][]const u8{
        "@This",  "@TypeOf",  "@Vector",    "@Frame", "@EnumLiteral",
        "@Int",   "@Pointer", "@Struct",    "@Enum",  "@Union",
        "@Tuple", "@Fn",      "@FieldType", "@Type",
    };
    for (builtins) |b| {
        if (std.mem.eql(u8, name, b)) return true;
    }
    return false;
}

fn resolveBuiltinCall(self: *TypeResolver, tree: *const Ast, node: Ast.Node.Index, module_path: []const u8) TypeInfo {
    const main_token = tree.nodeMainToken(node);
    const builtin_name = tree.tokenSlice(main_token);

    if (std.mem.eql(u8, builtin_name, "@import")) {
        var buf: [2]Ast.Node.Index = undefined;
        const params = tree.builtinCallParams(&buf, node) orelse return .unknown;
        if (params.len == 0) return .unknown;

        const arg_token = tree.nodeMainToken(params[0]);
        const raw_path = tree.tokenSlice(arg_token);
        if (raw_path.len < 2 or raw_path[0] != '"') return .unknown;

        const import_str = raw_path[1 .. raw_path.len - 1];

        if (std.mem.eql(u8, import_str, "std")) {
            return .{ .std_type = .{ .path = "" } };
        }

        if (std.mem.eql(u8, import_str, "builtin")) {
            return .{ .std_type = .{ .path = "builtin" } };
        }

        if (std.mem.endsWith(u8, import_str, ".zig")) {
            // Resolve the import against the importing module's directory and
            // borrow the graph's canonical path, so module_path names the
            // imported module — not, as before, the importing one.
            const module_dir = Io.Dir.path.dirname(module_path) orelse ".";
            const joined = Io.Dir.path.join(self.allocator, &.{ module_dir, import_str }) catch return .unknown;
            defer self.allocator.free(joined);
            // The graph does not follow imports inside std on its own.
            if (self.graph.getModule(joined) == null) self.graph.addModulePublic(joined);
            if (self.graph.getModule(joined)) |mod| {
                // A name ending in ".zig" marks a module import; container decl
                // names can never contain a dot.
                return .{ .user_type = .{ .module_path = mod.path, .name = import_str } };
            }
            return .unknown;
        }
        if (self.graph.findNamedImport(import_str, module_path)) |root| {
            if (self.graph.getModule(root)) |mod| {
                return .{ .user_type = .{ .module_path = mod.path, .name = mod.path } };
            }
        }
    }

    if (isTypeReturningBuiltin(builtin_name)) {
        return .type_type;
    }

    if (std.mem.eql(u8, builtin_name, "@as")) {
        var buf: [2]Ast.Node.Index = undefined;
        const params = tree.builtinCallParams(&buf, node) orelse return .unknown;
        if (params.len > 0) {
            return self.resolveNodeType(tree, params[0], module_path);
        }
    }

    return .unknown;
}

fn resolveFunctionCall(self: *TypeResolver, tree: *const Ast, node: Ast.Node.Index, module_path: []const u8) TypeInfo {
    var buf: [1]Ast.Node.Index = undefined;
    const call = tree.fullCall(&buf, node) orelse return .unknown;
    const fn_expr = call.ast.fn_expr;

    const fn_expr_tag = tree.nodeTag(fn_expr);
    switch (fn_expr_tag) {
        .identifier => {
            const fn_name = tree.tokenSlice(tree.nodeMainToken(fn_expr));
            return self.resolveCallByName(tree, fn_name, module_path);
        },
        .field_access => {
            return self.resolveMethodCall(tree, fn_expr, module_path);
        },
        else => {},
    }

    return .unknown;
}

fn resolveCallByName(self: *TypeResolver, tree: *const Ast, fn_name: []const u8, module_path: []const u8) TypeInfo {
    const decl = findDecl(tree, tree.rootDecls(), fn_name) orelse return .unknown;
    var buf: [1]Ast.Node.Index = undefined;
    const fn_proto = tree.fullFnProto(&buf, decl) orelse return .unknown;
    return self.resolveReturnType(tree, fn_proto, module_path);
}

fn resolveMethodCall(self: *TypeResolver, tree: *const Ast, fn_expr: Ast.Node.Index, module_path: []const u8) TypeInfo {
    const lhs_node, const name_token = tree.nodeData(fn_expr).node_and_token;
    const lhs_type = self.resolveNodeType(tree, lhs_node, module_path);
    if (lhs_type != .user_type) return .unknown;
    const method = self.findMember(lhs_type, tree.tokenSlice(name_token)) orelse return .unknown;
    const mod = self.graph.getModule(method.module_path) orelse return .unknown;
    var buf: [1]Ast.Node.Index = undefined;
    const fn_proto = mod.tree.fullFnProto(&buf, method.node) orelse return .unknown;
    return self.resolveReturnType(&mod.tree, fn_proto, mod.path);
}

/// The type of `name` declared at the root of a module, or the type it names.
fn resolveRootDecl(self: *TypeResolver, tree: *const Ast, name: []const u8, module_path: []const u8) ?TypeInfo {
    const decl = findDecl(tree, tree.rootDecls(), name) orelse return null;
    if (tree.fullVarDecl(decl) != null) return self.resolveVarDeclWithName(tree, decl, module_path, name);
    return self.resolveFnDecl(tree, decl, module_path);
}

fn resolveReturnType(self: *TypeResolver, tree: *const Ast, fn_proto: Ast.full.FnProto, module_path: []const u8) TypeInfo {
    const ret_node = fn_proto.ast.return_type.unwrap() orelse return .unknown;

    // The parser eats the `!` before a fallible return type and does not
    // record it in the AST, so `fn f() !Foo` reaches here as the node for
    // `Foo`. The token before the return type is the only trace of it.
    const first = tree.firstToken(ret_node);
    if (first > 0 and tree.tokenTag(first - 1) == .bang) {
        return .{ .error_union = .{ .payload = self.ownType(self.resolveNodeType(tree, ret_node, module_path)) } };
    }

    return self.resolveNodeType(tree, ret_node, module_path);
}

fn resolvePtrType(self: *TypeResolver, tree: *const Ast, node: Ast.Node.Index, module_path: []const u8) TypeInfo {
    const main_token = tree.nodeMainToken(node);
    const token_tag = tree.tokenTag(main_token);

    // The child is resolved, not left null: `fn f(self: *Foo)` receivers are
    // the common shape, and method lookup unwraps the pointer to `Foo`.
    const ptr = tree.fullPtrType(node) orelse return .unknown;
    const child = self.ownType(self.resolveNodeType(tree, ptr.ast.child_type, module_path));

    if (token_tag == .l_bracket) {
        return .{ .slice = .{ .child = child } };
    }

    return .{ .pointer = .{ .child = child, .is_const = false } };
}

fn resolveNumberLiteral(_: *TypeResolver, tree: *const Ast, node: Ast.Node.Index) TypeInfo {
    const main_token = tree.nodeMainToken(node);
    const text = tree.tokenSlice(main_token);

    if (std.mem.find(u8, text, ".") != null or
        std.mem.find(u8, text, "e") != null or
        std.mem.find(u8, text, "E") != null)
    {
        return .{ .primitive = .comptime_float };
    }

    return .{ .primitive = .comptime_int };
}

fn nodeIsTypeRef(self: *TypeResolver, tree: *const Ast, node: Ast.Node.Index, module_path: []const u8) bool {
    return switch (tree.nodeTag(node)) {
        .simple_var_decl, .aligned_var_decl, .local_var_decl, .global_var_decl => self.varDeclIsTypeRef(tree, node, module_path),
        .identifier => self.identifierIsTypeRef(tree, node, module_path),
        .field_access => self.fieldAccessIsTypeRef(tree, node, module_path),
        .builtin_call_two, .builtin_call_two_comma, .builtin_call, .builtin_call_comma => self.builtinCallIsTypeRef(tree, node),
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
        .error_set_decl => true,
        .fn_proto, .fn_proto_multi, .fn_proto_one, .fn_proto_simple => true,
        .call_one, .call_one_comma, .call, .call_comma => blk: {
            const type_info = self.resolveFunctionCall(tree, node, module_path);
            break :blk type_info == .type_type;
        },
        else => false,
    };
}

fn varDeclIsTypeRef(self: *TypeResolver, tree: *const Ast, node: Ast.Node.Index, module_path: []const u8) bool {
    const var_decl = tree.fullVarDecl(node) orelse return false;
    if (var_decl.ast.type_node.unwrap()) |type_node| {
        if (tree.nodeTag(type_node) == .identifier) {
            return std.mem.eql(u8, tree.tokenSlice(tree.nodeMainToken(type_node)), "type");
        }
        return false;
    }
    const init_node = var_decl.ast.init_node.unwrap() orelse return false;
    return self.nodeIsTypeRef(tree, init_node, module_path);
}

fn identifierIsTypeRef(self: *TypeResolver, tree: *const Ast, node: Ast.Node.Index, module_path: []const u8) bool {
    const name = tree.tokenSlice(tree.nodeMainToken(node));
    if (resolvePrimitiveType(name) != null) return true;
    if (std.mem.eql(u8, name, "type")) return true;
    const decl = findDecl(tree, tree.rootDecls(), name) orelse return false;
    return self.varDeclIsTypeRef(tree, decl, module_path);
}

fn fieldAccessIsTypeRef(self: *TypeResolver, tree: *const Ast, node: Ast.Node.Index, module_path: []const u8) bool {
    const data = tree.nodeData(node).node_and_token;
    if (!self.nodeIsTypeRef(tree, data[0], module_path)) return false;
    const type_info = self.resolveFieldAccess(tree, node, module_path);
    return switch (type_info) {
        .std_type, .user_type, .type_type => true,
        else => false,
    };
}

fn builtinCallIsTypeRef(_: *TypeResolver, tree: *const Ast, node: Ast.Node.Index) bool {
    const builtin_name = tree.tokenSlice(tree.nodeMainToken(node));
    return std.mem.eql(u8, builtin_name, "@import") or isTypeReturningBuiltin(builtin_name);
}

test "resolve primitive types" {
    const source = "const x: u32 = 0;";

    var tree = try Ast.parse(testing.allocator, source, .{});
    defer tree.deinit(testing.allocator);

    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();

    try tmp_dir.dir.writeFile(testing.io, .{ .sub_path = "test.zig", .data = source });
    const path = try tmp_dir.dir.realPathFileAlloc(testing.io, "test.zig", testing.allocator);
    defer testing.allocator.free(path);

    var graph = try ModuleGraph.init(testing.allocator, testing.io, path, null);
    defer graph.deinit();

    var resolver: TypeResolver = .init(testing.allocator, &graph);
    defer resolver.deinit();

    const root_decls = tree.rootDecls();
    try testing.expect(root_decls.len > 0);

    const type_info = resolver.typeOf(path, root_decls[0]);
    try testing.expect(type_info == .primitive);
    try testing.expectEqual(TypeInfo.Primitive.u32, type_info.primitive);
}

test "resolve bool literal" {
    const source = "const x = true;";

    var tree = try Ast.parse(testing.allocator, source, .{});
    defer tree.deinit(testing.allocator);

    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();

    try tmp_dir.dir.writeFile(testing.io, .{ .sub_path = "test.zig", .data = source });
    const path = try tmp_dir.dir.realPathFileAlloc(testing.io, "test.zig", testing.allocator);
    defer testing.allocator.free(path);

    var graph = try ModuleGraph.init(testing.allocator, testing.io, path, null);
    defer graph.deinit();

    var resolver: TypeResolver = .init(testing.allocator, &graph);
    defer resolver.deinit();

    const root_decls = tree.rootDecls();
    const type_info = resolver.typeOf(path, root_decls[0]);
    try testing.expect(type_info == .primitive);
    try testing.expectEqual(TypeInfo.Primitive.bool, type_info.primitive);
}

test "resolve import std" {
    const source = "const std = @import(\"std\");";

    var tree = try Ast.parse(testing.allocator, source, .{});
    defer tree.deinit(testing.allocator);

    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();

    try tmp_dir.dir.writeFile(testing.io, .{ .sub_path = "test.zig", .data = source });
    const path = try tmp_dir.dir.realPathFileAlloc(testing.io, "test.zig", testing.allocator);
    defer testing.allocator.free(path);

    var graph = try ModuleGraph.init(testing.allocator, testing.io, path, null);
    defer graph.deinit();

    var resolver: TypeResolver = .init(testing.allocator, &graph);
    defer resolver.deinit();

    const root_decls = tree.rootDecls();
    const type_info = resolver.typeOf(path, root_decls[0]);
    try testing.expect(type_info == .std_type);
}

test "resolve function returns type" {
    const source = "fn MyType() type { return struct {}; }";

    var tree = try Ast.parse(testing.allocator, source, .{});
    defer tree.deinit(testing.allocator);

    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();

    try tmp_dir.dir.writeFile(testing.io, .{ .sub_path = "test.zig", .data = source });
    const path = try tmp_dir.dir.realPathFileAlloc(testing.io, "test.zig", testing.allocator);
    defer testing.allocator.free(path);

    var graph = try ModuleGraph.init(testing.allocator, testing.io, path, null);
    defer graph.deinit();

    var resolver: TypeResolver = .init(testing.allocator, &graph);
    defer resolver.deinit();

    const root_decls = tree.rootDecls();
    const type_info = resolver.typeOf(path, root_decls[0]);
    try testing.expect(type_info == .type_type);
}

test "resolve builtin type constructors" {
    // 0.16 constructors must resolve as types through the resolver too, not
    // just through Linter's syntactic fallback: with a module graph,
    // isTypeAlias asks the resolver first.
    const cases = [_][:0]const u8{
        "const T = @Int(.unsigned, 8);",
        "const T = @Vector(4, u8);",
        "const T = @Tuple(&.{ u8, u16 });",
        "const T = @FieldType(struct { x: u32 }, \"x\");",
    };
    for (cases) |source| {
        var tree = try Ast.parse(testing.allocator, source, .{});
        defer tree.deinit(testing.allocator);

        var tmp_dir = testing.tmpDir(.{});
        defer tmp_dir.cleanup();

        try tmp_dir.dir.writeFile(testing.io, .{ .sub_path = "test.zig", .data = source });
        const path = try tmp_dir.dir.realPathFileAlloc(testing.io, "test.zig", testing.allocator);
        defer testing.allocator.free(path);

        var graph = try ModuleGraph.init(testing.allocator, testing.io, path, null);
        defer graph.deinit();

        var resolver: TypeResolver = .init(testing.allocator, &graph);
        defer resolver.deinit();

        const type_info = resolver.typeOf(path, tree.rootDecls()[0]);
        try testing.expect(type_info == .type_type);
    }
}

test "resolve @typeInfo as value, not type" {
    // @typeInfo returns a std.builtin.Type value; treating it as a type
    // hid naming errors in PascalCase bindings like `const Info = ...`.
    const source = "const Info = @typeInfo(u8);";

    var tree = try Ast.parse(testing.allocator, source, .{});
    defer tree.deinit(testing.allocator);

    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();

    try tmp_dir.dir.writeFile(testing.io, .{ .sub_path = "test.zig", .data = source });
    const path = try tmp_dir.dir.realPathFileAlloc(testing.io, "test.zig", testing.allocator);
    defer testing.allocator.free(path);

    var graph = try ModuleGraph.init(testing.allocator, testing.io, path, null);
    defer graph.deinit();

    var resolver: TypeResolver = .init(testing.allocator, &graph);
    defer resolver.deinit();

    const type_info = resolver.typeOf(path, tree.rootDecls()[0]);
    try testing.expect(type_info != .type_type);
}

test "resolve number literal int" {
    const source = "const x = 42;";

    var tree = try Ast.parse(testing.allocator, source, .{});
    defer tree.deinit(testing.allocator);

    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();

    try tmp_dir.dir.writeFile(testing.io, .{ .sub_path = "test.zig", .data = source });
    const path = try tmp_dir.dir.realPathFileAlloc(testing.io, "test.zig", testing.allocator);
    defer testing.allocator.free(path);

    var graph = try ModuleGraph.init(testing.allocator, testing.io, path, null);
    defer graph.deinit();

    var resolver: TypeResolver = .init(testing.allocator, &graph);
    defer resolver.deinit();

    const root_decls = tree.rootDecls();
    const type_info = resolver.typeOf(path, root_decls[0]);
    try testing.expect(type_info == .primitive);
    try testing.expectEqual(TypeInfo.Primitive.comptime_int, type_info.primitive);
}

test "resolve number literal float" {
    const source = "const x = 3.14;";

    var tree = try Ast.parse(testing.allocator, source, .{});
    defer tree.deinit(testing.allocator);

    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();

    try tmp_dir.dir.writeFile(testing.io, .{ .sub_path = "test.zig", .data = source });
    const path = try tmp_dir.dir.realPathFileAlloc(testing.io, "test.zig", testing.allocator);
    defer testing.allocator.free(path);

    var graph = try ModuleGraph.init(testing.allocator, testing.io, path, null);
    defer graph.deinit();

    var resolver: TypeResolver = .init(testing.allocator, &graph);
    defer resolver.deinit();

    const root_decls = tree.rootDecls();
    const type_info = resolver.typeOf(path, root_decls[0]);
    try testing.expect(type_info == .primitive);
    try testing.expectEqual(TypeInfo.Primitive.comptime_float, type_info.primitive);
}

test "resolve field access on std" {
    const source =
        \\const std = @import("std");
        \\const fs = std.fs;
    ;

    var tree = try Ast.parse(testing.allocator, source, .{});
    defer tree.deinit(testing.allocator);

    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();

    try tmp_dir.dir.writeFile(testing.io, .{ .sub_path = "test.zig", .data = source });
    const path = try tmp_dir.dir.realPathFileAlloc(testing.io, "test.zig", testing.allocator);
    defer testing.allocator.free(path);

    var graph = try ModuleGraph.init(testing.allocator, testing.io, path, null);
    defer graph.deinit();

    var resolver: TypeResolver = .init(testing.allocator, &graph);
    defer resolver.deinit();

    const root_decls = tree.rootDecls();
    try testing.expect(root_decls.len >= 2);

    const type_info = resolver.typeOf(path, root_decls[1]);
    try testing.expect(type_info == .std_type);
    try testing.expectEqualStrings("fs", type_info.std_type.path);
}

test "resolve nested field access std.fs.File" {
    const source =
        \\const std = @import("std");
        \\const File = std.fs.File;
    ;

    var tree = try Ast.parse(testing.allocator, source, .{});
    defer tree.deinit(testing.allocator);

    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();

    try tmp_dir.dir.writeFile(testing.io, .{ .sub_path = "test.zig", .data = source });
    const path = try tmp_dir.dir.realPathFileAlloc(testing.io, "test.zig", testing.allocator);
    defer testing.allocator.free(path);

    var graph = try ModuleGraph.init(testing.allocator, testing.io, path, null);
    defer graph.deinit();

    var resolver: TypeResolver = .init(testing.allocator, &graph);
    defer resolver.deinit();

    const root_decls = tree.rootDecls();
    try testing.expect(root_decls.len >= 2);

    const type_info = resolver.typeOf(path, root_decls[1]);
    try testing.expect(type_info == .std_type);
    try testing.expectEqualStrings("fs.File", type_info.std_type.path);
}

test "resolve field access on aliased std import" {
    const source =
        \\const stdlib = @import("std");
        \\const fs = stdlib.fs;
    ;

    var tree = try Ast.parse(testing.allocator, source, .{});
    defer tree.deinit(testing.allocator);

    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();

    try tmp_dir.dir.writeFile(testing.io, .{ .sub_path = "test.zig", .data = source });
    const path = try tmp_dir.dir.realPathFileAlloc(testing.io, "test.zig", testing.allocator);
    defer testing.allocator.free(path);

    var graph = try ModuleGraph.init(testing.allocator, testing.io, path, null);
    defer graph.deinit();

    var resolver: TypeResolver = .init(testing.allocator, &graph);
    defer resolver.deinit();

    const root_decls = tree.rootDecls();
    try testing.expect(root_decls.len >= 2);

    const type_info = resolver.typeOf(path, root_decls[1]);
    try testing.expect(type_info == .std_type);
    try testing.expectEqualStrings("fs", type_info.std_type.path);
}

test "resolve nested field access on aliased std import" {
    const source =
        \\const stdlib = @import("std");
        \\const File = stdlib.fs.File;
    ;

    var tree = try Ast.parse(testing.allocator, source, .{});
    defer tree.deinit(testing.allocator);

    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();

    try tmp_dir.dir.writeFile(testing.io, .{ .sub_path = "test.zig", .data = source });
    const path = try tmp_dir.dir.realPathFileAlloc(testing.io, "test.zig", testing.allocator);
    defer testing.allocator.free(path);

    var graph = try ModuleGraph.init(testing.allocator, testing.io, path, null);
    defer graph.deinit();

    var resolver: TypeResolver = .init(testing.allocator, &graph);
    defer resolver.deinit();

    const root_decls = tree.rootDecls();
    try testing.expect(root_decls.len >= 2);

    const type_info = resolver.typeOf(path, root_decls[1]);
    try testing.expect(type_info == .std_type);
    try testing.expectEqualStrings("fs.File", type_info.std_type.path);
}

test "resolve string literal" {
    const source = "const s = \"hello\";";

    var tree = try Ast.parse(testing.allocator, source, .{});
    defer tree.deinit(testing.allocator);

    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();

    try tmp_dir.dir.writeFile(testing.io, .{ .sub_path = "test.zig", .data = source });
    const path = try tmp_dir.dir.realPathFileAlloc(testing.io, "test.zig", testing.allocator);
    defer testing.allocator.free(path);

    var graph = try ModuleGraph.init(testing.allocator, testing.io, path, null);
    defer graph.deinit();

    var resolver: TypeResolver = .init(testing.allocator, &graph);
    defer resolver.deinit();

    const root_decls = tree.rootDecls();
    const type_info = resolver.typeOf(path, root_decls[0]);
    try testing.expect(type_info == .slice);
}

test "resolve function declaration" {
    const source = "fn foo() void {}";

    var tree = try Ast.parse(testing.allocator, source, .{});
    defer tree.deinit(testing.allocator);

    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();

    try tmp_dir.dir.writeFile(testing.io, .{ .sub_path = "test.zig", .data = source });
    const path = try tmp_dir.dir.realPathFileAlloc(testing.io, "test.zig", testing.allocator);
    defer testing.allocator.free(path);

    var graph = try ModuleGraph.init(testing.allocator, testing.io, path, null);
    defer graph.deinit();

    var resolver: TypeResolver = .init(testing.allocator, &graph);
    defer resolver.deinit();

    const root_decls = tree.rootDecls();
    const type_info = resolver.typeOf(path, root_decls[0]);
    try testing.expect(type_info == .function);
}

test "find method in user type" {
    const source =
        \\const MyType = struct {
        \\    value: u32,
        \\    pub fn getValue(self: *@This()) u32 {
        \\        return self.value;
        \\    }
        \\};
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

    const user_type: TypeInfo = .{ .user_type = .{ .module_path = path, .name = "MyType" } };
    const method_def = resolver.findMethodDef(user_type, "getValue");

    try testing.expect(method_def != null);
    const name_token = graph.getModule(path).?.tree.nodeMainToken(method_def.?.node) + 1;
    try testing.expectEqualStrings("getValue", graph.getModule(path).?.tree.tokenSlice(name_token));
}

test "find method not found returns null" {
    const source =
        \\const MyType = struct {
        \\    value: u32,
        \\};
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

    const user_type: TypeInfo = .{ .user_type = .{ .module_path = path, .name = "MyType" } };
    const method_def = resolver.findMethodDef(user_type, "nonexistent");

    try testing.expect(method_def == null);
}

test "find method in std_type without zig_lib_path returns null" {
    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();

    try tmp_dir.dir.writeFile(testing.io, .{ .sub_path = "test.zig", .data = "const x = 1;" });
    const path = try tmp_dir.dir.realPathFileAlloc(testing.io, "test.zig", testing.allocator);
    defer testing.allocator.free(path);

    // No zig_lib_path, so stdlib can't be resolved
    var graph = try ModuleGraph.init(testing.allocator, testing.io, path, null);
    defer graph.deinit();

    var resolver: TypeResolver = .init(testing.allocator, &graph);
    defer resolver.deinit();

    const std_type: TypeInfo = .{ .std_type = .{ .path = "fs.File" } };
    const method_def = resolver.findMethodDef(std_type, "read");

    try testing.expect(method_def == null);
}

test "resolve function call return type" {
    const source =
        \\fn getCount() u32 {
        \\    return 42;
        \\}
        \\const x = getCount();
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

    const root_decls = graph.getModule(path).?.tree.rootDecls();
    const type_info = resolver.typeOf(path, root_decls[1]);
    try testing.expect(type_info == .primitive);
    try testing.expectEqual(TypeInfo.Primitive.u32, type_info.primitive);
}

test "resolve a named import from another package" {
    const allocator = testing.allocator;
    const io = testing.io;
    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();

    try tmp_dir.dir.createDirPath(io, "consumer");
    try tmp_dir.dir.createDirPath(io, "dependency");
    try tmp_dir.dir.writeFile(io, .{ .sub_path = "consumer/root.zig", .data =
        \\const dep = @import("dependency");
        \\const enabled = dep.isEnabled();
    });
    try tmp_dir.dir.writeFile(io, .{
        .sub_path = "dependency/root.zig",
        .data = "pub fn isEnabled() bool { return true; }",
    });
    const importer = try tmp_dir.dir.realPathFileAlloc(io, "consumer/root.zig", allocator);
    defer allocator.free(importer);
    const imported = try tmp_dir.dir.realPathFileAlloc(io, "dependency/root.zig", allocator);
    defer allocator.free(imported);

    const imports: []const ModuleGraph.NamedImport = &.{
        .{ .source_dir = Io.Dir.path.dirname(importer).?, .name = "dependency", .root = imported },
    };
    var graph = try ModuleGraph.initWithNamedImports(allocator, io, importer, null, imports);
    defer graph.deinit();
    try testing.expectEqual(2, graph.moduleCount());
    var resolver: TypeResolver = .init(allocator, &graph);
    defer resolver.deinit();
    const declarations = graph.getModule(importer).?.tree.rootDecls();
    const resolved = resolver.typeOf(importer, declarations[1]);
    try testing.expect(resolved == .primitive);
    try testing.expectEqual(TypeInfo.Primitive.bool, resolved.primitive);
    try testing.expectEqual(null, graph.findNamedImport("dependency", imported));
}

test "resolve function call returning bool" {
    const source =
        \\fn isValid() bool {
        \\    return true;
        \\}
        \\const x = isValid();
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

    const root_decls = graph.getModule(path).?.tree.rootDecls();
    const type_info = resolver.typeOf(path, root_decls[1]);
    try testing.expect(type_info == .primitive);
    try testing.expectEqual(TypeInfo.Primitive.bool, type_info.primitive);
}

test "resolve method call return type" {
    const source =
        \\const MyType = struct {
        \\    value: u32,
        \\    pub fn getValue(self: *@This()) u32 {
        \\        return self.value;
        \\    }
        \\};
        \\const obj: MyType = undefined;
        \\const x = obj.getValue();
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

    const root_decls = graph.getModule(path).?.tree.rootDecls();
    const type_info = resolver.typeOf(path, root_decls[2]);
    try testing.expect(type_info == .primitive);
    try testing.expectEqual(TypeInfo.Primitive.u32, type_info.primitive);
}

test "resolve type-returning function call" {
    const source =
        \\fn MyType() type {
        \\    return struct {};
        \\}
        \\const T = MyType();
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

    const root_decls = graph.getModule(path).?.tree.rootDecls();
    const type_info = resolver.typeOf(path, root_decls[1]);
    try testing.expect(type_info == .type_type);
}

test "resolve unknown function call" {
    const source =
        \\const x = unknownFn();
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

    const root_decls = graph.getModule(path).?.tree.rootDecls();
    const type_info = resolver.typeOf(path, root_decls[0]);
    try testing.expect(type_info == .unknown);
}

test "isTypeRef: struct declaration" {
    const source = "const Foo = struct { value: u32 };";

    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();

    try tmp_dir.dir.writeFile(testing.io, .{ .sub_path = "test.zig", .data = source });
    const path = try tmp_dir.dir.realPathFileAlloc(testing.io, "test.zig", testing.allocator);
    defer testing.allocator.free(path);

    var graph = try ModuleGraph.init(testing.allocator, testing.io, path, null);
    defer graph.deinit();

    var resolver: TypeResolver = .init(testing.allocator, &graph);
    defer resolver.deinit();

    const root_decls = graph.getModule(path).?.tree.rootDecls();
    try testing.expect(resolver.isTypeRef(path, root_decls[0]));
}

test "isTypeRef: instance with type annotation" {
    const source =
        \\const Foo = struct {};
        \\const obj: Foo = .{};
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

    const root_decls = graph.getModule(path).?.tree.rootDecls();
    try testing.expect(resolver.isTypeRef(path, root_decls[0]));
    try testing.expect(!resolver.isTypeRef(path, root_decls[1]));
}

test "isTypeRef: primitive typed variable" {
    const source = "const x: u32 = 5;";

    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();

    try tmp_dir.dir.writeFile(testing.io, .{ .sub_path = "test.zig", .data = source });
    const path = try tmp_dir.dir.realPathFileAlloc(testing.io, "test.zig", testing.allocator);
    defer testing.allocator.free(path);

    var graph = try ModuleGraph.init(testing.allocator, testing.io, path, null);
    defer graph.deinit();

    var resolver: TypeResolver = .init(testing.allocator, &graph);
    defer resolver.deinit();

    const root_decls = graph.getModule(path).?.tree.rootDecls();
    try testing.expect(!resolver.isTypeRef(path, root_decls[0]));
}

test "isTypeRef: explicit type annotation" {
    const source = "const T: type = u32;";

    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();

    try tmp_dir.dir.writeFile(testing.io, .{ .sub_path = "test.zig", .data = source });
    const path = try tmp_dir.dir.realPathFileAlloc(testing.io, "test.zig", testing.allocator);
    defer testing.allocator.free(path);

    var graph = try ModuleGraph.init(testing.allocator, testing.io, path, null);
    defer graph.deinit();

    var resolver: TypeResolver = .init(testing.allocator, &graph);
    defer resolver.deinit();

    const root_decls = graph.getModule(path).?.tree.rootDecls();
    try testing.expect(resolver.isTypeRef(path, root_decls[0]));
}

test "isTypeRef: enum declaration" {
    const source = "const E = enum { a, b, c };";

    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();

    try tmp_dir.dir.writeFile(testing.io, .{ .sub_path = "test.zig", .data = source });
    const path = try tmp_dir.dir.realPathFileAlloc(testing.io, "test.zig", testing.allocator);
    defer testing.allocator.free(path);

    var graph = try ModuleGraph.init(testing.allocator, testing.io, path, null);
    defer graph.deinit();

    var resolver: TypeResolver = .init(testing.allocator, &graph);
    defer resolver.deinit();

    const root_decls = graph.getModule(path).?.tree.rootDecls();
    try testing.expect(resolver.isTypeRef(path, root_decls[0]));
}

test "isTypeRef: function call returning type" {
    const source =
        \\fn MyType() type {
        \\    return struct {};
        \\}
        \\const T = MyType();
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

    const root_decls = graph.getModule(path).?.tree.rootDecls();
    try testing.expect(resolver.isTypeRef(path, root_decls[1]));
}

test "isTypeRef: function call returning value" {
    const source =
        \\fn getValue() u32 {
        \\    return 5;
        \\}
        \\const x = getValue();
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

    const root_decls = graph.getModule(path).?.tree.rootDecls();
    try testing.expect(!resolver.isTypeRef(path, root_decls[1]));
}

test "isTypeRef: identifier resolving to struct" {
    const source =
        \\const Foo = struct {};
        \\const Bar = Foo;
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

    const mod = graph.getModule(path).?;
    const root_decls = mod.tree.rootDecls();
    const var_decl = mod.tree.fullVarDecl(root_decls[1]).?;
    const init_node = var_decl.ast.init_node.unwrap().?;
    try testing.expect(resolver.isTypeRef(path, init_node));
}

test "isTypeRef: identifier resolving to instance" {
    const source =
        \\const x: u32 = 5;
        \\const y = x;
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

    const mod = graph.getModule(path).?;
    const root_decls = mod.tree.rootDecls();
    const var_decl = mod.tree.fullVarDecl(root_decls[1]).?;
    const init_node = var_decl.ast.init_node.unwrap().?;
    try testing.expect(!resolver.isTypeRef(path, init_node));
}
