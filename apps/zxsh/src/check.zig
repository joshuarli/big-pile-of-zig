//! The checker decides names, types, purity and grouping for the whole
//! program before anything runs, and publishes those decisions as facts that
//! lowering consumes without repeating them.

const std = @import("std");
const cli_form = @import("cli_form.zig");
const ast = @import("ast.zig");
const types = @import("types.zig");
const infer = @import("infer.zig");

const loader = @import("loader.zig");
const diag = @import("diag.zig");
const Source = @import("source.zig").Source;
const Span = @import("source.zig").Span;

fn cliPathEqual(a: []const []const u8, b: []const []const u8) bool {
    if (a.len != b.len) return false;
    for (a, b) |left, right| if (!std.mem.eql(u8, left, right)) return false;
    return true;
}

pub const Type = types.Type;

pub const Ref = union(enum) {
    local: u32,
    global: u32,
    /// A prepared constant, by index into `Facts.constants`. Reading one
    /// produces its value; it occupies no slot and never runs.
    constant: u32,
    /// An imported module's namespace, by module index.
    module: u32,
    /// An immutable alias of a function declaration, with no value slot.
    callable: u32,
};

/// One file of the program.
pub const Module = struct {
    program: ast.Program,
    file: loader.File,
    entry: bool,
};

const ResolvedSyntax = struct { module: u32, ty: *const ast.TypeExpr };

fn resolveSyntax(modules: []const Module, initial: ResolvedSyntax) ?ResolvedSyntax {
    var current = initial;
    for (0..128) |_| {
        const module = modules[current.module];
        var target = current.module;
        if (current.ty.module) |alias| {
            var import_index: usize = 0;
            target = for (module.program.stmts) |stmt| {
                if (stmt.kind != .use) continue;
                const imported = module.file.imports[import_index];
                import_index += 1;
                if (!std.mem.eql(u8, stmt.kind.use.alias, alias)) continue;
                break switch (imported) { .module => |index| index, else => return null };
            } else return null;
        } else if (current.ty.args.len != 0 or std.mem.eql(u8, current.ty.name, "Bytes")) return current;
        const next = for (modules[target].program.stmts) |stmt| {
            if (stmt.kind == .type_decl and std.mem.eql(u8, stmt.kind.type_decl.name, current.ty.name)) break stmt.kind.type_decl.value;
        } else return current;
        current = .{ .module = target, .ty = next };
    }
    return null;
}

fn rawArgumentType(modules: []const Module, ty: *const ast.TypeExpr) bool {
    const list = resolveSyntax(modules, .{ .module = 0, .ty = ty }) orelse return false;
    if (!std.mem.eql(u8, list.ty.name, "List") or list.ty.args.len != 1) return false;
    const item = resolveSyntax(modules, .{ .module = list.module, .ty = list.ty.args[0] }) orelse return false;
    return item.ty.module == null and item.ty.args.len == 0 and std.mem.eql(u8, item.ty.name, "Bytes");
}

fn errorVariantIndex(family: types.ErrorFamily, name: []const u8) ?usize {
    for (family.variants, 0..) |variant, index| {
        if (std.mem.eql(u8, variant.name, name)) return index;
    }
    return null;
}

/// The value of a prepared constant.
pub const ConstValue = union(enum) {
    int: i64,
    float: f64,
    uint: u64,
    duration: u64,
    regex: []const u8,
    uint_list: struct { ty: Type, values: []const u64 },
    list: struct { ty: Type, values: []const ConstValue },
    set: struct { ty: Type, list: Type, values: []const ConstValue },
    record: struct { ty: Type, values: []const ConstValue },
    map: struct { ty: Type, entries: []const ConstValue },
    optional: struct { ty: Type, value: ?*const ConstValue },
    boolean: bool,
    str: []const u8,
    bytes: []const u8,
    path: []const u8,
    enum_value: struct { ty: Type, index: u32, payload: []const ConstValue = &.{} },
    null,

    pub fn typeOf(v: ConstValue) Type {
        return switch (v) {
            .int => .int,
            .float => .float,
            .uint => .uint,
            .duration => .duration,
            .regex => .regex,
            .uint_list => |list| list.ty,
            .list => |list| list.ty,
            .set => |set| set.ty,
            .record => |record| record.ty,
            .map => |map| map.ty,
            .optional => |optional| optional.ty,
            .boolean => .bool,
            .str => .str,
            .bytes => .bytes,
            .path => .path,
            .enum_value => |item| item.ty,
            .null => .null,
        };
    }
};

/// A `proc main` the script calls after its top-level statements because
/// the last of them does not call it.
pub const Main = struct {
    func: u32,
    /// Where an out-of-range `Int` returned by `main`, or arguments it
    /// cannot bind, are reported.
    status_span: Span,
};

/// XSH reports a check's diagnostics grouped by pass, in this order.
const phase_docs = 0;
const phase_constants = 1;
const phase_grouping = 2;
const phase_purity = 3;
const phase_deferred_call = 6;

/// Where a parameter's or field's value comes from at a call.
pub const ArgSource = union(enum) {
    positional: u32,
    named: u32,
    default: *const ast.Expr,
    callee_default,
    empty_collection: Type,
    spread_field: struct { argument: u32, field: u32, ty: Type },
    rest: struct { start: u32, ty: Type },
};

/// A builtin operation an expression resolved to.
pub const Builtin = enum {
    none,
    regex_matches,
    str_byte_len,
    str_is_empty,
    str_count_chars,
    str_count_lines,
    str_lines,
    str_split,
    str_find,
    str_byte_at,
    str_byte_slice,
    bytes_slice,
    bytes_base64,
    str_starts_with,
    str_ends_with,
    str_replace,
    str_trim,
    str_upper,
    str_lower,
    any_require,
    pure_call,
    indexed_closed_call,
    bytes_from_text,
    bytes_from_ints,
    bytes_unpack_be,
    bytes_utf8,
    process_command,
    process_run,
    process_exit_code,
    bytes_concat,
    set_from,
    set_empty,
    map_get,
    map_len,
    map_keys,
    record_get,
    json_get,
    error_fail,
    str_parse_int,
    str_parse_uint,
    list_len,
    set_add,
    set_remove,
    set_to_list,
    list_join,
    list_push,
    list_extend,
    list_is_empty,
    list_get,
    path_display,
    path_bytes,
    path_strip_prefix,
    path_parent,
    path_normalize,
    path_name,
    path_basename,
    process_script_path,
    env_get,
    env_get_or,
    path_read_text,
    path_read_bytes,
    path_exists,
    path_is_dir,
    path_write,
    path_write_atomic,
    path_mkdir,
    path_construct,
    env_int,
    time_now,
    io_stdin_bytes,
    io_write_stderr,
    io_write_stdout,
    io_write_stdout_bytes,
    io_flush_stdout,
    fs_cwd,
    sqlite_memory,
    sqlite_open,
    sqlite_close,
    sqlite_execute,
    sqlite_query,
    sqlite_begin,
    sqlite_commit,
    sqlite_rollback,
    test_skip,
    test_fail,
    test_timeout,
    test_error_kind,
    test_eq,
    test_ne,
    test_temp,
    module_load,
    module_check,
    /// `alias.f(...)`: a call to an imported module's exported callable.
    module_call,
    /// `alias.name`: an imported module's exported binding.
    module_member,
    /// `Schema(...)`: a record schema's constructor.
    construct,
    result_ok,
    typed_error,
    result_error,
    result_context,
    authored_proc_error,
    enum_variant,
    /// `test.run_script(...)?` or `test.expect(...)?`.
    test_script,
};

/// The arguments of `test.run_script` or `test.expect`, each optional one
/// null when omitted.
pub const TestScript = struct {
    expect: bool,
    xsh: bool,
    ctx: *const ast.Expr,
    source: *const ast.Expr,
    status: ?*const ast.Expr = null,
    stdout: ?*const ast.Expr = null,
    stderr: ?*const ast.Expr = null,
    args: ?*const ast.Expr = null,
    name: ?*const ast.Expr = null,
    env: ?*const ast.Expr = null,
    stdin: ?*const ast.Expr = null,
};

pub const TestTemp = struct {
    kind: enum { path, dir, file },
    args: [3]?*const ast.Expr = @splat(null),
};

pub const EffectSet = std.EnumSet(ast.Effect);

/// Where a proc's body requires effects: an operation that needs one, or a
/// call to a proc whose effects it inherits.
pub const EffectSite = union(enum) {
    direct: struct { effect: ast.Effect, span: Span, message: []const u8, reported: bool = false, needs_result: bool = false, note: ?[]const u8 = null, guards: []const u32 = &.{} },
    call: struct { callee: u32, span: Span, expression: ?u32 = null, source: ?*const ast.Expr = null, handles_error: bool = false, guards: []const u32 = &.{} },
};

const ComponentRequirements = struct {
    projections: []const ProjectionRequirement,
    displays: ?[]const OperatorRequirement,
    effect_bound: ?EffectSet,
};

const CallbackEffectApplication = struct {
    wrapper: u32,
    span: Span,
    targets: []const u32,
};

pub const FuncInfo = struct {
    decl: *const ast.Func,
    module: u32,
    /// The name a call path shows: a module's callables are prefixed with
    /// the module's absolute path.
    name: []const u8,
    /// Resolved when the declaring module is checked.
    params: []Type,
    ret: Type,
    stream_item: ?Type = null,
    stream_signature: ?Span = null,
    cli_parameters: []const CliParameter = &.{},
    cli_name: ?[]const u8 = null,
    cli_help: ?[]const u8 = null,
    signature: enum { declared, pending, active, inferred } = .declared,
    body_checked: bool = false,
    has_checked_unit_completion: bool = false,
    ambiguous_lines: ?struct { span: Span, receiver: Type } = null,
    inferred_failure: ?InferredFailure = null,
    inference_root: usize = 0,
    recursive_return: ?Type = null,
    recursive_peers: std.ArrayList(*const ast.Expr) = .empty,
    recursive_default_member: bool = false,
    recovering_default_cycle: bool = false,
    rejected_default_cycle: bool = false,
    active_default: ?*const ast.Expr = null,
    pending_recursive_defaults: std.ArrayList(struct { parameter: usize, span: Span }) = .empty,
    scheme: ?infer.Scheme = null,
    /// The declared effect clause, an upper bound on `effects`.
    declared: ?EffectSet = null,
    /// What the body requires, callees included once `checkEffects` ran.
    effects: EffectSet = .empty,
    /// In source order, as violations are reported.
    sites: std.ArrayList(EffectSite) = .empty,
    /// Every local binding the body declares, parameters first.
    locals: std.ArrayList(Type) = .empty,
    expressions: std.ArrayList(u32) = .empty,
    self_calls: std.ArrayList(u32) = .empty,
    operator_requirements: std.ArrayList(OperatorRequirement) = .empty,
    empty_list_initializers: std.ArrayList(struct { item: Type, span: Span }) = .empty,
    projection_requirements: std.ArrayList(ProjectionRequirement) = .empty,
    component_requirements: ?ComponentRequirements = null,
    rejected_callback_permission: bool = false,
    refused_inferred_field_write: bool = false,
    rejected_operator_application: bool = false,
    /// The globals the body names, in first-use order. XSH requires each
    /// to be initialized when the function is called, whether or not the
    /// read runs.
    captures: std.ArrayList(u32) = .empty,

    fn callProjections(info: *const FuncInfo) []const ProjectionRequirement {
        return if (info.component_requirements) |component| component.projections else info.projection_requirements.items;
    }

    fn callOperators(info: *const FuncInfo) []const OperatorRequirement {
        if (info.component_requirements) |component| {
            if (component.displays) |displays| return displays;
        }
        return info.operator_requirements.items;
    }

    fn callbackEffectBound(info: *const FuncInfo) ?EffectSet {
        return if (info.component_requirements) |component| component.effect_bound else info.declared;
    }
};

const ProjectionRequirement = struct {
    types: infer.Solver.Projection,
    span: Span,
    error_anchor: ?Span = null,
    selection: union(enum) {
        field: struct { name: []const u8, access: ProjectionAccess },
        present_payload,
        guarded_optional,
        fallback_constructor: Type,
        result_part: enum { success, failure },
        map_lookup: Type,
        map_key_list,
        copied_storage: struct {
            writes: std.ArrayList(Type),
            null_requires_uint: bool = false,
            nullable_storage_bound: ?Type = null,
            deferred_ok_item: ?Type = null,
            when_present: ?Type = null,
        },
        list_index,
        slice,
        text_slice,
        loop_item,
        extrema_source,
        shape_source,
        integer_arithmetic: struct {
            operation: enum { multiply, divide, remainder },
            inferred_operand: enum { left, right },
        },
        callback: struct {
            expression: *const ast.Expr,
            argument: ?Type,
            use: CallbackUse,
            function: u32,
        },
    },
};

const ProjectionAccess = union(enum) {
    read: ?Type,
    write: struct { root: Type, nested: bool },
};
const ProjectionSite = union(enum) { declaration: Span, application: Span, write_argument: Span, payload_argument: Span };
const CallbackUse = union(enum) { value, pure_statement, proc_statement, propagation, proc_tail: Type };
const CallbackForwarding = enum { direct, forwarded, effect_outside_scheme, refused };
const ValuePosition = enum { expression, proc_completion };
pub const MapPipeline = struct { item: u32, mode: enum { complete, count_empty, produce } };
pub const KeyStageLayout = struct { item: u32, keys: ?Type = null };
pub const ParallelLayout = union(enum) { identity, single_worker: u32, workers: u32 };
const PipelineKeyDomain = enum { sort, count };
const CallbackInstantiations = std.AutoHashMapUnmanaged(Type, []const Type);

const BinaryRequirement = struct {
    kind: enum { equality, ordering, integer_add, recursive_add, subtract, uint_div },
    left: Type,
    right: Type,
};

const ReceiverMethod = enum {
    parent,
    normalize,
    trim,
    count_lines,
    lines,
    find,
    len,

    fn builtin(method: ReceiverMethod) Builtin {
        return switch (method) {
            .parent => .path_parent,
            .normalize => .path_normalize,
            .trim => .str_trim,
            .count_lines => .str_count_lines,
            .lines => .str_lines,
            .find => .str_find,
            .len => .list_len,
        };
    }

    fn schemeName(method: ReceiverMethod) []const u8 {
        return switch (method) {
            .parent => "PathParent",
            .normalize => "PathNormalize",
            .trim, .count_lines, .lines, .find => @tagName(method),
            .len => "Length",
        };
    }

    fn accepts(method: ReceiverMethod, receiver: Type, table: types.View) bool {
        return switch (method) {
            .parent, .normalize => receiver == .path or receiver == .rel_path,
            .trim, .count_lines, .lines => receiver == .str or receiver == .bytes,
            .find => receiver == .str,
            .len => receiver == .bytes or switch (table.desc(receiver)) {
                .list, .nonempty, .map => true,
                else => false,
            },
        };
    }

    fn preservesReceiver(method: ReceiverMethod) bool {
        return switch (method) {
            .parent, .normalize, .trim => true,
            .count_lines, .lines, .find, .len => false,
        };
    }
};

const DisplayRequirement = struct {
    value: Type,
    span: Span,
    form: enum { print, format },
    guarded: bool,
};

const FallbackRequirement = struct {
    value: Type,
    default_type: Type,
    span: Span,
    projected: bool,
    guarded_sibling: bool,
    declared_result: bool,
    unsigned_return: bool = false,
};

const FallbackSite = union(enum) { argument: Span, application: Span, declaration: Span };

const StoreRequirement = struct {
    destination: Type,
    value: Type,
    span: Span,
    kind: enum { field, nullable_local, nullable_parameter, nullable_branch, unsigned_local },
    when_present: ?Type = null,
};

const ArgumentSite = enum { expression, parameter, result_constructor, branch_value, inferred_record_store };

const NullGuardTest = struct { subject: *const ast.Expr, present_outcome: bool };
const ScopedNullGuard = struct { function: u32, condition: u32, source: Type, comparison: NullGuardTest, subject_on_left: bool };
const CopiedCycle = struct {
    components: []const ?usize,
    writes: []const Write,

    const Write = struct {
        source: usize,
        replacement: union(enum) { parameter: usize, concrete: Type },
    };

    const Bound = struct {
        payload: Type = .null,
        nullable: bool = false,
        open: bool = false,
    };
};

const ScopedCopiedStore = struct {
    function: u32,
    block: *const ast.Block,
    subject: Type,
    comparison: ?ScopedNullGuard = null,
};

const TableRowsRequirement = struct {
    value: Type,
    shape: enum { row, collection },
    stage: Span,
};
const SumRequirement = struct {
    value: Type,
    shape: enum { item, collection },
    stage: Span,
};

const PipelineRequirementSite = union(enum) {
    stage,
    application: struct { call: Span, argument: ?Span = null },
};

const CollectYield = enum { item, delegation };

const OperatorRequirement = union(enum) {
    binary: BinaryRequirement,
    negation: struct {
        operand: Type,
        source: union(enum) { local: Span, forwarded },
    },
    map_key: struct { map: Type, key: Type, span: Span },
    display: DisplayRequirement,
    store: StoreRequirement,
    guarded_field: struct { field_type: Type, declared: Type, span: Span },
    fallback: FallbackRequirement,
    path_operand: struct { value: Type, span: Span },
    receiver_method: struct { receiver: Type, method: ReceiverMethod, span: Span, guarded: bool = false },
    byte_at: struct { receiver: Type, index: Type, span: Span },
    pipeline_key: struct { item: Type, span: Span, domain: PipelineKeyDomain },
    table_rows: TableRowsRequirement,
    sum: SumRequirement,
    collect_item: struct { item: Type, span: Span, kind: CollectYield = .item },
    extrema_item: struct { item: Type, stage: Span, inferred_literal_operands: bool },
    reduce_value: struct { item: Type, stage: Span, mode: ast.ReduceMode },

    fn status(requirement: OperatorRequirement, table: types.Table) enum { open, poisoned, concrete } {
        return switch (requirement) {
            .binary => |binary| if (table.isOpen(binary.left) or table.isOpen(binary.right))
                .open
            else if (binary.left == .poison or binary.right == .poison)
                .poisoned
            else
                .concrete,
            .negation => |negation| if (table.isOpen(negation.operand))
                .open
            else if (negation.operand == .poison)
                .poisoned
            else
                .concrete,
            .map_key => |key_check| if (table.isOpen(key_check.key) or table.isOpen(key_check.map))
                .open
            else if (key_check.key == .poison or key_check.map == .poison)
                .poisoned
            else
                .concrete,
            .display => |display| if (table.isOpen(display.value))
                .open
            else if (display.value == .poison)
                .poisoned
            else
                .concrete,
            .store => |store| if (store.when_present == .null and store.kind != .unsigned_local)
                .concrete
            else if (table.isOpen(store.destination) or table.isOpen(store.value) or table.isOpen(store.when_present orelse .bool))
                .open
            else if (store.destination == .poison or store.value == .poison)
                .poisoned
            else
                .concrete,
            .guarded_field => |field| if (table.isOpen(field.field_type))
                .open
            else if (field.field_type == .poison or field.declared == .poison)
                .poisoned
            else
                .concrete,
            .fallback => |fallback| if (table.isOpen(fallback.value))
                .open
            else if (fallback.value == .poison)
                .poisoned
            else
                .concrete,
            .path_operand => |value| if (table.isOpen(value.value)) .open else if (value.value == .poison) .poisoned else .concrete,
            .receiver_method => |method| if (table.isOpen(method.receiver))
                .open
            else if (method.receiver == .poison)
                .poisoned
            else
                .concrete,
            .collect_item => |value| if (table.isOpen(value.item)) .open else if (value.item == .poison) .poisoned else .concrete,
            .extrema_item => |value| if (table.isOpen(value.item))
                .open
            else if (value.item == .poison)
                .poisoned
            else
                .concrete,
            .reduce_value => |value| if (table.isOpen(value.item))
                .open
            else if (value.item == .poison)
                .poisoned
            else
                .concrete,
            .sum => |sum| if (table.isOpen(sum.value))
                .open
            else if (sum.value == .poison)
                .poisoned
            else
                .concrete,
            .table_rows => |rows| if (table.isOpen(rows.value))
                .open
            else if (rows.value == .poison)
                .poisoned
            else
                .concrete,
            .pipeline_key => |key| if (table.isOpen(key.item))
                .open
            else if (key.item == .poison)
                .poisoned
            else
                .concrete,
            .byte_at => |byte| if (table.isOpen(byte.receiver) or table.isOpen(byte.index))
                .open
            else if (byte.receiver == .poison or byte.index == .poison)
                .poisoned
            else
                .concrete,
        };
    }
};

pub const CliParameter = struct { form: ?[]const u8 = null, minimum: ?i64 = null };

pub const Instance = struct {
    func: u32,
    arguments: []const Type,
    params: []const Type,
    ret: Type,
    locals: []const Type,
    types: std.AutoHashMapUnmanaged(u32, Type) = .empty,
    value_ifs: std.AutoHashMapUnmanaged(*const ast.Stmt, Type) = .empty,
    calls: std.AutoHashMapUnmanaged(u32, u32) = .empty,
    stream_sources: std.AutoHashMapUnmanaged(u32, ForStream) = .empty,
    key_stages: std.AutoHashMapUnmanaged(u32, KeyStageLayout) = .empty,
};

pub const GenericCall = struct {
    callee: u32,
    owner: ?u32,
    arguments: []const Type,
    span: Span,
    empty_literals: []const EmptyLiteral = &.{},
};

const GenericCallEntry = struct {
    id: u32,
    call: GenericCall,

    fn lessThan(_: void, left: GenericCallEntry, right: GenericCallEntry) bool {
        if (left.call.span.start != right.call.span.start) return left.call.span.start < right.call.span.start;
        return left.id < right.id;
    }
};

pub const Facts = struct {
    types: []Type,
    assertion_error: ?Type = null,
    /// Every compound type the program uses.
    table: types.Table,
    refs: []Ref,
    /// Index into `funcs` for each call expression.
    calls: []u32,
    /// The builtin each method expression resolved to.
    builtins: []Builtin,
    /// Selected variant index for each typed error constructor expression.
    error_variants: []u32,
    generic_constructors: std.AutoHashMapUnmanaged(u32, Builtin) = .empty,
    guarded_displays: std.AutoHashMapUnmanaged(u32, void) = .empty,
    inferred_methods: std.AutoHashMapUnmanaged(u32, Builtin) = .empty,
    guarded_inferred_methods: std.AutoHashMapUnmanaged(u32, void) = .empty,
    null_guard_tests: std.AutoHashMapUnmanaged(u32, NullGuardTest) = .empty,
    null_effect_arguments: std.AutoHashMapUnmanaged(u32, void) = .empty,
    generic_module_calls: std.AutoHashMapUnmanaged(u32, void) = .empty,
    generic_calls: std.AutoHashMapUnmanaged(u32, GenericCall) = .empty,
    function_values: std.AutoHashMapUnmanaged(u32, void) = .empty,
    enum_constructors: std.AutoHashMapUnmanaged(u32, u32) = .empty,
    pure_values: std.AutoHashMapUnmanaged(u32, struct { target: u32, span: Span }) = .empty,
    closed_values: std.AutoHashMapUnmanaged(u32, u32) = .empty,
    closed_calls: std.AutoHashMapUnmanaged(u32, Ref) = .empty,
    callback_calls: std.AutoHashMapUnmanaged(u32, void) = .empty,
    callback_parameter_arguments: std.AutoHashMapUnmanaged(u32, void) = .empty,
    map_pipelines: std.AutoHashMapUnmanaged(u32, MapPipeline) = .empty,
    reduce_items: std.AutoHashMapUnmanaged(u32, u32) = .empty,
    fold_slots: std.AutoHashMapUnmanaged(u32, struct { accumulator: u32, item: u32 }) = .empty,
    key_stages: std.AutoHashMapUnmanaged(u32, KeyStageLayout) = .empty,
    instances: std.ArrayList(Instance) = .empty,
    parallel_stages: std.AutoHashMapUnmanaged(u32, ParallelLayout) = .empty,
    function_instances: []u32 = &.{},
    entry_instances: std.AutoHashMapUnmanaged(u32, u32) = .empty,
    /// The member each `is` test checks for.
    tested: []Type,
    tested_error_variants: std.AutoHashMapUnmanaged(u32, u32) = .empty,
    /// How each call with named or defaulted arguments fills its
    /// parameters, by call expression id.
    call_plans: std.AutoHashMapUnmanaged(u32, []const ArgSource) = .empty,
    default_locals: std.AutoHashMapUnmanaged(u32, void) = .empty,
    /// Constant defaults whose physical value needs validation at argument binding.
    prepared_uint_defaults: std.AutoHashMapUnmanaged(u32, ConstValue) = .empty,
    expanded_calls: std.AutoHashMapUnmanaged(u32, []const *ast.Expr) = .empty,
    main_spreads: std.AutoHashMapUnmanaged(u32, bool) = .empty,
    eager_result_uses: std.AutoHashMapUnmanaged(u32, void) = .empty,
    implicit_unit_results: std.AutoHashMapUnmanaged(u32, void) = .empty,
    uint_list_inputs: std.AutoHashMapUnmanaged(u32, Type) = .empty,
    uint_record_inputs: std.AutoHashMapUnmanaged(u32, Type) = .empty,
    cli_constants: std.AutoHashMapUnmanaged(u32, ConstValue) = .empty,
    cli_default_records: std.AutoHashMapUnmanaged(u32, ConstValue) = .empty,
    cli_parse_records: std.AutoHashMapUnmanaged(u32, ConstValue) = .empty,
    cli_constant_lists: std.AutoHashMapUnmanaged(u32, void) = .empty,
    cli_parameters: []const CliParameter = &.{},
    cli_name: ?[]const u8 = null,
    cli_help: ?[]const u8 = null,
    /// How each constructor call fills its record's fields, in the record
    /// type's sorted field order.
    constructs: std.AutoHashMapUnmanaged(u32, []const ArgSource) = .empty,
    test_scripts: std.AutoHashMapUnmanaged(u32, TestScript) = .empty,
    test_timeouts: std.AutoHashMapUnmanaged(u32, [2]?*const ast.Expr) = .empty,
    test_temps: std.AutoHashMapUnmanaged(u32, TestTemp) = .empty,
    test_assertion_args: std.AutoHashMapUnmanaged(u32, [3]?*const ast.Expr) = .empty,
    for_ranges: std.AutoHashMapUnmanaged(*const ast.Stmt, ForRange) = .empty,
    for_streams: std.AutoHashMapUnmanaged(*const ast.Stmt, ForStream) = .empty,
    collected_streams: std.AutoHashMapUnmanaged(u32, ForStream) = .empty,
    noncompleting_retries: std.AutoHashMapUnmanaged(u32, void) = .empty,
    string_recoveries: std.AutoHashMapUnmanaged(u32, *const ast.Expr) = .empty,
    table_sources: std.AutoHashMapUnmanaged(u32, void) = .empty,
    table_stream_types: std.AutoHashMapUnmanaged(Type, struct { list: Type, next: Type }) = .empty,
    aggregate_sources: std.AutoHashMapUnmanaged(u32, void) = .empty,
    aggregate_stream_next: std.AutoHashMapUnmanaged(Type, Type) = .empty,
    pipeline_stream_arguments: std.AutoHashMapUnmanaged(u32, ForStream) = .empty,
    delegated_streams: std.AutoHashMapUnmanaged(u32, DelegatedStream) = .empty,
    stream_bindings: std.AutoHashMapUnmanaged(*const ast.Stmt, ForStream) = .empty,
    bound_stream_loops: std.AutoHashMapUnmanaged(*const ast.Stmt, BoundStream) = .empty,
    bound_stream_collections: std.AutoHashMapUnmanaged(u32, BoundStream) = .empty,
    bindings: std.AutoHashMapUnmanaged(*const ast.Stmt, Ref) = .empty,
    guard_failure_bindings: std.AutoHashMapUnmanaged(*const ast.Stmt, Ref) = .empty,
    fallback_bindings: std.AutoHashMapUnmanaged(u32, Ref) = .empty,
    binding_fields: std.AutoHashMapUnmanaged(*const ast.BindingField, BindingField) = .empty,
    func_index: std.AutoHashMapUnmanaged(*const ast.Func, u32) = .empty,
    funcs: []FuncInfo,
    globals: std.ArrayList(Type) = .empty,
    /// The name of each global, for the failure a read before its
    /// initializer has run reports.
    global_names: std.ArrayList([]const u8) = .empty,
    constants: std.ArrayList(ConstValue) = .empty,
    main: ?Main = null,
    entry_locals: std.ArrayList(Type) = .empty,
    /// The final top-level statement is an `Int` that becomes the exit status.
    exit_value: bool = false,
    /// `if` statements in value position: a body's tail, which XSH reads as
    /// an `if` expression.
    value_ifs: std.AutoHashMapUnmanaged(*const ast.Stmt, Type) = .empty,
    pattern_aliases: std.AutoHashMapUnmanaged(*const ast.Stmt, Ref) = .empty,
    result_matches: std.AutoHashMapUnmanaged(*const ast.Stmt, ResultMatch) = .empty,
    result_match_value_forms: std.AutoHashMapUnmanaged(*const ast.Stmt, *const ast.Expr) = .empty,
    if_error_variants: std.AutoHashMapUnmanaged(*const ast.Stmt, struct { variant: u32, fields: []const BindingField }) = .empty,
    result_value_matches: std.AutoHashMapUnmanaged(*const ast.Expr, ResultValueMatch) = .empty,
    result_value_bindings: std.AutoHashMapUnmanaged(*const ast.Expr, [2]?u32) = .empty,
    scalar_match_bindings: std.AutoHashMapUnmanaged(*const ast.ScalarMatchArm, Ref) = .empty,
    dynamic_contracts: std.ArrayList(CheckedModuleContract) = .empty,
    dynamic_calls: std.AutoHashMapUnmanaged(u32, DynamicCall) = .empty,
    dynamic_projections: std.AutoHashMapUnmanaged(u32, Ref) = .empty,
    dynamic_value_reads: std.AutoHashMapUnmanaged(u32, DynamicValueRead) = .empty,
    constant_exports: std.AutoHashMapUnmanaged(*const ast.Stmt, ConstantExport) = .empty,
    record_indexes: std.AutoHashMapUnmanaged(u32, u32) = .empty,
    record_gets: std.AutoHashMapUnmanaged(u32, RecordGet) = .empty,
    guarded_method_receivers: std.AutoHashMapUnmanaged(u32, *const ast.Expr) = .empty,
};

const ResultValueMatch = struct {
    literal_indexes: []const u32,
    family: Type,
    variant: u32,
    fields: []const BindingField,
};

pub const CheckedModuleContract = struct {
    exact: bool,
    methods: []const ContractExport,
    values: []const ContractValue,
};

pub const ContractValue = struct {
    name: []const u8,
    ty: Type,
    optional: bool,
};
pub const DynamicCall = struct { contract: u32, method: u32, receiver: Ref };
pub const DynamicValueRead = struct {
    access: union(enum) { field: u32, key: []const u8 },
    receiver: Ref,
};
pub const ConstantExport = struct { index: u32, ty: Type };
pub const RecordGet = struct {
    access: union(enum) { field: u32, key: *const ast.Expr },
    optional_receiver: ?*const ast.Expr = null,
};

pub const ResultMatch = struct {
    success: ?u32,
    failure: ?u32,
    fields: []const BindingField,
};

pub const ForRange = struct {
    start: ?*const ast.Expr,
    end: *const ast.Expr,
};

pub const ForStream = struct {
    function: u32,
    cursor: Type,
    next: Type,
    arguments: []const *ast.Expr = &.{},
    named: []const ast.NamedArg = &.{},
    plan: ?[]const ArgSource = null,
    application: ?u32 = null,
    limit: ?*const ast.Expr = null,
    collected_list: ?Type = null,
};
pub const DelegatedStream = union(enum) {
    direct: struct { owner: u32, stream: ForStream },
    bound: BoundStream,
    file_lines: struct { path: *const ast.Expr, method_span: Span, cursor: Type, next: Type },
};
pub const BoundStream = struct { slot: u32, cursor: Type, next: Type };

pub const BindingField = struct {
    index: u32,
    ty: Type,
    ref: ?Ref = null,
};

/// The predeclared script argument list is always global 0.
pub const args_global: u32 = 0;
const no_call = std.math.maxInt(u32);

/// Checks the program's modules, visiting them in `order` (imports first,
/// the entry last). `expr_count` is the size of their shared id space.
pub fn check(arena: std.mem.Allocator, source: Source, modules: []const Module, order: []const u32, expr_count: u32, diags: *diag.List) error{OutOfMemory}!Facts {
    const program: struct { expr_count: u32 } = .{ .expr_count = expr_count };
    var c: Checker = .{
        .arena = arena,
        .source = source,
        .diags = diags,
        .facts = .{
            .types = try arena.alloc(Type, program.expr_count),
            .table = try .init(arena),
            .refs = try arena.alloc(Ref, program.expr_count),
            .calls = try arena.alloc(u32, program.expr_count),
            .builtins = try arena.alloc(Builtin, program.expr_count),
            .error_variants = try arena.alloc(u32, program.expr_count),
            .tested = try arena.alloc(Type, program.expr_count),
            .funcs = &.{},
        },
    };
    @memset(c.facts.types, .poison);
    @memset(c.facts.refs, .{ .local = std.math.maxInt(u32) });
    @memset(c.facts.calls, no_call);
    @memset(c.facts.builtins, .none);
    @memset(c.facts.error_variants, std.math.maxInt(u32));
    c.solver = .{ .arena = arena, .table = &c.facts.table };
    try c.run(modules, order);
    if (c.collection_method_without_contract and !c.producer_contracts_required and !diags.has()) {
        try c.compactGroundFailure();
    }
    return c.facts;
}

const Binding = struct {
    name: []const u8,
    ref: Ref,
    ty: Type,
    mutable: bool,
    proofs: []Narrowing = &.{},
    false_proofs: []Narrowing = &.{},
    exported: bool = false,
    missing_collection_contract: bool = false,
    empty_set_diagnostic: ?usize = null,
    unproduced_pipeline_list: bool = false,
    nonempty_list: bool = false,
    nonempty_from_mutable: bool = false,
    contract: ?u32 = null,
    generic_origin: ?GenericOrigin = null,
    failed_constructor_default: bool = false,
    inferred_method_result: bool = false,
    entry_stream: bool = false,
    stream_may_fail: bool = false,
    copied_storage_projection: ?usize = null,
    unknown: bool = false,
};

const GenericOrigin = struct { name: []const u8, args: []const Type };

pub const ContractExport = struct {
    syntax: ast.ModuleExport,
    params: []Type,
    ret: Type,
};

const SchemaField = struct {
    name: []const u8,
    ty: Type,
    default: ?*const ast.Expr,
};

const CycleRef = struct { span: Span, name: []const u8 };

const TypeDecl = struct {
    stmt: *const ast.Stmt,
    module: u32,
    exported: bool,
    /// `cyclic` once its own declaration reported the cycle it is part of.
    state: enum { pending, active, ready, cyclic } = .pending,
    ty: Type = .poison,
    /// A record schema's fields in declaration order; null for an alias.
    schema: ?[]const SchemaField = null,
    contract: ?CheckedModuleContract = null,
    runtime_contract: ?u32 = null,
};

const Constant = struct {
    stmt: *const ast.Stmt,
    state: enum { pending, active, ready, failed } = .pending,
    ty: Type = .poison,
    /// The annotation, resolved when the constant is hoisted.
    declared: ?Type = null,
};

const ConstFailure = struct {
    span: Span,
    message: []const u8,
    code: []const u8 = "check.const",
    typecheck_reports: bool = false,
};

const ConstResult = union(enum) {
    value: ConstValue,
    failed: ConstFailure,
};

/// XSH's bound on constant preparation: nesting depth and total steps.
const max_const_depth = 128;
const max_const_steps = 100_000;

const NarrowingState = union(enum) { typed: Type, inferred_present, invalidated, place_overwritten };

const Narrowing = struct {
    ref: Ref,
    path: []const []const u8 = &.{},
    state: NarrowingState,
    declared: Type,
    mutable: bool,

    fn readType(fact: Narrowing) Type {
        return if (fact.state == .typed) fact.state.typed else fact.declared;
    }
};

const CollectScope = struct {
    expected: ?Type,
    kind: enum { stream, collect },
    empty_splices: std.ArrayList(*const ast.Expr) = .empty,
    item: ?Type = null,
};

const InferredFailure = enum { ordinary, string };

const InferredReturnCandidate = struct {
    ty: Type,
    span: Span,
    explicit_return: bool,
};

const RetryAttempt = struct { failure: ?Type = null, assertion_span: ?Span = null };

const Context = struct {
    kind: enum { entry, pure, proc },
    /// Inside a `test` body, where the `test` module's control helpers work.
    in_test: bool = false,
    func: ?u32,
    ret: Type,
    inferred_ret: bool = false,
    inferred_pure: bool = false,
    inferred_proc: bool = false,
    inferred_type: ?Type = null,
    inferred_failure: ?InferredFailure = null,
    inferred_returns: std.ArrayList(InferredReturnCandidate) = .empty,
    inferred_pure_propagations: std.ArrayList(Span) = .empty,
    callback_failure: ?Type = null,
    inferred_poison: bool = false,
    inferred_conflict: bool = false,
    in_default: bool = false,
    recursive_default_dependency: bool = false,
    origin_default: ?u32 = null,
    origin_bare_tail: ?u32 = null,
    in_default_return: bool = false,
    in_pipeline: bool = false,
    parallel_scope: ?usize = null,
    pure_callback_scope: ?usize = null,
    parallel_worker: bool = false,
    statement_expr: ?u32 = null,
    callback_try: ?u32 = null,
    callback_tail: ?u32 = null,
    authored_error: ?struct { success: Type, payload: Type, span: Span } = null,
    result_branch: ?struct { expression: u32, span: Span } = null,
    result_match_subject: ?u32 = null,
    pipeline_tail: ?*const ast.Stmt = null,
    sorted_initializer: ?struct { binding: *const ast.Stmt, list: Type } = null,
    completion_pipeline: ?struct { expression: u32, binding: enum { discarded, inferred, annotated } } = null,
    in_defer: bool = false,
    in_recovery: bool = false,
    retry_attempt: ?*RetryAttempt = null,
    direct_recovery: ?*const ast.Expr = null,
    recovery_failure: ?Type = null,
    recovery_broad: bool = false,
    recovery_expected_failure: ?Type = null,
    recovery_invalid_failure: bool = false,
    return_reachable: bool = true,
    loops: u32 = 0,
    collect: ?*CollectScope = null,
};

const EmptyLiteral = struct {
    expression: *const ast.Expr,
    argument: ?*const ast.Expr,
};

const LiteralInference = struct {
    argument: ?*const ast.Expr = null,
    next: ?*const ast.Expr = null,
    open: std.ArrayList(*const ast.Expr) = .empty,
    empty: std.ArrayList(EmptyLiteral) = .empty,

    fn noteEmpty(self: *LiteralInference, arena: std.mem.Allocator, expression: *const ast.Expr) error{OutOfMemory}!void {
        try self.empty.append(arena, .{ .expression = expression, .argument = self.argument });
    }
};

const OriginCheck = struct {
    expression: *const ast.Expr,
    parameter_default: ?u32,
};

const OriginChecks = struct {
    by_statement: []std.ArrayList(OriginCheck),
    functions: []?u32,
    inferred_defaults: std.AutoHashMapUnmanaged(u32, struct { parameter: Type, actual: Type }) = .empty,
    unsettled_calls: std.AutoHashMapUnmanaged(u32, u32) = .empty,
    rejected_components: std.ArrayList([]const u32) = .empty,
};

const Checker = struct {
    solver: infer.Solver = undefined,
    origins: ?*OriginChecks = null,
    depth_refused: bool = false,
    arena: std.mem.Allocator,
    splice_checked: std.AutoHashMapUnmanaged(u32, Type) = .empty,
    const_default_module: ?u32 = null,
    unknown_expressions: std.AutoHashMapUnmanaged(u32, void) = .empty,
    source: Source,
    diags: *diag.List,
    facts: Facts,
    scopes: std.ArrayList(std.ArrayList(Binding)) = .empty,
    /// Each module's callables by name.
    module_funcs: []std.StringHashMapUnmanaged(u32) = &.{},
    /// Each module's top-level bindings once it is checked: what an
    /// importer reaches through its namespace.
    module_top: [][]const Binding = &.{},
    /// Each module's declared types by name, indexing `type_decls`.
    module_types: []std.StringHashMapUnmanaged(u32) = &.{},
    module_names: []const []const u8 = &.{},
    type_decls: std.ArrayList(TypeDecl) = .empty,
    type_parameters: []const []const u8 = &.{},
    resolving_stream_signature: bool = false,
    signature_stream_span: ?Span = null,
    generic_declaration_span: ?Span = null,
    type_arguments: []const Type = &.{},
    specialized_schema: ?[]const SchemaField = null,
    scope_module: u32 = 0,
    specialization_depth: u8 = 0,
    /// Set when resolving a declaration ran into one being resolved.
    cycle_seen: bool = false,
    /// Declarations being resolved, outermost first.
    resolving: u32 = 0,
    /// The first reference the outermost declaration made that led into a
    /// cycle: XSH reports the cycle there, once for each declaration in it.
    cycle_ref: ?CycleRef = null,
    module: u32 = 0,
    /// Every constant hoisted so far, by `Ref.constant` index.
    constants: std.ArrayList(Constant) = .empty,
    const_index: std.AutoHashMapUnmanaged(*const ast.Stmt, u32) = .empty,
    const_steps: u32 = 0,
    /// The declared type an empty list literal about to be checked takes.
    list_expected: ?Type = null,
    constructor_annotation: ?struct { expr: u32, decl: u32, args: ?[]const Type } = null,
    expression_depth: u32 = 0,
    return_expression: ?struct { id: u32, expected: Type } = null,
    empty_map_expected: ?struct { id: u32, ty: Type } = null,
    literal_inference: ?*LiteralInference = null,
    erased_record_literal_depth: u32 = 0,
    missing_collection_contracts: std.AutoHashMapUnmanaged(u32, void) = .empty,
    collection_method_without_contract: bool = false,
    producer_contracts_required: bool = false,
    callback_effects: std.AutoArrayHashMapUnmanaged(u32, CallbackEffectApplication) = .empty,
    variant_expected: ?Type = null,
    module_statements: []const *const ast.Stmt = &.{},
    statement_index: usize = 0,
    forward_missing: ?*bool = null,
    forward_depth: u32 = 0,
    inference_stack: std.ArrayList(u32) = .empty,
    /// Narrowing facts in force, innermost last: a binding read as a
    /// narrower type than it was declared with. A scope removes the facts
    /// added inside it when it ends.
    narrowings: std.ArrayList(Narrowing) = .empty,
    guarded_record_uses: std.ArrayList(struct { id: u32, function: ?u32 }) = .empty,
    scoped_null_guard: ?ScopedNullGuard = null,
    scoped_copied_store: ?ScopedCopiedStore = null,
    implicit_path_condition: ?u32 = null,
    copied_constructor_contexts: std.AutoHashMapUnmanaged(u32, Type) = .empty,
    deferred_copied_oks: std.AutoHashMapUnmanaged(u32, struct { result: Type, item: ?Type = null }) = .empty,
    narrowing_marks: std.ArrayList(usize) = .empty,
    /// The block whose constants are being prepared, at its entry.
    hoisting: []const *const ast.Stmt = &.{},
    ctx: Context = .{ .kind = .entry, .func = null, .ret = .unit },
    optional_record_receiver: ?u32 = null,
    path_line_method: ?u32 = null,

    fn moduleFuncs(self: *Checker) *std.StringHashMapUnmanaged(u32) {
        return &self.module_funcs[self.module];
    }

    fn callableTarget(self: *Checker, name: []const u8) ?u32 {
        if (self.bindingInScope(name)) |binding| {
            if (binding.ref == .callable) return binding.ref.callable;
        }
        return self.moduleFuncs().get(name);
    }

    fn run(self: *Checker, modules: []const Module, order: []const u32) error{OutOfMemory}!void {
        const names = try self.arena.alloc([]const u8, modules.len);
        for (modules, names) |module, *name| name.* = std.fs.path.stem(module.file.absolute);
        self.module_names = names;
        self.module_funcs = try self.arena.alloc(std.StringHashMapUnmanaged(u32), modules.len);
        @memset(self.module_funcs, .empty);
        self.module_top = try self.arena.alloc([]const Binding, modules.len);
        @memset(self.module_top, &.{});
        self.module_types = try self.arena.alloc(std.StringHashMapUnmanaged(u32), modules.len);
        @memset(self.module_types, .empty);
        for (modules, 0..) |module, mi| {
            for (module.program.stmts, 0..) |stmt, stmt_index| {
                const decl = switch (stmt.kind) {
                    .type_decl => |t| t,
                    else => continue,
                };
                const variants = decl.value.variants orelse continue;
                for (variants, decl.value.variant_spans) |variant, span| {
                    try self.checkModuleShadow(variant, span);
                    for (module.program.stmts[0..stmt_index]) |earlier| {
                        if (earlier.kind != .type_decl) continue;
                        const earlier_variants = earlier.kind.type_decl.value.variants orelse continue;
                        for (earlier_variants) |name| {
                            if (std.mem.eql(u8, variant, name)) try self.err("check.duplicate-name", "duplicate enum constructor name", span, "duplicate enum constructor name");
                        }
                    }
                    for (module.program.stmts) |other| {
                        const name: ?[]const u8 = switch (other.kind) {
                            .func => |f| f.name,
                            .let => |binding| binding.name,
                            else => null,
                        };
                        if (name == null or !std.mem.eql(u8, variant, name.?)) continue;
                        const message = if (other.kind == .func) "duplicate top-level name" else "duplicate name in scope";
                        try self.err("check.duplicate-name", message, other.span, message);
                    }
                }
            }
            for (module.program.stmts) |stmt| {
                const decl = switch (stmt.kind) {
                    .type_decl => |t| t,
                    else => continue,
                };
                if (std.mem.eql(u8, decl.name, "Error") or std.mem.eql(u8, decl.name, "Result")) {
                    const message = try self.diags.fmt("type name `{s}` conflicts with a built-in type", .{decl.name});
                    try self.err("check.duplicate-name", message, stmt.span, message);
                    continue;
                }
                if (self.module_types[mi].contains(decl.name)) {
                    try self.err("check.duplicate-name", "duplicate name in scope", decl.name_span, "duplicate name in scope");
                    continue;
                }
                try self.module_types[mi].put(self.arena, decl.name, @intCast(self.type_decls.items.len));
                try self.type_decls.append(self.arena, .{ .stmt = stmt, .module = @intCast(mi), .exported = decl.exported });
            }
        }
        var funcs: std.ArrayList(FuncInfo) = .empty;
        for (modules, 0..) |module, mi| {
            self.module = @intCast(mi);
            for (module.program.stmts) |stmt| {
                const func = switch (stmt.kind) {
                    .func => |f| f,
                    else => continue,
                };
                if (untypedProcMainParam(func)) |param| {
                    const stmts = module.program.stmts;
                    if (!module.entry or func.exported or stmts[stmts.len - 1].kind != .exit) {
                        return self.unsupported(param.span, "an untyped entry parameter");
                    }
                }
                const index: u32 = @intCast(funcs.items.len);
                try self.checkModuleShadow(func.name, stmt.span);
                if (self.moduleFuncs().get(func.name)) |previous| {
                    if (func.cli and funcs.items[previous].decl.cli) {
                        for (funcs.items) |earlier| {
                            if (earlier.module != mi or !earlier.decl.cli) continue;
                            if (cliPathEqual(earlier.decl.cli_path, func.cli_path)) {
                                const message = "this subcommand path is already declared";
                                try self.err("check.cli-entry", message, func.span, message);
                            }
                        }
                    } else {
                        try self.err("check.duplicate-name", "duplicate top-level name", func.span, "duplicate top-level name");
                        continue;
                    }
                } else {
                    try self.moduleFuncs().put(self.arena, func.name, index);
                }
                if (func.cli) for (func.cli_path) |word| if (std.mem.eql(u8, word, "help")) {
                    const message = "`help` is reserved by the CLI parser";
                    try self.err("check.cli-entry", message, func.span, message);
                };
                try self.facts.func_index.put(self.arena, func, index);
                // Signatures resolve once the module's imports are bound.
                const params = try self.arena.alloc(Type, func.params.len);
                @memset(params, .poison);
                const ret: Type = .poison;
                var declared: ?EffectSet = null;
                if (func.effects) |effects| {
                    var set: EffectSet = .empty;
                    for (effects) |effect| set.insert(effect);
                    declared = set;
                }
                const name = if (module.entry) func.name else try std.fmt.allocPrint(self.arena, "{s}.{s}", .{ module.file.absolute, func.name });
                try funcs.append(self.arena, .{ .decl = func, .module = @intCast(mi), .name = name, .params = params, .ret = ret, .declared = declared });
            }
        }
        self.facts.funcs = funcs.items;

        // A cycle is a load error: XSH reports it alone.
        var cycles = false;
        for (modules) |module| {
            var next: usize = 0;
            for (module.program.stmts) |stmt| {
                if (stmt.kind != .use) continue;
                defer next += 1;
                if (module.file.imports[next] != .cycle) continue;
                cycles = true;
                try self.diags.add(.{ .phase = 0, .code = "parse.module-cycle", .message = "cyclic module import", .span = stmt.span, .label = "module import cycle starts here" });
            }
        }
        if (cycles) return;

        const raw_args = for (self.facts.funcs) |info| {
            if (info.module != 0 or info.decl.cli or info.decl.kind != .proc or !std.mem.eql(u8, info.decl.name, "main") or info.decl.params.len != 1) continue;
            const param = info.decl.params[0];
            if (param.rest and param.ty != null and rawArgumentType(modules, param.ty.?)) break true;
        } else false;
        const list_str = try self.facts.table.list(self.arena, if (raw_args) .bytes else .str);
        try self.facts.globals.append(self.arena, list_str);
        try self.facts.global_names.append(self.arena, "args");
        for (order) |mi| try self.checkModule(modules[mi], mi, list_str);
        const affected = try self.arena.alloc(bool, self.facts.funcs.len);
        @memset(affected, false);
        for (self.facts.funcs, 0..) |info, index| {
            if (info.ret == .any and self.directGuardedBlock(info.decl.body, @intCast(index), 0)) affected[index] = true;
        }
        for (0..self.facts.funcs.len) |_| {
            var changed = false;
            for (self.facts.funcs, 0..) |info, index| {
                if (affected[index] or info.ret != .any or info.decl.body.stmts.len == 0) continue;
                const tail = info.decl.body.stmts[info.decl.body.stmts.len - 1];
                if (tail.kind != .expr) continue;
                const expression = unparen(tail.kind.expr);
                if (expression.kind != .call) continue;
                const callee = self.facts.calls[expression.id];
                if (callee >= affected.len) continue;
                if (affected[callee]) {
                    affected[index] = true;
                    changed = true;
                }
            }
            if (!changed) break;
        }
        for (self.facts.funcs, affected) |info, needs_diagnostic| {
            if (!needs_diagnostic) continue;
            const message = "stream return provenance exceeds its checked projection boundary";
            try self.err("check.local-inference", message, info.decl.body.span, message);
        }
        try self.checkEffects();
        try self.validateEmptyCallArguments();
        if (!self.diags.has()) try self.checkPureHandleContracts();
        if (!self.diags.has()) try self.closeInstances();
    }

    fn directGuardedExpression(self: *const Checker, expression: *const ast.Expr, block: *const ast.Block, function: u32, depth: usize) bool {
        std.debug.assert(depth <= 64);
        if (depth == 64) return false;
        const value = unparen(expression);
        if (value.kind == .field) {
            for (self.guarded_record_uses.items) |use| if (use.function == function and use.id == value.id) return true;
        }
        if (value.kind == .name) {
            var statements = std.mem.reverseIterator(block.stmts);
            while (statements.next()) |statement| {
                if (statement.kind != .let) continue;
                const binding = statement.kind.let;
                if (binding.name != null and std.mem.eql(u8, binding.name.?, value.kind.name)) return self.directGuardedExpression(binding.value, block, function, depth + 1);
            }
        }
        if (value.kind == .block) return self.directGuardedBlock(value.kind.block, function, depth + 1);
        if (value.kind == .if_expr) return self.directGuardedBlock(value.kind.if_expr.then, function, depth + 1) or self.directGuardedBlock(value.kind.if_expr.otherwise, function, depth + 1);
        return false;
    }

    fn directGuardedBlock(self: *const Checker, block: *const ast.Block, function: u32, depth: usize) bool {
        std.debug.assert(depth <= 64);
        if (depth == 64 or block.stmts.len == 0) return false;
        const tail = block.stmts[block.stmts.len - 1];
        if (tail.kind == .expr) return self.directGuardedExpression(tail.kind.expr, block, function, depth + 1);
        if (tail.kind == .@"return") return if (tail.kind.@"return") |value| self.directGuardedExpression(value, block, function, depth + 1) else false;
        if (tail.kind == .@"if") {
            var current = tail;
            for (0..self.facts.types.len) |_| {
                const branch = current.kind.@"if";
                if (self.directGuardedBlock(branch.then, function, depth + 1)) return true;
                const otherwise = branch.otherwise orelse return false;
                switch (otherwise) {
                    .block => |other| return self.directGuardedBlock(other, function, depth + 1),
                    .@"if" => |next| current = next,
                }
            }
            // Every branch has a distinct condition expression.
            std.debug.assert(false);
        }
        return false;
    }

    fn addInstance(self: *Checker, function: u32, arguments: []const Type) error{OutOfMemory}!u32 {
        for (self.facts.instances.items, 0..) |instance, index| {
            if (instance.func == function and std.mem.eql(Type, instance.arguments, arguments)) return @intCast(index);
        }
        const info = self.facts.funcs[function];
        const variables = if (info.scheme) |scheme| scheme.variables else &.{};
        const params = try self.arena.alloc(Type, info.params.len);
        for (info.params, params) |ty, *out| out.* = try self.solver.substitute(ty, variables, arguments);
        const locals = try self.arena.alloc(Type, info.locals.items.len);
        for (info.locals.items, locals) |ty, *out| out.* = try self.solver.substitute(ty, variables, arguments);
        var instance: Instance = .{
            .func = function,
            .arguments = try self.arena.dupe(Type, arguments),
            .params = params,
            .ret = try self.solver.substitute(if (info.decl.kind == .stream) info.stream_item.? else info.ret, variables, arguments),
            .locals = locals,
        };
        for (info.expressions.items) |id| {
            try instance.types.put(self.arena, id, try self.solver.substitute(self.facts.types[id], variables, arguments));
            if (self.facts.key_stages.get(id)) |layout| {
                if (layout.keys) |keys| {
                    const list = try self.solver.substitute(keys, variables, arguments);
                    try instance.key_stages.put(self.arena, id, .{ .item = layout.item, .keys = list });
                }
            }
            if (self.facts.collected_streams.get(id)) |source| {
                if (self.facts.table.isOpen(source.cursor)) {
                    var stream = source;
                    stream.cursor = try self.solver.substitute(source.cursor, variables, arguments);
                    stream.next = try self.solver.substitute(source.next, variables, arguments);
                    if (source.collected_list) |list| stream.collected_list = try self.solver.substitute(list, variables, arguments);
                    try instance.stream_sources.put(self.arena, id, stream);
                }
            }
        }
        var values = self.facts.value_ifs.iterator();
        while (values.next()) |entry| {
            const stmt = entry.key_ptr.*;
            if (stmt.span.start < info.decl.span.start or stmt.span.end > info.decl.span.end) continue;
            try instance.value_ifs.put(self.arena, stmt, try self.solver.substitute(entry.value_ptr.*, variables, arguments));
        }
        const index: u32 = @intCast(self.facts.instances.items.len);
        try self.facts.instances.append(self.arena, instance);
        return index;
    }

    fn callInstance(self: *Checker, call: GenericCall, variables: []const Type, arguments: []const Type) error{OutOfMemory}!?u32 {
        const info = self.facts.funcs[call.callee];
        const parameters = info.scheme.?.variables;
        const actual = try self.arena.alloc(Type, call.arguments.len);
        for (call.arguments, actual, parameters) |argument, *out, variable| {
            if (self.solver.needsUnitData(argument, variables, arguments, true)) {
                if (try self.solver.substitute(argument, variables, arguments) != .unit or !self.unitCallbackResult(info, variable)) {
                    try self.unsupported(call.span, "a Unit value used as data");
                    return null;
                }
            }
            if (try self.refuseDepth(call.span)) return null;
            if (self.solver.needsNestedOptional(argument, variables, arguments)) {
                try self.unsupported(call.span, "an inferred nested or null optional type");
                return null;
            }
            if (try self.refuseDepth(call.span)) return null;
            out.* = (try self.solver.concrete(argument, variables, arguments)) orelse {
                const unresolved = try self.solver.substitute(argument, variables, arguments);
                const copied_result = if (self.facts.table.desc(unresolved) == .typed_result) found: {
                    for (info.callProjections()) |requirement| {
                        if (requirement.selection == .copied_storage and
                            self.solver.resolve(requirement.types.receiver) == self.solver.resolve(variable)) break :found true;
                    }
                    break :found false;
                } else false;
                if (copied_result) {
                    try self.unresolvedCallType(call.span, .projection);
                } else if (try self.openCollectionDomain(call, unresolved, variables, arguments)) {
                    try self.unresolvedCallType(call.span, .argument);
                } else {
                    try self.unsupported(call.span, "an inferred type left unbound by a concrete call");
                }
                return null;
            };
        }
        // The checked call can diagnose an unresolved map domain, but
        // materializing map.empty() in a generic argument remains unsupported.
        for (call.empty_literals) |empty| {
            if (empty.expression.kind == .method) {
                try self.unsupported(empty.expression.span, "`map.empty`");
                return null;
            }
        }
        if (try self.refuseDepth(call.span)) return null;
        const forwarded = if (call.owner) |owner| self.facts.funcs[owner].scheme != null else false;
        const requirements = info.callOperators();
        if (!forwarded) for (requirements) |template| {
            const requirement = try self.callOperatorRequirement(requirements, template, parameters, actual);
            if (requirement.status(self.facts.table) == .open) {
                try self.unsupported(call.span, "an operation left open by a generic call");
                return null;
            }
            if (!try self.checkOperatorRequirement(requirement, call.span)) return null;
        };
        for (info.expressions.items) |id| {
            if (self.solver.needsUnitData(self.facts.types[id], parameters, actual, false)) {
                try self.unsupported(call.span, "a Unit value used as data");
                return null;
            }
            if (try self.refuseDepth(call.span)) return null;
            if (self.solver.needsNestedOptional(self.facts.types[id], parameters, actual)) {
                try self.unsupported(call.span, "an inferred nested or null optional type");
                return null;
            }
        }
        if (try self.refuseDepth(call.span)) return null;
        const instance = try self.addInstance(call.callee, actual);
        if (try self.refuseDepth(call.span)) return null;
        if (info.decl.kind == .stream and !self.facts.table.view().isStreamItem(self.facts.instances.items[instance].ret)) {
            try self.unsupported(call.span, "a non-scalar stream item");
            return null;
        }
        return instance;
    }

    fn unitCallbackResult(self: *const Checker, info: FuncInfo, variable: Type) bool {
        const callback_result = for (info.callProjections()) |requirement| {
            if (requirement.selection != .callback) continue;
            if (self.solver.resolve(requirement.types.field_type) == variable) break true;
            const use = requirement.selection.callback.use;
            if (use == .proc_tail and self.solver.resolve(use.proc_tail) == variable) break true;
        } else false;
        if (!callback_result) return false;
        for (info.locals.items) |ty| if (self.solver.resolve(ty) == variable) return false;
        return true;
    }

    fn closeInstances(self: *Checker) error{OutOfMemory}!void {
        self.facts.function_instances = try self.arena.alloc(u32, self.facts.funcs.len);
        @memset(self.facts.function_instances, std.math.maxInt(u32));
        const used = try self.arena.alloc(bool, self.facts.funcs.len);
        @memset(used, false);
        var required = self.facts.for_streams.valueIterator();
        while (required.next()) |stream| used[stream.function] = true;
        var collected = self.facts.collected_streams.valueIterator();
        while (collected.next()) |stream| used[stream.function] = true;
        var bindings = self.facts.stream_bindings.valueIterator();
        while (bindings.next()) |stream| used[stream.function] = true;
        var stream_arguments = self.facts.pipeline_stream_arguments.valueIterator();
        while (stream_arguments.next()) |stream| used[stream.function] = true;
        var changed = true;
        while (changed) {
            changed = false;
            var delegated = self.facts.delegated_streams.valueIterator();
            while (delegated.next()) |edge| {
                if (edge.* != .direct) continue;
                const direct = edge.direct;
                if (used[direct.owner] and !used[direct.stream.function]) {
                    used[direct.stream.function] = true;
                    changed = true;
                }
            }
        }
        for (self.facts.funcs, 0..) |info, index| {
            if (info.decl.kind == .stream and !used[index]) continue;
            if (info.scheme == null) {
                for (info.operator_requirements.items) |template| {
                    if (template != .display) continue;
                    const display = template.display;
                    const value = try self.solver.substitute(display.value, &.{}, &.{});
                    if (self.facts.table.isOpen(value)) {
                        try self.unsupported(display.span, "an unbound inferred display type");
                    } else if (value != .poison and !self.displayFits(value, display.guarded)) {
                        try self.displayConversion(display.span, value, if (display.form == .print) "print" else "fmt string");
                    }
                }
                self.facts.function_instances[index] = try self.addInstance(@intCast(index), &.{});
            }
        }
        const entry_calls = try self.genericCallsOwnedBy(null);
        var closes_entry_literals = false;
        for (entry_calls) |entry| {
            if (try self.callInstance(entry.call, &.{}, &.{})) |target| {
                try self.facts.entry_instances.put(self.arena, entry.id, target);
                closes_entry_literals = closes_entry_literals or entry.call.empty_literals.len != 0;
                if (self.facts.table.isOpen(self.facts.types[entry.id])) self.facts.types[entry.id] = self.facts.instances.items[target].ret;
            }
        }
        if (closes_entry_literals and !self.diags.has()) {
            // A later use can ground a literal stored by an earlier call.
            for ([_][]Type{ self.facts.types, self.facts.globals.items, self.facts.entry_locals.items }) |slots| {
                for (slots) |*slot| slot.* = try self.solver.substitute(slot.*, &.{}, &.{});
            }
        }
        var constructors = self.facts.generic_constructors.keyIterator();
        while (constructors.next()) |expression| {
            self.facts.types[expression.*] = try self.solver.substitute(self.facts.types[expression.*], &.{}, &.{});
        }
        var index: usize = 0;
        while (index < self.facts.instances.items.len) : (index += 1) {
            const instance = self.facts.instances.items[index];
            const info = self.facts.funcs[instance.func];
            const variables = if (info.scheme) |scheme| scheme.variables else &.{};
            var targets: std.AutoHashMapUnmanaged(u32, u32) = .empty;
            for (info.self_calls.items) |id| try targets.put(self.arena, id, @intCast(index));
            const calls = try self.genericCallsOwnedBy(@intCast(instance.func));
            for (calls) |entry| {
                if (try self.callInstance(entry.call, variables, instance.arguments)) |target| try targets.put(self.arena, entry.id, target);
            }
            var callback_instances: CallbackInstantiations = .empty;
            for (info.projection_requirements.items) |requirement| {
                if (requirement.selection != .callback or requirement.selection.callback.function != instance.func) continue;
                const receiver = try self.solver.substitute(requirement.types.receiver, variables, instance.arguments);
                const declaration = self.facts.table.desc(receiver).function_ref;
                const callback = &self.facts.funcs[declaration];
                const expression = requirement.selection.callback.expression;
                const target = if (callback.scheme != null) blk: {
                    const arguments = try self.callbackArguments(&callback_instances, requirement.types.receiver, callback, expression.span);
                    if (requirement.selection.callback.argument) |argument| {
                        const actual = try self.solver.substitute(argument, variables, instance.arguments);
                        if (try self.callbackArgumentMismatch(callback, arguments, actual, expression.span) != null) {
                            try self.unsupported(expression.span, "a callback argument left unbound by a concrete call");
                            continue;
                        }
                    }
                    break :blk (try self.callInstance(.{ .callee = declaration, .owner = instance.func, .arguments = arguments, .span = expression.span }, &.{}, &.{})) orelse continue;
                } else self.facts.function_instances[declaration];
                try targets.put(self.arena, expression.id, target);
            }
            self.facts.instances.items[index].calls = targets;
        }
    }

    fn genericCallsOwnedBy(self: *Checker, owner: ?u32) error{OutOfMemory}![]GenericCallEntry {
        var calls: std.ArrayList(GenericCallEntry) = .empty;
        var iterator = self.facts.generic_calls.iterator();
        while (iterator.next()) |entry| {
            if (entry.value_ptr.owner != owner) continue;
            try calls.append(self.arena, .{ .id = entry.key_ptr.*, .call = entry.value_ptr.* });
        }
        std.mem.sort(GenericCallEntry, calls.items, {}, GenericCallEntry.lessThan);
        return calls.items;
    }

    fn checkModule(self: *Checker, module: Module, index: u32, list_str: Type) error{OutOfMemory}!void {
        self.module = index;
        self.scope_module = index;
        const stmts = module.program.stmts;
        self.module_statements = stmts;
        var origin_checks: OriginChecks = undefined;
        self.origins = null;
        defer self.origins = null;
        for (stmts) |stmt| {
            if (stmt.kind != .func or stmt.kind.func.kind != .pure or stmt.kind.func.ret != null) continue;
            for (stmt.kind.func.params) |param| {
                if (param.ty != null or param.default == null) continue;
                origin_checks = .{
                    .by_statement = try self.arena.alloc(std.ArrayList(OriginCheck), stmts.len),
                    .functions = try self.arena.alloc(?u32, self.facts.funcs.len),
                };
                @memset(origin_checks.by_statement, .empty);
                @memset(origin_checks.functions, null);
                for (stmts, 0..) |decl, i| {
                    if (decl.kind != .func) continue;
                    if (self.facts.func_index.get(decl.kind.func)) |func| origin_checks.functions[func] = @intCast(i);
                }
                self.origins = &origin_checks;
                break;
            }
            if (self.origins != null) break;
        }
        self.scopes = .empty;
        self.narrowings = .empty;
        self.narrowing_marks = .empty;
        try self.pushScope();
        try self.scopes.items[0].append(self.arena, .{ .name = "args", .ref = .{ .global = args_global }, .ty = list_str, .mutable = false });
        try self.declareImports(module);
        for (self.facts.funcs) |*info| {
            if (info.module != index) continue;
            self.resolving_stream_signature = true;
            self.signature_stream_span = null;
            var untyped = false;
            for (info.decl.params, info.params) |param, *slot| {
                if (param.ty) |annotation| {
                    slot.* = try self.resolveParameterType(annotation, info.decl, param.rest);
                } else {
                    untyped = true;
                    slot.* = try self.solver.fresh(param.span);
                }
            }
            if ((info.decl.kind == .pure and (info.decl.ret == null or untyped)) or
                ((info.decl.kind == .proc or info.decl.kind == .stream) and untyped) or
                self.hasInferredProcCompletion(info.*)) info.signature = .pending;
            if (info.decl.kind == .stream) {
                info.stream_item = if (info.decl.ret) |r| try self.resolveStreamItem(r) else null;
                info.ret = .unit;
            } else {
                info.ret = if (info.decl.ret) |r| try self.resolveType(r) else if (containsFail(info.decl.body)) try self.facts.table.result(self.arena, .unit) else .unit;
            }
            info.stream_signature = self.signature_stream_span;
            self.resolving_stream_signature = false;
        }
        for (stmts) |stmt| switch (stmt.kind) {
            .func => |f| if (f.exported) try self.checkPublicSignature(f.params, f.ret),
            .let => |binding| if (binding.exported) {
                if (binding.ty) |ty| try self.checkPublicType(ty);
            },
            .type_decl => |decl| if (decl.exported or decl.value.module_contract != null) try self.checkPublicType(decl.value),
            else => {},
        };
        if (!module.entry) {
            try self.checkDocs(module);
            for (stmts) |stmt| {
                if (stmt.kind == .func and stmt.kind.func.cli) try self.cliMetadataError(stmt.kind.func, "`cli main` is only permitted in the entry module");
            }
        }
        try self.hoistConstants(stmts);

        const implicit_main = if (module.entry) self.implicitMain(stmts) else null;
        for (stmts, 0..) |stmt, i| {
            self.statement_index = i;
            const diagnostic_start = self.diags.items.items.len;
            defer if (module.entry and stmt.kind != .func) {
                for (self.diags.items.items[diagnostic_start..]) |*diagnostic| {
                    if (diagnostic.phase == 4) diagnostic.phase = 5;
                }
            };
            const last = i + 1 == stmts.len;
            switch (stmt.kind) {
                .func => {
                    if (module.entry or !stmt.kind.func.cli) {
                        try self.checkFunc(stmt.kind.func);
                        continue;
                    }
                },
                .use => continue,
                .type_decl => {
                    try self.checkTypeDecl(stmt);
                    continue;
                },
                else => {},
            }
            if (!module.entry and !declarative(stmt)) {
                const message = "imported modules cannot run top-level mutation or commands";
                try self.err("check.module-top-level", message, stmt.span, message);
                continue;
            }
            if (module.entry and last and stmt.kind == .expr and stmt.kind.expr.kind != .block and stmt.kind.expr.kind != .scalar_match and implicit_main == null) {
                const ty = try self.checkExpr(stmt.kind.expr);
                if (ty == .int or ty == .uint) {
                    self.facts.exit_value = true;
                    continue;
                }
                try self.statementValue(stmt.kind.expr, ty);
                continue;
            }
            try self.checkStmt(stmt);
        }
        if (implicit_main) |main| {
            if (self.facts.funcs[main].decl.cli) {
                for (self.facts.funcs, 0..) |info, fi| {
                    if (info.module != index or !info.decl.cli) continue;
                    self.facts.cli_name = null;
                    self.facts.cli_help = null;
                    try self.checkMain(@intCast(fi), stmts);
                    self.facts.funcs[fi].cli_parameters = self.facts.cli_parameters;
                    self.facts.funcs[fi].cli_name = self.facts.cli_name;
                    self.facts.funcs[fi].cli_help = self.facts.cli_help;
                    for (self.facts.funcs) |other| {
                        if (other.module != index or !other.decl.cli or other.decl.cli_path.len <= info.decl.cli_path.len) continue;
                        if (!cliPathEqual(other.decl.cli_path[0..info.decl.cli_path.len], info.decl.cli_path)) continue;
                        if (info.params.len != 0 and !(info.params.len == 1 and info.decl.params[0].rest and self.isList(info.params[0]) and self.itemOf(info.params[0]) == .str)) {
                            try self.cliMetadataError(info.decl, "a CLI group entry requires no parameters or one rest List[Str]");
                        }
                        break;
                    }
                }
                self.facts.main.?.func = main;
            } else try self.checkMain(main, stmts);
        }
        if (self.origins) |origins| {
            if (origins.rejected_components.items.len != 0) try self.reportUnsettledDefaultCycles(origins, stmts);
        }
        self.module_top[index] = try self.arena.dupe(Binding, self.scopes.items[0].items);
    }

    fn reportUnsettledDefaultCycles(self: *Checker, origins: *const OriginChecks, statements: []const *const ast.Stmt) error{OutOfMemory}!void {
        const origin_layout = @import("origin_layout.zig");
        const dependencies = try self.arena.alloc(std.ArrayList(u32), statements.len);
        @memset(dependencies, .empty);
        var binding_owners: std.AutoHashMapUnmanaged(Ref, u32) = .empty;
        for (statements, 0..) |stmt, i| {
            if (stmt.kind == .let) {
                if (self.facts.bindings.get(stmt)) |binding| try binding_owners.put(self.arena, binding, @intCast(i));
            }
        }
        for (statements, origins.by_statement, dependencies) |statement, checks, *edges| {
            switch (statement.kind) {
                .func => |function| if (function.kind == .@"test") continue,
                .let, .guard => {},
                else => continue,
            }
            for (checks.items) |evaluation| {
                const expression = evaluation.expression;
                const call = self.facts.calls[expression.id];
                if (call != no_call) {
                    if (origins.functions[call]) |owner| try edges.append(self.arena, owner);
                }
                if (expression.kind == .name) {
                    const ref = self.facts.refs[expression.id];
                    if (binding_owners.get(ref)) |owner| try edges.append(self.arena, owner);
                    if (ref == .callable) {
                        if (origins.functions[ref.callable]) |owner| try edges.append(self.arena, owner);
                    }
                }
            }
            std.mem.sort(u32, edges.items, {}, std.sort.asc(u32));
        }

        const order = try origin_layout.declarationOrder(self.arena, dependencies);
        try self.settleDefaultRecoveryTypes(origins, statements, order);
        var reported: std.AutoHashMapUnmanaged(Span, void) = .empty;
        for (origins.rejected_components.items) |component| {
            var first = component[0];
            for (component[1..]) |member| {
                if (self.facts.funcs[member].decl.body.span.start < self.facts.funcs[first].decl.body.span.start) first = member;
            }
            const span = self.facts.funcs[first].decl.body.span;
            if (try self.openDefaultRecoveryReturn(first)) {
                try self.reportMaterialDefaultType(span, span, &reported, 4);
            } else {
                const message = "callable generalization failed: Build(RecoveryType)";
                try self.diags.add(.{ .code = "check.local-inference", .message = message, .span = span, .label = message });
            }
        }

        const Material = struct { at: Span, origin: Span };
        var material: std.ArrayList(Material) = .empty;
        for (origins.by_statement) |checks| {
            for (checks.items) |evaluation| {
                const expression = evaluation.expression;
                if (origins.unsettled_calls.get(expression.id)) |callee| {
                    if (try self.openDefaultRecoveryReturn(callee)) {
                        try material.append(self.arena, .{ .at = expression.span, .origin = self.facts.funcs[callee].decl.body.span });
                    }
                }
            }
        }
        std.mem.sort(Material, material.items, {}, struct {
            fn less(_: void, lhs: Material, rhs: Material) bool {
                return lhs.at.start < rhs.at.start or (lhs.at.start == rhs.at.start and lhs.at.end < rhs.at.end);
            }
        }.less);
        for (material.items) |entry| try self.reportMaterialDefaultType(entry.at, entry.origin, &reported, 6);

        var layout: origin_layout.Layout = .{};
        for (order) |position| {
            const statement = statements[position];
            switch (statement.kind) {
                .func => |function| if (function.kind == .@"test") continue,
                .let, .guard => {},
                else => continue,
            }
            try self.replayStreamOriginChecks(&layout, origins, position);
        }
        for (statements, 0..) |statement, position| {
            if (statement.kind != .func and statement.kind != .type_decl) {
                try self.replayStreamOriginChecks(&layout, origins, position);
            }
        }
        for (layout.buckets) |entry| if (entry) |event| {
            if (!event.pending) continue;
            const message = "selected declaration has no settled Stream return provenance";
            try self.diags.add(.{
                .code = "check.local-inference",
                .message = message,
                .span = event.span,
                .label = message,
                .phase = 6,
            });
        };
    }

    fn openDefaultRecoveryReturn(self: *Checker, index: u32) error{OutOfMemory}!bool {
        const result = self.facts.funcs[index].recursive_return orelse return false;
        return self.facts.table.isOpen(try self.solver.substitute(result, &.{}, &.{}));
    }

    fn settleDefaultRecoveryTypes(self: *Checker, origins: *const OriginChecks, statements: []const *const ast.Stmt, order: []const u32) error{OutOfMemory}!void {
        const checked = try self.arena.alloc(bool, self.facts.funcs.len);
        @memset(checked, false);
        for (order) |position| {
            const stmt = statements[position];
            if (stmt.kind != .func) continue;
            const function = self.facts.func_index.get(stmt.kind.func) orelse continue;
            for (stmt.kind.func.params) |parameter| {
                const value = parameter.default orelse continue;
                const inferred = origins.inferred_defaults.get(value.id) orelse continue;
                const ready = for (origins.by_statement[position].items) |evaluation| {
                    if (evaluation.parameter_default != value.id) continue;
                    const callee = origins.unsettled_calls.get(evaluation.expression.id) orelse continue;
                    if (!checked[callee]) break false;
                } else true;
                if (!ready) continue;
                const actual = try self.solver.substitute(inferred.actual, &.{}, &.{});
                var seen: std.AutoHashMapUnmanaged(Type, void) = .empty;
                if (try self.concreteDefaultType(actual, &seen)) try self.unifyTypes(inferred.parameter, actual, value.span);
            }
            checked[function] = true;
        }
    }

    fn reportMaterialDefaultType(self: *Checker, at: Span, origin: Span, reported: *std.AutoHashMapUnmanaged(Span, void), phase: u8) error{OutOfMemory}!void {
        const previous = try reported.getOrPut(self.arena, origin);
        if (previous.found_existing) return;
        for (self.diags.items.items) |diagnostic| {
            if (diagnostic.phase == phase_grouping and diagnostic.span.start <= at.start and at.end <= diagnostic.span.end) return;
        }
        try self.diags.add(.{
            .code = "check.local-inference",
            .message = "material type needs an annotation",
            .span = at,
            .label = "no unique concrete type is established for this value",
            .secondary = try self.arena.dupe(diag.Secondary, &.{.{ .span = origin, .label = "type inference started here" }}),
            .phase = phase,
        });
    }

    fn replayStreamOriginChecks(self: *Checker, layout: *@import("origin_layout.zig").Layout, origins: *const OriginChecks, position: usize) error{OutOfMemory}!void {
        const checks = origins.by_statement[position].items;
        var head: usize = 0;
        while (head < checks.len) {
            const default = checks[head].parameter_default;
            var tail = head + 1;
            if (default != null) while (tail < checks.len and checks[tail].parameter_default == default) {
                tail += 1;
            };
            const count: usize = if (default != null and origins.inferred_defaults.contains(default.?)) 2 else 1;
            for (0..count) |_| {
                for (checks[head..tail]) |evaluation| {
                    const expression = evaluation.expression;
                    try layout.put(self.arena, .{
                        .span = expression.span,
                        .source = self.module,
                        .source_start = self.source.fileAt(expression.span.start).start,
                        .pending = if (origins.unsettled_calls.get(expression.id)) |callee|
                            try self.openDefaultRecoveryReturn(callee)
                        else false,
                    });
                }
            }
            head = tail;
        }
    }

    /// Resolves a declaration where it is written and checks its fields'
    /// defaults: constant data of the field's type.
    fn checkTypeDecl(self: *Checker, stmt: *const ast.Stmt) error{OutOfMemory}!void {
        const index = self.module_types[self.module].get(stmt.kind.type_decl.name) orelse return;
        if (self.type_decls.items[index].stmt != stmt) return;
        const parameters = stmt.kind.type_decl.parameters;
        if (parameters.len != 0) {
            var duplicate_reported = false;
            var reserved_reported = false;
            for (parameters, 0..) |parameter, i| {
                for (parameters[0..i]) |previous| if (std.mem.eql(u8, previous, parameter)) {
                    if (!duplicate_reported) try self.err("check.type-parameters", "duplicate type parameter", stmt.span, "duplicate type parameter");
                    duplicate_reported = true;
                    break;
                };
                if (!reserved_reported and reservedTypeParameter(parameter)) {
                    try self.err("check.type-parameters", "type parameter name is reserved", stmt.span, "type parameter name is reserved");
                    reserved_reported = true;
                }
            }
            const arguments = try self.arena.alloc(Type, parameters.len);
            @memset(arguments, .int);
            const previous = self.generic_declaration_span;
            self.generic_declaration_span = stmt.span;
            defer self.generic_declaration_span = previous;
            _ = try self.specializeDecl(index, arguments, stmt.kind.type_decl.name_span);
            return;
        }
        if (stmt.kind.type_decl.value.module_contract) |contract| if (contract.methods.len == 0 and contract.values.len == 0) {
            try self.err("check.module-contract", "module contract needs at least one export", stmt.span, "module contract needs at least one export");
        };
        _ = try self.resolveDecl(index, stmt.kind.type_decl.name_span);
        if (self.type_decls.items[index].contract) |contract| for (contract.methods) |entry| {
            if (entry.syntax.ret == null or (entry.syntax.kind == .proc and entry.syntax.effects == null)) {
                try self.unsupported(entry.syntax.span, "a module contract with an inferred signature");
                continue;
            }
            for (entry.syntax.params, entry.params) |param, ty| {
                if (param.default) |default| try self.checkUintArgAs(default, ty);
            }
        };
        const schema = self.type_decls.items[index].schema orelse return;
        for (schema) |field| {
            const default = field.default orelse continue;
            const field_default = self.fieldDefault(field.ty, default);
            if (field_default == .empty_collection) {
                self.facts.types[default.id] = field_default.empty_collection;
                continue;
            }
            const prepared_name = if (default.kind == .name) if (self.lookup(default.kind.name)) |binding| binding.ref == .constant else false else false;
            if (!constantShaped(default) and !prepared_name) {
                try self.unsupported(default.span, "this field default");
                continue;
            }
            if (default.kind == .list or default.kind == .record or default.kind == .map) self.list_expected = field.ty;
            const actual = try self.checkExpr(default);
            if (!(field.ty == .uint and actual == .int)) try self.mismatch(default.span, field.ty, actual);
        }
    }

    fn dynamicContractOf(self: *Checker, binding: Binding) ?u32 {
        return switch (self.facts.table.desc(binding.ty)) {
            .module_handle => |contract| contract,
            else => null,
        };
    }

    fn runtimeModuleContract(self: *Checker, decl_index: u32, span: Span) error{OutOfMemory}!?u32 {
        if (self.type_decls.items[decl_index].runtime_contract) |contract| return contract;
        _ = try self.resolveDecl(decl_index, span);
        const checked = self.type_decls.items[decl_index].contract orelse return null;
        const view = self.facts.table.view();
        for (checked.values) |entry| {
            if (!view.supportsModuleValue(entry.ty)) {
                try self.unsupported(span, "this dynamic module value type");
                return null;
            }
        }
        for (checked.methods) |entry| {
            if (entry.syntax.kind != .pure or entry.syntax.ret == null or entry.params.len > 8 or (entry.ret != .str and entry.ret != .int and entry.ret != .bool)) {
                try self.unsupported(span, "this dynamic module signature");
                return null;
            }
            for (entry.params, entry.syntax.params) |ty, param| {
                if ((ty != .str and ty != .int and ty != .bool) or param.rest) {
                    try self.unsupported(span, "this dynamic module signature");
                    return null;
                }
            }
        }
        const contract: u32 = @intCast(self.facts.dynamic_contracts.items.len);
        try self.facts.dynamic_contracts.append(self.arena, checked);
        self.type_decls.items[decl_index].runtime_contract = contract;
        return contract;
    }

    fn bindStaticContract(self: *Checker, stmt: *const ast.Stmt, index: u32, source: Binding) error{OutOfMemory}!void {
        const binding = stmt.kind.let;
        if (binding.mutable or binding.fields != null or binding.name == null or binding.exported) return self.unsupported(stmt.span, "this module binding");
        const module = source.ref.module;
        const decl = self.type_decls.items[index];
        const checked = decl.contract orelse return;
        const original = if (source.contract) |id| self.type_decls.items[id].contract else null;
        const Export = union(enum) { value: ContractValue, inferred, callable: ContractExport };
        const describeCallable = struct {
            fn describe(function: FuncInfo) Export {
                if (function.scheme != null or function.signature != .declared) return .inferred;
                const f = function.decl;
                return .{ .callable = .{
                    .syntax = .{ .name = f.name, .span = f.span, .kind = f.kind, .params = f.params, .ret = f.ret, .effects = f.effects },
                    .params = function.params,
                    .ret = function.ret,
                } };
            }
        }.describe;
        var exports: std.StringHashMapUnmanaged(Export) = .empty;
        if (original) |view| {
            for (view.methods) |entry| try exports.put(self.arena, entry.syntax.name, .{ .callable = entry });
            for (view.values) |entry| try exports.put(self.arena, entry.name, .{ .value = entry });
        } else {
            for (self.module_top[module]) |member| {
                if (!member.exported) continue;
                const export_description: Export = if (member.ref == .callable) describeCallable(self.facts.funcs[member.ref.callable]) else .{
                    .value = .{ .name = member.name, .ty = self.exportedBindingType(member), .optional = false },
                };
                try exports.put(self.arena, member.name, export_description);
            }
            for (self.facts.funcs) |function| {
                const f = function.decl;
                if (function.module != module or !f.exported) continue;
                try exports.put(self.arena, f.name, describeCallable(function));
            }
        }
        const required = try self.arena.dupe(ContractExport, checked.methods);
        std.mem.sort(ContractExport, required, {}, struct {
            fn byName(_: void, a: ContractExport, b: ContractExport) bool {
                return std.mem.order(u8, a.syntax.name, b.syntax.name) == .lt;
            }
        }.byName);
        const ContractIssue = struct { name: []const u8, message: []const u8 };
        var issues: std.ArrayList(ContractIssue) = .empty;
        for (required) |entry| {
            const member = exports.fetchRemove(entry.syntax.name) orelse {
                try issues.append(self.arena, .{ .name = entry.syntax.name, .message = try self.diags.fmt("missing export `{s}`", .{entry.syntax.name}) });
                continue;
            };
            const actual = member.value;
            if (actual == .inferred) return self.unsupported(stmt.span, "an inferred function in a module contract");
            if (actual == .callable) {
                const found = actual.callable;
                var matches = found.syntax.kind == entry.syntax.kind and found.params.len == entry.params.len and self.facts.table.assignable(found.ret, entry.ret);
                if (matches) for (found.params, entry.params, found.syntax.params, entry.syntax.params) |got, want, got_param, want_param| {
                    if (!self.facts.table.assignable(got, want) or got_param.rest != want_param.rest) matches = false;
                };
                if (entry.syntax.effects) |effects| {
                    var expected: EffectSet = .empty;
                    for (effects) |effect| expected.insert(effect);
                    var provided: EffectSet = .empty;
                    for (found.syntax.effects orelse &.{}) |effect| provided.insert(effect);
                    if (found.syntax.effects == null or !provided.eql(expected)) matches = false;
                }
                if (matches) {
                    if (found.ret != entry.ret) return self.unsupported(stmt.span, "a module contract with a widened return type");
                    for (found.params, entry.params) |got, want| {
                        if (got != want) return self.unsupported(stmt.span, "a module contract with widened parameter types");
                    }
                    continue;
                }
            }
            try issues.append(self.arena, .{ .name = entry.syntax.name, .message = try self.diags.fmt("mismatched export `{s}`: its kind or signature differs from the contract", .{entry.syntax.name}) });
        }
        const values = try self.arena.dupe(ContractValue, checked.values);
        std.mem.sort(ContractValue, values, {}, struct {
            fn byName(_: void, left: ContractValue, right: ContractValue) bool {
                return std.mem.order(u8, left.name, right.name) == .lt;
            }
        }.byName);
        for (values) |entry| {
            const found = exports.fetchRemove(entry.name) orelse {
                if (!entry.optional) try issues.append(self.arena, .{ .name = entry.name, .message = try self.diags.fmt("missing export `{s}`", .{entry.name}) });
                continue;
            };
            if (found.value == .value and self.facts.table.assignable(found.value.value.ty, entry.ty) and (!found.value.value.optional or entry.optional)) continue;
            try issues.append(self.arena, .{ .name = entry.name, .message = try self.diags.fmt("mismatched export `{s}`: its kind or signature differs from the contract", .{entry.name}) });
        }
        std.mem.sort(ContractIssue, issues.items, {}, struct {
            fn byName(_: void, left: ContractIssue, right: ContractIssue) bool {
                return std.mem.order(u8, left.name, right.name) == .lt;
            }
        }.byName);
        var reasons: std.ArrayList([]const u8) = .empty;
        for (issues.items) |issue| try reasons.append(self.arena, issue.message);
        if (checked.exact) {
            if (original != null and !original.?.exact) {
                try reasons.append(self.arena, "the value's type does not say what else the module exports; an exact contract needs `.require(Contract)`");
            } else {
                var extras: std.ArrayList([]const u8) = .empty;
                var names = exports.keyIterator();
                while (names.next()) |name| try extras.append(self.arena, name.*);
                std.mem.sort([]const u8, extras.items, {}, struct {
                    fn lessThan(_: void, left: []const u8, right: []const u8) bool {
                        return std.mem.order(u8, left, right) == .lt;
                    }
                }.lessThan);
                for (extras.items) |name| try reasons.append(self.arena, try self.diags.fmt("unexpected export `{s}`: the exact contract does not list it", .{name}));
            }
        }
        if (reasons.items.len != 0) {
            const note = try std.mem.join(self.arena, "\nnote: ", reasons.items);
            try self.diags.add(.{ .code = "check.type-mismatch", .message = "type mismatch", .span = binding.value.span, .label = "expected Module, found Module", .note = note });
        }
        const scope = &self.scopes.items[self.scopes.items.len - 1];
        const name = binding.name.?;
        try self.checkModuleShadow(name, stmt.span);
        for (scope.items) |existing| if (std.mem.eql(u8, existing.name, name)) {
            try self.err("check.duplicate-name", "duplicate name in scope", stmt.span, "duplicate name in scope");
            break;
        };
        const ref: Ref = .{ .module = module };
        try scope.append(self.arena, .{ .name = name, .ref = ref, .ty = .poison, .mutable = false, .contract = index });
        try self.facts.bindings.put(self.arena, stmt, ref);
    }

    /// Binds each `use` alias to its module, and reports imports that do
    /// not resolve.
    fn declareImports(self: *Checker, module: Module) error{OutOfMemory}!void {
        var next: usize = 0;
        for (module.program.stmts) |stmt| {
            const u = switch (stmt.kind) {
                .use => |u| u,
                else => continue,
            };
            const target = module.file.imports[next];
            next += 1;
            switch (target) {
                .standard => {},
                .missing => {
                    try self.err("check.unknown-module", "only standard modules can be imported", stmt.span, "unknown module");
                },
                .cycle => unreachable,
                .module => |t| {
                    if (std.mem.indexOfScalar(u8, u.alias, '-') != null) {
                        const suggested = try self.arena.dupe(u8, u.alias);
                        std.mem.replaceScalar(u8, suggested, '-', '_');
                        const message = try self.diags.fmt("module path segment `{s}` contains a hyphen; use `as {s}` to give it a valid binding name", .{ u.alias, suggested });
                        try self.err("check.hyphenated-module-alias", message, stmt.span, message);
                        continue;
                    }
                    const scope = &self.scopes.items[0];
                    for (scope.items) |b| {
                        if (b.ref == .module and std.mem.eql(u8, b.name, u.alias)) {
                            try self.err("check.duplicate-name", "duplicate imported type namespace", stmt.span, "duplicate imported type namespace");
                            break;
                        }
                    } else try scope.append(self.arena, .{ .name = u.alias, .ref = .{ .module = t }, .ty = .poison, .mutable = false });
                },
            }
        }
    }

    /// An imported module with exports needs a `##!` module doc comment, and
    /// each exported declaration a `##` doc comment on the line above it.
    fn checkDocs(self: *Checker, module: Module) error{OutOfMemory}!void {
        const text = self.source.text;
        var module_doc = false;
        const first_start = if (module.program.stmts.len != 0) module.program.stmts[0].span.start else @as(u32, @intCast(text.len));
        const file = self.source.fileAt(first_start);
        var lines = std.mem.splitScalar(u8, text[file.start..first_start], '\n');
        while (lines.next()) |line| {
            if (std.mem.startsWith(u8, std.mem.trimStart(u8, line, " \t"), "##!")) module_doc = true;
        }
        var reported_module = false;
        for (module.program.stmts) |stmt| {
            const exported = switch (stmt.kind) {
                .func => |f| f.exported,
                .let => |l| l.exported,
                else => false,
            };
            if (!exported) continue;
            if (!module_doc and !reported_module) {
                reported_module = true;
                const message = "exported modules require a preceding ##! module doc comment";
                try self.diags.add(.{ .phase = phase_docs, .code = "check.missing-module-doc", .message = message, .span = stmt.span, .label = message });
            }
            if (!docAbove(text, stmt.span.start, file.start)) {
                const message = "exported declarations require preceding ## doc comments";
                try self.diags.add(.{ .phase = phase_docs, .code = "check.missing-public-doc", .message = message, .span = stmt.span, .label = message });
            }
        }
    }

    /// Solves every proc's effects over the call graph, then holds each
    /// declared clause to what its callees require. A proc with a clause
    /// promises that clause to its callers; one without has the inferred set.
    fn checkEffects(self: *Checker) error{OutOfMemory}!void {
        var changed = true;
        while (changed) {
            changed = false;
            for (self.facts.funcs) |*info| {
                for (info.sites.items) |site| {
                    const call = switch (site) {
                        .call => |call| call,
                        .direct => continue,
                    };
                    const required = self.callEffects(call);
                    if (!required.subsetOf(info.effects)) {
                        info.effects.setUnion(required);
                        changed = true;
                    }
                }
            }
        }
        for (self.callback_effects.values()) |application| {
            for (application.targets) |target| {
                const callback = self.facts.funcs[target];
                if (callback.has_checked_unit_completion and callback.effects.contains(.@"error")) {
                    try self.unsupported(application.span, "an implicit callback result with fallible completion");
                    break;
                }
            }
            const allowed = self.facts.funcs[application.wrapper].callbackEffectBound() orelse continue;
            if (!self.callbackEffects(application.targets).subsetOf(allowed)) try self.callbackEffectViolation(application.span);
        }
        for (self.facts.funcs, 0..) |info, caller_index| {
            const declared = info.declared orelse continue;
            for (info.sites.items) |site| switch (site) {
                .direct => |d| if (!d.reported and !allows(declared, d.effect)) {
                    try self.diags.add(.{ .code = "check.effect-violation", .message = d.message, .span = d.span, .label = d.message, .note = d.note });
                    if (d.needs_result) try self.err("check.try-context", "`?` requires a Result-returning context", d.span, "`?` requires a Result-returning context");
                },
                .call => |call| {
                    const callee = self.facts.funcs[call.callee];
                    var required = self.callEffects(call).iterator();
                    while (required.next()) |effect| {
                        if (allows(declared, effect)) continue;
                        const message = try self.diags.fmt("effect `{s}` required by `{s}` is not in caller's declared effects", .{ @tagName(effect), callee.decl.name });
                        const note = try self.effectChain(@intCast(caller_index), call, effect);
                        try self.diags.add(.{ .code = "check.effect-violation", .message = message, .span = call.span, .label = message, .note = note });
                    }
                },
            };
        }
    }

    fn effectChain(self: *Checker, caller: u32, call: @FieldType(EffectSite, "call"), effect: ast.Effect) error{OutOfMemory}![]const u8 {
        var parents = std.AutoHashMap(u32, ?u32).init(self.arena);
        var pending: std.ArrayList(u32) = .empty;
        try parents.put(call.callee, null);
        var incoming = std.AutoHashMap(u32, @FieldType(EffectSite, "call")).init(self.arena);
        try incoming.put(call.callee, call);
        try pending.append(self.arena, call.callee);
        var found: ?u32 = null;
        var at: usize = 0;
        while (at < pending.items.len) : (at += 1) {
            const index = pending.items[at];
            const info = self.facts.funcs[index];
            const entry = incoming.get(index).?;
            const supplies = if (info.declared) |declared| declared.contains(effect) else for (info.sites.items) |site| switch (site) {
                .direct => |direct| if (direct.effect == effect and self.activeEffectGuards(direct.guards, entry)) { break true; },
                .call => {},
            } else false;
            if (supplies) {
                found = index;
                break;
            }
            if (info.declared != null) continue;
            for (info.sites.items) |site| switch (site) {
                .direct => {},
                .call => |edge| {
                    if (effect == .@"error" and edge.handles_error) continue;
                    if (!self.activeEffectGuards(edge.guards, entry)) continue;
                    if (parents.contains(edge.callee)) continue;
                    try parents.put(edge.callee, index);
                    try incoming.put(edge.callee, edge);
                    try pending.append(self.arena, edge.callee);
                },
            };
        }
        var names: std.ArrayList([]const u8) = .empty;
        try names.append(self.arena, self.facts.funcs[caller].decl.name);
        if (found) |leaf| {
            var reverse: std.ArrayList([]const u8) = .empty;
            var current: ?u32 = leaf;
            while (current) |index| {
                try reverse.append(self.arena, self.facts.funcs[index].decl.name);
                current = parents.get(index) orelse null;
            }
            var at_end = reverse.items.len;
            while (at_end != 0) {
                at_end -= 1;
                try names.append(self.arena, reverse.items[at_end]);
            }
        } else try names.append(self.arena, self.facts.funcs[call.callee].decl.name);
        const joined = try std.mem.join(self.arena, " -> ", names.items);
        const note = try self.diags.fmt("call chain: {s}", .{joined});
        return note;
    }

    fn callArgumentIsNull(self: *const Checker, call: @FieldType(EffectSite, "call"), parameter: u32) bool {
        const source = call.source orelse return false;
        const args, const named = switch (source.kind) {
            .call => |value| .{ value.args, value.named },
            .method => |value| .{ value.args, value.named },
            else => return false,
        };
        const selected = if (call.expression) |expression| if (self.facts.call_plans.get(expression)) |plan|
            if (parameter < plan.len) plan[parameter] else return false
        else if (parameter < args.len) ArgSource{ .positional = parameter } else return false else return false;
        const argument = switch (selected) {
            .positional => |index| if (index < args.len) args[index] else return false,
            .named => |index| if (index < named.len) named[index].value else return false,
            .default => |value| value,
            .callee_default => self.facts.funcs[call.callee].decl.params[parameter].default orelse return false,
            else => return false,
        };
        const value = unparen(argument);
        return value.kind == .null or self.facts.null_effect_arguments.contains(value.id);
    }

    fn activeEffectGuards(self: *const Checker, guards: []const u32, call: @FieldType(EffectSite, "call")) bool {
        for (guards) |parameter| if (self.callArgumentIsNull(call, parameter)) return false;
        return true;
    }

    fn rawCallEffects(self: *const Checker, call: @FieldType(EffectSite, "call")) EffectSet {
        const callee = self.facts.funcs[call.callee];
        var required = callee.declared orelse callee.effects;
        if (callee.declared == null) if (call.expression) |expression| {
            if (self.callback_effects.get(expression)) |application| required.setUnion(self.callbackEffects(application.targets));
        };
        if (call.handles_error) required.remove(.@"error");
        return required;
    }

    fn callEffects(self: *const Checker, call: @FieldType(EffectSite, "call")) EffectSet {
        var stack: [32]u32 = undefined;
        return self.callEffectsIn(call, &stack, 0);
    }

    fn callEffectsIn(self: *const Checker, call: @FieldType(EffectSite, "call"), stack: *[32]u32, depth: usize) EffectSet {
        if (depth == stack.len or std.mem.indexOfScalar(u32, stack[0..depth], call.callee) != null) return self.rawCallEffects(call);
        stack[depth] = call.callee;
        const callee = self.facts.funcs[call.callee];
        if (callee.declared != null or call.source == null) return self.rawCallEffects(call);
        var inactive = false;
        for (callee.sites.items) |site| {
            const guards = switch (site) { .direct => |direct| direct.guards, .call => |nested| nested.guards };
            for (guards) |parameter| if (self.callArgumentIsNull(call, parameter)) { inactive = true; break; };
            if (inactive) break;
        }
        if (!inactive) return self.rawCallEffects(call);
        var required: EffectSet = .empty;
        for (callee.sites.items) |site| {
            const guards = switch (site) { .direct => |direct| direct.guards, .call => |nested| nested.guards };
            if (!self.activeEffectGuards(guards, call)) continue;
            switch (site) {
                .direct => |direct| required.insert(direct.effect),
                .call => |nested| required.setUnion(self.callEffectsIn(nested, stack, depth + 1)),
            }
        }
        if (call.expression) |expression| if (self.callback_effects.get(expression)) |application| required.setUnion(self.callbackEffects(application.targets));
        if (call.handles_error) required.remove(.@"error");
        return required;
    }

    fn callbackEffects(self: *const Checker, targets: []const u32) EffectSet {
        var effects: EffectSet = .empty;
        for (targets) |target| {
            const callee = self.facts.funcs[target];
            effects.setUnion(callee.declared orelse callee.effects);
        }
        return effects;
    }

    fn callbackEffectViolation(self: *Checker, span: Span) error{OutOfMemory}!void {
        const message = "callable application requirement failed: application effects violate the required contract";
        try self.err("check.effect-violation", message, span, message);
    }

    /// Records that the current proc needs `effect`; `checkEffects` reports
    /// `message` if its declared clause does not allow it. Top-level code
    /// is unrestricted; pure functions are checked by their own rules.
    fn requireEffect(self: *Checker, effect: ast.Effect, span: Span, message: []const u8) error{OutOfMemory}!void {
        if (self.ctx.retry_attempt != null and effect == .@"error") return self.unsupported(span, "implicit errors in a retry attempt");
        try self.recordEffect(.{ .effect = effect, .span = span, .message = message });
    }

    fn recordEffect(self: *Checker, site: @FieldType(EffectSite, "direct")) error{OutOfMemory}!void {
        if (self.ctx.kind != .proc) return;
        const info = &self.facts.funcs[self.ctx.func.?];
        info.effects.insert(site.effect);
        try info.sites.append(self.arena, .{ .direct = site });
    }

    fn requirePropagation(self: *Checker, span: Span) error{OutOfMemory}!void {
        return self.requireResultPropagation(span, "`?` requires the `error` effect", null);
    }

    fn requireResultPropagation(self: *Checker, span: Span, message: []const u8, note: ?[]const u8) error{OutOfMemory}!void {
        if (self.ctx.retry_attempt != null) return self.unsupported(span, "implicit errors in a retry attempt");
        if (self.ctx.parallel_worker and !self.ctx.in_recovery and self.facts.table.desc(self.ctx.ret) != .result) return self.unsupported(span, "Result propagation from a worker without a Result-returning enclosing function");
        try self.noteInferredFailure(.ordinary, span);
        const inferred_proc_result = self.ctx.kind == .proc and self.facts.funcs[self.ctx.func.?].decl.ret == null;
        const needs_result = self.facts.table.desc(self.ctx.ret) != .result and !inferred_proc_result;
        if (self.ctx.kind == .pure and needs_result) {
            if (self.ctx.inferred_pure and !self.ctx.in_default) {
                try self.ctx.inferred_pure_propagations.append(self.arena, span);
            } else try self.err("check.try-context", "`?` requires a Result-returning context", span, "`?` requires a Result-returning context");
        }
        try self.recordEffect(.{ .effect = .@"error", .span = span, .message = message, .needs_result = needs_result, .note = note });
    }

    fn requireAssertionEffect(self: *Checker, span: Span) error{OutOfMemory}!void {
        if (self.ctx.kind != .proc) return;
        try self.noteInferredFailure(.ordinary, span);
        const info = &self.facts.funcs[self.ctx.func.?];
        const message = "`assert` requires the `error` effect";
        info.effects.insert(.@"error");
        const reported = if (info.declared) |declared| !allows(declared, .@"error") else false;
        if (reported) try self.err("check.effect-violation", message, span, message);
        try info.sites.append(self.arena, .{ .direct = .{ .effect = .@"error", .span = span, .message = message, .reported = reported } });
    }

    fn noteInferredFailure(self: *Checker, failure: InferredFailure, span: Span) error{OutOfMemory}!void {
        if (!self.ctx.inferred_proc or self.ctx.in_recovery) return;
        if (self.ctx.inferred_failure) |prior| {
            if (prior != failure) try self.unsupported(span, "inferred mixed Result failure types");
        } else self.ctx.inferred_failure = failure;
    }

    fn untypedProcMainParam(decl: *const ast.Func) ?ast.Param {
        if (decl.kind != .proc or decl.cli or !std.mem.eql(u8, decl.name, "main")) return null;
        for (decl.params) |param| {
            if (param.ty == null) return param;
        }
        return null;
    }

    /// The `proc main` the script calls after its top-level statements:
    /// one exists and the last statement is not a call to it.
    fn implicitMain(self: *Checker, stmts: []const *const ast.Stmt) ?u32 {
        const index = self.moduleFuncs().get("main") orelse return null;
        const decl = self.facts.funcs[index].decl;
        if (decl.kind != .proc or untypedProcMainParam(decl) != null) return null;
        if (terminalMainCall(stmts)) |call| {
            const args = call.kind.call.args;
            const other_spread = for (args) |arg| {
                if (arg.kind != .spread) continue;
                const source = arg.kind.spread;
                if (source.kind != .name or !std.mem.eql(u8, source.kind.name, "args")) break true;
            } else false;
            if (!other_spread) return null;
        }
        return index;
    }

    fn terminalMainCall(stmts: []const *const ast.Stmt) ?*const ast.Expr {
        const last = stmts[stmts.len - 1];
        if (last.kind != .expr) return null;
        var expression: *const ast.Expr = last.kind.expr;
        while (expression.kind == .@"try") expression = expression.kind.@"try";
        if (expression.kind != .call or !std.mem.eql(u8, expression.kind.call.callee, "main")) return null;
        return expression;
    }

    fn cliMetadataError(self: *Checker, func: *const ast.Func, message: []const u8) error{OutOfMemory}!void {
        try self.err("check.cli-entry", message, func.span, message);
    }

    fn cliMetadataString(self: *Checker, value: *const ast.Expr) error{OutOfMemory}!?[]const u8 {
        const result = try self.constExpr(value, 0);
        if (result != .value or result.value != .str) return null;
        return result.value.str;
    }

    fn cliMetadataRecord(self: *Checker, expression: *const ast.Expr) ?[]const ast.RecordField {
        var value = expression;
        for (0..128) |_| {
            switch (value.kind) {
                .record => |fields| return fields,
                .paren => |inner| value = inner,
                .name => |name| {
                    const binding = self.lookup(name) orelse return null;
                    if (binding.ref != .constant) return null;
                    value = self.constants.items[binding.ref.constant].stmt.kind.let.value;
                },
                else => return null,
            }
        }
        return null;
    }

    fn cliMetadataConstant(self: *Checker, expression: *const ast.Expr, depth: u32) error{OutOfMemory}!bool {
        if (depth > 128) return false;
        if (self.cliMetadataRecord(expression)) |fields| {
            for (fields, 0..) |field, i| {
                for (fields[0..i]) |previous| if (std.mem.eql(u8, field.name, previous.name)) return false;
                if (!try self.cliMetadataConstant(field.value, depth + 1)) return false;
            }
            return true;
        }
        if (expression.kind == .list) {
            for (expression.kind.list) |item| if (!try self.cliMetadataConstant(item, depth + 1)) return false;
            return true;
        }
        return (try self.constExpr(expression, 0)) == .value;
    }

    fn checkCliMetadata(self: *Checker, func: *const ast.Func, parameters_out: []CliParameter) error{OutOfMemory}!void {
        const metadata = func.cli_metadata orelse return;
        if (!try self.cliMetadataConstant(metadata, 0)) return self.cliMetadataError(func, "CLI metadata must be a compile-time literal record");
        const fields = self.cliMetadataRecord(metadata) orelse return self.cliMetadataError(func, "CLI metadata must be a compile-time literal record");
        for (fields) |field| {
            if (std.mem.eql(u8, field.name, "name") or std.mem.eql(u8, field.name, "help")) {
                const value = try self.cliMetadataString(field.value) orelse {
                    try self.cliMetadataError(func, try std.fmt.allocPrint(self.arena, "CLI metadata `{s}` must be Str", .{field.name}));
                    continue;
                };
                if (std.mem.eql(u8, field.name, "name")) self.facts.cli_name = value else self.facts.cli_help = value;
            } else if (std.mem.eql(u8, field.name, "parameters")) {
                const parameters = self.cliMetadataRecord(field.value) orelse {
                    try self.cliMetadataError(func, "CLI parameter metadata must be a record");
                    continue;
                };
                for (parameters) |parameter| {
                    const index = for (func.params, 0..) |param, i| {
                        if (std.mem.eql(u8, param.name, parameter.name)) break i;
                    } else {
                        try self.cliMetadataError(func, try std.fmt.allocPrint(self.arena, "CLI metadata names unknown parameter `{s}`", .{parameter.name}));
                        continue;
                    };
                    const settings = self.cliMetadataRecord(parameter.value) orelse {
                        try self.cliMetadataError(func, try std.fmt.allocPrint(self.arena, "CLI parameter metadata `{s}` must be a record", .{parameter.name}));
                        continue;
                    };
                    for (settings) |setting| {
                        if (std.mem.eql(u8, setting.name, "min")) {
                            const value = try self.constExpr(setting.value, 0);
                            if (value != .value or value.value != .int) {
                                try self.cliMetadataError(func, "unknown or malformed CLI parameter metadata `min`");
                            } else parameters_out[index].minimum = value.value.int;
                            continue;
                        }
                        if (!std.mem.eql(u8, setting.name, "form")) {
                            try self.cliMetadataError(func, try std.fmt.allocPrint(self.arena, "unknown or malformed CLI parameter metadata `{s}`", .{setting.name}));
                            continue;
                        }
                        parameters_out[index].form = try self.cliMetadataString(setting.value) orelse {
                            try self.cliMetadataError(func, "unknown or malformed CLI parameter metadata `form`");
                            continue;
                        };
                    }
                }
            } else try self.cliMetadataError(func, try std.fmt.allocPrint(self.arena, "unknown CLI metadata `{s}`", .{field.name}));
        }
    }

    fn checkCliAliases(self: *Checker, func: *const ast.Func, parameters: []const CliParameter) error{OutOfMemory}!void {
        const Owner = struct { index: usize, implicit: bool };
        var aliases: std.StringHashMapUnmanaged(Owner) = .empty;
        for (func.params, parameters, 0..) |param, metadata, index| {
            const form = metadata.form;
            if (form == null and param.default == null) continue;
            const spelling = if (form) |explicit| explicit else blk: {
                const name = try self.arena.dupe(u8, param.name);
                for (name) |*c| if (c.* == '_') { c.* = '-'; };
                break :blk try std.fmt.allocPrint(self.arena, "--{s}", .{name});
            };
            if (!std.mem.startsWith(u8, spelling, "-")) continue;
            var words = std.mem.tokenizeAny(u8, spelling, " \t\r\n");
            while (words.next()) |word| {
                if (word[0] != '-') break;
                if (std.mem.eql(u8, word, "-h") or std.mem.eql(u8, word, "--help")) {
                    try self.cliMetadataError(func, try std.fmt.allocPrint(self.arena, "`{s}` is reserved by cli.parse", .{word}));
                    continue;
                }
                const result = try aliases.getOrPut(self.arena, word);
                if (!result.found_existing) {
                    result.value_ptr.* = .{ .index = index, .implicit = form == null };
                    continue;
                }
                const prior = result.value_ptr.*;
                const is_long = std.mem.startsWith(u8, word, "--");
                const message = if (is_long and prior.implicit != (form == null))
                    try std.fmt.allocPrint(self.arena, "long option `{s}` collides with parameter `{s}`", .{ word, if (prior.implicit) func.params[prior.index].name else param.name })
                else try std.fmt.allocPrint(self.arena, "duplicate {s} option `{s}`", .{ if (is_long) "long" else "short", word });
                try self.cliMetadataError(func, message);
            }
        }
    }

    fn mainTextParameter(self: *const Checker, ty: Type, has_default: bool) bool {
        const item = if (has_default) self.facts.table.view().present(ty) else ty;
        return item == .str or item == .path or (item == .rel_path and ty != item);
    }

    fn checkMain(self: *Checker, index: u32, stmts: []const *const ast.Stmt) error{OutOfMemory}!void {
        const info = self.facts.funcs[index];
        const parameters = try self.arena.alloc(CliParameter, info.params.len);
        @memset(parameters, .{});
        if (info.decl.cli) try self.checkCliMetadata(info.decl, parameters);
        self.facts.cli_parameters = parameters;
        if (info.decl.cli) try self.checkCliAliases(info.decl, parameters);
        var default_seen = false;
        for (info.params, info.decl.params, 0..) |t, param, param_index| {
            if (info.decl.cli) {
                var negative_uint_default = false;
                if (param.default) |default| {
                    const list = self.isList(t) and self.itemOf(t) == .uint;
                    var negative = false;
                    if (t == .uint) {
                        if (self.facts.cli_constants.get(default.id)) |value| negative = value == .int and value.int < 0;
                    } else if (list and self.facts.cli_constants.contains(default.id)) {
                        const value = self.facts.cli_constants.get(default.id).?;
                        if (value == .list) for (value.list.values) |element| {
                            if (element == .int and element.int < 0) negative = true;
                        };
                    } else if (list and default.kind == .list and self.facts.cli_constant_lists.contains(default.id)) {
                        for (default.kind.list) |element| {
                            const value = self.facts.cli_constants.get(element.id).?;
                            if (value == .int and value.int < 0) negative = true;
                        }
                    }
                    if (negative) {
                        negative_uint_default = true;
                        const span = param.span.join(default.span);
                        try self.err("check.cli-entry", "a CLI default must match its parameter type", span, "a CLI default must match its parameter type");
                        const message = if (list) "UInt CLI list defaults must be nonnegative" else "a UInt CLI default must be nonnegative";
                        try self.err("check.cli-entry", message, span, message);
                        try self.cliMetadataError(info.decl, try std.fmt.allocPrint(self.arena, "option `{s}` default does not match declared type UInt", .{param.name}));
                    }
                }
                if (parameters[param_index].minimum) |minimum| {
                    const numeric = if (self.isList(t)) self.itemOf(t) else t;
                    if (numeric != .int and numeric != .uint) {
                        const span = param.span.join(if (param.default) |default| default.span else param.ty.?.span);
                        try self.err("check.cli-entry", "CLI minimum requires an Int or UInt parameter", span, "CLI minimum requires an Int or UInt parameter");
                    } else if (!negative_uint_default and param.default != null) {
                        const default = param.default.?;
                        var invalid = false;
                        if (self.facts.cli_constants.get(default.id)) |value| {
                            invalid = switch (value) {
                                .int => |n| n < minimum,
                                .uint => |n| minimum > 0 and n < @as(u64, @intCast(minimum)),
                                .uint_list => |list| for (list.values) |n| {
                                    if (minimum > 0 and n < @as(u64, @intCast(minimum))) break true;
                                } else false,
                                .list => |list| for (list.values) |item| {
                                    if (switch (item) { .int => |n| n < minimum, .uint => |n| minimum > 0 and n < @as(u64, @intCast(minimum)), else => false }) break true;
                                } else false,
                                else => false,
                            };
                        } else if (default.kind == .list and self.facts.cli_constant_lists.contains(default.id)) {
                            for (default.kind.list) |element| {
                                const value = self.facts.cli_constants.get(element.id).?;
                                if (switch (value) { .int => |n| n < minimum, .uint => |n| minimum > 0 and n < @as(u64, @intCast(minimum)), else => false }) invalid = true;
                            }
                        }
                        if (invalid) {
                            const label = try cli_form.label(self.arena, parameters[param_index].form, param.name, true);
                            try self.cliMetadataError(info.decl, try std.fmt.allocPrint(self.arena, "option {s} expects value >= {d}", .{ label, minimum }));
                        }
                    }
                }
                if (parameters[param_index].form) |form| {
                    if (!cli_form.valid(form)) {
                        const message = try std.fmt.allocPrint(self.arena, "malformed CLI form `{s}`", .{form});
                        try self.err("check.cli-entry", message, param.span.join(if (param.default) |default| default.span else param.ty.?.span), message);
                    }
                    if (param.rest and std.mem.startsWith(u8, form, "-")) {
                        const message = "a CLI rest parameter must be positional";
                        try self.err("check.cli-entry", message, param.span.join(if (param.default) |default| default.span else param.ty.?.span), message);
                    }
                    if (std.mem.startsWith(u8, form, "...") and !self.isList(t)) {
                        const message = "a repeated CLI form requires a List parameter";
                        try self.err("check.cli-entry", message, param.span.join(if (param.default) |default| default.span else param.ty.?.span), message);
                    }
                    if (std.mem.startsWith(u8, form, "-") and !cli_form.hasMetavar(form) and t != .bool) {
                        const message = "a value option form requires a metavar";
                        try self.err("check.cli-entry", message, param.span.join(if (param.default) |default| default.span else param.ty.?.span), message);
                    }
                }
                if (param.default != null) default_seen = true else if (default_seen and !param.rest and (parameters[param_index].form == null or !std.mem.startsWith(u8, parameters[param_index].form.?, "-"))) {
                    const span = param.span.join(param.ty.?.span);
                    const message = "required parameters cannot follow defaulted parameters";
                    try self.err("check.default-param", message, span, message);
                    try self.err("check.cli-entry", "required CLI positionals must precede defaulted options", span, "required CLI positionals must precede defaulted options");
                }
                if (self.isList(t)) {
                    const item = self.itemOf(t);
                    if (!param.rest and param.default == null and (parameters[param_index].form == null or !std.mem.startsWith(u8, parameters[param_index].form.?, "-"))) {
                        const message = "CLI parameters require a supported scalar, a defaulted scalar List, or a final rest List[Str]/List[Path]";
                        try self.err("check.cli-entry", message, param.span.join(param.ty.?.span), message);
                    }
                    if (item != .str and item != .path and item != .int and item != .uint and item != .bool) try self.unsupported(param.span, "this cli parameter type");
                    if (param.rest and item != .str and item != .path) try self.unsupported(param.span, "this cli rest parameter type");
                } else if (t != .str and t != .int and t != .uint and t != .bool and t != .path and t != .duration) try self.unsupported(param.span, "this cli parameter type");
                continue;
            }
            if (param.rest and self.isList(t)) {
                if (self.itemOf(t) == .str or (self.itemOf(t) == .bytes and info.params.len == 1 and self.itemOf(self.facts.globals.items[args_global]) == .bytes)) continue;
                try self.unsupported(param.span, "this main rest parameter type");
                return;
            }
            if (t == .poison or self.mainTextParameter(t, param.default != null)) continue;
            const message = "proc main must use the spread form `(...argv: List[Str])` to receive script arguments; a fixed parameter of this type cannot bind script arguments in the compact runtime";
            const brace: Span = .{ .start = info.decl.body.span.start, .end = info.decl.body.span.start + 1 };
            return self.err("compact.main-missing-spread", message, brace, message);
        }
        // XSH locates an out-of-range status at the script's first
        // statement: a declaration's own extent, or a statement through the
        // end of its line.
        const first = stmts[0];
        var status_span = first.span;
        if (first.kind != .func) {
            const t = self.source.text;
            while (status_span.end < t.len and t[status_span.end] != '\n') status_span.end += 1;
            if (status_span.end < t.len) status_span.end += 1;
        }
        self.facts.main = .{ .func = index, .status_span = status_span };
    }

    // Diagnostics ------------------------------------------------------------

    fn err(self: *Checker, code: []const u8, message: []const u8, span: Span, label: []const u8) error{OutOfMemory}!void {
        try self.diags.add(.{ .code = code, .message = message, .span = span, .label = label });
    }

    fn refuseDepth(self: *Checker, span: Span) error{OutOfMemory}!bool {
        if (!self.facts.table.depth_exceeded) return false;
        self.facts.table.depth_exceeded = false;
        self.depth_refused = true;
        try self.unsupported(span, std.fmt.comptimePrint("a type nested deeper than {d} levels", .{types.max_type_depth}));
        return true;
    }

    fn unsupported(self: *Checker, span: Span, what: []const u8) error{OutOfMemory}!void {
        const message = try self.diags.fmt("{s} is not supported by zxsh yet", .{what});
        try self.err("zxsh.unsupported", message, span, "unsupported");
    }

    fn mismatch(self: *Checker, span: Span, expected: Type, found: Type) error{OutOfMemory}!void {
        if (self.facts.table.assignable(found, expected)) return;
        if (expected == .unit) {
            const descriptor = self.facts.table.desc(found);
            if (descriptor == .result and descriptor.result == .unit) {
                try self.unsupported(span, "this Unit and Result[Unit] type join");
                return;
            }
        }
        const view = self.facts.table.view();
        const present = view.present(expected);
        if (found == .pure_handle and view.desc(present) == .callable) {
            const message = try self.diags.fmt("a dynamic `Pure` has no checked signature and cannot be used as `{s}`; name a function or a value of that type", .{try self.closedSignatureName(view.desc(present).callable)});
            return self.err("check.callable-mismatch", message, span, message);
        }
        if (expected == .any and view.containsTypedError(found)) {
            return self.unsupported(span, "erasing a typed error or Result");
        }
        if (found == .any) {
            const name = try self.typeName(expected);
            const message = try self.diags.fmt("unchecked Any cannot establish {s}; validate with `.require(Type)` or use a checked type pattern", .{name});
            try self.diags.add(.{ .code = "check.dynamic-boundary", .message = message, .span = span, .label = message, .help = try self.diags.fmt("validate the dynamic value as {s} -> .require()?", .{name}) });
            return;
        }
        if (view.isRecord(expected) and view.isRecord(found) and !sameFieldNames(view, expected, found)) {
            // XSH reports these field by field as schema errors.
            return self.unsupported(span, "a record of a different shape here");
        }
        const label = try self.diags.fmt("expected {s}, found {s}", .{ try self.typeNameBeside(expected, found), try self.typeNameBeside(found, expected) });
        const note: ?[]const u8 = if (view.isUnion(found) and view.within(expected, found)) blk: {
            const member = try self.typeName(expected);
            break :blk try self.diags.fmt("a union value is a {s} only after `value is {s}` or a `name is {s}` match arm proves it", .{ member, member, member });
        } else null;
        try self.diags.add(.{ .code = "check.type-mismatch", .message = "type mismatch", .span = span, .label = label, .note = note });
    }

    // Scopes -----------------------------------------------------------------

    fn pushScope(self: *Checker) error{OutOfMemory}!void {
        try self.scopes.append(self.arena, .empty);
        try self.narrowing_marks.append(self.arena, self.narrowings.items.len);
    }

    fn popScope(self: *Checker) void {
        _ = self.scopes.pop();
        self.narrowings.shrinkRetainingCapacity(self.narrowing_marks.pop().?);
    }

    // Narrowing --------------------------------------------------------------

    /// The type a binding reads as where it is read.
    fn narrowed(self: *Checker, binding: Binding) Type {
        var i = self.narrowings.items.len;
        while (i > 0) {
            i -= 1;
            const n = self.narrowings.items[i];
            if (n.path.len == 0 and std.meta.eql(n.ref, binding.ref)) return n.readType();
        }
        return binding.ty;
    }

    const Projection = struct { ref: Ref, path: []const []const u8, mutable: bool };

    fn projection(self: *Checker, expr: *const ast.Expr) error{OutOfMemory}!?Projection {
        var names: std.ArrayList([]const u8) = .empty;
        var cursor = expr;
        while (cursor.kind == .field) {
            if (cursor.kind.field.access == .guarded) return null;
            try names.append(self.arena, cursor.kind.field.name);
            cursor = cursor.kind.field.target;
        }
        if (cursor.kind != .name) return null;
        const binding = self.lookup(cursor.kind.name) orelse return null;
        if (binding.ref == .constant or binding.ref == .module) return null;
        std.mem.reverse([]const u8, names.items);
        return .{ .ref = binding.ref, .path = try names.toOwnedSlice(self.arena), .mutable = binding.mutable };
    }

    fn samePath(a: []const []const u8, b: []const []const u8) bool {
        if (a.len != b.len) return false;
        for (a, b) |x, y| if (!std.mem.eql(u8, x, y)) return false;
        return true;
    }

    fn addNarrowing(self: *Checker, out: *std.ArrayList(Narrowing), fact: Narrowing) error{OutOfMemory}!void {
        for (out.items) |*existing| {
            if (std.meta.eql(existing.ref, fact.ref) and samePath(existing.path, fact.path)) {
                existing.* = fact;
                return;
            }
        }
        try out.append(self.arena, fact);
    }

    fn narrowedProjection(self: *Checker, expr: *const ast.Expr, declared: Type) error{OutOfMemory}!Type {
        const fact = (try self.projectionProof(expr)) orelse return declared;
        return fact.readType();
    }

    fn projectionProof(self: *Checker, expr: *const ast.Expr) error{OutOfMemory}!?Narrowing {
        const place = (try self.projection(unparen(expr))) orelse return null;
        var i = self.narrowings.items.len;
        while (i > 0) {
            i -= 1;
            const fact = self.narrowings.items[i];
            if (std.meta.eql(fact.ref, place.ref) and samePath(fact.path, place.path)) return fact;
        }
        return null;
    }

    fn inferredPresence(self: *Checker, expr: *const ast.Expr) error{OutOfMemory}!bool {
        const fact = (try self.projectionProof(expr)) orelse return false;
        return fact.state == .inferred_present;
    }

    fn projectionDeclared(self: *Checker, expr: *const ast.Expr) Type {
        return switch (expr.kind) {
            .name => |name| if (self.lookup(name)) |binding| binding.ty else .poison,
            .field => |field| blk: {
                if (field.access == .guarded) break :blk .poison;
                const parent = self.facts.types[field.target.id];
                const view = self.facts.table.view();
                if (!view.isRecord(parent)) break :blk .poison;
                const index = view.field(parent, field.name) orelse break :blk .poison;
                break :blk view.desc(parent).record[index].ty;
            },
            else => .poison,
        };
    }

    fn factsOf(self: *Checker, cond: *const ast.Expr, outcome: bool, out: *std.ArrayList(Narrowing)) error{OutOfMemory}!void {
        switch (cond.kind) {
            .paren => |inner| try self.factsOf(inner, outcome, out),
            .name => |name| {
                const binding = self.lookup(name) orelse return;
                for (if (outcome) binding.proofs else binding.false_proofs) |fact| {
                    if (fact.state == .inferred_present or fact.readType() != fact.declared) try self.addNarrowing(out, fact);
                }
            },
            .unary => |u| if (u.op == .not) try self.factsOf(u.operand, !outcome, out),
            .binary => |b| switch (b.op) {
                .@"and" => if (outcome) {
                    try self.factsOf(b.lhs, true, out);
                    try self.factsOf(b.rhs, true, out);
                },
                .@"or" => if (!outcome) {
                    try self.factsOf(b.lhs, false, out);
                    try self.factsOf(b.rhs, false, out);
                },
                .in, .not_in => {
                    if ((b.op == .in) != outcome) return;
                    const key = unparen(b.lhs);
                    if (key.kind != .string) return;
                    const receiver = unparen(b.rhs);
                    const receiver_type = self.facts.types[receiver.id];
                    const view = self.facts.table.view();
                    if (!view.isRecord(receiver_type) or view.field(receiver_type, key.kind.string) != null) return;
                    const place = (try self.projection(receiver)) orelse return;
                    const path = try self.arena.alloc([]const u8, place.path.len + 1);
                    @memcpy(path[0..place.path.len], place.path);
                    path[place.path.len] = key.kind.string;
                    try self.addNarrowing(out, .{ .ref = place.ref, .path = path, .state = .{ .typed = .any }, .declared = .poison, .mutable = place.mutable });
                },
                .eq, .ne => {
                    const proves_present = (b.op == .ne) == outcome;
                    if (!proves_present) return;
                    const tested = if (b.rhs.kind == .null) b.lhs else if (b.lhs.kind == .null) b.rhs else return;
                    const place = (try self.projection(tested)) orelse return;
                    const current = self.facts.types[tested.id];
                    const view = self.facts.table.view();
                    const fact: Narrowing = if (view.isOptional(current))
                        .{ .ref = place.ref, .path = place.path, .state = .{ .typed = view.present(current) }, .declared = self.projectionDeclared(tested), .mutable = place.mutable }
                    else if (self.facts.table.desc(current) == .variable)
                        .{ .ref = place.ref, .path = place.path, .state = .inferred_present, .declared = current, .mutable = place.mutable }
                    else
                        return;
                    try self.addNarrowing(out, fact);
                },
                else => {},
            },
            .is_type => |x| {
                const place = (try self.projection(x.value)) orelse return;
                const current = self.facts.types[x.value.id];
                const view = self.facts.table.view();
                if (!view.isUnion(current) and current != .any) return;
                const tested = scalarNamed(x.ty) orelse return;
                if (current != .any and !view.within(tested, current)) return;
                const narrowed_to = if (outcome) tested else blk: {
                    if (current == .any) return;
                    var rest: std.ArrayList(Type) = .empty;
                    for (view.desc(current).@"union") |m| if (m != tested) try rest.append(self.arena, m);
                    if (rest.items.len == 1) break :blk rest.items[0];
                    break :blk try self.facts.table.@"union"(self.arena, rest.items);
                };
                try self.addNarrowing(out, .{ .ref = place.ref, .path = place.path, .state = .{ .typed = narrowed_to }, .declared = self.projectionDeclared(x.value), .mutable = place.mutable });
            },
            else => {},
        }
    }

    fn assume(self: *Checker, cond: *const ast.Expr, outcome: bool) error{OutOfMemory}!void {
        var facts: std.ArrayList(Narrowing) = .empty;
        try self.factsOf(cond, outcome, &facts);
        try self.narrowings.appendSlice(self.arena, facts.items);
    }

    /// An assignment to `ref` ends every fact about it, in every scope.
    fn invalidate(self: *Checker, ref: Ref) void {
        for (self.narrowings.items) |*n| {
            if (std.meta.eql(n.ref, ref)) n.state = .invalidated;
        }
        for (self.scopes.items) |*scope| for (scope.items) |*binding| {
            for (binding.proofs) |*fact| if (std.meta.eql(fact.ref, ref)) {
                fact.state = .invalidated;
            };
            for (binding.false_proofs) |*fact| if (std.meta.eql(fact.ref, ref)) { fact.state = .invalidated; };
        };
    }

    fn overlaps(a: []const []const u8, b: []const []const u8) bool {
        for (a[0..@min(a.len, b.len)], b[0..@min(a.len, b.len)]) |x, y| {
            if (!std.mem.eql(u8, x, y)) return false;
        }
        return true;
    }

    fn invalidateProjection(self: *Checker, place: Projection) void {
        for (self.narrowings.items) |*fact| {
            if (std.meta.eql(fact.ref, place.ref) and overlaps(fact.path, place.path)) fact.state = .place_overwritten;
        }
        for (self.scopes.items) |*scope| for (scope.items) |*binding| {
            for (binding.proofs) |*fact| if (std.meta.eql(fact.ref, place.ref) and overlaps(fact.path, place.path)) {
                fact.state = .place_overwritten;
            };
            for (binding.false_proofs) |*fact| if (std.meta.eql(fact.ref, place.ref) and overlaps(fact.path, place.path)) { fact.state = .place_overwritten; };
        };
    }

    const SavedProof = struct { slot: *NarrowingState, value: NarrowingState };
    const ProofState = struct {
        narrowings: []NarrowingState,
        aliases: []const SavedProof,
    };

    fn saveProofState(self: *Checker) error{OutOfMemory}!ProofState {
        const narrowings = try self.arena.alloc(NarrowingState, self.narrowings.items.len);
        for (self.narrowings.items, narrowings) |fact, *state| state.* = fact.state;
        var aliases: std.ArrayList(SavedProof) = .empty;
        for (self.scopes.items) |scope| for (scope.items) |binding| {
            for (binding.proofs) |*fact| try aliases.append(self.arena, .{ .slot = &fact.state, .value = fact.state });
            for (binding.false_proofs) |*fact| try aliases.append(self.arena, .{ .slot = &fact.state, .value = fact.state });
        };
        return .{ .narrowings = narrowings, .aliases = try aliases.toOwnedSlice(self.arena) };
    }

    fn restoreProofState(self: *Checker, state: ProofState) void {
        for (state.narrowings, self.narrowings.items[0..state.narrowings.len]) |saved, *fact| fact.state = saved;
        for (state.aliases) |alias| alias.slot.* = alias.value;
    }

    /// Deferred code runs later, so facts about mutable bindings cannot be
    /// carried into it. Immutable bindings keep their proofs across cleanup.
    fn invalidateMutableProofs(self: *Checker) void {
        for (self.narrowings.items) |*fact| {
            if (fact.mutable) fact.state = .invalidated;
        }
        for (self.scopes.items) |*scope| for (scope.items) |*binding| {
            for (binding.proofs) |*fact| {
                if (fact.mutable) fact.state = .invalidated;
            }
            for (binding.false_proofs) |*fact| {
                if (fact.mutable) fact.state = .invalidated;
            }
        };
    }

    fn commonAssertionFacts(self: *Checker, left: *const ast.Block, right: *const ast.Block) error{OutOfMemory}!void {
        if (left.stmts.len == 0 or right.stmts.len == 0) return;
        const a = left.stmts[left.stmts.len - 1];
        const b = right.stmts[right.stmts.len - 1];
        if (a.kind != .assert or b.kind != .assert) return;
        const a_cond = a.kind.assert.cond;
        const b_cond = b.kind.assert.cond;
        if (a_cond.kind != .name or b_cond.kind != .name) return;
        const a_binding = self.lookup(a_cond.kind.name) orelse return;
        const b_binding = self.lookup(b_cond.kind.name) orelse return;
        if (!std.meta.eql(a_binding.ref, self.facts.refs[a_cond.id]) or !std.meta.eql(b_binding.ref, self.facts.refs[b_cond.id])) return;
        var left_facts: std.ArrayList(Narrowing) = .empty;
        var right_facts: std.ArrayList(Narrowing) = .empty;
        try self.factsOf(a_cond, true, &left_facts);
        try self.factsOf(b_cond, true, &right_facts);
        for (left_facts.items) |fact| for (right_facts.items) |other| {
            if (std.meta.eql(fact.state, other.state) and std.meta.eql(fact.ref, other.ref) and samePath(fact.path, other.path)) {
                try self.narrowings.append(self.arena, fact);
                break;
            }
        };
    }

    /// A proc call ends facts about mutable globals. At a loop head, XSH
    /// also discards mutable locals when the condition or body may call a proc.
    fn invalidateMutableFacts(self: *Checker, scope: enum { globals, all }) void {
        for (self.narrowings.items) |*n| {
            if (n.mutable and (scope == .all or n.ref == .global)) n.state = .invalidated;
        }
        for (self.scopes.items) |*lexical_scope| for (lexical_scope.items) |*binding| {
            for (binding.proofs) |*fact| if (fact.mutable and (scope == .all or fact.ref == .global)) {
                fact.state = .invalidated;
            };
            for (binding.false_proofs) |*fact| if (fact.mutable and (scope == .all or fact.ref == .global)) { fact.state = .invalidated; };
        };
    }

    /// A repeated body can invalidate facts about the places it writes.
    fn invalidateForLoop(self: *Checker, body: *const ast.Block) error{OutOfMemory}!void {
        var calls_proc = false;
        try self.scanAssignments(body, &calls_proc);
        if (calls_proc and self.ctx.kind != .pure) self.invalidateMutableFacts(.all);
    }

    fn scanAssignments(self: *Checker, block: *const ast.Block, calls_proc: *bool) error{OutOfMemory}!void {
        for (block.stmts) |stmt| {
            switch (stmt.kind) {
                .assign => |a| if (self.lookup(a.name)) |binding| {
                    const place = if (a.target) |target| try self.projection(target) else null;
                    if (place) |field| self.invalidateProjection(field) else self.invalidate(binding.ref);
                },
                .@"if" => |i| {
                    try self.scanAssignments(i.then, calls_proc);
                    if (i.otherwise) |o| switch (o) {
                        .block => |b| try self.scanAssignments(b, calls_proc),
                        .@"if" => |nested| try self.scanAssignments(&.{ .span = nested.span, .stmts = &.{nested} }, calls_proc),
                    };
                },
                .if_let => |i| {
                    try self.scanAssignments(i.then, calls_proc);
                    if (i.otherwise) |otherwise| try self.scanAssignments(otherwise, calls_proc);
                },
                .@"while" => |w| try self.scanAssignments(w.body, calls_proc),
                .@"for" => |f| try self.scanAssignments(f.body, calls_proc),
                .@"with" => |w| try self.scanAssignments(w.body, calls_proc),
                .deferred => |body| try self.scanAssignments(body, calls_proc),
                .guard => |g| try self.scanAssignments(g.otherwise, calls_proc),
                .result_match => |m| {
                    try self.scanAssignments(&.{ .span = m.success.span, .stmts = &.{m.success} }, calls_proc);
                    try self.scanAssignments(&.{ .span = m.failure.span, .stmts = &.{m.failure} }, calls_proc);
                },
                else => {},
            }
            if (self.mentionsProcCall(stmt)) calls_proc.* = true;
        }
    }

    /// Whether a statement's own expressions call a proc. Nested blocks are
    /// scanned by `scanAssignments`.
    fn mentionsProcCall(self: *Checker, stmt: *const ast.Stmt) bool {
        const exprs: []const ?*const ast.Expr = switch (stmt.kind) {
            .expr => |e| &.{e},
            .let => |l| &.{l.value},
            .assign => |a| &.{ a.target, a.value },
            .@"if" => |i| &.{i.cond},
            .if_let => |i| &.{i.value},
            .@"while" => |w| &.{w.cond},
            .@"for" => |f| &.{f.iterable},
            .@"with" => |w| &.{w.value},
            .@"return" => |v| &.{v},
            .@"fail" => |v| &.{v},
            .yield => |item| &.{item.value},
            .assert => |a| &.{ a.cond, a.message },
            .exit => |e| &.{e},
            .guard => |g| &.{g.cond},
            .result_match => |m| &.{m.value},
            .command => |cmd| {
                for (cmd.words) |word| for (word.parts) |part| switch (part) {
                    .value => |e| if (self.callsProc(e)) return true,
                    .text => {},
                };
                return cmd.kind == .run;
            },
            .deferred, .func, .@"break", .@"continue", .use, .type_decl => &.{},
        };
        for (exprs) |maybe| if (maybe) |e| if (self.callsProc(e)) return true;
        return false;
    }

    fn callsProc(self: *Checker, e: *const ast.Expr) bool {
        return switch (e.kind) {
            .call => |c| blk: {
                if (self.callableTarget(c.callee)) |index| {
                    if (self.facts.funcs[index].decl.kind == .proc) break :blk true;
                }
                for (c.args) |arg| if (self.callsProc(arg)) break :blk true;
                for (c.named) |arg| if (self.callsProc(arg.value)) break :blk true;
                break :blk false;
            },
            .unary => |u| self.callsProc(u.operand),
            .spread, .named_spread => |inner| self.callsProc(inner),
            .binary => |b| self.callsProc(b.lhs) or self.callsProc(b.rhs),
            .result_match => |m| self.callsProc(m.value) or self.callsProc(m.failure) or self.callsProc(m.otherwise),
            .result_match_values => |m| self.callsProc(m.value) or for (m.arms) |arm| {
                if (self.callsProc(arm.value)) break true;
            } else false,
            .scalar_match => |m| self.callsProc(m.subject) or for (m.arms) |arm| {
                if ((if (arm.guard) |guard| self.callsProc(guard) else false) or self.callsProc(arm.value)) break true;
            } else false,
            .paren, .@"try", .path_conversion, .text_conversion => |inner| self.callsProc(inner),
            .index => |x| self.callsProc(x.target) or self.callsProc(x.index),
            .slice => |x| self.callsProc(x.target) or (if (x.start) |start| self.callsProc(start) else false) or (if (x.end) |end| self.callsProc(end) else false),
            .pipeline, .collect_stream, .take_stream, .aggregate_pipeline, .sort_pipeline, .count_pipeline, .key_pipeline, .shape_pipeline, .parallel_pipeline, .reduce_by, .table_print, .buffer_adapter => true,
            .fold_pipeline => |fold| !self.ctx.in_recovery or self.callsProc(fold.source) or self.callsProc(fold.initial) or self.recoveryFoldCallsProc(fold.body),
            .method => |m| blk: {
                if (m.receiver.kind == .name) {
                    if (self.lookup(m.receiver.kind.name)) |binding| if (binding.ref == .module) break :blk true;
                }
                if (self.callsProc(m.receiver)) break :blk true;
                for (m.args) |arg| if (self.callsProc(arg)) break :blk true;
                break :blk false;
            },
            .list => |items| for (items) |item| {
                if (self.callsProc(item)) break true;
            } else false,
            .record => |fields| for (fields) |f| {
                if (self.callsProc(f.value)) break true;
            } else false,
            .record_spread, .record_update => |entries| for (entries) |entry| {
                if (self.callsProc(entry.expression())) break true;
            } else false,
            .map => |entries| for (entries) |entry| {
                if (self.callsProc(entry.key) or self.callsProc(entry.value)) break true;
            } else false,
            .variant_payload => |payload| blk: {
                for (payload.args) |arg| if (self.callsProc(arg)) break :blk true;
                for (payload.named) |arg| if (self.callsProc(arg.value)) break :blk true;
                break :blk false;
            },
            .field => |f| self.callsProc(f.target),
            .is_type => |x| self.callsProc(x.value),
            .is_result => |x| self.callsProc(x.value),
            .fstring, .fpath => |parts| for (parts) |part| switch (part) {
                .expr => |inner| if (self.callsProc(inner)) break true,
                .text, .dollar_name => {},
            } else false,
            .if_expr => |branch| self.callsProc(branch.cond) or self.recoveryBlockCallsProc(branch.then) or self.recoveryBlockCallsProc(branch.otherwise),
            .collect => |body| self.recoveryBlockCallsProc(body),
            // Other block forms retain the conservative answer.
            .if_let_expr, .block, .error_context, .recovery, .retry_delays => true,
            .int, .float, .uint, .duration, .regex, .string, .path, .bytes, .boolean, .null, .name, .variant => false,
        };
    }

    fn recoveryBlockCallsProc(self: *Checker, block: *const ast.Block) bool {
        return self.recoveryBlockCallsProcDepth(block, 0);
    }

    fn recoveryFoldCallsProc(self: *Checker, block: *const ast.Block) bool {
        for (block.stmts) |stmt| switch (stmt.kind) {
            .deferred => |cleanup| for (cleanup.stmts) |action| {
                if (action.kind != .command or self.mentionsProcCall(action)) return true;
            },
            .expr => |value| if (self.callsProc(value)) return true,
            else => return true,
        };
        return false;
    }

    fn recoveryBlockCallsProcDepth(self: *Checker, block: *const ast.Block, depth: usize) bool {
        std.debug.assert(depth <= 64);
        if (depth == 64) return true;
        for (block.stmts) |stmt| switch (stmt.kind) {
            .expr => |value| if (self.callsProc(value)) return true,
            .let => |binding| if (self.callsProc(binding.value)) return true,
            .yield => |item| if (self.callsProc(item.value)) return true,
            .@"for" => |loop| if (self.callsProc(loop.iterable) or self.recoveryBlockCallsProcDepth(loop.body, depth + 1)) return true,
            else => return true,
        };
        return false;
    }

    fn bindingInScope(self: *const Checker, name: []const u8) ?Binding {
        return self.bindingInScopeFrom(name, 0);
    }

    fn mutableBindingInScope(self: *Checker, name: []const u8) ?*Binding {
        var i = self.scopes.items.len;
        while (i > 0) {
            i -= 1;
            const scope = self.scopes.items[i].items;
            var j = scope.len;
            while (j > 0) {
                j -= 1;
                if (std.mem.eql(u8, scope[j].name, name)) return &scope[j];
            }
        }
        return null;
    }

    fn bindingInScopeFrom(self: *const Checker, name: []const u8, start: usize) ?Binding {
        var i = self.scopes.items.len;
        while (i > start) {
            i -= 1;
            const scope = self.scopes.items[i].items;
            var j = scope.len;
            while (j > 0) {
                j -= 1;
                if (std.mem.eql(u8, scope[j].name, name)) return scope[j];
            }
        }
        return null;
    }

    fn lookup(self: *Checker, name: []const u8) ?Binding {
        if (self.bindingInScope(name)) |binding| return binding;
        if (self.forward_missing) |missing| if (self.pendingGlobal(name)) { missing.* = true; };
        return null;
    }

    fn pendingGlobal(self: *Checker, name: []const u8) bool {
        for (self.module_statements[self.statement_index..]) |stmt| {
            if (stmt.kind != .let or stmt.kind.let.constant) continue;
            const binding = stmt.kind.let;
            if ((binding.name != null and std.mem.eql(u8, binding.name.?, name)) or (binding.fields != null and pendingFieldsContain(binding.fields.?, name, 0))) return true;
        }
        return false;
    }

    fn pendingFieldsContain(fields: []const ast.BindingField, name: []const u8, depth: u32) bool {
        if (depth == 64) return true;
        for (fields) |field| switch (field.target) {
            .name => |target| if (target != null and std.mem.eql(u8, target.?, name)) return true,
            .record => |nested| if (pendingFieldsContain(nested, name, depth + 1)) return true,
        };
        return false;
    }

    fn checkModuleShadow(self: *Checker, name: []const u8, span: Span) error{OutOfMemory}!void {
        if (std.mem.eql(u8, name, "error") or !isStandardModule(name)) return;
        const message = try self.diags.fmt("name `{s}` shadows the standard module `{s}`", .{ name, name });
        try self.err("check.standard-module-shadow", message, span, message);
    }

    fn checkBindingName(self: *Checker, name: []const u8, span: Span) error{OutOfMemory}!void {
        try self.checkModuleShadow(name, span);
        for (self.scopes.items[self.scopes.items.len - 1].items) |b| {
            if (std.mem.eql(u8, b.name, name)) {
                try self.err("check.duplicate-name", "duplicate name in scope", span, "duplicate name in scope");
                return;
            }
        }
    }

    fn declare(self: *Checker, name: []const u8, ty: Type, mutable: bool, span: Span) error{OutOfMemory}!Ref {
        try self.checkBindingName(name, span);
        const scope = &self.scopes.items[self.scopes.items.len - 1];
        const ref: Ref = if (self.ctx.kind == .entry and self.scopes.items.len == 1) blk: {
            const index: u32 = @intCast(self.facts.globals.items.len);
            try self.facts.globals.append(self.arena, ty);
            try self.facts.global_names.append(self.arena, name);
            break :blk .{ .global = index };
        } else .{ .local = try self.newLocal(ty) };
        try scope.append(self.arena, .{ .name = name, .ref = ref, .ty = ty, .mutable = mutable });
        return ref;
    }

    fn bindCallableAlias(self: *Checker, stmt: *const ast.Stmt) error{OutOfMemory}!bool {
        const binding = stmt.kind.let;
        if (binding.mutable or binding.ty != null or binding.fields != null) return false;
        const name = binding.name orelse return false;
        const value = unparen(binding.value);
        const target = self.callableAliasTarget(value) orelse return false;
        const decl = self.facts.funcs[target].decl;
        if ((decl.kind != .pure and decl.kind != .proc) or decl.cli) return false;
        if (binding.exported and (decl.ret == null or (decl.kind == .proc and decl.effects == null))) {
            const message = "an exported callable alias requires an explicit return and effect contract on its target";
            try self.err("check.callable-alias-export", message, stmt.span, message);
        }
        if (value.kind == .@"try") try self.requirePropagation(value.span);
        try self.checkBindingName(name, stmt.span);
        const ref: Ref = .{ .callable = target };
        try self.scopes.items[self.scopes.items.len - 1].append(self.arena, .{ .name = name, .ref = ref, .ty = .poison, .mutable = false, .exported = binding.exported });
        try self.facts.bindings.put(self.arena, stmt, ref);
        return true;
    }

    fn callableAliasTarget(self: *Checker, value: *const ast.Expr) ?u32 {
        switch (value.kind) {
            .name => |name| {
                if (self.lookup(name)) |binding| return if (binding.ref == .callable) binding.ref.callable else null;
                return self.moduleFuncs().get(name);
            },
            .field => |field| {
                if (field.access == .guarded) return null;
                return self.moduleAliasTarget(field.target, field.name);
            },
            .index => |index| {
                if (index.access == .guarded) return null;
                const name = self.callableAliasKey(index.index) orelse return null;
                return self.moduleAliasTarget(index.target, name);
            },
            .@"try" => |expression| {
                if (self.ctx.in_recovery) return null;
                const inner = unparen(expression);
                if (inner.kind != .method) return null;
                const method = inner.kind.method;
                if (!std.mem.eql(u8, method.name, "get") or method.args.len != 1 or method.named.len != 0) return null;
                const name = self.callableAliasKey(method.args[0]) orelse return null;
                return self.moduleAliasTarget(method.receiver, name);
            },
            else => return null,
        }
    }

    fn moduleAliasTarget(self: *Checker, expression: *const ast.Expr, name: []const u8) ?u32 {
        const receiver = unparen(expression);
        if (receiver.kind != .name) return null;
        const module = self.bindingInScope(receiver.kind.name) orelse return null;
        if (module.ref != .module or module.contract != null) return null;
        return self.exportedFunc(module.ref.module, name);
    }

    fn callableAliasKey(self: *const Checker, expression: *const ast.Expr) ?[]const u8 {
        return switch (unparen(expression).kind) {
            .string => |name| name,
            .name => |name| blk: {
                const binding = self.bindingInScope(name) orelse break :blk null;
                if (binding.ref != .constant or self.constants.items[binding.ref.constant].state != .ready) break :blk null;
                const value = self.facts.constants.items[binding.ref.constant];
                break :blk if (value == .str) value.str else null;
            },
            else => null,
        };
    }

    fn capture(self: *Checker, ref: Ref) error{OutOfMemory}!void {
        const f = self.ctx.func orelse return;
        const global = switch (ref) {
            .global => |g| g,
            else => return,
        };
        const captures = &self.facts.funcs[f].captures;
        if (std.mem.indexOfScalar(u32, captures.items, global) == null) try captures.append(self.arena, global);
    }

    fn newLocal(self: *Checker, ty: Type) error{OutOfMemory}!u32 {
        const list = if (self.ctx.func) |f| &self.facts.funcs[f].locals else &self.facts.entry_locals;
        const index: u32 = @intCast(list.items.len);
        try list.append(self.arena, ty);
        return index;
    }

    /// A type as a diagnostic names it. XSH calls a record `Record`
    /// except where it is compared with another record.
    fn unsupportedType(self: *Checker, t: *const ast.TypeExpr, what: []const u8) error{OutOfMemory}!Type {
        try self.unsupported(t.span, what);
        return .poison;
    }

    /// The type a declaration names, resolved once, in the declaring
    /// module. `at` is the reference that asked, where a cycle is reported.
    fn resolveDecl(self: *Checker, index: u32, at: Span) error{OutOfMemory}!Type {
        const decl = &self.type_decls.items[index];
        const name = decl.stmt.kind.type_decl.name;
        // A direct reference from the declaration being resolved.
        if (self.resolving == 1 and self.cycle_ref == null and decl.state != .ready) self.cycle_ref = .{ .span = at, .name = name };
        switch (decl.state) {
            .ready => return decl.ty,
            .cyclic, .active => {
                self.cycle_seen = true;
                return .poison;
            },
            .pending => {},
        }
        if (self.resolving == 0) {
            self.cycle_seen = false;
            self.cycle_ref = null;
        }
        self.resolving += 1;
        defer self.resolving -= 1;
        decl.state = .active;
        const saved_module = self.module;
        const saved_parameters = self.type_parameters;
        const saved_arguments = self.type_arguments;
        defer {
            self.module = saved_module;
            self.type_parameters = saved_parameters;
            self.type_arguments = saved_arguments;
        }
        self.module = decl.module;
        self.type_parameters = &.{};
        self.type_arguments = &.{};
        const value = decl.stmt.kind.type_decl.value;
        var ty: Type = .poison;
        var schema: ?[]const SchemaField = null;
        if (value.error_variants.len != 0) {
            const variants = try self.arena.alloc(types.ErrorVariant, value.error_variants.len);
            var valid = true;
            for (value.error_variants, variants, 0..) |variant, *target, vi| {
                for (value.error_variants[0..vi]) |previous| if (std.mem.eql(u8, previous.name, variant.name)) {
                    try self.err("check.duplicate-name", "duplicate error variant", value.span, "duplicate error variant");
                    valid = false;
                };
                const implicit_message = variant.fields.len == 0;
                const fields = try self.arena.alloc(types.Field, if (implicit_message) 1 else variant.fields.len);
                if (implicit_message) fields[0] = .{ .name = "message", .ty = .str };
                for (variant.fields, fields[0..variant.fields.len], 0..) |field, *field_target, fi| {
                    const field_type = try self.resolveType(field.ty);
                    if (!field_type.isScalar() or field_type == .uint) {
                        try self.unsupported(field.ty.span, "a non-scalar error field");
                        valid = false;
                    }
                    for (variant.fields[0..fi]) |previous| if (std.mem.eql(u8, previous.name, field.name)) {
                        try self.err("check.duplicate-name", "duplicate error field", field.span, "duplicate error field");
                        valid = false;
                    };
                    field_target.* = .{ .name = field.name, .ty = field_type };
                }
                target.* = .{ .name = variant.name, .fields = fields, .facets = variant.facets, .implicit_message = implicit_message };
            }
            if (valid) ty = try self.facts.table.errorFamily(self.arena, .{ .module = self.module, .name = name, .variants = variants });
        } else if (value.module_contract) |contract| {
            var entries: std.ArrayList(ContractExport) = .empty;
            for (contract.methods) |entry| {
                const params = try self.arena.alloc(Type, entry.params.len);
                for (entry.params, params) |param, *slot| slot.* = try self.resolveType(param.ty.?);
                const ret = if (entry.ret) |annotation| try self.resolveType(annotation) else .unit;
                try entries.append(self.arena, .{ .syntax = entry, .params = params, .ret = ret });
            }
            const values = try self.arena.alloc(ContractValue, contract.values.len);
            for (contract.values, values) |syntax, *entry| entry.* = .{
                .name = syntax.name,
                .ty = try self.resolveType(syntax.ty),
                .optional = syntax.optional,
            };
            self.type_decls.items[index].contract = .{
                .exact = contract.exact,
                .methods = try entries.toOwnedSlice(self.arena),
                .values = values,
            };
        } else if (value.variants) |variants| {
            if (variants.len == 0) {
                try self.unsupported(value.span, "an empty enum");
            } else if (value.variant_payloads) |syntax| {
                const payloads = try self.arena.alloc([]const Type, syntax.len);
                for (syntax, payloads) |fields, *payload| {
                    const items = try self.arena.alloc(Type, fields.len);
                    for (fields, items) |field, *item| {
                        item.* = try self.resolveType(field);
                        if (item.* == .poison) return .poison;
                        const desc = self.facts.table.desc(self.facts.table.view().present(item.*));
                        if (item.* == .unit or self.facts.table.isOpen(item.*) or desc == .function_ref or desc == .callable or desc == .failure or desc == .module_handle or desc == .loaded_module) return self.unsupportedType(field, "this enum payload type");
                    }
                    payload.* = items;
                }
                ty = try self.facts.table.payloadEnumeration(self.arena, self.module, name, variants, payloads);
            } else ty = try self.facts.table.enumeration(self.arena, self.module, name, variants, value.wire_values);
        } else if (value.record) |fields| {
            var typed: std.ArrayList(types.Field) = .empty;
            var info: std.ArrayList(SchemaField) = .empty;
            var poisoned = false;
            for (fields) |f| {
                const field_ty = try self.resolveType(f.ty);
                if (field_ty == .poison or field_ty == .unit) poisoned = true;
                try typed.append(self.arena, .{ .name = f.name, .ty = field_ty });
                try info.append(self.arena, .{ .name = f.name, .ty = field_ty, .default = f.default });
            }
            if (!poisoned) {
                if (try self.facts.table.record(self.arena, typed.items)) |record| {
                    ty = record;
                    schema = info.items;
                } else try self.err("check.duplicate-record-field", "duplicate record field", value.span, "duplicate record field");
            }
        } else {
            self.specialized_schema = null;
            ty = try self.resolveType(value);
            if (value.args.len != 0 and self.facts.table.view().isRecord(ty)) schema = self.specialized_schema;
            if (value.args.len == 0 and value.module == null and !value.optional and self.facts.table.view().isRecord(ty)) {
                if (self.module_types[self.module].get(value.name)) |target| schema = self.type_decls.items[target].schema;
            }
        }
        const done = &self.type_decls.items[index];
        if (self.cycle_seen) {
            // Only the outermost declaration reports; every declaration in
            // the cycle is resolved again from its own statement.
            done.state = .pending;
            if (self.resolving == 1) {
                done.state = .cyclic;
                const ref: CycleRef = self.cycle_ref orelse .{ .span = at, .name = name };
                const message = try self.diags.fmt("recursive or expanding application of `{s}` is not supported", .{ref.name});
                try self.err("check.recursive-type", message, ref.span, message);
            }
            return .poison;
        }
        done.state = .ready;
        done.ty = ty;
        done.schema = schema;
        return ty;
    }

    fn resolveUnion(self: *Checker, t: *const ast.TypeExpr) error{OutOfMemory}!Type {
        var members: std.ArrayList(Type) = .empty;
        for (t.args) |arg| {
            const member = try self.resolveType(arg);
            if (member == .poison) return .poison;
            if (!member.isScalar()) {
                try self.unsupported(t.span, "a union of these types");
                return .poison;
            }
            if (std.mem.indexOfScalar(Type, members.items, member) != null) {
                const message = try self.diags.fmt("`{s}` is listed twice", .{try self.typeName(member)});
                try self.err("check.union-type", message, t.span, message);
                return .poison;
            }
            try members.append(self.arena, member);
        }
        if (members.items.len < 2) {
            const message = "a union lists at least two member types";
            try self.err("check.union-type", message, t.span, message);
            return .poison;
        }
        return self.facts.table.@"union"(self.arena, members.items);
    }

    fn typeName(self: *Checker, t: Type) error{OutOfMemory}![]const u8 {
        const view = self.facts.table.view();
        if (view.isRecord(t)) return "Record";
        if (view.desc(t) == .map and view.desc(t).map.key == .str) {
            return self.diags.fmt("Map[{s}]", .{try self.typeName(view.desc(t).map.value)});
        }
        var output: std.Io.Writer.Allocating = .init(self.diags.arena);
        view.formatWithFamilyNames(&output.writer, t, .{ .current = self.module, .modules = self.module_names }) catch return error.OutOfMemory;
        return output.written();
    }

    fn genericOrigin(self: *Checker, initial: *const ast.TypeExpr) error{OutOfMemory}!?GenericOrigin {
        var syntax = initial;
        for (0..64) |_| {
            if (syntax.module != null or syntax.optional) return null;
            const index = self.module_types[self.module].get(syntax.name) orelse return null;
            const decl = self.type_decls.items[index].stmt.kind.type_decl;
            if (decl.parameters.len != 0) {
                if (syntax.args.len != decl.parameters.len) return null;
                const args = try self.arena.alloc(Type, syntax.args.len);
                for (syntax.args, args) |arg, *out| {
                    out.* = try self.resolveType(arg);
                    if (!out.*.isScalar()) return null;
                }
                return .{ .name = decl.name, .args = args };
            }
            if (syntax.args.len != 0) return null;
            syntax = decl.value;
        }
        return null;
    }

    fn expressionOrigin(self: *Checker, expression: *const ast.Expr) error{OutOfMemory}!?GenericOrigin {
        const e = unparen(expression);
        switch (e.kind) {
            .name => |name| return if (self.lookup(name)) |binding| binding.generic_origin else null,
            .call => |call| {
                const index = self.module_types[self.module].get(call.callee) orelse return null;
                return self.genericOrigin(self.type_decls.items[index].stmt.kind.type_decl.value);
            },
            else => return null,
        }
    }

    fn genericOriginName(self: *Checker, origin: GenericOrigin) error{OutOfMemory}![]const u8 {
        var out: std.Io.Writer.Allocating = .init(self.diags.arena);
        out.writer.print("{s}[", .{origin.name}) catch return error.OutOfMemory;
        for (origin.args, 0..) |arg, i| {
            if (i != 0) out.writer.writeAll(", ") catch return error.OutOfMemory;
            out.writer.writeAll(try self.typeName(arg)) catch return error.OutOfMemory;
        }
        out.writer.writeByte(']') catch return error.OutOfMemory;
        return out.written();
    }

    fn typeNameBeside(self: *Checker, t: Type, other: Type) error{OutOfMemory}![]const u8 {
        const view = self.facts.table.view();
        if (view.isRecord(t) and view.isRecord(other)) {
            var output: std.Io.Writer.Allocating = .init(self.diags.arena);
            output.writer.writeByte('{') catch return error.OutOfMemory;
            for (view.desc(t).record, 0..) |field, i| {
                if (i != 0) output.writer.writeAll(", ") catch return error.OutOfMemory;
                output.writer.print("{s}: {s}", .{ field.name, try self.typeName(field.ty) }) catch return error.OutOfMemory;
            }
            output.writer.writeByte('}') catch return error.OutOfMemory;
            return output.written();
        }
        return self.typeName(t);
    }

    fn isList(self: *Checker, t: Type) bool {
        return self.facts.table.isList(t);
    }

    fn itemOf(self: *Checker, t: Type) Type {
        return self.facts.table.item(t);
    }

    /// A list of `t`, when zxsh can represent one.
    fn listOf(self: *Checker, t: Type) error{OutOfMemory}!?Type {
        if (t == .unit or t == .poison) return null;
        const list = try self.facts.table.list(self.arena, t);
        return list;
    }

    fn sliceResult(self: *Checker, receiver: Type) error{OutOfMemory}!?Type {
        const desc = self.facts.table.desc(receiver);
        if (desc == .nonempty) return self.listOf(desc.nonempty);
        if (desc == .list or receiver == .str or receiver == .bytes) return receiver;
        return null;
    }

    fn checkPublicSignature(self: *Checker, params: []const ast.Param, ret: ?*const ast.TypeExpr) error{OutOfMemory}!void {
        for (params) |param| if (param.ty) |ty| try self.checkPublicType(ty);
        if (ret) |ty| try self.checkPublicType(ty);
    }

    fn checkPublicType(self: *Checker, t: *const ast.TypeExpr) error{OutOfMemory}!void {
        for (t.args) |arg| try self.checkPublicType(arg);
        if (t.record) |fields| for (fields) |field| try self.checkPublicType(field.ty);
        if (t.module_contract) |contract| {
            for (contract.methods) |entry| try self.checkPublicSignature(entry.params, entry.ret);
            for (contract.values) |entry| try self.checkPublicType(entry.ty);
        }
        if (t.module == null and t.args.len == 1 and std.mem.eql(u8, t.name, "Result")) {
            var span = t.span;
            if (t.optional) span.end -= 1;
            try self.diags.add(.{
                .code = "check.public-result-error",
                .message = "a public signature must spell the error type of its Result",
                .span = span,
                .label = "write `Result[T, Error]`, or name the error family callers can rely on",
                .help = "spell the broad error type this signature already has -> , Error",
            });
        }
    }

    fn resolveParameterType(self: *Checker, t: *const ast.TypeExpr, decl: *const ast.Func, rest: bool) error{OutOfMemory}!Type {
        if (rest or (decl.kind != .pure and decl.kind != .proc) or t.module != null or t.args.len != 0) return self.resolveType(t);
        const index = self.module_types[self.module].get(t.name) orelse return self.resolveType(t);
        if (t.optional) return self.resolveType(t);
        const syntax = self.type_decls.items[index].stmt.kind.type_decl;
        const contract = syntax.value.module_contract orelse return self.resolveType(t);
        if (syntax.parameters.len != 0 or contract.methods.len != 0) return self.resolveType(t);
        const runtime = try self.runtimeModuleContract(index, t.span) orelse return .poison;
        return self.facts.table.moduleHandle(self.arena, runtime);
    }

    fn schemaArgument(self: *Checker, expression: *const ast.Expr) error{OutOfMemory}!?Type {
        switch (expression.kind) {
            .name => |name| {
                const syntax: ast.TypeExpr = .{ .name = name, .span = expression.span, .args = &.{} };
                return try self.resolveType(&syntax);
            },
            .index => |index| {
                if (index.access != .direct or index.target.kind != .name or !std.mem.eql(u8, index.target.kind.name, "List")) return null;
                const item = (try self.schemaArgument(index.index)) orelse return null;
                if (item == .poison) return .poison;
                const list = try self.listOf(item);
                if (try self.refuseDepth(expression.span)) return .poison;
                return list;
            },
            else => return null,
        }
    }

    fn resolveType(self: *Checker, t: *const ast.TypeExpr) error{OutOfMemory}!Type {
        const result = try self.resolveTypeInner(t);
        if (try self.refuseDepth(t.span)) return .poison;
        if (self.typeContainsStream(result, 0)) {
            if (!self.resolving_stream_signature) return self.unsupportedType(t, "this type");
            if (self.signature_stream_span == null) self.signature_stream_span = t.span;
        }
        return result;
    }

    fn typeContainsStream(self: *Checker, ty: Type, depth: usize) bool {
        if (depth > types.max_type_depth) return false;
        std.debug.assert(depth <= types.max_type_depth);
        return switch (self.facts.table.desc(ty)) {
            .stream => true,
            .list, .result, .optional => |inner| self.typeContainsStream(inner, depth + 1),
            .map => |map| self.typeContainsStream(map.key, depth + 1) or self.typeContainsStream(map.value, depth + 1),
            .typed_result => |result| self.typeContainsStream(result.item, depth + 1) or self.typeContainsStream(result.failure, depth + 1),
            .record => |fields| for (fields) |field| {
                if (self.typeContainsStream(field.ty, depth + 1)) break true;
            } else false,
            .error_family => |family| variants: for (family.variants) |variant| {
                for (variant.fields) |field| {
                    if (self.typeContainsStream(field.ty, depth + 1)) break :variants true;
                }
            } else false,
            .@"union" => |members| for (members) |member| {
                if (self.typeContainsStream(member, depth + 1)) break true;
            } else false,
            else => false,
        };
    }

    fn specializeDecl(self: *Checker, index: u32, arguments: []const Type, span: Span) error{OutOfMemory}!Type {
        if (self.specialization_depth == 64) {
            try self.unsupported(span, "deep generic type applications");
            return .poison;
        }
        self.specialization_depth += 1;
        defer self.specialization_depth -= 1;
        const decl = self.type_decls.items[index];
        const syntax = decl.stmt.kind.type_decl;
        if (syntax.parameters.len != arguments.len or syntax.parameters.len == 0) return self.unsupportedType(syntax.value, "this generic type application");
        if (decl.state == .active) {
            const message = try self.diags.fmt("recursive or expanding application of `{s}` is not supported", .{syntax.name});
            try self.err("check.recursive-type", message, self.generic_declaration_span orelse span, message);
            return .poison;
        }
        const saved_module = self.module;
        const saved_parameters = self.type_parameters;
        const saved_arguments = self.type_arguments;
        self.module = decl.module;
        self.type_parameters = syntax.parameters;
        self.type_arguments = arguments;
        self.type_decls.items[index].state = .active;
        defer {
            self.module = saved_module;
            self.type_parameters = saved_parameters;
            self.type_arguments = saved_arguments;
            self.type_decls.items[index].state = .pending;
        }
        const fields = syntax.value.record orelse {
            self.specialized_schema = null;
            const ty = try self.resolveType(syntax.value);
            if (ty == .poison) return .poison;
            if (!self.facts.table.view().isRecord(ty) or self.specialized_schema == null) return self.unsupportedType(syntax.value, "this generic type alias");
            return ty;
        };
        var typed: std.ArrayList(types.Field) = .empty;
        var schema: std.ArrayList(SchemaField) = .empty;
        var valid = true;
        for (fields) |field| {
            const ty = try self.resolveType(field.ty);
            if (ty == .poison or ty == .unit) valid = false;
            if (field.default) |default| if (!try self.checkTemplateDefault(field.ty, ty, default)) {
                valid = false;
            };
            try typed.append(self.arena, .{ .name = field.name, .ty = ty });
            try schema.append(self.arena, .{ .name = field.name, .ty = ty, .default = field.default });
        }
        if (!valid) return .poison;
        const ty = (try self.facts.table.record(self.arena, typed.items)) orelse {
            try self.err("check.duplicate-record-field", "duplicate record field", syntax.value.span, "duplicate record field");
            return .poison;
        };
        self.specialized_schema = try schema.toOwnedSlice(self.arena);
        return ty;
    }

    fn resolveStreamItem(self: *Checker, t: *const ast.TypeExpr) error{OutOfMemory}!?Type {
        if (t.module != null or t.optional or !std.mem.eql(u8, t.name, "Stream") or t.args.len != 1) {
            try self.unsupported(t.span, "this stream return type");
            return null;
        }
        const item = try self.resolveType(t.args[0]);
        return if (item == .poison) null else item;
    }

    fn namesTemplateParameter(self: *Checker, t: *const ast.TypeExpr) bool {
        if (t.module != null or t.args.len != 0) return false;
        for (self.type_parameters) |parameter| if (std.mem.eql(u8, parameter, t.name)) return true;
        return false;
    }

    fn checkParameterDefault(self: *Checker, t: *const ast.TypeExpr, value: *const ast.Expr) error{OutOfMemory}!bool {
        if (t.optional and value.kind == .null) {
            _ = try self.checkExpr(value);
            return true;
        }
        const found: ?[]const u8 = switch (value.kind) {
            .int, .float, .uint, .duration, .regex, .string, .path, .boolean, .null => try self.typeName(try self.checkExpr(value)),
            .list => |items| if (items.len == 0) @as([]const u8, "List[<unknown>]") else null,
            else => null,
        };
        if (found) |name| {
            const label = try self.diags.fmt("expected type parameter {s}{s}, found {s}", .{ t.name, if (t.optional) "?" else "", name });
            try self.err("check.type-mismatch", "type mismatch", value.span, label);
        } else try self.unsupported(value.span, "this generic record field default");
        return false;
    }

    fn checkTemplateDefault(self: *Checker, t: *const ast.TypeExpr, ty: Type, value: *const ast.Expr) error{OutOfMemory}!bool {
        if (ty == .poison) return false;
        if (self.namesTemplateParameter(t)) return self.checkParameterDefault(t, value);
        if (self.fieldDefault(ty, value) == .empty_collection) return true;
        if (t.optional and std.mem.eql(u8, t.name, "Map") and t.args.len == 1 and value.kind == .record and value.kind.record.len == 0) {
            const map = self.facts.table.desc(self.facts.table.view().present(ty)).map;
            const item = if (self.namesTemplateParameter(t.args[0])) try self.diags.fmt("type parameter {s}", .{t.args[0].name}) else try self.typeName(map.value);
            const label = try self.diags.fmt("expected Map[{s}]?, found Record", .{item});
            try self.err("check.type-mismatch", "type mismatch", value.span, label);
            return false;
        }
        if (value.kind == .list and self.isList(ty)) {
            const items = value.kind.list;
            if (t.args.len == 1 and std.mem.eql(u8, t.name, "List") and self.namesTemplateParameter(t.args[0])) {
                for (items) |item| if (!try self.checkParameterDefault(t.args[0], item)) return false;
            }
        }
        switch (value.kind) {
            .int, .float, .uint, .duration, .regex, .string, .path, .boolean, .null => {
                const actual = try self.checkExpr(value);
                if (actual == .poison) return false;
                if (ty != .uint or actual != .int) {
                    try self.mismatch(value.span, ty, actual);
                    return self.facts.table.assignable(actual, ty);
                }
            },
            else => {},
        }
        try self.unsupported(value.span, "this generic record field default");
        return false;
    }

    fn fieldDefault(self: *Checker, ty: Type, value: *const ast.Expr) ArgSource {
        const present = self.facts.table.view().present(ty);
        if (value.kind == .list and value.kind.list.len == 0 and self.isList(present)) return .{ .empty_collection = present };
        if (value.kind == .record and value.kind.record.len == 0 and self.facts.table.desc(ty) == .map) return .{ .empty_collection = ty };
        return .{ .default = value };
    }

    fn resolveTypeInner(self: *Checker, t: *const ast.TypeExpr) error{OutOfMemory}!Type {
        const base = try self.resolveBaseType(t);
        if (!t.optional or base == .poison) return base;
        if (base == .unit) {
            try self.unsupported(t.span, "an optional `Unit`");
            return .poison;
        }
        return self.facts.table.optional(self.arena, base);
    }

    fn testContext(self: *Checker) error{OutOfMemory}!Type {
        return (try self.facts.table.record(self.arena, &.{ .{ .name = "file", .ty = .path }, .{ .name = "name", .ty = .str }, .{ .name = "temp_root", .ty = .path }, .{ .name = "core_dir", .ty = .path }, .{ .name = "xsh_bin", .ty = .path } })).?;
    }

    fn resolveBaseType(self: *Checker, t: *const ast.TypeExpr) error{OutOfMemory}!Type {
        if (t.callable_type) |signature| {
            const params = try self.arena.alloc(types.Field, signature.params.len);
            for (signature.params, params, 0..) |param, *field, index| {
                const invalid = if (param.rest)
                    try self.diags.fmt("a callable type cannot have a rest parameter (`...{s}`)", .{param.name})
                else if (param.ty == null)
                    try self.diags.fmt("parameter `{s}` of a callable type needs a type", .{param.name})
                else if (param.default != null)
                    try self.diags.fmt("parameter `{s}` of a callable type cannot have a default", .{param.name})
                else for (signature.params[0..index]) |previous| {
                    if (std.mem.eql(u8, previous.name, param.name)) break try self.diags.fmt("a callable type names parameter `{s}` twice", .{param.name});
                } else null;
                if (invalid) |message| {
                    try self.err("check.callable-type", message, t.span, message);
                    return .poison;
                }
                const param_type = try self.resolveType(param.ty.?);
                if (self.facts.table.isOpen(param_type)) return self.unsupportedType(t, "an open callable parameter");
                field.* = .{ .name = param.name, .ty = param_type };
            }
            const ret = try self.resolveType(signature.ret);
            if (self.facts.table.isOpen(ret)) return self.unsupportedType(t, "an open callable result");
            var effects: ?u8 = if (signature.kind == .pure) 0 else if (signature.effects != null) 0 else null;
            if (signature.effects) |items| for (items) |item| {
                effects.? |= @as(u8, 1) << @intFromEnum(item);
            };
            return self.facts.table.closedCallable(self.arena, .{ .params = params, .ret = ret, .effects = effects, .pure = signature.kind == .pure });
        }
        if (t.module == null) for (self.type_parameters, self.type_arguments) |parameter, argument| {
            if (std.mem.eql(u8, parameter, t.name)) {
                if (t.args.len != 0) {
                    const message = try self.diags.fmt("`{s}` is not a user record schema or alias", .{t.name});
                    try self.err("check.type-application", message, self.generic_declaration_span orelse t.span, message);
                    return .poison;
                }
                return argument;
            }
        };
        if (t.module) |alias| {
            const binding = if (self.module == self.scope_module) self.lookup(alias) else blk: {
                for (self.module_top[self.module]) |member| if (std.mem.eql(u8, member.name, alias)) break :blk member;
                break :blk null;
            };
            const module = if (binding != null and binding.?.ref == .module) binding.?.ref.module else {
                try self.err("check.unknown-type", "unknown type namespace", t.span, "unknown type namespace");
                return .poison;
            };
            const index = self.module_types[module].get(t.name) orelse {
                try self.err("check.unknown-type", "unknown exported type", t.span, "unknown exported type");
                return .poison;
            };
            if (!self.type_decls.items[index].exported) {
                try self.err("check.unknown-type", "unknown exported type", t.span, "unknown exported type");
                return .poison;
            }
            if (self.type_decls.items[index].stmt.kind.type_decl.parameters.len != 0) {
                if (!try self.checkTypeArity(index, t)) return .poison;
                const arguments = try self.arena.alloc(Type, t.args.len);
                for (t.args, arguments) |arg, *out| out.* = try self.resolveType(arg);
                for (arguments) |argument| if (argument == .poison) return .poison;
                return self.specializeDecl(index, arguments, t.span);
            }
            if (t.args.len != 0) {
                const syntax = self.type_decls.items[index].stmt.kind.type_decl.value;
                if (syntax.variants != null or syntax.error_variants.len != 0 or syntax.module_contract != null) return self.unsupportedType(t, "a generic type");
                _ = try self.checkTypeArity(index, t);
                return .poison;
            }
            if (self.type_decls.items[index].stmt.kind.type_decl.value.module_contract != null) return self.unsupportedType(t, "a module type in this position");
            return self.resolveDecl(index, t.span);
        }
        if (self.module_types[self.module].get(t.name)) |index| {
            if (self.type_decls.items[index].stmt.kind.type_decl.parameters.len != 0) {
                if (!try self.checkTypeArity(index, t)) return .poison;
                const arguments = try self.arena.alloc(Type, t.args.len);
                for (t.args, arguments) |arg, *out| out.* = try self.resolveType(arg);
                for (arguments) |argument| if (argument == .poison) return .poison;
                return self.specializeDecl(index, arguments, t.span);
            }
            if (t.args.len != 0) {
                const syntax = self.type_decls.items[index].stmt.kind.type_decl.value;
                if (syntax.variants != null or syntax.error_variants.len != 0 or syntax.module_contract != null) return self.unsupportedType(t, "a generic type");
                _ = try self.checkTypeArity(index, t);
                return .poison;
            }
            if (self.type_decls.items[index].stmt.kind.type_decl.value.module_contract != null) return self.unsupportedType(t, "a module type in this position");
            return self.resolveDecl(index, t.span);
        }
        if (std.mem.eql(u8, t.name, "TestContext") and t.args.len == 0) return self.testContext();
        if (std.mem.eql(u8, t.name, "AssertionError") and t.args.len == 0) return self.facts.table.assertionError(self.arena);
        if (std.mem.eql(u8, t.name, "Error") and t.args.len == 0) return self.facts.table.errorValue(self.arena);
        if (std.mem.eql(u8, t.name, "Union") and t.args.len != 0) return self.resolveUnion(t);
        const simple = [_]struct { []const u8, Type }{ .{ "Int", .int }, .{ "UInt", .uint }, .{ "Duration", .duration }, .{ "Regex", .regex }, .{ "Bool", .bool }, .{ "Str", .str }, .{ "Unit", .unit }, .{ "Null", .null }, .{ "Any", .any }, .{ "Pure", .pure_handle }, .{ "Record", .erased_record }, .{ "Bytes", .bytes }, .{ "Path", .path }, .{ "RelPath", .rel_path }, .{ "SqliteDb", .sqlite_db }, .{ "Command", .command }, .{ "Status", .process_status }, .{ "Float", .float } };
        if (t.args.len == 0) {
            for (simple) |entry| if (std.mem.eql(u8, t.name, entry[0])) return entry[1];
        }
        if (isBroadResult(t)) {
            const item = try self.resolveType(t.args[0]);
            if (item == .poison) return .poison;
            if (self.facts.table.desc(self.facts.table.view().present(item)) == .callable) return self.unsupportedType(t, "a Result containing a callable");
            return self.facts.table.result(self.arena, item);
        }
        if (std.mem.eql(u8, t.name, "NonEmpty") and t.args.len == 1) {
            const item = try self.resolveType(t.args[0]);
            if (item == .poison) return .poison;
            if (item == .unit) return self.unsupportedType(t, "a NonEmpty list of Unit");
            return self.facts.table.nonempty(self.arena, item);
        }
        if (self.resolving_stream_signature and std.mem.eql(u8, t.name, "Stream") and t.args.len == 1) {
            const item = try self.resolveType(t.args[0]);
            if (item == .poison) return .poison;
            if (item == .unit) return self.unsupportedType(t, "this type");
            if (self.signature_stream_span == null) self.signature_stream_span = t.span;
            return self.facts.table.stream(self.arena, item);
        }
        if (std.mem.eql(u8, t.name, "Result") and t.args.len == 2) {
            const item = try self.resolveType(t.args[0]);
            const failure = try self.resolveType(t.args[1]);
            if (item == .poison or failure == .poison) return .poison;
            if (self.facts.table.desc(self.facts.table.view().present(item)) == .callable) return self.unsupportedType(t, "a Result containing a callable");
            if (failure != .str and self.facts.table.desc(failure) != .error_family) return self.unsupportedType(t.args[1], "this Result error type");
            return self.facts.table.typedResult(self.arena, item, failure);
        }
        if (std.mem.eql(u8, t.name, "Map") and (t.args.len == 1 or t.args.len == 2)) {
            const key: Type = if (t.args.len == 2) try self.resolveType(t.args[0]) else .str;
            const value = try self.resolveType(t.args[t.args.len - 1]);
            if (key == .poison or value == .poison) return .poison;
            if (!mapKeyType(key)) {
                const message = "Map keys require Str, Int, UInt, Bool, Bytes, Path, or Duration";
                try self.err("check.map-key-type", message, t.span, message);
                return .poison;
            }
            if (value == .unit) return self.unsupportedType(t, "this map type");
            return self.facts.table.map(self.arena, key, value);
        }
        if (std.mem.eql(u8, t.name, "Set") and t.args.len == 1) {
            const item = try self.resolveType(t.args[0]);
            if (item == .poison) return .poison;
            if (item.isSetItem()) return self.facts.table.set(self.arena, item);
            try self.rejectSetElement(item, t.span);
            return .poison;
        }
        if (std.mem.eql(u8, t.name, "List") and t.args.len == 1) {
            const item = try self.resolveType(t.args[0]);
            if (item == .poison) return .poison;
            if (try self.listOf(item)) |list| return list;
        }
        if (t.args.len != 0) {
            if (std.mem.eql(u8, t.name, "List") or std.mem.eql(u8, t.name, "Map") or std.mem.eql(u8, t.name, "Result") or std.mem.eql(u8, t.name, "Union") or std.mem.eql(u8, t.name, "Stream") or std.mem.eql(u8, t.name, "Module") or std.mem.eql(u8, t.name, "Set") or std.mem.eql(u8, t.name, "Optional") or std.mem.eql(u8, t.name, "NonEmpty")) return self.unsupportedType(t, "this type");
            const message = try self.diags.fmt("`{s}` is not a user record schema or alias", .{t.name});
            try self.err("check.type-application", message, self.generic_declaration_span orelse t.span, message);
        } else if (isXshTypeName(t.name)) {
            try self.unsupported(t.span, "this type");
        } else {
            if (self.generic_declaration_span) |span| {
                const message = try self.diags.fmt("unknown type `{s}`", .{t.name});
                try self.err("check.unknown-type", message, span, message);
            } else try self.err("check.unknown-type", "unknown type", t.span, "unknown type");
        }
        return .poison;
    }

    fn checkTypeArity(self: *Checker, index: u32, t: *const ast.TypeExpr) error{OutOfMemory}!bool {
        const decl = self.type_decls.items[index].stmt.kind.type_decl;
        if (decl.parameters.len == t.args.len) return true;
        const message = if (t.args.len == 0 and self.generic_declaration_span == null)
            try self.diags.fmt("type `{s}` requires {d} type arguments", .{ decl.name, decl.parameters.len })
        else
            try self.diags.fmt("type `{s}` requires {d} type arguments, found {d}", .{ decl.name, decl.parameters.len, t.args.len });
        try self.err("check.type-arity", message, self.generic_declaration_span orelse t.span, message);
        return false;
    }

    // Functions --------------------------------------------------------------

    fn checkFunc(self: *Checker, func: *const ast.Func) error{OutOfMemory}!void {
        const diagnostic_start = self.diags.items.items.len;
        if (func.kind == .proc) {
            for (func.params) |param| if (param.ty == null and param.default == null and func.exported and self.module == 0) {
                return self.unsupported(param.span, "an exported inferred proc parameter");
            };
        }
        const index = self.facts.func_index.get(func) orelse return;
        const info = &self.facts.funcs[index];
        if (info.body_checked) return;
        info.body_checked = true;
        const saved_ctx = self.ctx;
        const saved_scopes = self.scopes;
        const saved_narrowings = self.narrowings;
        const saved_narrowing_marks = self.narrowing_marks;
        const saved_list_expected = self.list_expected;
        const saved_constructor_annotation = self.constructor_annotation;
        const saved_expression_depth = self.expression_depth;
        const saved_literal_inference = self.literal_inference;
        const saved_variant_expected = self.variant_expected;
        const saved_hoisting = self.hoisting;
        defer {
            self.ctx = saved_ctx;
            self.scopes = saved_scopes;
            self.narrowings = saved_narrowings;
            self.narrowing_marks = saved_narrowing_marks;
            self.list_expected = saved_list_expected;
            self.constructor_annotation = saved_constructor_annotation;
            self.expression_depth = saved_expression_depth;
            self.literal_inference = saved_literal_inference;
            self.variant_expected = saved_variant_expected;
            self.hoisting = saved_hoisting;
        }
        self.list_expected = null;
        self.constructor_annotation = null;
        self.expression_depth = 0;
        self.literal_inference = null;
        self.variant_expected = null;
        self.hoisting = &.{};
        const inference_start = self.inference_stack.items.len;
        if (info.signature == .pending) {
            info.signature = .active;
            info.inference_root = inference_start;
            try self.inference_stack.append(self.arena, index);
        }
        var stream_scope: CollectScope = .{ .expected = info.stream_item, .kind = .stream };
        self.ctx = .{ .kind = if (func.kind == .pure) .pure else .proc, .func = index, .ret = info.ret, .in_test = func.kind == .@"test", .inferred_ret = func.ret == null and func.kind != .@"test" and info.ret == .unit, .inferred_pure = func.ret == null and func.kind == .pure, .collect = if (func.kind == .stream) &stream_scope else null };
        if (func.kind == .proc and func.ret == null and info.signature == .active) {
            self.ctx.inferred_proc = true;
            self.ctx.inferred_ret = true;
        }
        // A body sees the globals declared before it, then its parameters.
        self.scopes = .empty;
        self.narrowings = .empty;
        self.narrowing_marks = .empty;
        try self.pushScope();
        try self.scopes.items[0].appendSlice(self.arena, saved_scopes.items[0].items);
        for (self.scopes.items[0].items) |*binding| {
            binding.proofs = &.{};
            binding.false_proofs = &.{};
        }
        try self.pushScope();
        var unresolved_default = false;
        for (info.params) |ty| _ = try self.newLocal(ty);
        const failed_constructor_defaults = try self.arena.alloc(bool, func.params.len);
        @memset(failed_constructor_defaults, false);
        for (func.params, info.params, 0..) |param, *slot, param_index| {
            const ty = slot.*;
            if (param.rest and (!self.isList(ty) or param.default != null)) try self.unsupported(param.span, "this rest parameter");
            if (param.default) |default| {
                info.active_default = default;
                self.ctx.origin_default = default.id;
                defer {
                    info.active_default = null;
                    self.ctx.origin_default = null;
                }
                if (param.ty == null and (func.kind == .pure or func.kind == .proc or func.kind == .stream or func.cli)) {
                    self.ctx.in_default = true;
                    self.ctx.recursive_default_dependency = false;
                    defer {
                        self.ctx.in_default = false;
                        self.ctx.recursive_default_dependency = false;
                    }
                    const before = self.diags.items.items.len;
                    const bare = unparen(default);
                    const empty_map = bare.kind == .method and bare.kind.method.receiver.kind == .name and
                        std.mem.eql(u8, bare.kind.method.receiver.kind.name, "map") and std.mem.eql(u8, bare.kind.method.name, "empty") and
                        bare.kind.method.args.len == 0 and bare.kind.method.named.len == 0 and self.lookup("map") == null and
                        !self.module_types[self.module].contains("map");
                    const empty = (bare.kind == .list and bare.kind.list.len == 0) or (bare.kind == .record and bare.kind.record.len == 0) or empty_map;
                    const locals_before = info.locals.items.len;
                    const actual = if (empty) .poison else try self.checkExpr(default);
                    if (info.locals.items.len != locals_before and func.kind != .stream) {
                        if (func.exported or func.cli) try self.unsupported(default.span, "local bindings in this parameter default") else try self.facts.default_locals.put(self.arena, default.id, {});
                    }
                    var effect_error = false;
                    var unresolved: std.ArrayList(diag.Diagnostic) = .empty;
                    for (self.diags.items.items[before..]) |diagnostic| {
                        if (std.mem.eql(u8, diagnostic.code, "check.constructor-inference")) failed_constructor_defaults[param_index] = true;
                        if (std.mem.eql(u8, diagnostic.code, "check.pure-effect")) effect_error = true;
                        if (std.mem.eql(u8, diagnostic.code, "check.unresolved-name") and diagnostic.span.start >= default.span.start and diagnostic.span.end <= default.span.end) try unresolved.append(self.arena, diagnostic);
                    }
                    const resolved = try self.solver.substitute(actual, &.{}, &.{});
                    if (self.forward_missing != null and self.forward_missing.?.* and resolved == .poison) {
                        slot.* = .poison;
                        continue;
                    }
                    var seen: std.AutoHashMapUnmanaged(Type, void) = .empty;
                    const implicit_unit = resolved == .unit and bare.kind == .@"try" and
                        self.facts.implicit_unit_results.contains(unparen(bare.kind.@"try").id);
                    if (!effect_error and self.ctx.recursive_default_dependency and self.recoveringDefaultCycle(info.*)) {
                        // The declaration already lacks a checked default contract.
                        // Later return evidence can settle diagnostics only.
                        try self.origins.?.inferred_defaults.put(self.arena, default.id, .{ .parameter = ty, .actual = actual });
                        continue;
                    }
                    if (!effect_error and self.ctx.recursive_default_dependency and self.facts.table.isOpen(resolved)) {
                        slot.* = resolved;
                        try info.pending_recursive_defaults.append(self.arena, .{ .parameter = param_index, .span = param.span.join(default.span) });
                        continue;
                    }
                    if (effect_error or (!implicit_unit and !try self.concreteDefaultType(resolved, &seen))) {
                        slot.* = .poison;
                        if (func.ret == null) {
                            try self.unsupported(param.span.join(default.span), "an ambiguous inferred default with an inferred return");
                        } else {
                            try self.inferDefaultTypeError(param.span.join(default.span));
                            for (unresolved.items) |diagnostic| try self.diags.add(diagnostic);
                            if (!effect_error and (empty or resolved == .null)) unresolved_default = true;
                        }
                    } else {
                        slot.* = resolved;
                        if (func.cli) try self.noteCliDefault(default);
                    }
                    continue;
                }
                if (func.cli and self.invalidCliPathDefault(default, ty)) {
                    const message = try self.diags.fmt("CLI default for `{s}` cannot be represented as {s}", .{ param.name, try self.typeName(ty) });
                    try self.err("check.cli-entry", message, func.span, message);
                    continue;
                }
                self.ctx.in_default = true;
                defer self.ctx.in_default = false;
                const locals_before = info.locals.items.len;
                try self.checkUintArgAs(default, ty);
                if (!func.cli) try self.prepareUnsignedDefault(default, ty);
                if (info.locals.items.len != locals_before and func.kind != .stream) {
                    if (func.exported or func.cli) try self.unsupported(default.span, "local bindings in this parameter default") else try self.facts.default_locals.put(self.arena, default.id, {});
                }
                if (func.cli) try self.noteCliDefault(default);
            }
        }
        for (func.params, info.params, failed_constructor_defaults, 0..) |param, ty, failed_constructor, position| {
            info.locals.items[position] = ty;
            try self.checkBindingName(param.name, param.span);
            try self.scopes.items[self.scopes.items.len - 1].append(self.arena, .{ .name = param.name, .ref = .{ .local = @intCast(position) }, .ty = ty, .mutable = false });
            if (failed_constructor) self.scopes.items[self.scopes.items.len - 1].items[self.scopes.items[self.scopes.items.len - 1].items.len - 1].failed_constructor_default = true;
        }
        try self.checkBody(func.body, info.ret);
        if (self.ctx.inferred_pure) {
            try self.validateInferredPureReturns(func);
            const inferred = self.solver.resolve(self.ctx.inferred_type orelse .unit);
            if (inferred != .poison and self.facts.table.desc(inferred) != .result) {
                const message = "propagation requires a Result return determined by the body; declare a return annotation";
                for (self.ctx.inferred_pure_propagations.items) |span| try self.err("check.try-context", message, span, message);
            }
        }
        if (self.ctx.authored_error) |authored| {
            const success = self.solver.resolve(authored.success);
            if (self.facts.table.desc(success) == .variable) {
                const anchored = for (info.params) |parameter| {
                    if (self.solver.occurs(success, parameter)) break true;
                } else false;
                if (!anchored and self.facts.table.desc(authored.payload) == .failure) {
                    try self.unifyTypes(success, .unit, authored.span);
                } else if (!anchored) {
                    const label = try self.diags.fmt("expected Error, found {s}", .{try self.typeName(authored.payload)});
                    const secondary = try self.arena.dupe(diag.Secondary, &.{.{ .span = authored.span, .label = "type inference started here" }});
                    try self.diags.add(.{ .code = "check.type-mismatch", .message = "inferred types disagree", .span = func.body.span, .label = label, .secondary = secondary });
                    self.ctx.inferred_type = .poison;
                }
            }
        }
        if (func.kind == .stream and func.ret == null) {
            if (stream_scope.item) |item| {
                info.stream_item = try self.solver.substitute(item, &.{}, &.{});
            } else {
                try self.unsupported(func.body.span, "a stream without an item type");
            }
        }
        if (unresolved_default) {
            const message = "callable generalization failed: Build(RecoveryType)";
            try self.err("check.local-inference", message, func.body.span, message);
        }
        info.inferred_failure = self.ctx.inferred_failure;
        if (info.signature != .active) try self.checkEmptyListInitializers(info, &.{});
        if (info.signature == .active) {
            if (func.ret == null and func.kind != .stream) {
                const inferred: Type = self.ctx.inferred_type orelse if (self.ctx.inferred_poison) .poison else .unit;
                info.ret = inferred;
                const descriptor = self.facts.table.desc(inferred);
                if (func.kind == .pure and descriptor == .list and descriptor.list == .any) {
                    const message = try self.diags.fmt("pure `{s}` needs a return annotation: its return shape is underdetermined", .{func.name});
                    try self.err("check.infer-return", message, func.span, message);
                }
                if (self.ctx.inferred_proc and inferred != .poison) {
                    const result = self.facts.table.desc(inferred);
                    if (self.ctx.inferred_failure == .string) {
                        switch (result) {
                            .result => try self.unsupported(func.body.span, "inferred mixed Result failure types"),
                            .typed_result => if (result.typed_result.failure != .str) {
                                try self.unsupported(func.body.span, "inferred mixed Result failure types");
                            },
                            else => info.ret = try self.facts.table.typedResult(self.arena, inferred, .str),
                        }
                    } else if (result != .result and result != .typed_result) {
                        info.ret = if (self.ctx.inferred_failure == .ordinary)
                            try self.facts.table.result(self.arena, inferred)
                        else if (self.ctx.callback_failure) |failure|
                            try self.facts.table.typedResult(self.arena, inferred, failure)
                        else
                            try self.facts.table.result(self.arena, inferred);
                    }
                }
                if (self.recoveringDefaultCycle(info.*)) {
                    if (info.recursive_return == null) info.recursive_return = try self.solver.fresh(func.body.span);
                    if (info.ret != .poison) try self.unifyTypes(info.recursive_return.?, info.ret, func.body.span);
                    info.ret = info.recursive_return.?;
                } else {
                    if (info.recursive_return) |ret| try self.unifyTypes(ret, info.ret, func.body.span);
                    info.recursive_return = info.ret;
                }
            }
            if (info.inference_root == inference_start) {
                const component = self.inference_stack.items[inference_start..];
                if (self.recoveringDefaultCycle(info.*)) {
                    try self.rejectUnsettledDefaultCycle(component);
                } else try self.finishInference(component);
                self.inference_stack.shrinkRetainingCapacity(inference_start);
            }
        }
        if (info.stream_signature) |span| {
            if (self.diags.items.items.len == diagnostic_start and !self.supportsStreamSignature(info.*)) {
                try self.unsupported(span, "a stream in a callable signature");
            }
        }
        info.has_checked_unit_completion = func.kind == .proc and func.ret == null and info.ret == .unit and
            self.diags.items.items.len == diagnostic_start;
    }

    fn supportsStreamSignature(self: *Checker, info: FuncInfo) bool {
        const decl = info.decl;
        if (decl.exported or decl.cli or (decl.kind != .proc and decl.kind != .stream)) return false;
        if (self.typeContainsStream(info.ret, 0)) return false;
        if (info.stream_item) |item| if (self.typeContainsStream(item, 0)) return false;
        const view = self.facts.table.view();
        for (info.params, decl.params) |ty, param| {
            const descriptor = view.desc(ty);
            if (descriptor == .stream) {
                if (param.rest or param.default != null or !view.isStreamItem(descriptor.stream) or self.typeContainsStream(descriptor.stream, 0)) return false;
            } else if (self.typeContainsStream(ty, 0)) return false;
        }
        return true;
    }

    fn prepareUnsignedDefault(self: *Checker, default: *const ast.Expr, want: Type) error{OutOfMemory}!void {
        const view = self.facts.table.view();
        const actual = self.facts.types[default.id];
        if (!(actual == .int and view.present(want) == .uint) and !view.recordUintConvertible(actual, want)) return;
        const steps = self.const_steps;
        defer self.const_steps = steps;
        self.const_steps = 0;
        const result = try self.constExpr(default, 0);
        if (result == .value) try self.facts.prepared_uint_defaults.put(self.arena, default.id, result.value);
    }

    fn noteCliDefault(self: *Checker, default: *const ast.Expr) error{OutOfMemory}!void {
        const steps = self.const_steps;
        defer self.const_steps = steps;
        self.const_steps = 0;
        const result = try self.constExpr(default, 0);
        if (result == .value) {
            try self.facts.cli_constants.put(self.arena, default.id, result.value);
            if (result.value == .uint_list or result.value == .list) try self.facts.cli_constant_lists.put(self.arena, default.id, {});
        }
        if (default.kind == .list) {
            var all_constant = true;
            for (default.kind.list) |element| {
                const item = try self.constExpr(element, 0);
                if (item == .value) try self.facts.cli_constants.put(self.arena, element.id, item.value) else all_constant = false;
            }
            if (all_constant) try self.facts.cli_constant_lists.put(self.arena, default.id, {});
        }
    }

    fn concreteDefaultType(self: *Checker, ty: Type, seen: *std.AutoHashMapUnmanaged(Type, void)) error{OutOfMemory}!bool {
        if (ty == .null or ty == .unit or ty == .any or ty == .poison or self.facts.table.isOpen(ty)) return false;
        const entry = try seen.getOrPut(self.arena, ty);
        if (entry.found_existing) return true;
        return switch (self.facts.table.desc(ty)) {
            .list, .result, .optional => |child| try self.concreteDefaultType(child, seen),
            .map => |map| try self.concreteDefaultType(map.key, seen) and try self.concreteDefaultType(map.value, seen),
            .record => |fields| for (fields) |field| {
                if (!try self.concreteDefaultType(field.ty, seen)) break false;
            } else true,
            .@"union" => |members| for (members) |member| {
                if (!try self.concreteDefaultType(member, seen)) break false;
            } else true,
            else => true,
        };
    }

    fn inferDefaultTypeError(self: *Checker, span: Span) error{OutOfMemory}!void {
        const message = "default does not establish a concrete parameter type; declare an annotation (including in cyclic declaration dependencies)";
        try self.err("check.infer-param", message, span, message);
    }

    fn finishInference(self: *Checker, component: []const u32) error{OutOfMemory}!void {
        for (component) |index| {
            const info = &self.facts.funcs[index];
            for (info.pending_recursive_defaults.items) |pending| {
                const ty = try self.solver.substitute(info.params[pending.parameter], &.{}, &.{});
                var seen: std.AutoHashMapUnmanaged(Type, void) = .empty;
                if (!try self.concreteDefaultType(ty, &seen)) {
                    try self.inferDefaultTypeError(pending.span);
                }
            }
        }
        const shared_requirements: ?ComponentRequirements = shared: {
            if (component.len < 2) break :shared null;
            var projections: std.ArrayList(ProjectionRequirement) = .empty;
            var displays: std.ArrayList(OperatorRequirement) = .empty;
            var has_presence = false;
            var effect_bound: ?EffectSet = null;
            for (component) |index| {
                const member = &self.facts.funcs[index];
                if (member.declared) |declared| {
                    if (effect_bound) |*bound| bound.setIntersection(declared) else effect_bound = declared;
                }
                for (member.projection_requirements.items) |requirement| {
                    switch (requirement.selection) {
                        .callback => {},
                        .present_payload => has_presence = true,
                        else => break :shared null,
                    }
                    try projections.append(self.arena, requirement);
                }
            }
            if (projections.items.len == 0) break :shared null;
            if (has_presence) for (component) |index| {
                for (self.facts.funcs[index].operator_requirements.items) |template| {
                    if (template == .display) {
                        try displays.append(self.arena, template);
                    } else {
                        const requirement = try self.substituteOperatorRequirement(template, &.{}, &.{});
                        if (requirement.status(self.facts.table) == .open) break :shared null;
                    }
                }
            };
            break :shared .{
                .projections = projections.items,
                .displays = if (has_presence) displays.items else null,
                .effect_bound = effect_bound,
            };
        };
        for (component) |index| {
            const info = &self.facts.funcs[index];
            if (component.len > 1) {
                info.component_requirements = shared_requirements;
                if (info.projection_requirements.items.len != 0 and shared_requirements == null) {
                    try self.unsupported(info.decl.body.span, "a projection requirement shared by mutually recursive functions");
                }
                for (info.operator_requirements.items) |template| {
                    const requirement = try self.substituteOperatorRequirement(template, &.{}, &.{});
                    switch (requirement.status(self.facts.table)) {
                        .open => {
                            if (template != .display or shared_requirements == null or shared_requirements.?.displays == null) {
                                try self.unsupported(info.decl.body.span, "an open operation shared by mutually recursive functions");
                            }
                        },
                        .concrete => if (requirement == .binary or requirement == .display) {
                            _ = try self.checkOperatorRequirement(requirement, info.decl.body.span);
                        },
                        .poisoned => {},
                    }
                }
            }
            try self.generalize(info);
            info.signature = .inferred;
        }
        for (component) |index| {
            for (self.facts.funcs[index].recursive_peers.items) |expression| {
                const callee = self.facts.calls[expression.id];
                const scheme = self.facts.funcs[callee].scheme orelse continue;
                self.producer_contracts_required = true;
                try self.facts.generic_calls.put(self.arena, expression.id, .{
                    .callee = callee,
                    .owner = index,
                    .arguments = scheme.variables,
                    .span = expression.span,
                });
            }
        }
    }

    fn constrainIndexedPathIterations(self: *Checker, info: *FuncInfo) error{OutOfMemory}!void {
        for (info.callOperators()) |operator| {
            if (operator != .path_operand) continue;
            const operand = self.solver.resolve(operator.path_operand.value);
            if (self.facts.table.desc(operand) != .variable) continue;
            for (info.callProjections()) |iteration| {
                if (iteration.selection != .loop_item or self.solver.resolve(iteration.types.field_type) != operand) continue;
                const receiver = self.solver.resolve(iteration.types.receiver);
                if (self.facts.table.desc(receiver) != .variable) continue;
                var indexes: std.ArrayList(struct { receiver: Type, item: Type, span: Span }) = .empty;
                for (info.callProjections()) |index| {
                    if (index.selection != .list_index) continue;
                    const source = self.solver.resolve(index.types.receiver);
                    if (self.facts.table.desc(source) != .variable) continue;
                    const linked = source == receiver or for (info.callProjections()) |slice| {
                        if ((slice.selection == .slice or slice.selection == .text_slice) and self.solver.resolve(slice.types.receiver) == source and self.solver.resolve(slice.types.field_type) == receiver) break true;
                    } else false;
                    if (!linked) continue;
                    const item = try self.solver.substitute(index.types.field_type, &.{}, &.{});
                    if (item != .str and item != .bytes) continue;
                    try indexes.append(self.arena, .{ .receiver = source, .item = item, .span = index.span });
                }
                for (indexes.items) |index| {
                    const list = try self.facts.table.list(self.arena, index.item);
                    try self.unifyTypes(index.receiver, list, index.span);
                }
            }
        }
    }

    fn generalize(self: *Checker, info: *FuncInfo) error{OutOfMemory}!void {
        try self.constrainIndexedPathIterations(info);
        for (info.operator_requirements.items) |requirement| {
            if (requirement != .receiver_method or requirement.receiver_method.method != .lines) continue;
            const lines = requirement.receiver_method;
            const receiver = self.solver.resolve(lines.receiver);
            if (self.facts.table.desc(receiver) != .variable) continue;
            for (info.operator_requirements.items) |other| {
                if (other != .receiver_method or other.receiver_method.method != .len) continue;
                if (self.solver.resolve(other.receiver_method.receiver) == receiver) {
                    try self.unifyTypes(receiver, .bytes, other.receiver_method.span);
                    break;
                }
            }
            if (self.facts.table.desc(self.solver.resolve(receiver)) == .variable) {
                for (info.callProjections()) |slice_requirement| {
                    if (slice_requirement.selection != .slice and slice_requirement.selection != .text_slice) continue;
                    if (self.solver.resolve(slice_requirement.types.receiver) != receiver) continue;
                    const output = self.solver.resolve(slice_requirement.types.field_type);
                    if (output != .bytes and output != .str) continue;
                    try self.unifyTypes(receiver, output, slice_requirement.span);
                    break;
                }
            }
            if (self.facts.table.desc(self.solver.resolve(receiver)) == .variable) {
                const message = "method receiver has no unique registered operation";
                try self.err("check.ambiguous-overload", message, lines.span, message);
                info.ambiguous_lines = .{ .span = lines.span, .receiver = receiver };
            }
        }
        var projections: std.ArrayList(infer.Solver.Projection) = .empty;
        for (info.callProjections()) |requirement| {
            const field_types = requirement.types;
            if (requirement.selection == .copied_storage and requirement.selection.copied_storage.deferred_ok_item != null) {
                try projections.append(self.arena, .{ .receiver = requirement.selection.copied_storage.writes.items[0], .field_type = field_types.receiver });
            }
            try projections.append(self.arena, field_types);
            const receiver = try self.solver.substitute(field_types.receiver, &.{}, &.{});
            if (requirement.selection == .callback) {
                const use = requirement.selection.callback.use;
                if (use == .proc_tail) {
                    try projections.append(self.arena, .{ .receiver = field_types.field_type, .field_type = use.proc_tail });
                }
                if (self.facts.table.desc(receiver) != .variable) {
                    try self.unsupported(requirement.span, "a callback parameter constrained to a data type");
                }
                for (info.expressions.items) |expression| {
                    if (self.facts.callback_parameter_arguments.contains(expression)) continue;
                    if (self.solver.resolve(self.facts.types[expression]) == receiver) {
                        try self.unsupported(requirement.span, "a callback parameter used as data");
                        break;
                    }
                }
                continue;
            }
            if (requirement.error_anchor) |anchor| {
                const message = "callable application requirement failed: field `kind` is not defined for Error";
                try self.err("check.field-access", message, anchor, message);
                const body = info.decl.body.span;
                try self.err("check.callable-mismatch", message, .{ .start = body.start, .end = body.start + 1 }, message);
                continue;
            }
            if (self.facts.table.desc(receiver) != .variable) {
                _ = try self.resolveProjection(requirement, receiver, field_types.field_type, .{ .declaration = requirement.span });
            }
        }
        try self.checkEmptyListInitializers(info, projections.items);
        const scheme = self.solver.generalize(info.params, info.stream_item orelse info.ret, projections.items) catch |failure| switch (failure) {
            error.OutOfMemory => return error.OutOfMemory,
            error.UnanchoredVariable => {
                try self.unsupported(info.decl.body.span, "an inferred return variable absent from the parameters");
                return;
            },
        };
        if (try self.refuseDepth(info.decl.body.span)) return;
        for (info.operator_requirements.items) |requirement| {
            if (requirement == .display or (requirement == .binary and requirement.binary.kind != .recursive_add)) continue;
            const finalized = try self.substituteOperatorRequirement(requirement, &.{}, &.{});
            if (finalized.status(self.facts.table) != .concrete) continue;
            _ = switch (finalized) {
                .display => unreachable,
                .binary => |binary| try self.checkBinaryRequirement(binary, info.decl.body.span),
                .negation => |negation| switch (negation.source) {
                    .local => |at| try self.checkNegationRequirement(negation.operand, at, .local),
                    .forwarded => try self.checkNegationRequirement(negation.operand, info.decl.body.span, .forwarded),
                },
                .map_key => |key_check| try self.checkMapKeyRequirement(key_check.map, key_check.key, key_check.span),
                .store => |store| try self.checkStoreRequirement(store, store.span),
                .guarded_field => |field| try self.checkGuardedFieldRequirement(field.field_type, field.declared, field.span),
                .fallback => |fallback| try self.checkFallbackRequirement(fallback, .{ .declaration = fallback.span }),
                .path_operand => |value| try self.checkPathOperand(value.value, value.span),
                .receiver_method => |method| try self.checkReceiverMethod(method.receiver, method.method, method.span, method.guarded),
                .byte_at => |byte| try self.checkByteAtRequirement(byte.receiver, byte.index, byte.span),
                .pipeline_key => |key| try self.checkPipelineKey(key.domain, key.item, key.span, .stage),
                .table_rows => |rows| try self.checkTableRows(rows, .stage),
                .sum => |sum| try self.checkSum(sum, .stage),
                .collect_item => |value| value.kind == .delegation or try self.checkCollectItem(value.item, value.span, .stage),
                .extrema_item => |value| try self.checkExtremaItem(value.item, value.stage, .stage, value.inferred_literal_operands),
                .reduce_value => |value| try self.checkReduceValue(value.item, value.mode, value.stage, .stage),
            };
        }
        if (info.decl.kind == .stream) {
            if (info.stream_item != null) info.stream_item = scheme.result;
        } else info.ret = scheme.result;
        if (scheme.variables.len != 0) info.scheme = scheme;
    }

    fn checkEmptyListInitializers(self: *Checker, info: *FuncInfo, projections: []const infer.Solver.Projection) error{OutOfMemory}!void {
        if (info.empty_list_initializers.items.len == 0) return;
        var anchored: std.ArrayList(Type) = .empty;
        for (info.params) |parameter| try self.solver.collect(parameter, &anchored);
        for (projections) |requirement| try self.solver.collect(requirement.field_type, &anchored);
        var deferred: std.ArrayList(Type) = .empty;
        const owner = self.facts.func_index.get(info.decl).?;
        var calls = self.facts.generic_calls.valueIterator();
        while (calls.next()) |call| {
            if (call.owner != owner) continue;
            const declaration = self.facts.funcs[call.callee].decl.span;
            const refused = for (self.diags.items.items) |diagnostic| {
                if (diagnostic.span.start >= declaration.start and diagnostic.span.end <= declaration.end and
                    std.mem.eql(u8, diagnostic.code, "zxsh.unsupported")) break true;
            } else false;
            if (refused) for (call.arguments) |argument| try self.solver.collect(argument, &deferred);
        }
        var remaining: std.ArrayList(Type) = .empty;
        for (info.empty_list_initializers.items) |initializer| {
            remaining.clearRetainingCapacity();
            try self.solver.collect(initializer.item, &remaining);
            for (remaining.items) |variable| {
                if (std.mem.indexOfScalar(Type, anchored.items, variable) != null or
                    std.mem.indexOfScalar(Type, deferred.items, variable) != null) continue;
                if (info.decl.kind == .@"test") {
                    const origin = self.solver.variables.items[self.facts.table.desc(variable).variable].origin;
                    try self.diags.add(.{
                        .code = "check.local-inference",
                        .message = "material type needs an annotation",
                        .span = initializer.span,
                        .label = "no unique concrete type is established for this value",
                        .secondary = try self.arena.dupe(diag.Secondary, &.{.{ .span = origin, .label = "type inference started here" }}),
                    });
                } else try self.diags.add(.{
                    .code = "check.local-inference",
                    .message = "local type needs an annotation",
                    .span = initializer.span,
                    .label = "no unique concrete type or input relationship is established for this initializer",
                });
                info.ret = .poison;
                break;
            }
        }
    }

    fn unifyTypes(self: *Checker, expected: Type, found: Type, span: Span) error{OutOfMemory}!void {
        const result = try self.solver.unify(expected, found, span);
        if (result == .conflict) try self.reportInferenceConflict(result.conflict, span);
    }

    fn reportInferenceConflict(self: *Checker, conflict: infer.Conflict, span: Span) error{OutOfMemory}!void {
        const label = try self.diags.fmt("expected {s}, found {s}", .{ try self.typeName(conflict.expected), try self.typeName(conflict.found) });
        const secondary = try self.arena.dupe(diag.Secondary, &.{
            .{ .span = conflict.origin, .label = "type inference started here" },
            .{ .span = conflict.established, .label = "type established here" },
        });
        try self.diags.add(.{ .code = "check.type-mismatch", .message = "inferred types disagree", .span = span, .label = label, .secondary = secondary });
    }

    fn joinReturnTypes(self: *Checker, prior: Type, ty: Type, span: Span) error{OutOfMemory}!Type {
        if (self.ctx.inferred_conflict) return .poison;
        if (prior == .poison) return ty;
        if (ty == .poison) return prior;
        if (prior == ty) return prior;
        if ((prior == .null and ty == .unit) or (prior == .unit and ty == .null)) {
            try self.unsupported(span, "a Unit value used as data");
            self.ctx.inferred_conflict = true;
            return .poison;
        }
        if (prior == .null and ty != .unit) return self.facts.table.optional(self.arena, ty);
        if (ty == .null and prior != .unit) return self.facts.table.optional(self.arena, prior);
        if (self.facts.table.isOpen(prior) or self.facts.table.isOpen(ty)) {
            try self.unifyTypes(prior, ty, span);
            return self.solver.substitute(prior, &.{}, &.{});
        }
        if (self.facts.table.assignable(ty, prior)) return prior;
        if (self.facts.table.assignable(prior, ty)) return ty;
        if (self.ctx.inferred_proc) {
            const decl = self.facts.funcs[self.ctx.func.?].decl;
            const body = decl.body.span;
            return self.rejectProcCompletion(prior, ty, .{ .start = body.start, .end = body.start + 1 });
        }
        const message = try self.diags.fmt("incompatible inferred return paths `{s}` and `{s}`; declare a return type", .{ try self.typeName(prior), try self.typeName(ty) });
        try self.err("check.infer-return", message, span, message);
        self.ctx.inferred_conflict = true;
        return .poison;
    }

    fn rejectProcCompletion(self: *Checker, prior: Type, other: Type, span: Span) error{OutOfMemory}!Type {
        const declaration = self.facts.funcs[self.ctx.func.?].decl;
        const first = try self.typeName(prior);
        const message = try self.diags.fmt("completions of proc `{s}` produce `{s}` and `{s}`", .{
            declaration.name, first, try self.typeName(other),
        });
        try self.diags.add(.{
            .code = "check.type-mismatch",
            .message = message,
            .span = span,
            .label = message,
            .note = try self.diags.fmt("make every completion produce one type, or declare the return explicitly, for example `-> Result[{s}]`", .{first}),
        });
        self.ctx.inferred_conflict = true;
        return .poison;
    }

    fn joinReturn(self: *Checker, ty: Type, span: Span, explicit_return: bool) error{OutOfMemory}!void {
        if (!self.ctx.return_reachable) return;
        if (self.ctx.inferred_pure) try self.ctx.inferred_returns.append(self.arena, .{ .ty = ty, .span = span, .explicit_return = explicit_return });
        if (ty == .poison) {
            self.ctx.inferred_poison = true;
            return;
        }
        if (self.ctx.inferred_conflict) return;
        const prior = self.ctx.inferred_type orelse {
            self.ctx.inferred_type = ty;
            return;
        };
        const body = self.facts.funcs[self.ctx.func.?].decl.body.span;
        self.ctx.inferred_type = try self.joinCompletions(prior, ty, .{ .start = body.start, .end = body.start + 1 });
    }

    fn validateInferredPureReturns(self: *Checker, func: *const ast.Func) error{OutOfMemory}!void {
        if (self.ctx.inferred_returns.items.len < 2) return;
        const first = self.solver.resolve(self.ctx.inferred_returns.items[0].ty);
        const first_desc = self.facts.table.desc(first);
        if (first_desc != .result and first_desc != .typed_result) return;
        const first_failure = if (first_desc == .result) try self.facts.table.errorValue(self.arena) else self.solver.resolve(first_desc.typed_result.failure);
        for (self.ctx.inferred_returns.items[1..]) |candidate| {
            const actual = self.solver.resolve(candidate.ty);
            const actual_desc = self.facts.table.desc(actual);
            if (actual_desc != .result and actual_desc != .typed_result) continue;
            const actual_failure = if (actual_desc == .result) try self.facts.table.errorValue(self.arena) else self.solver.resolve(actual_desc.typed_result.failure);
            if (first_failure == actual_failure) continue;
            const item = if (first_desc == .result) first_desc.result else self.solver.resolve(first_desc.typed_result.item);
            const first_is_error = self.facts.table.desc(first_failure) == .failure;
            const actual_is_error = self.facts.table.desc(actual_failure) == .failure;
            if (!candidate.explicit_return and self.facts.table.desc(item) == .variable and
                ((first_failure == .str and actual_is_error) or (actual_failure == .str and first_is_error)))
            {
                const expected = if (first_failure == .str) "Str" else "Error";
                const found = if (actual_failure == .str) "Str" else "Error";
                const secondary = try self.arena.dupe(diag.Secondary, &.{.{
                    .span = self.solver.variables.items[self.facts.table.desc(item).variable].origin,
                    .label = "type inference started here",
                }});
                try self.diags.add(.{
                    .code = "check.type-mismatch", .message = "inferred types disagree",
                    .span = func.body.span, .label = try self.diags.fmt("expected {s}, found {s}", .{ expected, found }),
                    .secondary = secondary,
                });
            } else {
                const expected_name = if (first_failure == .str) "Result[<unknown>, Str]" else try self.typeName(first);
                const actual_name = if (actual_failure == .str) "Result[<unknown>, Str]" else try self.typeName(actual);
                const label = try self.diags.fmt("expected {s}, found {s}", .{ expected_name, actual_name });
                try self.err("check.type-mismatch", "type mismatch", if (candidate.explicit_return) candidate.span else func.body.span, label);
            }
            if (candidate.explicit_return) {
                self.ctx.inferred_type = .poison;
            } else if (actual_desc == .result) {
                self.ctx.inferred_type = actual_desc.result;
            } else {
                self.ctx.inferred_type = actual_desc.typed_result.item;
            }
            return;
        }
    }

    fn hasInferredProcCompletion(self: *const Checker, info: FuncInfo) bool {
        const declaration = info.decl;
        if (declaration.kind != .proc or declaration.ret != null or declaration.exported or declaration.cli) return false;
        const stmts = declaration.body.stmts;
        if (stmts.len == 0) return false;
        const tail = stmts[stmts.len - 1];
        if (tail.kind == .@"while") return ast.literalBool(tail.kind.@"while".cond) == true;
        if (tail.kind == .@"if") {
            const branch = tail.kind.@"if";
            const other = branch.otherwise orelse return false;
            return other == .block and literalBlockTail(branch.then) and literalBlockTail(other.block);
        }
        if (tail.kind != .expr) return false;
        return switch (unparen(tail.kind.expr).kind) {
            .pipeline => |pipeline| pipeline.stage == .each or pipeline.stage == .tee,
            .sort_pipeline, .name, .int, .boolean, .null, .record => true,
            .call => |call| direct: {
                if (resultConstructor(tail.kind.expr)) break :direct true;
                const callee = self.module_funcs[info.module].get(call.callee) orelse break :direct false;
                const target = self.facts.funcs[callee].decl;
                if (target.kind == .proc) break :direct true;
                break :direct target.kind == .pure and target.ret == null and literalBlockTail(target.body);
            },
            .method => |method| direct: {
                if (method.receiver.kind != .name or !std.mem.eql(u8, method.receiver.kind.name, "io") or
                    !std.mem.eql(u8, method.name, "write_stderr") or self.bindingInScope("io") != null)
                    break :direct false;
                for (declaration.params) |param| if (std.mem.eql(u8, param.name, "io")) break :direct false;
                for ([_][]const *const ast.Stmt{ self.module_statements, stmts }) |scope| {
                    for (scope) |stmt| {
                        if (stmt.span.start >= tail.span.start) break;
                        const binding = switch (stmt.kind) {
                            .let => |binding| binding,
                            else => continue,
                        };
                        if ((binding.name != null and std.mem.eql(u8, binding.name.?, "io")) or
                            (binding.fields != null and pendingFieldsContain(binding.fields.?, "io", 0)))
                            break :direct false;
                    }
                }
                break :direct true;
            },
            else => false,
        };
    }

    fn joinCompletions(self: *Checker, first: Type, second: Type, span: Span) error{OutOfMemory}!Type {
        const a = self.facts.table.desc(first);
        const b = self.facts.table.desc(second);
        if (self.ctx.inferred_pure and (a == .result or a == .typed_result) and (b == .result or b == .typed_result)) {
            const first_item = if (a == .result) a.result else a.typed_result.item;
            const second_item = if (b == .result) b.result else b.typed_result.item;
            const item = try self.joinReturnTypes(first_item, second_item, span);
            const failure = if (a == .result) try self.facts.table.errorValue(self.arena) else a.typed_result.failure;
            return if (self.facts.table.desc(failure) == .failure)
                self.facts.table.result(self.arena, item)
            else
                self.facts.table.typedResult(self.arena, item, failure);
        }
        if (!self.ctx.inferred_proc or (a != .result and b != .result)) return self.joinReturnTypes(first, second, span);
        const payload = try self.joinReturnTypes(if (a == .result) a.result else first, if (b == .result) b.result else second, span);
        if (payload == .poison) return .poison;
        return self.facts.table.result(self.arena, payload);
    }

    fn sortedInitializer(self: *Checker, body: *const ast.Block, ret: Type) @FieldType(Context, "sorted_initializer") {
        const descriptor = self.facts.table.desc(ret);
        const list = if (descriptor == .result) descriptor.result else ret;
        if (!self.isList(list) or self.facts.table.isOpen(list) or body.stmts.len < 2) return null;
        const tail = body.stmts[body.stmts.len - 1];
        if (tail.kind != .expr) return null;
        const expression = unparen(tail.kind.expr);
        if (expression.kind != .sort_pipeline) return null;
        const source = unparen(expression.kind.sort_pipeline.source);
        if (source.kind != .name) return null;
        var statements = std.mem.reverseIterator(body.stmts[0 .. body.stmts.len - 1]);
        while (statements.next()) |stmt| {
            if (stmt.kind != .let) continue;
            const binding = stmt.kind.let;
            if (!std.mem.eql(u8, binding.name orelse continue, source.kind.name)) continue;
            const initializer = unparen(binding.value);
            if (!binding.mutable or binding.ty != null or initializer.kind != .list or initializer.kind.list.len != 0) return null;
            return .{ .binding = stmt, .list = list };
        }
        return null;
    }

    fn checkBody(self: *Checker, body: *const ast.Block, ret: Type) error{OutOfMemory}!void {
        self.ctx.sorted_initializer = self.sortedInitializer(body, ret);
        defer self.ctx.sorted_initializer = null;
        try self.pushScope();
        defer self.popScope();
        try self.hoistConstants(body.stmts);
        for (body.stmts, 0..) |stmt, i| {
            const saved_pipeline = self.ctx.completion_pipeline;
            self.ctx.completion_pipeline = switch (stmt.kind) {
                .expr => |expression| .{ .expression = expression.id, .binding = .discarded },
                .let => |binding| if (binding.fields == null and !binding.mutable and !binding.constant) .{
                    .expression = binding.value.id,
                    .binding = if (binding.ty != null) .annotated else if (binding.name != null) .inferred else .discarded,
                } else null,
                else => null,
            };
            defer self.ctx.completion_pipeline = saved_pipeline;
            const last = i + 1 == body.stmts.len;
            const previous_bare_tail = self.ctx.origin_bare_tail;
            if (last and stmt.kind == .expr and stmt.kind.expr.kind == .name) self.ctx.origin_bare_tail = stmt.kind.expr.id;
            defer self.ctx.origin_bare_tail = previous_bare_tail;
            if (last and stmt.kind == .result_match and (self.ctx.inferred_ret or ret != .unit)) {
                const m = stmt.kind.result_match;
                if (resultArmHasValue(m.success) or resultArmHasValue(m.failure)) {
                    const expression = m.value_form orelse {
                        try self.unsupported(stmt.span, "a value-producing Result match");
                        continue;
                    };
                    const expected = if (self.ctx.inferred_ret) null else ret;
                    const ty = try self.checkExprExpected(expression, expected);
                    try self.facts.result_match_value_forms.put(self.arena, stmt, expression);
                    if (self.ctx.inferred_ret) {
                        try self.joinReturn(ty, stmt.span, false);
                    } else if (expected) |want| {
                        if (self.facts.table.isOpen(ty)) try self.unifyTypes(want, ty, stmt.span) else try self.mismatch(stmt.span, want, ty);
                    }
                    continue;
                }
            }
            const completion_branch = (self.ctx.inferred_pure or self.ctx.inferred_proc) and mixedValueIf(stmt) or
                self.ctx.inferred_proc and hasUnitAlternative(stmt);
            if (last and self.ctx.inferred_ret and (stmt.kind == .expr or isValueIf(stmt) or completion_branch)) {
                const position: ValuePosition = if (self.ctx.inferred_proc) .proc_completion else .expression;
                const ty = if (stmt.kind == .expr) try self.checkValueExpression(stmt.kind.expr, position) else try self.ifValue(stmt, position);
                if (!self.ctx.inferred_pure and !self.ctx.inferred_proc and stmt.kind == .expr and self.facts.table.desc(ty) == .result and self.facts.table.desc(ty).result == .unit) {
                    try self.statementValue(stmt.kind.expr, ty);
                    continue;
                }
                if (self.ctx.inferred_pure or self.ctx.inferred_proc) {
                    try self.joinReturn(ty, stmt.span, false);
                } else if (ty != .unit and ty != .poison) try self.unsupported(stmt.span, "an inferred return type");
                continue;
            }
            if (last and ret != .unit and stmt.kind == .expr) {
                const saved_return_expression = self.return_expression;
                self.return_expression = .{ .id = stmt.kind.expr.id, .expected = ret };
                defer self.return_expression = saved_return_expression;
                self.expectCollectType(stmt.kind.expr, ret);
                if (stmt.kind.expr.kind == .recovery and (self.facts.table.desc(ret) == .result or self.facts.table.desc(ret) == .typed_result)) self.list_expected = ret;
                if (stmt.kind.expr.kind == .list and self.isList(ret)) self.list_expected = ret;
                if (stmt.kind.expr.kind == .variant or stmt.kind.expr.kind == .variant_payload) self.variant_expected = if (self.facts.table.desc(ret) == .result) self.facts.table.desc(ret).result else ret;
                const ty = if (stmt.kind.expr.kind == .record and self.facts.table.view().isRecord(ret)) blk: {
                    try self.checkArgAs(stmt.kind.expr, ret);
                    break :blk self.facts.types[stmt.kind.expr.id];
                } else blk: {
                    const kind = unparen(stmt.kind.expr).kind;
                    const contextual = kind == .scalar_match or (kind == .if_expr and self.facts.table.view().isOptional(ret)) or
                        (contextualResultConstructor(stmt.kind.expr) and (self.facts.table.desc(ret) == .result or self.facts.table.desc(ret) == .typed_result));
                    break :blk try self.checkExprExpected(stmt.kind.expr, if (ret == .pure_handle or contextual) ret else null);
                };
                if (self.facts.table.desc(ret) == .result and self.facts.funcs[self.ctx.func.?].decl.ret == null and ty != .unit and ty != ret and ty != .poison) {
                    try self.unsupported(stmt.kind.expr.span, "an inferred non-Unit Result return type");
                    continue;
                }
                if (self.facts.table.desc(ret) == .result and self.facts.table.desc(ret).result == .unit and ty.isScalar()) {
                    if (ty == .bool) {
                        try self.boolStatement(stmt.kind.expr.span);
                    } else {
                        try self.ignoredValue(stmt.kind.expr.span, ty, null);
                    }
                    continue;
                }
                const candidate = if (self.facts.table.desc(ret) == .result and ty != ret) self.facts.table.desc(ret).result else ret;
                const actual = try self.pathLiteralAs(stmt.kind.expr, ty, candidate);
                const expected = if (candidate != ret and !self.facts.table.isOpen(actual) and !self.facts.table.assignable(actual, candidate)) ret else candidate;
                if (self.facts.table.isOpen(actual)) {
                    if (self.facts.table.view().isOptional(expected)) {
                        try self.unsupported(stmt.kind.expr.span, "an inferred value in nullable storage");
                    } else try self.unifyTypes(expected, actual, stmt.kind.expr.span);
                } else if ((expected != .uint or actual != .int) and !self.facts.table.view().recordUintConvertible(actual, expected)) try self.mismatch(stmt.kind.expr.span, expected, actual);
                continue;
            }
            if (last and ret != .unit and (isValueIf(stmt) or (stmt.kind == .if_let and mixedValueIf(stmt)))) {
                const desc = self.facts.table.desc(ret);
                const contextual_completion = stmt.kind == .@"if" and self.facts.funcs[self.ctx.func.?].decl.ret != null and switch (desc) {
                    .result => |item| item != .unit,
                    .typed_result => |result| result.item != .unit,
                    else => false,
                };
                const position: ValuePosition = if (desc == .result or contextual_completion) .proc_completion else .expression;
                const contextual = contextual_completion or desc == .typed_result or ret.isScalar() or self.isList(ret) or desc == .map or (stmt.kind == .@"if" and self.facts.table.view().isOptional(ret));
                const ty = try self.ifValueExpected(stmt, position, if (contextual) ret else null);
                const expected = if (desc == .result and (self.facts.table.isOpen(ty) or self.facts.table.assignable(ty, desc.result))) desc.result else ret;
                if (self.facts.table.isOpen(ty)) try self.unifyTypes(expected, ty, stmt.span) else try self.mismatch(stmt.span, expected, ty);
                continue;
            }
            if (last and ret != .unit and stmt.kind == .@"if" and !isValueIf(stmt)) {
                const branch = stmt.kind.@"if";
                if (branch.otherwise == null and endsInValue(branch.then) and !(self.facts.table.desc(ret) == .result and self.facts.table.desc(ret).result == .unit)) {
                    try self.condition(branch.cond, "check.if-condition");
                    const ty = try self.blockValue(branch.then, .expression);
                    if (ty != .poison) {
                        if (ty == .unit) {
                            const tail = branch.then.stmts[branch.then.stmts.len - 1];
                            try self.mismatch(tail.span, ret, ty);
                            try self.mismatch(branch.then.span, ret, ty);
                        }
                        const message = "value-producing if requires an else branch";
                        try self.err("check.if-value-else", message, stmt.span, message);
                    }
                    continue;
                }
                if (branch.otherwise) |other| switch (other) {
                    .block => |b| if ((diverges(branch.then) and endsInValue(b)) or (endsInValue(branch.then) and diverges(b))) {
                        try self.unsupported(stmt.span, "a value branch paired with an early return");
                        continue;
                    },
                    .@"if" => {},
                };
            }
            try self.checkStmt(stmt);
            if (alwaysReturns(stmt)) self.ctx.return_reachable = false;
            if (last and stmt.kind == .@"with" and self.facts.table.desc(ret) == .result and self.facts.table.desc(ret).result != .unit) {
                const scope = stmt.kind.@"with".body;
                if (scope.stmts.len != 0) {
                    const tail = scope.stmts[scope.stmts.len - 1];
                    if (tail.kind == .@"with" and diverges(tail.kind.@"with".body)) {
                        try self.err("check.type-mismatch", "type mismatch", tail.span, "with scope has a Result value");
                        continue;
                    }
                }
            }
            const command_unit = stmt.kind == .command and (ret == .any or
                (self.facts.table.desc(ret) == .result and self.facts.table.desc(ret).result == .any));
            if (last and ret != .unit and !alwaysReturns(stmt) and !command_unit and !(self.facts.table.desc(ret) == .result and self.facts.table.desc(ret).result == .unit)) {
                const message = "function can fall through without returning its declared type";
                try self.err("check.missing-return", message, body.span, message);
            }
        }
        if ((self.ctx.inferred_pure or self.ctx.inferred_proc) and body.stmts.len != 0) {
            const tail = body.stmts[body.stmts.len - 1];
            if (tail.kind != .expr and !self.facts.result_match_value_forms.contains(tail) and !isValueIf(tail) and !mixedValueIf(tail) and !alwaysReturns(tail) and self.ctx.inferred_type != null) {
                self.ctx.inferred_type = try self.joinCompletions(self.ctx.inferred_type.?, .unit, body.span);
            }
        }
        if (body.stmts.len == 0 and ret != .unit and !(self.facts.table.desc(ret) == .result and self.facts.table.desc(ret).result == .unit)) {
            const message = "function can fall through without returning its declared type";
            try self.err("check.missing-return", message, body.span, message);
        }
    }

    // Statements -------------------------------------------------------------

    fn checkBlock(self: *Checker, block: *const ast.Block) error{OutOfMemory}!void {
        try self.pushScope();
        defer self.popScope();
        try self.hoistConstants(block.stmts);
        const reachable = self.ctx.return_reachable;
        defer self.ctx.return_reachable = reachable;
        for (block.stmts) |stmt| {
            try self.checkStmt(stmt);
            if (alwaysReturns(stmt)) self.ctx.return_reachable = false;
        }
    }

    fn statementValue(self: *Checker, e: *const ast.Expr, ty: Type) error{OutOfMemory}!void {
        const builtin = self.facts.builtins[unparen(e).id];
        if (ty != .poison and (builtin == .test_eq or builtin == .test_ne)) {
            if (!self.ctx.in_recovery and self.ctx.retry_attempt == null and (self.ctx.in_test or self.facts.table.desc(self.ctx.ret) == .result)) {
                try self.requireEffect(.@"error", e.span, "statement failure propagation requires the `error` effect");
            } else if (!self.ctx.in_recovery) {
                _ = try self.checkPropagationType(ty, e.span);
            }
            try self.facts.eager_result_uses.put(self.arena, unparen(e).id, {});
            return;
        }
        if (self.ctx.retry_attempt != null and (self.facts.table.desc(ty) == .result or self.facts.table.desc(ty) == .typed_result)) return self.unsupported(e.span, "implicit Result propagation in a retry attempt");
        if (self.ctx.in_recovery and (self.facts.table.desc(ty) == .result or self.facts.table.desc(ty) == .typed_result)) return self.unsupported(e.span, "Result propagation in a try block");
        const descriptor = self.facts.table.desc(ty);
        if (descriptor == .typed_result and descriptor.typed_result.item == .unit and self.facts.table.desc(descriptor.typed_result.failure) == .error_family) {
            const target = self.facts.table.desc(self.ctx.ret);
            if (target == .typed_result and target.typed_result.failure != descriptor.typed_result.failure) {
                try self.unsupported(e.span, "propagating a different nominal error family");
                return;
            }
            if (self.ctx.kind == .pure and target != .result and target != .typed_result) {
                const message = "a statement-position `Result[Unit]` propagates its failure, which requires a Result-returning context";
                try self.err("check.try-context", message, e.span, message);
                return;
            }
            try self.facts.eager_result_uses.put(self.arena, unparen(e).id, {});
            try self.requireEffect(.@"error", e.span, "statement failure propagation requires the `error` effect");
            return;
        }
        if ((self.facts.table.desc(ty) == .result and self.facts.table.desc(ty).result == .unit) or
            (self.facts.callback_calls.contains(unparen(e).id) and self.facts.table.desc(ty) == .typed_result and self.facts.table.desc(ty).typed_result.item == .unit)) {
            if (self.facts.table.desc(self.ctx.ret) == .typed_result) return self.unsupported(e.span, "propagating an untyped error into a typed Result");
            if (self.ctx.kind == .pure and self.facts.table.desc(self.ctx.ret) != .result) {
                const message = "a statement-position `Result[Unit]` propagates its failure, which requires a Result-returning context";
                try self.err("check.try-context", message, e.span, message);
            }
            try self.facts.eager_result_uses.put(self.arena, unparen(e).id, {});
            try self.requireEffect(.@"error", e.span, "statement failure propagation requires the `error` effect");
            return;
        }
        if (self.facts.table.desc(ty) == .result) {
            const label = try self.diags.fmt("this {s} is dropped; handle it with `?` or `??`, or discard it with `let _ = ...`", .{try self.typeName(ty)});
            try self.err("check.ignored-result", "ignored Result value", e.span, label);
            return;
        }
        switch (ty) {
            .unit, .poison => {},
            .bool => try self.boolStatement(e.span),
            else => try self.ignoredValue(e.span, ty, "discard with `let _ =` -> let _ = "),
        }
    }

    fn ignoredValue(self: *Checker, at: Span, value: Type, help: ?[]const u8) error{OutOfMemory}!void {
        try self.diags.add(.{
            .code = "check.ignored-result",
            .message = try self.diags.fmt("ignored `{s}` value", .{try self.typeName(value)}),
            .span = at,
            .label = "bind it, return it, or discard it with `let _ = ...`",
            .help = help,
        });
    }

    fn boolStatement(self: *Checker, at: Span) error{OutOfMemory}!void {
        try self.diags.add(.{
            .code = "check.bool-statement",
            .message = "Bool expression statement is not an assertion",
            .span = at,
            .label = "use `assert <expr>` to assert it, or `let _ = <expr>` to discard it",
            .help = "insert `assert` -> assert ",
        });
    }

    fn checkStmt(self: *Checker, stmt: *const ast.Stmt) error{OutOfMemory}!void {
        if (self.ctx.parallel_worker) switch (stmt.kind) {
            .@"fail", .@"break", .@"continue", .exit => return self.unsupported(stmt.span, "control transfer in a multi-worker par-map callback"),
            else => {},
        };
        if (self.ctx.retry_attempt != null) switch (stmt.kind) {
            .yield => return self.err("check.yield", "cannot yield from a retry block", stmt.span, "cannot yield from a retry block"),
            .assert => if (self.ctx.in_defer) return self.unsupported(stmt.span, "an assertion during retry cleanup"),
            .@"fail", .@"return", .@"break", .@"continue", .exit => return self.unsupported(stmt.span, "this control transfer in a retry attempt"),
            else => {},
        };
        if (self.ctx.in_recovery) switch (stmt.kind) {
            .let, .assign, .assert, .expr => {},
            .deferred => {},
            .command => if (!self.ctx.in_defer) return self.unsupported(stmt.span, "this statement in a try block"),
            .@"for", .yield => if (self.ctx.collect == null) return self.unsupported(stmt.span, "this statement in a try block"),
            else => return self.unsupported(stmt.span, "this statement in a try block"),
        };
        try self.checkStmtInner(stmt);
        _ = try self.refuseDepth(stmt.span);
    }

    fn checkStmtInner(self: *Checker, stmt: *const ast.Stmt) error{OutOfMemory}!void {
        switch (stmt.kind) {
            .result_match => try self.checkResultMatch(stmt),
            .expr => |e| {
                if (e.kind == .error_context) {
                    _ = try self.checkArgType(e.kind.error_context.label, .str, .branch_value);
                    try self.checkBlock(e.kind.error_context.body);
                    self.facts.types[e.id] = .unit;
                    return;
                }
                if (e.kind == .block) {
                    try self.checkBlock(e.kind.block);
                    self.facts.types[e.id] = .unit;
                    return;
                }
                const saved_statement = self.ctx.statement_expr;
                self.ctx.statement_expr = unparen(e).id;
                const ty = try self.checkExpr(e);
                self.ctx.statement_expr = saved_statement;
                if ((self.ctx.inferred_pure or self.ctx.inferred_proc) and !self.ctx.return_reachable) return;
                if (self.ctx.pipeline_tail == stmt and ty != .unit and ty != .bool and ty != .poison and self.facts.table.desc(ty) != .result and self.facts.table.desc(ty) != .typed_result) {
                    try self.mismatch(e.span, .unit, ty);
                    return;
                }
                // `test.expect(...)?`'s record is discardable.
                if (e.kind == .@"try" and self.facts.builtins[e.kind.@"try".id] == .test_script) return;
                try self.statementValue(e, ty);
            },
            .let => |l| {
                if (l.pipeline_input) {
                    const ty = try self.checkExpr(l.value);
                    const desc = self.facts.table.desc(ty);
                    if (desc == .result or desc == .typed_result or ty == .unit) return self.unsupported(l.value.span, "this value pipeline input");
                    const ref = try self.declare(l.name.?, ty, false, l.name_span);
                    try self.facts.bindings.put(self.arena, stmt, ref);
                    return;
                }
                if (l.exported and self.scopes.items.len > 1) {
                    const message = "declarations are allowed only at the top level of a script or module";
                    return self.err("check.nested-declaration", message, stmt.span, message);
                }
                if (l.exported and l.fields != null) return self.err("check.export-destructure", "destructured exports are not supported", stmt.span, "destructured exports are not supported");
                if (l.constant) return self.checkConstant(stmt);
                if (try self.bindCallableAlias(stmt)) return;
                const in_proc = if (self.ctx.func) |index| self.facts.funcs[index].decl.kind == .proc else false;
                const can_bind_stream = (in_proc or (self.ctx.kind == .entry and !l.mutable)) and !l.exported and l.fields == null and l.ty == null;
                if (can_bind_stream and (l.value.kind == .call or l.value.kind == .method)) {
                    if (self.namedStreamProducer(l.value)) |_| {
                        const item = try self.forItemType(null, l.value.id, l.value);
                        if (item == .poison) {
                            if (l.name) |name| _ = try self.declare(name, .poison, false, stmt.span);
                            return;
                        }
                        const stream = self.facts.collected_streams.fetchRemove(l.value.id).?.value;
                        if (l.mutable) {
                            const producer = self.facts.funcs[stream.function];
                            for (producer.sites.items) |site| if (site == .call) return self.unsupported(l.value.span, "a mutable stream writer with inferred effects");
                        }
                        if (l.name) |name| {
                            const ref = if (self.ctx.kind == .entry) blk: {
                                try self.checkBindingName(name, stmt.span);
                                const local: Ref = .{ .local = try self.newLocal(stream.cursor) };
                                try self.scopes.items[self.scopes.items.len - 1].append(self.arena, .{ .name = name, .ref = local, .ty = stream.cursor, .mutable = false, .entry_stream = true });
                                break :blk local;
                            } else try self.declare(name, stream.cursor, l.mutable, stmt.span);
                            const producer = self.facts.funcs[stream.function];
                            if (l.mutable and (producer.declared orelse producer.effects).contains(.@"error")) self.mutableBindingInScope(name).?.stream_may_fail = true;
                            try self.facts.bindings.put(self.arena, stmt, ref);
                        }
                        try self.facts.stream_bindings.put(self.arena, stmt, stream);
                        return;
                    }
                }
                if (l.ty) |annotation| {
                    const namespace = if (annotation.module) |alias| blk: {
                        const binding = self.lookup(alias) orelse break :blk null;
                        break :blk if (binding.ref == .module and binding.contract == null) binding.ref.module else null;
                    } else self.module;
                    if (namespace) |module| if (self.module_types[module].get(annotation.name)) |index| {
                        const syntax = self.type_decls.items[index].stmt.kind.type_decl.value;
                        if (syntax.module_contract != null and l.value.kind == .name) {
                            if (annotation.module != null and !self.type_decls.items[index].exported) {
                                try self.err("check.unknown-type", "unknown exported type", annotation.span, "unknown exported type");
                                return;
                            }
                            if (annotation.optional or annotation.args.len != 0) return self.unsupported(annotation.span, "this module type");
                            const actual = self.lookup(l.value.kind.name);
                            if (actual != null and actual.?.ref == .module) {
                                _ = try self.resolveDecl(index, annotation.span);
                                try self.bindStaticContract(stmt, index, actual.?);
                                return;
                            }
                        }
                    };
                }
                // A list literal takes its type from the annotation, so an
                // empty one has a type.
                const constructor = resultConstructor(l.value) and l.ty != null and
                    std.mem.eql(u8, l.ty.?.name, "Result") and (l.ty.?.args.len == 1 or l.ty.?.args.len == 2);
                const context_call = unparen(l.value).kind == .call and l.ty != null and l.ty.?.module == null and
                    std.mem.eql(u8, l.ty.?.name, "List") and l.ty.?.args.len == 1 and l.ty.?.args[0].optional;
                var resolved_annotation: ?Type = null;
                const pure_context = if (l.ty) |annotation| blk: {
                    const value = unparen(l.value);
                    if ((value.kind != .name and value.kind != .field) or self.callableAliasTarget(value) == null) break :blk false;
                    const wanted = try self.resolveType(annotation);
                    resolved_annotation = wanted;
                    break :blk wanted == .pure_handle or self.facts.table.desc(self.facts.table.view().present(wanted)) == .callable;
                } else false;
                const result_context = unparen(l.value).kind == .method and std.mem.eql(u8, unparen(l.value).kind.method.name, "context");
                const context_value = pure_context or context_call or result_context or l.value.kind == .if_expr or unparen(l.value).kind == .if_let_expr or
                    unparen(l.value).kind == .result_match_values or unparen(l.value).kind == .scalar_match or unparen(l.value).kind == .@"try" or unparen(l.value).kind == .retry_delays or setExpression(l.value);
                var early: ?Type = if (l.ty != null and (constructor or context_value or l.value.kind == .list or l.value.kind == .map or l.value.kind == .variant or l.value.kind == .variant_payload or l.value.kind == .record or unparen(l.value).kind == .collect or unparen(l.value).kind == .recovery)) resolved_annotation orelse try self.resolveType(l.ty.?) else null;
                if (self.ctx.sorted_initializer != null and self.ctx.sorted_initializer.?.binding == stmt) {
                    early = self.ctx.sorted_initializer.?.list;
                } else if (l.ty == null and l.name != null and l.value.kind == .list and l.value.kind.list.len == 0) {
                    if (self.ctx.func) |function| {
                        const info = &self.facts.funcs[function];
                        if (info.signature == .active or l.mutable) {
                            const item = try self.solver.fresh(l.value.span);
                            try info.empty_list_initializers.append(self.arena, .{ .item = item, .span = l.value.span });
                            early = try self.listOf(item);
                        }
                    }
                }
                const saved_constructor_annotation = self.constructor_annotation;
                defer self.constructor_annotation = saved_constructor_annotation;
                if (l.ty) |annotation| {
                    const value = unparen(l.value);
                    if (annotation.module == null and !annotation.optional and value.kind == .call) {
                        if (self.module_types[self.module].get(value.kind.call.callee)) |decl| {
                            const syntax = self.type_decls.items[decl].stmt.kind.type_decl;
                            if (syntax.parameters.len != 0) {
                                var arguments: ?[]const Type = null;
                                if (std.mem.eql(u8, value.kind.call.callee, annotation.name) and annotation.args.len == syntax.parameters.len) {
                                    const resolved = try self.arena.alloc(Type, annotation.args.len);
                                    for (annotation.args, resolved) |arg, *out| out.* = try self.resolveType(arg);
                                    arguments = resolved;
                                } else if (try self.genericOrigin(annotation)) |origin| {
                                    if (std.mem.eql(u8, origin.name, syntax.name)) arguments = origin.args;
                                }
                                self.constructor_annotation = .{ .expr = value.id, .decl = decl, .args = arguments };
                            }
                        }
                    }
                }
                self.list_expected = if (context_value) null else early;
                if (l.value.kind == .variant or l.value.kind == .variant_payload) self.variant_expected = early;
                const diagnostics_start = self.diags.items.items.len;
                var ty = if (l.value.kind == .record and early != null and (self.facts.table.view().isRecord(early.?) or early.? == .erased_record or self.facts.table.desc(early.?) == .map)) blk: {
                    self.list_expected = null;
                    try self.checkArgAs(l.value, early.?);
                    break :blk self.facts.types[l.value.id];
                } else try self.checkExprExpected(l.value, if (constructor or context_value) early else null);
                if (l.ty == null and l.value.kind == .call) {
                    if (self.facts.generic_calls.get(l.value.id)) |call| {
                        const callee = self.facts.funcs[call.callee];
                        if (callee.ambiguous_lines) |origin| {
                            if (callee.decl.ret == null and self.solver.occurs(origin.receiver, callee.ret)) {
                                try self.diags.add(.{
                                    .code = "check.local-inference",
                                    .message = "material type needs an annotation",
                                    .span = l.value.span,
                                    .label = "no unique concrete type is established for this value",
                                    .secondary = try self.arena.dupe(diag.Secondary, &.{.{ .span = origin.span, .label = "type inference started here" }}),
                                });
                            }
                        }
                    }
                }
                const unproduced_pipeline_list = if (self.facts.map_pipelines.get(l.value.id)) |pipeline|
                    pipeline.mode == .complete and l.value.kind.pipeline.suffix != .count
                else
                    false;
                if (ty == .poison and early == .erased_record) return;
                if (l.fields) |fields| {
                    if (self.facts.table.isOpen(ty)) return self.unsupported(l.value.span, "destructuring an inferred type");
                    try self.checkBindingFields(fields, ty, stmt.span);
                    try self.declareBindingFields(fields, l.mutable, self.missingCollectionContract(l.value));
                    return;
                }
                if (l.ty) |annotation| {
                    const declared = early orelse resolved_annotation orelse try self.resolveType(annotation);
                    if (unproduced_pipeline_list and declared != .poison and declared != .any and !self.isList(declared)) {
                        const label = try self.diags.fmt("expected {s}, found List[<unknown>]", .{try self.typeName(declared)});
                        try self.err("check.type-mismatch", "type mismatch", l.value.span, label);
                        return;
                    }
                    const declared_desc = self.facts.table.desc(declared);
                    if (ty == .unit and declared_desc == .result and declared_desc.result == .unit) {
                        ty = (try self.liftImplicitUnitResult(l.value)) orelse ty;
                    }
                    ty = try self.pathLiteralAs(l.value, ty, declared);
                    const found_result = self.facts.table.desc(ty);
                    if (declared_desc == .typed_result and found_result == .result and
                        declared_desc.typed_result.item == found_result.result and
                        try self.reportFreshCopiedResultAnnotation(l.value, declared_desc.typed_result.failure)) return;
                    if (annotation.module == null and annotation.args.len != 0 and self.facts.table.view().isRecord(declared) and self.facts.table.view().isRecord(ty) and !self.facts.table.assignable(ty, declared)) {
                        if (self.module_types[self.module].get(annotation.name)) |index| {
                            if (self.type_decls.items[index].stmt.kind.type_decl.value.record) |fields| for (fields) |field| {
                                if (field.default != null) {
                                    if (try self.genericOrigin(annotation)) |expected| if (try self.expressionOrigin(l.value)) |found| {
                                        const label = try self.diags.fmt("expected {s}, found {s}", .{ try self.genericOriginName(expected), try self.genericOriginName(found) });
                                        try self.diags.add(.{ .code = "check.type-mismatch", .message = "type mismatch", .span = l.value.span, .label = label });
                                        return;
                                    };
                                    try self.unsupported(l.value.span, "a mismatch between generic record applications");
                                    return;
                                }
                            };
                        }
                    }
                    if (self.facts.builtins[unparen(l.value).id] == .construct and self.facts.table.view().recordWidthFits(ty, self.facts.table.view().present(declared))) {
                        const message = "expected Record, found Record";
                        try self.err("check.type-mismatch", message, l.value.span, message);
                        return;
                    }
                    if (self.facts.table.isOpen(ty)) {
                        if (self.facts.table.view().isOptional(declared)) {
                            if (!try self.recordNullableStore(.{ .destination = declared, .value = ty, .span = l.value.span, .kind = .nullable_local })) {
                                try self.unsupported(l.value.span, "an inferred value in nullable storage");
                            }
                        } else if (!try self.refineGuardedField(l.value, ty, declared) and (declared != .uint or !try self.recordUnsignedStore(ty, l.value.span))) {
                            try self.unifyTypes(declared, ty, l.value.span);
                        }
                    } else if (!(declared == .uint and ty == .int) and !self.facts.table.view().recordUintConvertible(ty, declared) and !self.facts.table.view().recordWidthFits(ty, self.facts.table.view().present(declared))) try self.mismatch(l.value.span, declared, ty);
                    ty = declared;
                    self.facts.types[l.value.id] = try self.solver.substitute(self.facts.types[l.value.id], &.{}, &.{});
                }
                if (l.exported and self.facts.table.isOpen(ty)) {
                    try self.requireClosedExport(stmt, l.value, ty);
                    ty = .poison;
                }
                if (ty == .unit and (l.name != null or l.fields != null or l.ty != null)) try self.unsupported(l.value.span, "a Unit value used as data");
                if (ty == .null and (l.mutable or l.fields != null)) try self.unsupported(l.value.span, "a binding whose only value is `null`");
                if (l.name) |name| {
                    const nonempty_list = !l.mutable and self.isList(ty) and self.knownNonemptyList(l.value);
                    var proofs: std.ArrayList(Narrowing) = .empty;
                    var false_proofs: std.ArrayList(Narrowing) = .empty;
                    if (!l.mutable and ty == .bool) {
                        try self.factsOf(l.value, true, &proofs);
                        try self.factsOf(l.value, false, &false_proofs);
                    }
                    const empty_set_diagnostic = if (l.ty == null and ty == .poison)
                        self.emptySetDiagnostic(l.value, l.mutable, diagnostics_start)
                    else
                        null;
                    const ref = try self.declare(name, ty, l.mutable, stmt.span);
                    try self.facts.bindings.put(self.arena, stmt, ref);
                    const scope = &self.scopes.items[self.scopes.items.len - 1];
                    const binding = &scope.items[scope.items.len - 1];
                    binding.unknown = l.ty == null and self.unknown_expressions.contains(unparen(l.value).id);
                    binding.empty_set_diagnostic = empty_set_diagnostic;
                    binding.unproduced_pipeline_list = unproduced_pipeline_list and l.ty == null;
                    binding.nonempty_list = nonempty_list;
                    if (self.facts.table.desc(ty) == .nonempty and unparen(l.value).kind == .name) {
                        if (self.lookup(unparen(l.value).kind.name)) |source| binding.nonempty_from_mutable = source.mutable or source.nonempty_from_mutable;
                    }
                    binding.missing_collection_contract = l.ty == null and !l.mutable and self.missingCollectionContract(l.value);
                    binding.exported = l.exported;
                    binding.generic_origin = if (l.ty) |annotation| try self.genericOrigin(annotation) else try self.expressionOrigin(l.value);
                    binding.inferred_method_result = self.inferredMethodResult(l.value);
                    if (!l.mutable and ty == .bool) {
                        binding.proofs = try proofs.toOwnedSlice(self.arena);
                        binding.false_proofs = try false_proofs.toOwnedSlice(self.arena);
                    }
                }
            },
            .assign => |a| {
                if (self.ctx.parallel_scope) |start| {
                    if (self.bindingInScopeFrom(a.name, start) == null and self.bindingInScope(a.name) != null) {
                        const message = try self.diags.fmt("a `par-map` callback cannot assign to `{s}`, which is declared outside it: each worker runs on its own copy, so the write would be lost", .{a.name});
                        return self.err("check.par-map-captured-write", message, self.assignmentDiagnosticSpan(stmt.span), message);
                    }
                }
                if (self.ctx.pure_callback_scope) |start| {
                    if (self.bindingInScopeFrom(a.name, start) == null) {
                        if (self.bindingInScope(a.name)) |binding| if (binding.ref == .local and binding.mutable) {
                            const message = "pure functions can assign only to local `var` bindings declared inside the same pure function";
                            try self.err("check.pure-assignment", message, self.assignmentDiagnosticSpan(stmt.span), message);
                        };
                    }
                }
                if (a.target) |target| {
                    try self.checkPlaceAssignment(stmt, a.name, a.name_span, target, a.op, a.value);
                    return;
                }
                if (self.lookup(a.name)) |binding| if (binding.mutable and binding.ref == .local and self.facts.table.desc(binding.ty) == .stream) {
                    if (a.op != .set or self.ctx.loops != 0) return self.unsupported(stmt.span, "this mutable stream assignment");
                    if (unparen(a.value).kind == .name) {
                        const source = self.lookup(unparen(a.value).kind.name) orelse return self.unsupported(a.value.span, "this mutable stream writer");
                        const function = self.ctx.func orelse return self.unsupported(a.value.span, "this mutable stream writer");
                        if (source.ref != .local or source.ref.local >= self.facts.funcs[function].params.len or self.facts.table.desc(source.ty) != .stream) return self.unsupported(a.value.span, "this mutable stream writer");
                        _ = try self.checkExprExpected(a.value, binding.ty);
                        try self.mismatch(a.value.span, binding.ty, source.ty);
                        self.mutableBindingInScope(a.name).?.stream_may_fail = true;
                        try self.facts.bindings.put(self.arena, stmt, binding.ref);
                        return;
                    }
                    if (binding.stream_may_fail) return self.unsupported(a.value.span, "replacing a potentially fallible mutable stream");
                    const function = self.namedStreamProducer(a.value) orelse return self.unsupported(a.value.span, "this mutable stream writer");
                    const stream = (try self.checkNamedStream(function, a.value, .value_pipeline)) orelse return;
                    const producer = self.facts.funcs[function];
                    for (producer.sites.items) |site| if (site == .call) return self.unsupported(a.value.span, "a mutable stream writer with inferred effects");
                    if ((producer.declared orelse producer.effects).contains(.@"error")) self.mutableBindingInScope(a.name).?.stream_may_fail = true;
                    try self.mismatch(a.value.span, binding.ty, stream.cursor);
                    try self.facts.bindings.put(self.arena, stmt, binding.ref);
                    try self.facts.stream_bindings.put(self.arena, stmt, stream);
                    return;
                };
                const target_type = if (self.lookup(a.name)) |target| target.ty else null;
                var expected: ?Type = null;
                if (target_type) |ty| {
                    if (a.op != .set and self.facts.table.desc(ty) == .nonempty) return self.unsupported(stmt.span, "a compound assignment to NonEmpty");
                    if (a.value.kind == .list or unparen(a.value).kind == .collect) {
                        self.list_expected = if (a.op == .add and self.isList(ty)) try self.solver.substitute(ty, &.{}, &.{}) else ty;
                    }
                    const kind = unparen(a.value).kind;
                    if (a.op == .set and (kind == .scalar_match or (kind == .if_expr and self.isList(ty)) or self.facts.table.desc(self.facts.table.view().present(ty)) == .callable)) expected = ty;
                }
                var value_ty = if (a.op == .set and a.value.kind == .record and target_type != null and self.facts.table.view().isRecord(target_type.?)) blk: {
                    const declared = target_type.?;
                    const resolved = try self.solver.substitute(declared, &.{}, &.{});
                    if (declared != resolved and !self.facts.table.isOpen(resolved)) {
                        // Check fields against their established types, then report any
                        // record-level conflict with its original inference sites.
                        const found = try self.checkArgType(a.value, resolved, .inferred_record_store);
                        if (!self.facts.table.view().recordUintConvertible(found, resolved)) {
                            try self.unifyTypes(declared, found, a.value.span);
                        }
                        break :blk resolved;
                    }
                    try self.checkArgAs(a.value, declared);
                    break :blk self.facts.types[a.value.id];
                } else try self.checkExprExpected(a.value, expected);
                var binding = self.lookup(a.name) orelse {
                    const message = try self.diags.fmt("unresolved name `{s}`", .{a.name});
                    return self.err("check.unresolved-name", message, a.name_span, "unresolved name");
                };
                binding.ty = try self.solver.substitute(binding.ty, &.{}, &.{});
                if (!binding.mutable) {
                    const message = try self.diags.fmt("cannot assign to `{s}`: it is not a `var`; declare with `var` to allow reassignment", .{a.name});
                    return self.err("check.assign-let", message, stmt.span, message);
                }
                if (a.op != .set and binding.ty == .int and self.facts.table.desc(value_ty) == .variable) {
                    if (try self.refineGuardedField(a.value, value_ty, .int)) {
                        value_ty = .int;
                    } else {
                        try self.unifyTypes(.int, value_ty, a.value.span);
                        value_ty = try self.solver.substitute(value_ty, &.{}, &.{});
                    }
                }
                if (self.facts.table.isOpen(binding.ty) or self.facts.table.isOpen(value_ty)) {
                    if (a.op == .set and try self.checkCopiedStore(stmt, binding, value_ty)) return;
                    const list_append = a.op == .add and binding.ref == .local and self.isList(value_ty) and
                        (self.facts.table.desc(binding.ty) == .variable or self.isList(binding.ty));
                    if (!list_append) {
                        self.invalidate(binding.ref);
                        return self.unsupported(stmt.span, "a var store involving an inferred type");
                    }

                    const before = self.diags.items.items.len;
                    try self.unifyTypes(binding.ty, value_ty, a.value.span);
                    if (self.diags.items.items.len != before) return;
                    binding.ty = try self.solver.substitute(binding.ty, &.{}, &.{});
                    value_ty = try self.solver.substitute(value_ty, &.{}, &.{});
                }
                if (self.ctx.kind == .pure and binding.ref == .global) {
                    return self.unsupported(stmt.span, "assignment to a module binding from a pure function");
                }
                if (binding.ty == .uint) {
                    if (value_ty != .int and value_ty != .uint) try self.mismatch(a.value.span, .uint, value_ty);
                    self.invalidate(binding.ref);
                    try self.capture(binding.ref);
                    try self.facts.bindings.put(self.arena, stmt, binding.ref);
                    return;
                }
                if (binding.ty == .float and a.op == .rem) {
                    return self.err("check.operator-type", "`%=` is not defined for Float", stmt.span, "compound assignment requires Int or Float operands");
                }
                if (binding.ty == .duration and a.op != .set) {
                    const want: Type = switch (a.op) {
                        .add, .sub => .duration,
                        .mul, .div => .int,
                        else => return self.unsupported(stmt.span, "this Duration compound assignment"),
                    };
                    try self.mismatch(a.value.span, want, value_ty);
                    self.invalidate(binding.ref);
                    try self.capture(binding.ref);
                    try self.facts.bindings.put(self.arena, stmt, binding.ref);
                    return;
                }
                if (a.op == .add and self.facts.table.desc(binding.ty) == .map) return self.rejectMapAddition(stmt.span, binding.ty);
                if (a.op != .set and !(binding.ty == .int or (binding.ty == .float and a.op != .rem) or (a.op == .add and (binding.ty == .str or self.isList(binding.ty))))) {
                    return self.unsupported(stmt.span, "this compound assignment");
                }
                const found = try self.pathLiteralAs(a.value, value_ty, binding.ty);
                const view = self.facts.table.view();
                if (a.op != .set and binding.ty == .int and (view.isOptional(found) or found == .null)) {
                    const message = "compound assignment requires Int operands";
                    return self.err("check.operator-type", message, a.value.span, message);
                }
                if (!view.recordUintConvertible(found, binding.ty)) try self.mismatch(a.value.span, binding.ty, found);
                self.invalidate(binding.ref);
                try self.capture(binding.ref);
                try self.facts.bindings.put(self.arena, stmt, binding.ref);
            },
            .command => |cmd| try self.checkCommand(stmt, cmd),
            .deferred => |block| {
                if (self.ctx.kind == .pure) return self.unsupported(stmt.span, "defer in a pure function");
                if (self.ctx.in_recovery and deferredBlockContainsAssertion(block)) {
                    return self.unsupported(stmt.span, "an assertion in a deferred action inside a try block");
                }
                if (block.deferred_call == .implicit) {
                    const call = block.stmts[0].kind.expr.kind.call;
                    const unit_default_call = if (self.ctx.in_default) if (self.callableTarget(call.callee)) |target| blk: {
                        const info = self.facts.funcs[target];
                        break :blk info.decl.ret != null and info.ret == .unit;
                    } else false else false;
                    if (!unit_default_call) try self.requireEffect(.@"error", stmt.span, "statement failure propagation requires the `error` effect");
                }
                const saved_proofs = try self.saveProofState();
                self.invalidateMutableProofs();
                defer self.restoreProofState(saved_proofs);
                const saved = self.ctx.in_defer;
                self.ctx.in_defer = true;
                defer self.ctx.in_defer = saved;
                try self.checkBlock(block);
            },
            .@"if" => |i| {
                try self.condition(i.cond, if (i.comprehension_filter) "check.listcomp-condition" else "check.if-condition");
                const before = try self.saveProofState();
                const guard = self.inferredNullComparison(i.cond);
                const function = self.ctx.func;
                const site_count = if (function) |index| self.facts.funcs[index].sites.items.len else 0;
                try self.checkBlockAssuming(i.then, i.cond, true, .if_branch);
                try self.guardEffects(guard, function, site_count, true);
                const then_leaves = diverges(i.then);
                if (then_leaves) self.restoreProofState(before);
                const after_then = try self.saveProofState();
                const else_site_count = if (function) |index| self.facts.funcs[index].sites.items.len else 0;
                if (i.otherwise) |otherwise| {
                    try self.pushScope();
                    defer self.popScope();
                    try self.assume(i.cond, false);
                    const saved = self.scoped_null_guard;
                    defer self.scoped_null_guard = saved;
                    self.activateNullGuard(i.cond, false);
                    switch (otherwise) {
                        .block => |b| try self.checkBlock(b),
                        .@"if" => |nested| try self.checkStmt(nested),
                    }
                }
                try self.guardEffects(guard, function, else_site_count, false);
                const else_leaves = if (i.otherwise) |o| switch (o) {
                    .block => |b| diverges(b),
                    .@"if" => |nested| alwaysReturns(nested),
                } else false;
                if (else_leaves) self.restoreProofState(after_then);
                if (then_leaves and !else_leaves) try self.assume(i.cond, false);
                if (else_leaves and !then_leaves) try self.assume(i.cond, true);
                if (!then_leaves and !else_leaves) if (i.otherwise) |otherwise| switch (otherwise) {
                    .block => |block| try self.commonAssertionFacts(i.then, block),
                    .@"if" => {},
                };
            },
            .if_let => _ = try self.checkIfLet(stmt, .statement, null),
            .@"while" => |w| {
                try self.invalidateForLoop(w.body);
                if (self.ctx.kind != .pure and self.callsProc(w.cond)) self.invalidateMutableFacts(.all);
                try self.condition(w.cond, "check.while-condition");
                self.ctx.loops += 1;
                defer self.ctx.loops -= 1;
                try self.checkBlockAssuming(w.body, w.cond, true, .other);
            },
            .@"with" => |w| {
                const ty = try self.checkExpr(w.value);
                if (ty != .sqlite_db and ty != .poison) {
                    try self.err("check.with-resource", "with requires a resource", w.value.span, "with requires a resource");
                    return;
                }
                try self.pushScope();
                defer self.popScope();
                const ref = try self.declare(w.name, ty, false, stmt.span);
                try self.facts.bindings.put(self.arena, stmt, ref);
                try self.checkBlock(w.body);
            },
            .@"for" => |f| {
                const empty_pipeline = f.pipeline and unparen(f.iterable).kind == .list and unparen(f.iterable).kind.list.len == 0;
                const item = if (empty_pipeline) blk: {
                    const inferred = try self.solver.fresh(f.iterable.span);
                    self.list_expected = try self.listOf(inferred);
                    _ = try self.checkExpr(f.iterable);
                    break :blk inferred;
                } else try self.forItemType(stmt, null, f.iterable);
                const missing_contract = self.missingCollectionContract(f.iterable);
                try self.pushScope();
                defer self.popScope();
                var binding_ref: ?Ref = null;
                switch (f.binding) {
                    .name => |name| {
                        const ref = try self.declare(name, item, false, stmt.span);
                        binding_ref = ref;
                        const scope = &self.scopes.items[self.scopes.items.len - 1];
                        scope.items[scope.items.len - 1].missing_collection_contract = missing_contract;
                        try self.facts.bindings.put(self.arena, stmt, ref);
                    },
                    .record => |fields| {
                        if (self.facts.table.isOpen(item)) {
                            try self.unsupported(f.iterable.span, "destructuring an inferred type");
                            try self.poisonBindingFields(fields);
                        } else try self.checkBindingFields(fields, item, stmt.span);
                        try self.declareBindingFields(fields, false, missing_contract);
                    },
                }
                const outer_loops = self.ctx.loops;
                self.ctx.loops = if (f.pipeline) 0 else outer_loops + 1;
                defer self.ctx.loops = outer_loops;
                try self.invalidateForLoop(f.body);
                const outer_pipeline = self.ctx.in_pipeline;
                const outer_tail = self.ctx.pipeline_tail;
                self.ctx.in_pipeline = outer_pipeline or f.pipeline;
                if (f.pipeline) self.ctx.pipeline_tail = if (f.body.stmts.len == 0) null else f.body.stmts[f.body.stmts.len - 1];
                defer self.ctx.in_pipeline = outer_pipeline;
                defer self.ctx.pipeline_tail = outer_tail;
                const previous_scope = if (f.pipeline) self.enterPureCallback() else self.ctx.pure_callback_scope;
                defer self.ctx.pure_callback_scope = previous_scope;
                try self.checkBlock(f.body);
                if (empty_pipeline) {
                    var resolved = try self.solver.substitute(item, &.{}, &.{});
                    if (self.facts.table.isOpen(resolved)) {
                        try self.unifyTypes(.any, resolved, f.iterable.span);
                        resolved = .any;
                    }
                    self.facts.types[f.iterable.id] = try self.solver.substitute(self.facts.types[f.iterable.id], &.{}, &.{});
                    if (binding_ref) |ref| switch (ref) {
                        .local => |slot| {
                            const locals = if (self.ctx.func) |function| &self.facts.funcs[function].locals else &self.facts.entry_locals;
                            locals.items[slot] = resolved;
                            self.scopes.items[self.scopes.items.len - 1].items[self.scopes.items[self.scopes.items.len - 1].items.len - 1].ty = resolved;
                        },
                        .global, .constant, .module, .callable => unreachable,
                    };
                }
            },
            .@"return" => |value| {
                if (self.ctx.in_defer) return self.unsupported(stmt.span, "control flow escaping a defer block");
                if (self.ctx.in_default) {
                    const function = if (self.ctx.func) |index| self.facts.funcs[index].decl else return self.unsupported(stmt.span, "a return in this parameter default");
                    if (function.ret == null or self.facts.table.isOpen(self.ctx.ret) or function.exported or function.cli or (function.kind != .pure and function.kind != .proc)) return self.unsupported(stmt.span, "a return in this parameter default");
                }
                if (self.ctx.kind == .entry) {
                    return self.err(
                        "check.return-outside-callable",
                        "`return` is valid only inside a callable body",
                        stmt.span,
                        "`return` is valid only inside a callable body",
                    );
                }
                if (value) |v| {
                    const saved_default_return = self.ctx.in_default_return;
                    self.ctx.in_default_return = self.ctx.in_default;
                    defer self.ctx.in_default_return = saved_default_return;
                    const saved_tail = self.ctx.callback_tail;
                    defer self.ctx.callback_tail = saved_tail;
                    if ((self.ctx.inferred_proc or self.ctx.inferred_pure) and resultConstructor(v)) self.ctx.callback_tail = unparen(v).id;
                    self.expectCollectType(v, self.ctx.ret);
                    if (v.kind == .recovery and (self.facts.table.desc(self.ctx.ret) == .result or self.facts.table.desc(self.ctx.ret) == .typed_result)) self.list_expected = self.ctx.ret;
                    if (v.kind == .variant or v.kind == .variant_payload) self.variant_expected = if (self.facts.table.desc(self.ctx.ret) == .result) self.facts.table.desc(self.ctx.ret).result else self.ctx.ret;
                    const ty = if (v.kind == .record and self.facts.table.view().isRecord(self.ctx.ret)) blk: {
                        try self.checkArgAs(v, self.ctx.ret);
                        break :blk self.facts.types[v.id];
                    } else blk: {
                        const node = unparen(v);
                        if (node.kind == .scalar_match) {
                            const explicit_result = for (node.kind.scalar_match.arms) |arm| {
                                if (resultConstructor(arm.value)) break true;
                                if (arm.value.kind == .block and (resultTail(arm.value.kind.block, "Ok") != null or resultTail(arm.value.kind.block, "Err") != null)) break true;
                            } else false;
                            const context = if (explicit_result) self.ctx.ret else switch (self.facts.table.desc(self.ctx.ret)) {
                                .result => |item| item,
                                .typed_result => |result| result.item,
                                else => self.ctx.ret,
                            };
                            break :blk try self.checkExprExpected(v, context);
                        }
                        const contextual_branch = (node.kind == .if_expr and (self.isList(self.ctx.ret) or self.facts.table.view().isOptional(self.ctx.ret))) or
                            (contextualResultConstructor(v) and (self.facts.table.desc(self.ctx.ret) == .result or self.facts.table.desc(self.ctx.ret) == .typed_result));
                        break :blk try self.checkExprExpected(v, if (self.ctx.ret == .pure_handle or contextual_branch) self.ctx.ret else null);
                    };
                    if (self.facts.table.desc(self.ctx.ret) == .typed_result) {
                        const item = self.facts.table.desc(self.ctx.ret).typed_result.item;
                        if (ty != self.ctx.ret and !(unparen(v).kind == .scalar_match and ty == item)) try self.mismatch(v.span, item, ty);
                        return;
                    }
                    if (self.ctx.in_test and self.facts.table.desc(ty) == .result and self.facts.table.desc(ty).result == .unit) return;
                    if (self.ctx.inferred_pure or self.ctx.inferred_proc) return self.joinReturn(ty, stmt.span, true);
                    if (self.ctx.inferred_ret and ty != .unit and ty != .poison) return self.unsupported(stmt.span, "an inferred return type");
                    if (self.facts.table.desc(self.ctx.ret) == .result and self.facts.funcs[self.ctx.func.?].decl.ret == null and ty != .unit and ty != self.ctx.ret and ty != .poison) return self.unsupported(v.span, "an inferred non-Unit Result return type");
                    const candidate = if (self.facts.table.desc(self.ctx.ret) == .result and ty != self.ctx.ret) self.facts.table.desc(self.ctx.ret).result else self.ctx.ret;
                    const actual = try self.pathLiteralAs(v, ty, candidate);
                    const expected = if (candidate != self.ctx.ret and !self.facts.table.isOpen(actual) and !self.facts.table.assignable(actual, candidate)) self.ctx.ret else candidate;
                    if (self.facts.table.isOpen(actual)) {
                        if (self.facts.table.view().isOptional(expected)) {
                            try self.unsupported(v.span, "an inferred value in nullable storage");
                        } else try self.unifyTypes(expected, actual, v.span);
                    } else if ((expected != .uint or actual != .int) and !self.facts.table.view().recordUintConvertible(actual, expected)) try self.mismatch(v.span, expected, actual);
                } else {
                    if (self.ctx.func) |function| {
                        if (self.facts.funcs[function].decl.kind == .stream) return;
                    }
                    if (self.ctx.inferred_pure or self.ctx.inferred_proc) return self.joinReturn(.unit, stmt.span, true);
                    const expected = if (self.facts.table.desc(self.ctx.ret) == .result) self.facts.table.desc(self.ctx.ret).result else self.ctx.ret;
                    try self.mismatch(stmt.span, expected, .unit);
                }
            },
            .yield => |item| if (self.ctx.in_defer) {
                const message = "`yield` is not allowed in a deferred cleanup block";
                try self.err("check.defer-control-flow", message, stmt.span, message);
            } else try self.checkYield(stmt.span, item.value, item.splice),
            .@"fail" => |value| {
                if (self.ctx.in_defer) return self.unsupported(stmt.span, "failure in a defer block");
                if (self.ctx.in_default) return self.unsupported(stmt.span, "a fail statement in a parameter default");
                if (self.ctx.kind == .entry) return self.err("check.return-outside-callable", "`return` is valid only inside a callable body", stmt.span, "`return` is valid only inside a callable body");
                if (self.facts.table.desc(self.ctx.ret) == .typed_result) return self.unsupported(stmt.span, "`fail` in a typed Result callable");
                try self.noteInferredFailure(.ordinary, stmt.span);
                try self.mismatch(value.span, .str, try self.checkExpr(value));
                if (self.facts.table.desc(self.ctx.ret) != .result and self.ctx.ret != .poison) {
                    const keyword: Span = .{ .start = stmt.span.start, .end = stmt.span.start + 4 };
                    const label = try self.diags.fmt("expected {s}, found Result[<unknown>, Error]", .{try self.typeName(self.ctx.ret)});
                    try self.err("check.type-mismatch", "type mismatch", keyword, label);
                }
            },
            .assert => |a| {
                const assertion_family = try self.facts.table.assertionError(self.arena);
                self.facts.assertion_error = assertion_family;
                if (self.ctx.in_recovery) {
                    self.noteRecoveryFailure(assertion_family);
                    if (self.ctx.recovery_expected_failure) |expected_failure| if (expected_failure != assertion_family) {
                        try self.mismatch(stmt.span, expected_failure, assertion_family);
                        self.ctx.recovery_invalid_failure = true;
                    };
                }
                if (!self.ctx.in_recovery and self.ctx.retry_attempt == null and self.facts.table.desc(self.ctx.ret) == .typed_result) return self.unsupported(stmt.span, "an assertion in a typed Result callable");
                self.producer_contracts_required = true;
                if (!self.ctx.in_recovery and self.ctx.retry_attempt == null and self.ctx.kind == .pure and self.facts.table.desc(self.ctx.ret) != .result) {
                    return self.err("check.try-context", "`?` requires a Result-returning context", stmt.span, "`?` requires a Result-returning context");
                }
                if (self.ctx.retry_attempt) |attempt| {
                    if (attempt.failure != null and attempt.failure.? != assertion_family) return self.unsupported(stmt.span, "mixed retry failure types");
                    if (self.ctx.kind == .pure) return self.unsupported(stmt.span, "an assertion in a pure retry attempt");
                    attempt.failure = assertion_family;
                    attempt.assertion_span = stmt.span;
                } else if (!self.ctx.in_recovery) try self.requireAssertionEffect(stmt.span);
                if (a.cond.kind == .binary and a.cond.kind.binary.op.isLogical()) {
                    const b = a.cond.kind.binary;
                    if (!b.op.isBoolean()) return self.unsupported(a.cond.span, "an `and` or `or` assertion");
                    for ([_]*const ast.Expr{ b.lhs, b.rhs }) |part| {
                        const operand = unparen(part);
                        if (operand.kind == .binary and operand.kind.binary.op.isBoolean() and
                            (b.op != .@"and" or !conjunctionLeaves(operand)))
                            return self.unsupported(a.cond.span, "an `and` or `or` assertion");
                    }
                }
                const condition_type = try self.checkExpr(a.cond);
                if (self.facts.table.isOpen(condition_type)) {
                    try self.unsupported(a.cond.span, "an inferred assertion operand");
                } else if (condition_type != .bool and condition_type != .poison) {
                    try self.err("check.assert-condition", "assert condition requires Bool", a.cond.span, try self.diags.fmt("found {s}", .{try self.typeName(condition_type)}));
                }
                if (a.message) |m| {
                    const message_type = try self.checkExpr(m);
                    if (self.facts.table.isOpen(message_type)) {
                        try self.unsupported(m.span, "an inferred assertion operand");
                    } else if (message_type != .str and message_type != .poison) {
                        try self.err("check.assert-message", "assert message requires Str", m.span, "assert message requires Str");
                    }
                }
                try self.assume(a.cond, true);
            },
            .exit => |e| {
                if (self.ctx.kind == .pure) return self.unsupported(stmt.span, "`exit` in a pure function");
                try self.mismatch(e.span, .int, try self.checkExpr(e));
            },
            .guard => |g| {
                try self.condition(g.cond, "check.if-condition");
                const before = try self.saveProofState();
                try self.checkBlockAssuming(g.otherwise, g.cond, false, .other);
                if (!diverges(g.otherwise)) try self.unsupported(g.otherwise.span, "a `guard` whose `else` can fall through");
                if (diverges(g.otherwise)) self.restoreProofState(before);
                try self.assume(g.cond, true);
            },
            .func => |f| try self.err(
                "check.nested-declaration",
                "declarations are allowed only at the top level of a script or module",
                f.span.join(f.body.span),
                "declarations are allowed only at the top level of a script or module",
            ),
            .@"break", .@"continue" => if (self.ctx.in_defer) try self.unsupported(stmt.span, "control flow in a defer block") else if (self.ctx.loops == 0) {
                if (self.ctx.in_pipeline) {
                    const message = "loop control is valid only inside a loop in this callback";
                    try self.err("check.loop-control", message, stmt.span, message);
                } else try self.unsupported(stmt.span, "`break` or `continue` outside a loop");
            },
            .use, .type_decl => try self.err(
                "check.nested-declaration",
                "declarations are allowed only at the top level of a script or module",
                stmt.span,
                "declarations are allowed only at the top level of a script or module",
            ),
        }
    }

    fn checkResultMatch(self: *Checker, stmt: *const ast.Stmt) error{OutOfMemory}!void {
        const match = stmt.kind.result_match;
        const result_type = try self.checkResultMatchSubject(match.value);
        const descriptor = self.facts.table.desc(result_type);
        const item = switch (descriptor) {
            .result => |ty| ty,
            .typed_result => |result| result.item,
            .variable => (try self.inferProjection(result_type, match.value.span, .{ .result_part = .success })) orelse
                return self.unsupported(match.value.span, "this match subject"),
            else => {
                if (result_type == .any or result_type == .poison or self.facts.table.isOpen(result_type)) return self.unsupported(match.value.span, "this match subject");
                const Arm = struct { span: ?Span, body: *ast.Stmt };
                const ok: Arm = .{ .span = match.success_pattern_span, .body = match.success };
                const err_arm: Arm = .{ .span = match.failure_pattern_span, .body = match.failure };
                const arms: [2]Arm = if (match.success_span.start < match.failure_pattern_span.start) .{ ok, err_arm } else .{ err_arm, ok };
                for (arms) |arm| {
                    const message = "constructor patterns require a Result value";
                    if (arm.span) |span| try self.err("check.pattern-type", message, span, message);
                    try self.pushScope();
                    defer self.popScope();
                    try self.checkStmt(arm.body);
                }
                return;
            },
        };
        var success: ?u32 = null;
        {
            try self.pushScope();
            defer self.popScope();
            if (!std.mem.eql(u8, match.success_name, "_")) success = (try self.declare(match.success_name, item, false, match.success_span)).local;
            try self.checkStmt(match.success);
        }
        var fields: std.ArrayList(BindingField) = .empty;
        var failure: ?u32 = null;
        {
            try self.pushScope();
            defer self.popScope();
            if (match.error_binding) |binding| {
                const failure_type = switch (descriptor) {
                    .result => try self.facts.table.errorValue(self.arena),
                    .typed_result => |result| if (result.failure == .str or isAssertionFamily(self.facts.table.view(), result.failure)) result.failure else return self.unsupported(binding.span, "binding this typed failure"),
                    .variable => (try self.inferProjection(result_type, match.value.span, .{ .result_part = .failure })) orelse unreachable,
                    else => unreachable,
                };
                const slot = try self.newLocal(failure_type);
                const scope = &self.scopes.items[self.scopes.items.len - 1];
                try scope.append(self.arena, .{ .name = binding.name, .ref = .{ .local = slot }, .ty = failure_type, .mutable = false });
                failure = slot;
            }
            if (match.error_pattern) |pattern| {
                if (descriptor != .typed_result) return self.unsupported(stmt.span, "this error match pattern");
                const family = self.facts.table.desc(descriptor.typed_result.failure).error_family;
                if ((family.module != null and family.module != self.module) or !std.mem.eql(u8, family.name, pattern.family)) return self.unsupported(stmt.span, "this error match pattern");
                const variant_index = errorVariantIndex(family, pattern.variant) orelse return self.unsupported(stmt.span, "this error match pattern");
                if (family.variants.len != 1) return self.unsupported(stmt.span, "this non-exhaustive error match pattern");
                const variant = family.variants[variant_index];
                for (pattern.fields, 0..) |field, field_index| {
                    for (pattern.fields[0..field_index]) |previous| if (std.mem.eql(u8, previous.name, field.name)) {
                        try self.err("check.pattern-field", "duplicate pattern field", field.span, "duplicate pattern field");
                        return;
                    };
                    const position = for (variant.fields, 0..) |entry, i| {
                        if (std.mem.eql(u8, entry.name, field.name)) break i;
                    } else return self.unsupported(field.span, "this error field pattern");
                    const name = switch (field.target) {
                        .name => |name| name,
                        .record => return self.unsupported(field.span, "a nested error field pattern"),
                    };
                    const ref = if (name) |binding| try self.declare(binding, variant.fields[position].ty, false, field.span) else null;
                    try fields.append(self.arena, .{ .index = @intCast(position), .ty = variant.fields[position].ty, .ref = ref });
                }
            }
            try self.checkStmt(match.failure);
        }
        try self.facts.result_matches.put(self.arena, stmt, .{ .success = success, .failure = failure, .fields = try fields.toOwnedSlice(self.arena) });
    }

    fn checkResultMatchSubject(self: *Checker, expression: *const ast.Expr) error{OutOfMemory}!Type {
        const saved = self.ctx.result_match_subject;
        self.ctx.result_match_subject = unparen(expression).id;
        defer self.ctx.result_match_subject = saved;
        return self.checkExpr(expression);
    }

    fn resultMatchConstructors(self: *Checker, expression: *const ast.Expr, expected: ?Type) error{OutOfMemory}!Type {
        const match = expression.kind.result_match_values;
        const subject = try self.checkResultMatchSubject(match.value);
        if (subject == .poison) return .poison;
        const descriptor = self.facts.table.desc(subject);
        const success, const failure = switch (descriptor) {
            .result => |item| .{ item, try self.facts.table.errorValue(self.arena) },
            .typed_result => |result| .{ result.item, result.failure },
            .variable => .{
                (try self.inferProjection(subject, match.value.span, .{ .result_part = .success })) orelse return self.unsupportedTypeExpr(expression, "this inferred match subject"),
                (try self.inferProjection(subject, match.value.span, .{ .result_part = .failure })) orelse return self.unsupportedTypeExpr(expression, "this inferred match subject"),
            },
            else => {
                if (subject != .any) for (match.arms) |arm| {
                    const message = "constructor patterns require a Result value";
                    try self.err("check.pattern-type", message, arm.span, message);
                };
                return self.nonExhaustiveValueMatch(expression.span);
            },
        };
        if (match.arms.len != 2 or match.arms[0].pattern == match.arms[1].pattern) return self.nonExhaustiveValueMatch(expression.span);
        var bindings: [2]?u32 = @splat(null);
        var arm_types: [2]Type = undefined;
        for (match.arms, &bindings, &arm_types) |arm, *binding, *arm_type| {
            try self.pushScope();
            defer self.popScope();
            if (arm.binding) |pattern_binding| {
                const payload = if (arm.pattern == .ok) success else failure;
                binding.* = (try self.declare(pattern_binding.name, payload, false, pattern_binding.span)).local;
            }
            arm_type.* = try self.checkExprExpected(arm.value, expected);
        }
        try self.facts.result_value_bindings.put(self.arena, expression, bindings);
        const first, const second = arm_types;
        const second_span = match.arms[1].value.span;
        if (first == .poison or second == .poison) return .poison;
        if (expected) |ty| {
            for (match.arms, arm_types) |arm, actual| {
                const expected_desc = self.facts.table.desc(ty);
                const target = if (expected_desc == .result and actual != ty) expected_desc.result else ty;
                if (self.facts.table.isOpen(target) or self.facts.table.isOpen(actual)) {
                    try self.unifyTypes(target, actual, arm.value.span);
                } else {
                    try self.mismatch(arm.value.span, target, actual);
                }
            }
            return ty;
        }
        if (first == .null and (second.isScalar() or self.facts.table.isOpen(second))) return self.facts.table.optional(self.arena, second);
        if (second == .null and (first.isScalar() or self.facts.table.isOpen(first))) return self.facts.table.optional(self.arena, first);
        if (self.facts.table.isOpen(first) or self.facts.table.isOpen(second)) {
            try self.unifyTypes(first, second, second_span);
            return self.solver.substitute(first, &.{}, &.{});
        }
        if (self.facts.table.assignable(first, second)) return second;
        try self.mismatch(second_span, first, second);
        return first;
    }

    fn nonExhaustiveValueMatch(self: *Checker, span: Span) error{OutOfMemory}!Type {
        const message = "value-producing match must be exhaustive";
        try self.err("check.match-value-exhaustive", message, span, message);
        return .poison;
    }

    fn scalarMatchType(self: *Checker, expression: *const ast.Expr, expected: ?Type) error{OutOfMemory}!Type {
        const match = expression.kind.scalar_match;
        var subject = self.solver.resolve(try self.checkExpr(match.subject));
        const statement = self.ctx.statement_expr == expression.id;
        const completion = if (self.return_expression) |tail| tail.id == expression.id else false;
        const success: ?Type = if (completion and expected != null) switch (self.facts.table.desc(expected.?)) {
            .result => |item| item,
            .typed_result => |result| result.item,
            else => null,
        } else null;
        var has_else = false;
        var bool_patterns: [2]bool = @splat(false);
        var joined: Type = .poison;
        for (match.arms) |*arm| {
            try self.pushScope();
            defer self.popScope();
            var guarded_patterns: [2]bool = @splat(false);
            const coverage = if (arm.guard == null) &bool_patterns else &guarded_patterns;
            if (arm.pattern) |pattern| try self.checkScalarPattern(&subject, pattern, coverage);
            for (arm.alternatives) |pattern| try self.checkScalarPattern(&subject, pattern, coverage);
            if (arm.guard == null and (arm.wildcard or arm.pattern == null)) has_else = true;
            if (arm.binding) |binding| {
                const ref = try self.declare(binding.name, subject, false, binding.span);
                try self.facts.scalar_match_bindings.put(self.arena, arm, ref);
            }
            if (arm.guard) |guard| try self.checkArgAs(guard, .bool);

            const actual = try self.checkScalarMatchArm(arm.value, expected, success, statement);
            if (expected != null or statement or actual == .poison) continue;
            if (joined == .poison) {
                joined = actual;
            } else if (actual == .null and joined != .unit and !self.facts.table.view().isOptional(joined)) {
                joined = try self.facts.table.optional(self.arena, joined);
            } else if (joined == .null and actual != .unit and !self.facts.table.view().isOptional(actual)) {
                joined = try self.facts.table.optional(self.arena, actual);
            } else if (self.facts.table.isOpen(joined) or self.facts.table.isOpen(actual)) {
                try self.unifyTypes(joined, actual, arm.value.span);
                joined = try self.solver.substitute(joined, &.{}, &.{});
            } else if (joined != .unit and actual != .unit and self.facts.table.assignable(joined, actual)) {
                joined = actual;
            } else if (joined != actual) {
                try self.mismatch(arm.value.span, joined, actual);
            }
        }
        if (statement) return .unit;
        if (!has_else and !(subject == .bool and bool_patterns[0] and bool_patterns[1])) return self.nonExhaustiveValueMatch(expression.span);
        return expected orelse joined;
    }

    fn checkScalarPattern(self: *Checker, subject: *Type, pattern: *const ast.Expr, bool_patterns: *[2]bool) error{OutOfMemory}!void {
        const ty = try self.checkExpr(pattern);
        if (self.facts.table.desc(subject.*) == .variable) {
            if (ty != .null) {
                try self.unifyTypes(subject.*, ty, pattern.span);
                subject.* = self.solver.resolve(subject.*);
            }
        } else try self.mismatch(pattern.span, subject.*, ty);
        if (ast.literalBool(pattern)) |value| bool_patterns[@intFromBool(value)] = true;
    }

    fn checkScalarMatchArm(self: *Checker, expression: *const ast.Expr, expected: ?Type, success: ?Type, statement: bool) error{OutOfMemory}!Type {
        if (statement) {
            if (expression.kind == .block) {
                try self.checkBlock(expression.kind.block);
                self.facts.types[expression.id] = .unit;
            } else {
                const saved = self.ctx.statement_expr;
                self.ctx.statement_expr = unparen(expression).id;
                defer self.ctx.statement_expr = saved;
                const ty = try self.checkExpr(expression);
                try self.statementValue(expression, ty);
            }
            return .unit;
        }
        if (expression.kind == .block) {
            const block = expression.kind.block;
            if (diverges(block)) {
                try self.checkBlock(block);
                self.facts.types[expression.id] = .poison;
                return .poison;
            }
            if (success == .unit and !endsInValue(block)) {
                try self.checkBlock(block);
                self.facts.types[expression.id] = .unit;
                return .unit;
            }
            const ty = try self.blockValueExpected(block, if (success == null) .expression else .proc_completion, expected);
            self.facts.types[expression.id] = ty;
            return ty;
        }
        if (success) |item| return self.checkResultCompletionArm(expression, expected.?, item);
        if (expected) |want| return self.checkArgType(expression, want, .branch_value);
        return self.checkExpr(expression);
    }

    fn bindVariantFields(self: *Checker, expression: *const ast.Expr, variant: types.ErrorVariant, patterns: []const ast.BindingField, fields: *std.ArrayList(BindingField)) error{OutOfMemory}!bool {
        for (patterns, 0..) |field, field_index| {
            for (patterns[0..field_index]) |previous| if (std.mem.eql(u8, previous.name, field.name)) {
                try self.err("check.pattern-field", "duplicate pattern field", field.span, "duplicate pattern field");
                return false;
            };
            const position = for (variant.fields, 0..) |entry, i| {
                if (std.mem.eql(u8, entry.name, field.name)) break i;
            } else {
                try self.unsupported(expression.span, "this error field pattern");
                return false;
            };
            const name = switch (field.target) {
                .name => |name| name,
                .record => {
                    try self.unsupported(expression.span, "a nested error field pattern");
                    return false;
                },
            };
            const ref = if (name) |binding| try self.declare(binding, variant.fields[position].ty, false, field.span) else null;
            try fields.append(self.arena, .{ .index = @intCast(position), .ty = variant.fields[position].ty, .ref = ref });
        }
        return true;
    }

    fn resultMatchValue(self: *Checker, expression: *const ast.Expr) error{OutOfMemory}!Type {
        const match = expression.kind.result_match;
        const subject = try self.checkExpr(match.value);
        const descriptor = self.facts.table.desc(subject);
        if (descriptor != .typed_result and descriptor != .result) return self.unsupportedTypeExpr(expression, "this match subject");
        const module = if (match.module) |alias| blk: {
            const binding = self.lookup(alias) orelse return self.unsupportedTypeExpr(expression, "this error match namespace");
            if (binding.ref != .module) return self.unsupportedTypeExpr(expression, "this error match namespace");
            break :blk binding.ref.module;
        } else self.module;
        const family_type = if (descriptor == .typed_result) descriptor.typed_result.failure else blk: {
            if (match.module == null and std.mem.eql(u8, match.family, "AssertionError"))
                break :blk try self.facts.table.assertionError(self.arena);
            const index = self.module_types[module].get(match.family) orelse return self.unsupportedTypeExpr(expression, "this error match pattern");
            break :blk try self.resolveDecl(index, expression.span);
        };
        const failure_descriptor = self.facts.table.desc(family_type);
        if (failure_descriptor != .error_family) return self.unsupportedTypeExpr(expression, "this error match pattern");
        const family = failure_descriptor.error_family;
        const variant_index = errorVariantIndex(family, match.variant) orelse return self.unsupportedTypeExpr(expression, "this error match pattern");
        if (((family.module != null or match.module != null) and family.module != module) or !std.mem.eql(u8, family.name, match.family)) return self.unsupportedTypeExpr(expression, "this error match pattern");
        const variant = family.variants[variant_index];
        if (match.module != null) {
            const index = self.module_types[module].get(match.family) orelse return self.unsupportedTypeExpr(expression, "this error match pattern");
            if (!self.type_decls.items[index].exported) return self.unsupportedTypeExpr(expression, "this error match pattern");
        }
        const literal_indexes = try self.arena.alloc(u32, match.literals.len);
        for (match.literals, 0..) |literal, i| {
            for (match.fields) |field| if (std.mem.eql(u8, field.name, literal.name)) {
                const duplicate = if (field.span.start > literal.span.start) field.span else literal.span;
                try self.err("check.pattern-field", "duplicate pattern field", duplicate, "duplicate pattern field");
                return .poison;
            };
            for (match.literals[0..i]) |previous| if (std.mem.eql(u8, previous.name, literal.name)) {
                try self.err("check.pattern-field", "duplicate pattern field", literal.span, "duplicate pattern field");
                return .poison;
            };
            const position = for (variant.fields, 0..) |field, j| {
                if (std.mem.eql(u8, field.name, literal.name)) break j;
            } else return self.unsupportedTypeExpr(expression, "this error field pattern");
            literal_indexes[i] = @intCast(position);
            const expected = variant.fields[position].ty;
            const actual = try self.checkExprExpected(literal.value, expected);
            try self.mismatch(literal.value.span, expected, actual);
        }
        var fields: std.ArrayList(BindingField) = .empty;
        const failure_type = blk: {
            try self.pushScope();
            defer self.popScope();
            if (!try self.bindVariantFields(expression, variant, match.fields, &fields)) return .poison;
            break :blk try self.checkExpr(match.failure);
        };
        const otherwise = try self.checkExpr(match.otherwise);
        try self.mismatch(match.otherwise.span, failure_type, otherwise);
        try self.facts.result_value_matches.put(self.arena, expression, .{ .literal_indexes = literal_indexes, .family = family_type, .variant = @intCast(variant_index), .fields = try fields.toOwnedSlice(self.arena) });
        return failure_type;
    }

    fn unsupportedTypeExpr(self: *Checker, expression: *const ast.Expr, what: []const u8) error{OutOfMemory}!Type {
        try self.unsupported(expression.span, what);
        return .poison;
    }

    fn checkBindingFields(self: *Checker, fields: []const ast.BindingField, ty: Type, span: Span) error{OutOfMemory}!void {
        if (ty == .poison) return self.poisonBindingFields(fields);
        std.debug.assert(!self.facts.table.isOpen(ty));
        const view = self.facts.table.view();
        if (!view.isRecord(ty)) {
            try self.err("check.destructure-type", "record destructuring requires a record value", span, "record destructuring requires a record value");
            return self.poisonBindingFields(fields);
        }
        for (fields, 0..) |*field, i| {
            for (fields[0..i]) |previous| {
                if (std.mem.eql(u8, previous.name, field.name)) try self.err("check.destructure-field", "duplicate destructured field", field.span, "duplicate destructured field");
            }
            const index = view.field(ty, field.name) orelse {
                try self.err("check.destructure-field", "unknown destructured field", field.span, "unknown destructured field");
                try self.poisonBindingFields(field[0..1]);
                continue;
            };
            const field_ty = view.desc(ty).record[index].ty;
            try self.facts.binding_fields.put(self.arena, field, .{ .index = index, .ty = field_ty });
            if (field.target == .record) try self.checkBindingFields(field.target.record, field_ty, field.span);
        }
    }

    fn poisonBindingFields(self: *Checker, fields: []const ast.BindingField) error{OutOfMemory}!void {
        for (fields) |*field| {
            try self.facts.binding_fields.put(self.arena, field, .{ .index = 0, .ty = .poison });
            if (field.target == .record) try self.poisonBindingFields(field.target.record);
        }
    }

    fn declareBindingFields(self: *Checker, fields: []const ast.BindingField, mutable: bool, missing_contract: bool) error{OutOfMemory}!void {
        for (fields) |*field| {
            const fact = self.facts.binding_fields.getPtr(field) orelse continue;
            switch (field.target) {
                .name => |name| if (name) |binding| {
                    const ty = fact.ty;
                    const ref = try self.declare(binding, ty, mutable, field.span);
                    const scope = &self.scopes.items[self.scopes.items.len - 1];
                    scope.items[scope.items.len - 1].missing_collection_contract = !mutable and missing_contract;
                    self.facts.binding_fields.getPtr(field).?.ref = ref;
                },
                .record => |nested| try self.declareBindingFields(nested, mutable, missing_contract),
            }
        }
    }

    /// Checks `block` with the facts `cond` proves when it is `outcome`.
    fn displayConversion(self: *Checker, span: Span, ty: Type, place: []const u8) error{OutOfMemory}!void {
        const descriptor = self.facts.table.desc(ty);
        if (descriptor == .enumeration and descriptor.enumeration.wire_values != null) return self.unsupported(span, "displaying a Str-backed enum");
        const shown = try self.typeName(ty);
        if (self.facts.table.view().isUnion(ty)) {
            const first = try self.typeName(self.facts.table.view().desc(ty).@"union"[0]);
            return self.diags.add(.{
                .code = "check.union-narrow",
                .message = try self.diags.fmt("{s} must be narrowed to one member before this conversion", .{shown}),
                .span = span,
                .label = try self.diags.fmt("this value is {s}", .{shown}),
                .note = try self.diags.fmt("test it (`if value is {s} {{ ... }}`) or match it with one `name is Member` arm per member", .{first}),
            });
        }
        try self.err(
            "check.display-conversion",
            try self.diags.fmt("value of type `{s}` cannot be displayed {s} {s}", .{ shown, if (std.mem.eql(u8, place, "print")) "by" else "in", place }),
            span,
            try self.diags.fmt("this value is `{s}`", .{shown}),
        );
    }

    fn activateNullGuard(self: *Checker, condition_expr: *const ast.Expr, outcome: bool) void {
        const function = self.ctx.func orelse return;
        const condition_expr_unwrapped = unparen(condition_expr);
        if (condition_expr_unwrapped.kind != .binary) return;
        const binary = condition_expr_unwrapped.kind.binary;
        if (!binary.op.isEquality() or (binary.op == .ne) != outcome) return;
        const subject = if (binary.rhs.kind == .null) binary.lhs else if (binary.lhs.kind == .null) binary.rhs else return;
        if (subject.kind != .name) return;
        const binding = self.lookup(subject.kind.name) orelse return;
        if (binding.ref != .local) return;
        const source = self.facts.types[subject.id];
        if (self.facts.table.desc(source) != .variable) return;
        self.scoped_null_guard = .{
            .function = function,
            .condition = condition_expr.id,
            .source = source,
            .comparison = .{ .subject = subject, .present_outcome = outcome },
            .subject_on_left = binary.rhs.kind == .null,
        };
    }

    fn checkBlockAssuming(self: *Checker, block: *const ast.Block, cond: *const ast.Expr, outcome: bool, site: enum { if_branch, other }) error{OutOfMemory}!void {
        try self.pushScope();
        defer self.popScope();
        try self.assume(cond, outcome);
        const saved = self.scoped_null_guard;
        defer self.scoped_null_guard = saved;
        if (site == .if_branch) self.activateNullGuard(cond, outcome);
        try self.checkBlock(block);
    }

    fn condition(self: *Checker, cond: *const ast.Expr, code: []const u8) error{OutOfMemory}!void {
        self.producer_contracts_required = true;
        const saved = self.implicit_path_condition;
        defer self.implicit_path_condition = saved;
        const operand = unparen(cond);
        self.implicit_path_condition = if (operand.kind == .method and self.ctx.kind != .pure) operand.id else null;
        const ty = try self.checkExpr(cond);
        if (self.facts.table.isOpen(ty)) {
            if (self.facts.table.desc(ty) != .variable) return self.unsupported(cond.span, "a boolean use of an inferred compound type");
            try self.unifyTypes(ty, .bool, cond.span);
            self.facts.types[cond.id] = .bool;
            return;
        }
        if (ty == .bool or ty == .poison) return;
        if (self.facts.table.desc(ty) == .result) return self.unsupported(cond.span, "a `Result` condition");
        if (std.mem.eql(u8, code, "check.listcomp-condition")) {
            try self.err(code, "comprehension condition must be Bool or Status", cond.span, "comprehension condition must be Bool or Status");
        } else {
            const label = try self.diags.fmt("found {s}", .{try self.typeName(ty)});
            try self.err(code, "condition must be Bool or Status", cond.span, label);
        }
    }

    fn checkCommand(self: *Checker, stmt: *const ast.Stmt, cmd: ast.Command) error{OutOfMemory}!void {
        if (cmd.kind == .run and self.facts.table.desc(self.ctx.ret) == .typed_result) return self.unsupported(stmt.span, "a command in a typed Result callable");
        if (self.ctx.kind == .pure) {
            try self.diags.add(.{
                .phase = phase_purity,
                .code = "check.pure-command",
                .message = "commands are not allowed in pure functions",
                .span = stmt.span,
                .label = "commands are not allowed in pure functions",
            });
            if (cmd.kind == .run) {
                const message = "a statement-position `Result[Unit]` propagates its failure, which requires a Result-returning context";
                try self.err("check.try-context", message, stmt.span, message);
            }
        }
        if (cmd.kind == .run and self.ctx.in_defer) return self.unsupported(stmt.span, "a command in a defer block");
        if (cmd.kind == .run) {
            try self.noteInferredFailure(.ordinary, stmt.span);
            try self.requireEffect(.process, stmt.span, "`run` requires the `process` effect");
            try self.requireEffect(.@"error", stmt.span, "statement failure propagation requires the `error` effect");
        }
        for (cmd.words) |word| {
            if (cmd.kind != .run) {
                const text = self.source.slice(word.span);
                switch (word.bare) {
                    .other => {},
                    .ident => if (self.lookup(text) != null) {
                        const message = "bare identifiers in print are ambiguous; use `$ident` to dereference or `\"text\"` for a literal";
                        try self.diags.add(.{
                            .code = "check.bare-print-ident",
                            .message = message,
                            .span = word.span,
                            .label = message,
                            .help = try self.diags.fmt("use `$` shorthand -> ${s}", .{text}),
                        });
                        continue;
                    },
                    .hyphenated => {
                        try self.diags.add(.{
                            .code = "check.bare-print-ident",
                            .message = "bare words in print should be quoted string literals",
                            .span = word.span,
                            .label = "hyphenated bare words in print are ambiguous; use `\"text\"` for a literal",
                            .help = try self.diags.fmt("quote as string literal -> \"{s}\"", .{text}),
                        });
                        continue;
                    },
                    .dotted => {
                        const message = "field access and indexing in print require `$`; use `$ident.field` or `${expr}`";
                        try self.diags.add(.{
                            .code = "check.bare-print-ident",
                            .message = message,
                            .span = word.span,
                            .label = message,
                            .help = try self.diags.fmt("use `$` shorthand -> ${s}", .{text}),
                        });
                        continue;
                    },
                }
            }
            for (word.parts) |part| switch (part) {
                .text => {},
                .value => |e| {
                    const ty = try self.checkExpr(e);
                    if (self.facts.table.isOpen(ty)) {
                        if (cmd.kind == .print and self.facts.table.desc(ty) == .variable and self.ctx.func != null) {
                            try self.recordDisplayRequirement(e, ty, .print);
                            continue;
                        }
                        try self.unsupported(e.span, "display of an inferred type");
                        continue;
                    }
                    if (ty == .poison or ty.isDisplayable()) continue;
                    if (cmd.kind == .run or word.parts.len != 1) {
                        try self.unsupported(e.span, "this command argument type");
                        continue;
                    }
                    try self.displayConversion(word.span, ty, "print");
                },
            };
        }
    }

    // Constants --------------------------------------------------------------

    /// Declares a block's constants before its statements, since a constant
    /// is visible throughout its scope, and prepares each one. Preparation
    /// happens here, during checking, so an invalid constant rejects the
    /// whole program before anything runs.
    fn hoistConstants(self: *Checker, stmts: []const *const ast.Stmt) error{OutOfMemory}!void {
        const first = self.constants.items.len;
        for (stmts) |stmt| {
            const l = switch (stmt.kind) {
                .let => |l| l,
                else => continue,
            };
            if (!l.constant) continue;
            const index: u32 = @intCast(self.constants.items.len);
            const declared: ?Type = if (l.ty) |annotation| try self.resolveType(annotation) else null;
            try self.constants.append(self.arena, .{ .stmt = stmt, .declared = declared });
            try self.facts.constants.append(self.arena, .{ .int = 0 });
            try self.const_index.put(self.arena, stmt, index);
            const name = l.name orelse continue;
            const scope = &self.scopes.items[self.scopes.items.len - 1];
            for (scope.items) |b| {
                if (std.mem.eql(u8, b.name, name)) {
                    try self.err("check.duplicate-name", "duplicate name in scope", stmt.span, "duplicate name in scope");
                    break;
                }
            }
            try scope.append(self.arena, .{ .name = name, .ref = .{ .constant = index }, .ty = .poison, .mutable = false, .exported = l.exported });
        }
        const saved = self.hoisting;
        defer self.hoisting = saved;
        self.hoisting = stmts;
        for (first..self.constants.items.len) |i| try self.prepareConstant(@intCast(i));
    }

    /// Whether `name` is a runtime binding the block declares before `at`.
    /// Constants are prepared at block entry, but XSH resolves their names
    /// where they are written.
    fn declaredEarlier(self: *Checker, name: []const u8, at: u32) bool {
        for (self.hoisting) |stmt| {
            if (stmt.span.start >= at) return false;
            const l = switch (stmt.kind) {
                .let => |l| l,
                else => continue,
            };
            if (!l.constant and l.name != null and std.mem.eql(u8, l.name.?, name)) return true;
        }
        return false;
    }

    /// Prepares one declared constant and reports why it failed. As in XSH,
    /// only a success is remembered: each constant that depends on a failed
    /// one reports that failure again.
    fn prepareConstant(self: *Checker, index: u32) error{OutOfMemory}!void {
        if (self.constants.items[index].state == .ready) return;
        switch (try self.constDeclaration(index)) {
            .value => {},
            .failed => |f| {
                self.constants.items[index].state = .failed;
                if (f.typecheck_reports and std.meta.eql(f.span, self.constants.items[index].stmt.kind.let.value.span)) return;
                const label = if (std.mem.eql(u8, f.code, "check.const")) "constant preparation failed" else "unsupported";
                try self.diags.add(.{ .phase = phase_constants, .code = f.code, .message = f.message, .span = f.span, .label = label });
            },
        }
    }

    fn constDeclaration(self: *Checker, index: u32) error{OutOfMemory}!ConstResult {
        const c = &self.constants.items[index];
        switch (c.state) {
            .ready => return .{ .value = self.facts.constants.items[index] },
            .active => return .{ .failed = .{ .span = c.stmt.span, .message = "constant dependency cycle" } },
            .pending, .failed => {},
        }
        const before = c.state;
        c.state = .active;
        const expr = c.stmt.kind.let.value;
        if (c.declared) |declared| if (containsAny(self.facts.table, declared, 0)) {
            c.state = before;
            return .{ .failed = .{ .span = c.stmt.span, .message = "const requires a concrete data type" } };
        };
        var result: ConstResult = result: {
            if (c.declared) |declared| if (self.isList(declared) and self.itemOf(declared) == .uint and expr.kind == .list) {
                var values: std.ArrayList(u64) = .empty;
                for (expr.kind.list) |item| {
                    const value = try self.constExpr(item, 0);
                    if (value == .failed) break :result value;
                    const integer: u64 = switch (value.value) {
                        .uint => |number| number,
                        .int => |number| if (number >= 0) @intCast(number) else break :result .{ .failed = .{ .span = item.span, .message = "constant value does not match its expected type" } },
                        else => break :result .{ .failed = .{ .span = item.span, .message = "constant value does not match its expected type" } },
                    };
                    try values.append(self.arena, integer);
                }
                break :result .{ .value = .{ .uint_list = .{ .ty = declared, .values = try values.toOwnedSlice(self.arena) } } };
            };
            if (expr.kind == .variant and c.declared != null) {
                const ty = self.facts.table.view().present(c.declared.?);
                if (self.facts.table.desc(ty) == .enumeration) {
                    for (self.facts.table.desc(ty).enumeration.variants, 0..) |variant, i| {
                        if (std.mem.eql(u8, variant, expr.kind.variant)) break :result .{ .value = .{ .enum_value = .{ .ty = ty, .index = @intCast(i) } } };
                    }
                }
            }
            break :result if (c.declared) |expected| try self.constExprAs(expr, expected, 0) else try self.constExpr(expr, 0);
        };
        if (c.declared == .uint and result == .value and result.value == .int) {
            const value = result.value.int;
            result = if (value < 0) .{ .failed = .{ .span = expr.span, .message = "constant value does not match its expected type" } } else .{ .value = .{ .uint = @intCast(value) } };
        }
        if (result == .value and result.value == .record) {
            if (c.declared) |ty| if (ty != result.value.record.ty) {
                result = .{ .failed = .{ .span = expr.span, .code = "zxsh.unsupported", .message = "a constant record requiring a type conversion" } };
            };
        }
        const done = &self.constants.items[index];
        switch (result) {
            .value => |v| {
                done.state = .ready;
                done.ty = done.declared orelse v.typeOf();
                self.facts.constants.items[index] = v;
            },
            .failed => done.state = before,
        }
        return result;
    }

    fn constMap(self: *Checker, e: *const ast.Expr, expected: Type, depth: u32) error{OutOfMemory}!ConstResult {
        const unsupported_form: ConstResult = .{ .failed = .{ .span = e.span, .code = "zxsh.unsupported", .message = "this constant form is not supported by zxsh yet" } };
        const map = self.facts.table.desc(expected).map;
        var entries: std.ArrayList(ConstValue) = .empty;
        switch (e.kind) {
            .map => |items| for (items) |item| {
                const key = try self.constExprAs(item.key, map.key, depth + 1);
                if (key == .failed) return key;
                const value = try self.constExprAs(item.value, map.value, depth + 1);
                if (value == .failed) return value;
                if (key.value.typeOf() != map.key or value.value.typeOf() != map.value) return unsupported_form;
                try entries.append(self.arena, key.value);
                try entries.append(self.arena, value.value);
            },
            .record => |fields| for (fields) |field| {
                if (map.key != .str) return unsupported_form;
                const value = try self.constExprAs(field.value, map.value, depth + 1);
                if (value == .failed) return value;
                if (value.value.typeOf() != map.value) return unsupported_form;
                try entries.append(self.arena, .{ .str = field.name });
                try entries.append(self.arena, value.value);
            },
            .record_spread => |items| for (items) |item| switch (item) {
                .field => |field| {
                    if (map.key != .str) return unsupported_form;
                    const value = try self.constExprAs(field.value, map.value, depth + 1);
                    if (value == .failed) return value;
                    if (value.value.typeOf() != map.value) return unsupported_form;
                    try entries.append(self.arena, .{ .str = field.name });
                    try entries.append(self.arena, value.value);
                },
                .spread => |spread| {
                    const value = try self.constExpr(spread.value, depth + 1);
                    if (value == .failed) return value;
                    if (value.value != .map or value.value.map.ty != expected) return unsupported_form;
                    try entries.appendSlice(self.arena, value.value.map.entries);
                },
            },
            else => return self.constExpr(e, depth + 1),
        }
        return .{ .value = .{ .map = .{ .ty = expected, .entries = try entries.toOwnedSlice(self.arena) } } };
    }

    fn constExprAs(self: *Checker, e: *const ast.Expr, expected: Type, depth: u32) error{OutOfMemory}!ConstResult {
        self.const_steps += 1;
        if (depth > max_const_depth or self.const_steps > max_const_steps) return .{ .failed = .{ .span = e.span, .message = "constant preparation limit exceeded" } };
        const descriptor = self.facts.table.desc(expected);
        if (descriptor == .optional) {
            if (e.kind == .null) return .{ .value = .{ .optional = .{ .ty = expected, .value = null } } };
            const item = if (e.kind == .name or e.kind == .field) try self.constExpr(e, depth + 1) else try self.constExprAs(e, descriptor.optional, depth + 1);
            if (item == .failed) return item;
            if (item.value == .optional and item.value.optional.ty == expected) return item;
            if (item.value.typeOf() != descriptor.optional) return item;
            const stored = try self.arena.create(ConstValue);
            stored.* = item.value;
            return .{ .value = .{ .optional = .{ .ty = expected, .value = stored } } };
        }
        if (setConstructor(e) != null and self.lookup("set") == null) return self.constSet(e, expected, depth);
        if (self.facts.table.desc(expected) == .map and (e.kind == .map or e.kind == .record or e.kind == .record_spread)) return self.constMap(e, expected, depth);
        if (e.kind == .list and self.isList(expected)) {
            if (e.kind.list.len == 0) return .{ .value = .{ .list = .{ .ty = expected, .values = &.{} } } };
            const item_type = self.itemOf(expected);
            var mixed = false;
            var first: ?Type = null;
            var mismatched = false;
            for (e.kind.list) |item| {
                const value = try self.constExpr(item, depth + 1);
                if (value == .failed) return value;
                const ty = value.value.typeOf();
                if (first) |previous| {
                    if (ty != previous) mixed = true;
                } else first = ty;
                if (ty != item_type) mismatched = true;
            }
            if (mixed and mismatched) return .{ .failed = .{ .span = e.span, .message = "constant value does not match its expected type", .typecheck_reports = true } };
        }
        if (e.kind == .record and self.facts.table.view().isRecord(expected)) {
            const fields = self.facts.table.view().desc(expected).record;
            if (e.kind.record.len == fields.len) {
                const values = try self.arena.alloc(?ConstValue, fields.len);
                @memset(values, null);
                for (e.kind.record) |field| {
                    const index = self.facts.table.view().field(expected, field.name) orelse return self.constExpr(e, depth);
                    if (values[index] != null) return self.constExpr(e, depth);
                    const item = try self.constExprAs(field.value, fields[index].ty, depth + 1);
                    if (item == .failed) return item;
                    if ((!item.value.typeOf().isScalar() and item.value != .list and item.value != .record and item.value != .optional) or item.value.typeOf() != fields[index].ty) return self.constExpr(e, depth);
                    values[index] = item.value;
                }
                const result = try self.arena.alloc(ConstValue, fields.len);
                for (values, result) |value, *slot| slot.* = value.?;
                return .{ .value = .{ .record = .{ .ty = expected, .values = result } } };
            }
        }
        const result = try self.constExpr(e, depth);
        if (result == .value and result.value.typeOf() != expected and (e.kind == .name or e.kind == .field)) {
            return .{ .failed = .{ .span = e.span, .message = "constant reference does not match its expected type" } };
        }
        return result;
    }

    fn constSet(self: *Checker, e: *const ast.Expr, expected: ?Type, depth: u32) error{OutOfMemory}!ConstResult {
        const outside: ConstResult = .{ .failed = .{ .span = e.span, .message = "expression is outside the bounded constant data subset" } };
        if (setConstructor(e) != .from) return outside;
        const expression = unparen(unparen(e).kind.method.args[0]);
        const expected_item = self.setContext(expected);
        const expected_list = if (expected_item) |item| try self.listOf(item) else null;
        const input = if (expected_list != null and expression.kind == .list) input: {
            const item = expected_item.?;
            const values = try self.arena.alloc(ConstValue, expression.kind.list.len);
            for (expression.kind.list, values) |value, *out| {
                const constant = try self.constExpr(value, depth + 1);
                if (constant == .failed) return constant;
                out.* = if (item == .uint and constant.value == .int and constant.value.int >= 0)
                    .{ .uint = @intCast(constant.value.int) }
                else
                    constant.value;
                if (out.typeOf() != item) return .{ .failed = .{ .span = value.span, .message = "constant value does not match its expected type" } };
            }
            break :input ConstValue{ .list = .{ .ty = expected_list.?, .values = values } };
        } else input: {
            const constant = try self.constExpr(expression, depth + 1);
            if (constant == .failed) return constant;
            if (constant.value != .list) return outside;
            if (expected_list != null and constant.value.typeOf() != expected_list.?) return .{ .failed = .{
                .span = expression.span,
                .message = if (expression.kind == .name) "constant reference does not match its expected type" else "constant value does not match its expected type",
            } };
            break :input constant.value;
        };
        const list = input.list;
        const element = self.itemOf(list.ty);
        if (!element.isSetItem()) return outside;
        return .{ .value = .{ .set = .{ .ty = try self.facts.table.set(self.arena, element), .list = list.ty, .values = list.values } } };
    }

    fn constExpr(self: *Checker, e: *const ast.Expr, depth: u32) error{OutOfMemory}!ConstResult {
        self.const_steps += 1;
        if (depth > max_const_depth or self.const_steps > max_const_steps) {
            return .{ .failed = .{ .span = e.span, .message = "constant preparation limit exceeded" } };
        }
        const outside: ConstResult = .{ .failed = .{ .span = e.span, .message = "expression is outside the bounded constant data subset" } };
        const unsupported_form: ConstResult = .{ .failed = .{ .span = e.span, .code = "zxsh.unsupported", .message = "this constant form is not supported by zxsh yet" } };
        const invalid: ConstResult = .{ .failed = .{ .span = e.span, .message = "invalid constant operation or arithmetic overflow" } };
        switch (e.kind) {
            .int => |v| return .{ .value = .{ .int = v } },
            .float => |v| return .{ .value = .{ .float = v } },
            .uint => |v| return .{ .value = .{ .uint = v } },
            .duration => |v| return .{ .value = .{ .duration = v } },
            .regex => |v| return .{ .value = .{ .regex = v } },
            .string => |v| return .{ .value = .{ .str = v } },
            .bytes => |v| return .{ .value = .{ .bytes = v } },
            .path => |v| return .{ .value = .{ .path = v } },
            .boolean => |v| return .{ .value = .{ .boolean = v } },
            .null => return .{ .value = .null },
            .paren => |inner| return self.constExpr(inner, depth + 1),
            .name => |name| {
                const binding = (if (self.const_default_module) |module| binding: {
                    const bindings = if (module == self.scope_module) self.scopes.items[0].items else self.module_top[module];
                    for (bindings) |candidate| if (std.mem.eql(u8, candidate.name, name)) break :binding candidate;
                    break :binding null;
                } else self.lookup(name)) orelse return .{ .failed = .{
                    .span = e.span,
                    .message = if (self.declaredEarlier(name, e.span.start))
                        "const cannot reference a runtime binding"
                    else
                        "const reference must resolve to a const declaration",
                } };
                return switch (binding.ref) {
                    .constant => |index| self.constDeclaration(index),
                    .local, .global => .{ .failed = .{ .span = e.span, .message = "const cannot reference a runtime binding" } },
                    .module, .callable => .{ .failed = .{ .span = e.span, .message = "expression is outside the bounded constant data subset" } },
                };
            },
            .field => |field| {
                if (field.access == .guarded) return unsupported_form;
                if (self.facts.builtins[e.id] == .module_member and self.facts.refs[e.id] == .constant) {
                    return self.constDeclaration(self.facts.refs[e.id].constant);
                }
                if (field.target.kind == .name) {
                    if (self.lookup(field.target.kind.name)) |binding| if (binding.ref == .module) {
                        for (self.module_top[binding.ref.module]) |member| {
                            if (member.exported and member.ref == .constant and std.mem.eql(u8, member.name, field.name)) return self.constDeclaration(member.ref.constant);
                        }
                        return unsupported_form;
                    };
                }
                const target = try self.constExpr(field.target, depth + 1);
                if (target == .failed) return target;
                if (target.value != .record) return outside;
                const record = target.value.record;
                const index = self.facts.table.view().field(record.ty, field.name) orelse return outside;
                return .{ .value = record.values[index] };
            },
            .record => |fields| {
                const field_types = try self.arena.alloc(types.Field, fields.len);
                const values = try self.arena.alloc(ConstValue, fields.len);
                for (fields, field_types, values) |field, *field_type, *slot| {
                    const item = try self.constExpr(field.value, depth + 1);
                    if (item == .failed) return item;
                    if (!item.value.typeOf().isScalar() and item.value != .list and item.value != .record) return unsupported_form;
                    field_type.* = .{ .name = field.name, .ty = item.value.typeOf() };
                    slot.* = item.value;
                }
                const ty = (try self.facts.table.record(self.arena, field_types)) orelse return outside;
                if (ty == .poison) return outside;
                const sorted = try self.arena.alloc(ConstValue, fields.len);
                for (fields, values) |field, value| sorted[self.facts.table.view().field(ty, field.name).?] = value;
                return .{ .value = .{ .record = .{ .ty = ty, .values = sorted } } };
            },
            .list => |items| {
                if (items.len == 0) return .{ .failed = .{ .span = e.span, .message = "constant containers require concrete type context" } };
                const values = try self.arena.alloc(ConstValue, items.len);
                for (items, values) |item, *slot| {
                    const result = try self.constExpr(item, depth + 1);
                    if (result == .failed) return result;
                    if (!result.value.typeOf().isScalar() and result.value != .record and result.value != .list) return unsupported_form;
                    slot.* = result.value;
                }
                const item_type = values[0].typeOf();
                for (values[1..]) |value| if (value.typeOf() != item_type) return unsupported_form;
                const ty = (try self.listOf(item_type)) orelse return unsupported_form;
                return .{ .value = .{ .list = .{ .ty = ty, .values = values } } };
            },
            .unary => |u| {
                const operand = switch (try self.constExpr(u.operand, depth + 1)) {
                    .value => |v| v,
                    .failed => |f| return .{ .failed = f },
                };
                return switch (u.op) {
                    .neg => if (operand == .int) .{ .value = .{ .int = std.math.negate(operand.int) catch return outside } } else if (operand == .uint) .{ .value = .{ .int = -@as(i64, @intCast(operand.uint)) } } else if (operand == .float) .{ .value = .{ .float = -operand.float } } else outside,
                    .not => if (operand == .boolean) .{ .value = .{ .boolean = !operand.boolean } } else outside,
                };
            },
            .binary => |b| {
                const lhs = switch (try self.constExpr(b.lhs, depth + 1)) {
                    .value => |v| v,
                    .failed => |f| return .{ .failed = f },
                };
                const rhs = switch (try self.constExpr(b.rhs, depth + 1)) {
                    .value => |v| v,
                    .failed => |f| return .{ .failed = f },
                };
                if (b.op.isEquality()) {
                    if (lhs == .optional or rhs == .optional) {
                        const optional = if (lhs == .optional) lhs.optional else rhs.optional;
                        const other = if (lhs == .optional) rhs else lhs;
                        const same = if (other == .null)
                            optional.value == null
                        else if (other == .optional) same: {
                            if (optional.ty != other.optional.ty) return .{ .failed = .{ .span = e.span, .message = "constant equality operands have incompatible types" } };
                            if (optional.value == null or other.optional.value == null) break :same optional.value == null and other.optional.value == null;
                            break :same constantScalarEqual(optional.value.?.*, other.optional.value.?.*) orelse return unsupported_form;
                        } else same: {
                            if (self.facts.table.desc(optional.ty).optional != other.typeOf()) return .{ .failed = .{ .span = e.span, .message = "constant equality operands have incompatible types" } };
                            if (optional.value == null) break :same false;
                            break :same constantScalarEqual(optional.value.?.*, other) orelse return unsupported_form;
                        };
                        return .{ .value = .{ .boolean = if (b.op == .eq) same else !same } };
                    }
                    if (std.meta.activeTag(lhs) != std.meta.activeTag(rhs) and !((lhs == .int or lhs == .uint) and (rhs == .int or rhs == .uint))) {
                        return .{ .failed = .{ .span = e.span, .message = "constant equality operands have incompatible types" } };
                    }
                    if ((lhs == .int or lhs == .uint) and (rhs == .int or rhs == .uint)) {
                        const left = if (lhs == .int) lhs.int else @as(i64, @intCast(lhs.uint));
                        const right = if (rhs == .int) rhs.int else @as(i64, @intCast(rhs.uint));
                        const same = left == right;
                        return .{ .value = .{ .boolean = if (b.op == .eq) same else !same } };
                    }
                    if (lhs == .list and lhs.list.ty != rhs.list.ty) {
                        return .{ .failed = .{ .span = e.span, .message = "constant equality operands have incompatible types" } };
                    }
                    const same = switch (lhs) {
                        .regex => return outside,
                        .record, .set, .map => return unsupported_form,
                        .list => |v| constantListEqual(v.values, rhs.list.values, 0) orelse return unsupported_form,
                        .uint_list => |v| std.mem.eql(u64, v.values, rhs.uint_list.values),
                        else => constantScalarEqual(lhs, rhs) orelse return unsupported_form,
                    };
                    return .{ .value = .{ .boolean = if (b.op == .eq) same else !same } };
                }
                return if (try self.foldConstant(b.op, lhs, rhs)) |v| .{ .value = v } else invalid;
            },
            .method => |method| {
                if (method.receiver.kind == .name) if (self.lookup(method.receiver.kind.name)) |binding| {
                    if (binding.ref == .module) {
                        if (self.module_types[binding.ref.module].get(method.name)) |index| {
                            if (self.type_decls.items[index].exported) return self.constRecordConstructor(e, index, method.args, method.named, depth);
                        }
                    }
                };
                if (setConstructor(e) == null or self.lookup("set") != null) return outside;
                return self.constSet(e, null, depth);
            },
            .fstring, .fpath, .if_expr, .if_let_expr, .result_match, .result_match_values, .scalar_match, .error_context, .block, .collect, .collect_stream, .take_stream, .aggregate_pipeline, .sort_pipeline, .count_pipeline, .key_pipeline, .shape_pipeline, .parallel_pipeline, .fold_pipeline, .reduce_by, .table_print, .buffer_adapter, .pipeline, .recovery, .retry_delays, .@"try", .index, .slice, .spread, .named_spread => return outside,
            .record_spread, .record_update, .map, .is_type, .is_result, .path_conversion, .text_conversion, .variant, .variant_payload => return unsupported_form,
            .call => |call| {
                if (try self.enumConstructor(call.callee, e.span)) |constructor| {
                    if (call.named.len != 0 or call.args.len != constructor.fields.len) return unsupported_form;
                    const payload = try self.arena.alloc(ConstValue, call.args.len);
                    for (call.args, constructor.fields, payload) |arg, ty, *item| {
                        const result = try self.constExprAs(arg, ty, depth + 1);
                        if (result == .failed) return result;
                        item.* = result.value;
                    }
                    return .{ .value = .{ .enum_value = .{ .ty = constructor.ty, .index = constructor.variant, .payload = payload } } };
                }
                // A call to a declared function is outside the constant
                // subset. Other callees, such as constructors, may be inside
                // it and are not implemented.
                if (self.moduleFuncs().contains(call.callee)) return outside;
                if (self.module_types[self.module].get(call.callee)) |index| {
                    if (self.lookup(call.callee) != null) return unsupported_form;
                    return self.constRecordConstructor(e, index, call.args, call.named, depth);
                }
                return .{ .failed = .{
                    .span = e.span,
                    .message = "this constant form is not supported by zxsh yet",
                    .code = "zxsh.unsupported",
                } };
            },
        }
    }

    fn constRecordConstructor(self: *Checker, e: *const ast.Expr, index: u32, args: []const *ast.Expr, named: []const ast.NamedArg, depth: u32) error{OutOfMemory}!ConstResult {
        const unsupported_form: ConstResult = .{ .failed = .{ .span = e.span, .code = "zxsh.unsupported", .message = "this constant form is not supported by zxsh yet" } };
        const outside: ConstResult = .{ .failed = .{ .span = e.span, .message = "expression is outside the bounded constant data subset" } };
        const ty = try self.resolveDecl(index, e.span);
        const schema = self.type_decls.items[index].schema orelse return unsupported_form;
        if (ty == .poison) return unsupported_form;
        const fields = self.facts.table.view().desc(ty).record;
        const values = try self.arena.alloc(?ConstValue, fields.len);
        @memset(values, null);
        var spread_index: usize = 0;
        var positional_index: usize = 0;
        var named_index: usize = 0;
        while (spread_index < args.len or named_index < named.len) {
            if (named_index == named.len or (spread_index < args.len and args[spread_index].span.start < named[named_index].span.start)) {
                const argument = args[spread_index];
                spread_index += 1;
                if (argument.kind == .named_spread) {
                    const result = try self.constExpr(argument.kind.named_spread, depth + 1);
                    if (result == .failed) return result;
                    if (result.value != .record) return outside;
                    const record = result.value.record;
                    const source_fields = self.facts.table.view().desc(record.ty).record;
                    for (source_fields, record.values) |field, item| {
                        const field_index = self.facts.table.view().field(ty, field.name) orelse return outside;
                        if (values[field_index] != null or item.typeOf() != fields[field_index].ty) return outside;
                            values[field_index] = item;
                    }
                } else {
                    if (positional_index >= schema.len) return unsupported_form;
                    const field = schema[positional_index];
                    positional_index += 1;
                    const field_index = self.facts.table.view().field(ty, field.name).?;
                    if (values[field_index] != null) return outside;
                    const result = try self.constExprAs(argument, field.ty, depth + 1);
                    if (result == .failed) return result;
                    if (result.value.typeOf() != field.ty) return unsupported_form;
                    values[field_index] = result.value;
                }
            } else {
                const arg = named[named_index];
                named_index += 1;
                const field_index = self.facts.table.view().field(ty, arg.name) orelse return unsupported_form;
                if (values[field_index] != null) return outside;
                const item = try self.constExprAs(arg.value, fields[field_index].ty, depth + 1);
                if (item == .failed) return item;
                if (item.value.typeOf() != fields[field_index].ty) return unsupported_form;
                values[field_index] = item.value;
            }
        }
        for (schema) |field| {
            const field_index = self.facts.table.view().field(ty, field.name).?;
            if (values[field_index] != null) continue;
            const default = field.default orelse return unsupported_form;
            const previous_module = self.const_default_module;
            self.const_default_module = self.type_decls.items[index].module;
            const prepared = self.constExprAs(default, field.ty, depth + 1) catch |failure| {
                self.const_default_module = previous_module;
                return failure;
            };
            self.const_default_module = previous_module;
            if (prepared == .failed) return prepared;
            if (prepared.value.typeOf() != field.ty) return unsupported_form;
            values[field_index] = prepared.value;
        }
        const result = try self.arena.alloc(ConstValue, fields.len);
        for (values, result) |maybe, *slot| slot.* = maybe orelse return unsupported_form;
        return .{ .value = .{ .record = .{ .ty = ty, .values = result } } };
    }

    fn constantScalarEqual(lhs: ConstValue, rhs: ConstValue) ?bool {
        if (std.meta.activeTag(lhs) != std.meta.activeTag(rhs)) return null;
        return switch (lhs) {
            .int => |v| v == rhs.int,
            .float => |v| v == rhs.float,
            .uint => |v| v == rhs.uint,
            .duration => |v| v == rhs.duration,
            .boolean => |v| v == rhs.boolean,
            .str => |v| std.mem.eql(u8, v, rhs.str),
            .bytes => |v| std.mem.eql(u8, v, rhs.bytes),
            .path => |v| std.mem.eql(u8, v, rhs.path),
            .enum_value => |v| if (v.ty != rhs.enum_value.ty or v.index != rhs.enum_value.index) false else constantListEqual(v.payload, rhs.enum_value.payload, 0),
            .null => true,
            else => null,
        };
    }

    fn constantListEqual(lhs: []const ConstValue, rhs: []const ConstValue, depth: u32) ?bool {
        if (depth >= max_const_depth) return null;
        std.debug.assert(depth < max_const_depth);
        if (lhs.len != rhs.len) return false;
        for (lhs, rhs) |left, right| {
            const same = if (left == .list and right == .list)
                constantListEqual(left.list.values, right.list.values, depth + 1) orelse return null
            else
                constantScalarEqual(left, right) orelse return null;
            if (!same) return false;
        }
        return true;
    }

    fn foldConstant(self: *Checker, op: ast.BinaryOp, lhs: ConstValue, rhs: ConstValue) error{OutOfMemory}!?ConstValue {
        if ((lhs == .uint or rhs == .uint) and (lhs == .int or lhs == .uint) and (rhs == .int or rhs == .uint)) {
            const a = if (lhs == .int) lhs.int else @as(i64, @intCast(lhs.uint));
            const b = if (rhs == .int) rhs.int else @as(i64, @intCast(rhs.uint));
            return switch (op) {
                .add => .{ .int = std.math.add(i64, a, b) catch return null },
                .sub => .{ .int = std.math.sub(i64, a, b) catch return null },
                .mul => .{ .int = std.math.mul(i64, a, b) catch return null },
                .div => if (b == 0) null else .{ .int = std.math.divTrunc(i64, a, b) catch return null },
                .rem => if (b == 0 or (a == std.math.minInt(i64) and b == -1)) null else .{ .int = @rem(a, b) },
                .lt => .{ .boolean = a < b },
                .le => .{ .boolean = a <= b },
                .gt => .{ .boolean = a > b },
                .ge => .{ .boolean = a >= b },
                else => null,
            };
        }
        if (lhs == .duration and rhs == .duration) {
            const a = lhs.duration;
            const b = rhs.duration;
            return switch (op) {
                .add => .{ .duration = std.math.add(u64, a, b) catch return null },
                .sub => .{ .duration = std.math.sub(u64, a, b) catch return null },
                .div => if (b == 0 or a / b > std.math.maxInt(i64)) null else .{ .int = @intCast(a / b) },
                .lt => .{ .boolean = a < b },
                .le => .{ .boolean = a <= b },
                .gt => .{ .boolean = a > b },
                .ge => .{ .boolean = a >= b },
                else => null,
            };
        }
        if ((lhs == .duration and rhs == .int) or (lhs == .int and rhs == .duration)) {
            const duration = if (lhs == .duration) lhs.duration else rhs.duration;
            const factor = if (lhs == .int) lhs.int else rhs.int;
            if (factor < 0) return null;
            const number: u64 = @intCast(factor);
            return switch (op) {
                .mul => .{ .duration = std.math.mul(u64, duration, number) catch return null },
                .div => if (lhs != .duration or number == 0) null else .{ .duration = duration / number },
                else => null,
            };
        }
        if (lhs == .float and rhs == .float) {
            const a = lhs.float;
            const b = rhs.float;
            return switch (op) {
                .add => .{ .float = a + b },
                .sub => .{ .float = a - b },
                .mul => .{ .float = a * b },
                .div => .{ .float = a / b },
                .lt => .{ .boolean = a < b },
                .le => .{ .boolean = a <= b },
                .gt => .{ .boolean = a > b },
                .ge => .{ .boolean = a >= b },
                else => null,
            };
        }
        if (lhs == .int and rhs == .int) {
            const a = lhs.int;
            const b = rhs.int;
            return switch (op) {
                .add => .{ .int = std.math.add(i64, a, b) catch return null },
                .sub => .{ .int = std.math.sub(i64, a, b) catch return null },
                .mul => .{ .int = std.math.mul(i64, a, b) catch return null },
                .div => if (b == 0) null else .{ .int = std.math.divTrunc(i64, a, b) catch return null },
                .rem => if (b == 0 or (a == std.math.minInt(i64) and b == -1)) null else .{ .int = @rem(a, b) },
                .lt => .{ .boolean = a < b },
                .le => .{ .boolean = a <= b },
                .gt => .{ .boolean = a > b },
                .ge => .{ .boolean = a >= b },
                else => null,
            };
        }
        if (lhs == .str and rhs == .str) {
            const order = std.mem.order(u8, lhs.str, rhs.str);
            return switch (op) {
                .add => .{ .str = try std.mem.concat(self.arena, u8, &.{ lhs.str, rhs.str }) },
                .lt => .{ .boolean = order == .lt },
                .le => .{ .boolean = order != .gt },
                .gt => .{ .boolean = order == .gt },
                .ge => .{ .boolean = order != .lt },
                else => null,
            };
        }
        if (lhs == .boolean and rhs == .boolean) {
            return switch (op) {
                .@"and" => .{ .boolean = lhs.boolean and rhs.boolean },
                .@"or" => .{ .boolean = lhs.boolean or rhs.boolean },
                else => null,
            };
        }
        return null;
    }

    /// Type-checks a constant's initializer where it is written, as XSH
    /// does in addition to preparing it. The constant emits no code.
    fn checkConstant(self: *Checker, stmt: *const ast.Stmt) error{OutOfMemory}!void {
        const l = stmt.kind.let;
        const index = self.const_index.get(stmt).?;
        const declared = self.constants.items[index].declared;
        if (l.exported and l.name != null) {
            try self.facts.constant_exports.put(self.arena, stmt, .{ .index = index, .ty = self.constants.items[index].ty });
        }
        if (declared == null and l.value.kind == .list and l.value.kind.list.len == 0) {
            self.facts.types[l.value.id] = .poison;
            return;
        }
        if (l.value.kind == .list or l.value.kind == .map or l.value.kind == .record) self.list_expected = declared;
        if (l.value.kind == .variant or l.value.kind == .variant_payload) self.variant_expected = declared;
        const ty = if (declared != null and self.facts.table.desc(declared.?) == .map and l.value.kind == .record_spread) blk: {
            const map = self.facts.table.desc(declared.?).map;
            for (l.value.kind.record_spread) |entry| switch (entry) {
                .field => |field| {
                    if (map.key != .str) try self.mismatch(field.name_span, map.key, .str);
                    try self.checkArgAs(field.value, map.value);
                },
                .spread => |spread| try self.mismatch(spread.span, declared.?, try self.checkExpr(spread.value)),
            };
            self.facts.types[l.value.id] = declared.?;
            break :blk declared.?;
        } else if (declared != null and l.value.kind == .record and self.facts.table.view().isRecord(declared.?)) blk: {
            try self.checkArgAs(l.value, declared.?);
            break :blk self.facts.types[l.value.id];
        } else try self.checkExprExpected(l.value, if (setExpression(l.value)) declared else null);
        if (declared) |want| if (!(want == .uint and ty == .int)) try self.mismatch(l.value.span, want, ty);
    }

    // Expressions ------------------------------------------------------------

    fn checkPlaceType(self: *Checker, target: *const ast.Expr, root_type: Type, op: ast.AssignOp, span: Span) error{OutOfMemory}!Type {
        var path: std.ArrayList(*const ast.Expr) = .empty;
        var root = target;
        while (root.kind != .name) {
            try path.append(self.arena, root);
            root = switch (root.kind) {
                .field => |field| field.target,
                .index => |index| index.target,
                else => unreachable,
            };
        }
        _ = try self.checkExpr(root);
        var current = root_type;
        self.facts.types[root.id] = root_type;
        if (current == .poison) {
            try self.unsupported(target.span, "assignment whose target type could not be checked");
            return .poison;
        }
        var remaining = path.items.len;
        while (remaining > 0) {
            remaining -= 1;
            const part = path.items[remaining];
            current = switch (part.kind) {
                .field => |field| blk: {
                    const view = self.facts.table.view();
                    if (!view.isRecord(current)) {
                        if (self.facts.table.isOpen(current)) {
                            if (op == .set and self.facts.table.desc(current) == .variable and !try self.inferredPresence(field.target)) {
                                if (try self.inferField(current, field.name, part.span, .{ .write = .{ .root = root_type, .nested = remaining + 1 != path.items.len } })) |ty| {
                                    break :blk ty;
                                }
                            }
                            try self.unsupported(part.span, "assignment through this field receiver");
                        } else {
                            const message = "field assignment requires a record value";
                            try self.err("check.assign-target", message, span, message);
                        }
                        return .poison;
                    }
                    const index = view.field(current, field.name) orelse {
                        const message = try self.diags.fmt("unknown record field `{s}`", .{field.name});
                        try self.err("check.unknown-field", message, span, message);
                        return .poison;
                    };
                    break :blk view.desc(current).record[index].ty;
                },
                .index => |index| blk: {
                    const descriptor = self.facts.table.desc(current);
                    if (descriptor == .map) {
                        if (op != .set) {
                            try self.unsupported(part.span, "compound map assignment");
                            return .poison;
                        }
                        const actual_key = try self.checkExpr(index.index);
                        if (descriptor.map.key == .uint and actual_key == .int) {
                            try self.unsupported(index.index.span, "a UInt map assignment key");
                            return .poison;
                        }
                        try self.mismatch(index.index.span, descriptor.map.key, actual_key);
                        break :blk descriptor.map.value;
                    }
                    if (!self.isList(current)) {
                        if (self.facts.table.isOpen(current) or self.facts.table.desc(current) == .map) {
                            try self.unsupported(part.span, "assignment through this indexed receiver");
                        } else {
                            const message = "indexed assignment requires List or Map values";
                            try self.err("check.assign-target", message, span, message);
                        }
                        return .poison;
                    }
                    try self.mismatch(index.index.span, .int, try self.checkExpr(index.index));
                    break :blk self.itemOf(current);
                },
                else => unreachable,
            };
            self.facts.types[part.id] = current;
            if (self.facts.table.isOpen(current)) {
                if (self.ctx.func) |function| try self.facts.funcs[function].expressions.append(self.arena, part.id);
            }
        }
        return current;
    }

    fn copiedCollection(view: types.View, ty: Type) bool {
        return switch (view.desc(ty)) {
            .list, .map, .set => true,
            else => false,
        };
    }

    fn checkCopiedStore(self: *Checker, stmt: *const ast.Stmt, binding: Binding, replacement: Type) error{OutOfMemory}!bool {
        const view = self.facts.table.view();
        if (binding.ref != .local or view.desc(binding.ty) != .variable) return false;
        const function = self.ctx.func orelse return false;
        const info = &self.facts.funcs[function];
        if (info.signature != .active) return false;
        const value = unparen(stmt.kind.assign.value);
        switch (value.kind) {
            .name => {
                const payload = view.present(replacement);
                const descriptor = view.desc(payload);
                if (view.desc(replacement) != .variable and !view.isRecord(payload) and !copiedCollection(view, payload) and
                    descriptor != .result and descriptor != .typed_result and
                    replacement != .null and replacement != .int and replacement != .uint) return false;
                const supplied = self.facts.refs[value.id];
                if (supplied != .local or supplied.local >= info.params.len) return false;
            },
            .record => |fields| {
                if (!view.isRecord(replacement) or self.facts.table.isOpen(replacement)) return false;
                for (fields) |field| switch (unparen(field.value).kind) {
                    .int, .uint, .float, .duration, .boolean, .null, .string, .path, .bytes, .regex => {},
                    else => return false,
                };
            },
            .int, .uint, .null => {},
            else => return false,
        }
        const guard = if (self.scoped_copied_store) |scope|
            if (scope.function == function) scope else null
        else null;
        const statements = if (guard) |scope| scope.block.stmts else info.decl.body.stmts;
        const position = for (statements, 0..) |candidate, index| {
            if (candidate == stmt) break index;
        } else return false;
        const local = for (self.scopes.items[self.scopes.items.len - 1].items) |*candidate| {
            if (candidate.ref == .local and candidate.ref.local == binding.ref.local) break candidate;
        } else return false;
        if (local.copied_storage_projection) |index| {
            const selection = &info.projection_requirements.items[index].selection;
            try selection.copied_storage.writes.append(self.arena, replacement);
        } else {
            var previous = position;
            const initializer = while (previous > 0) {
                previous -= 1;
                const candidate = statements[previous];
                if (candidate.kind != .let) return false;
                if (self.facts.bindings.get(candidate)) |initialized| {
                    if (initialized == .local and initialized.local == binding.ref.local) break candidate;
                }
                if (candidate.kind.let.mutable or !independentCopiedInitializer(candidate.kind.let.value, binding.name)) return false;
            } else return false;
            if (initializer.kind.let.ty != null) return false;
            const input = unparen(initializer.kind.let.value);
            if (input.kind != .name) return false;
            const source = self.facts.refs[input.id];
            if (source != .local or source.local >= info.params.len) return false;
            const index = info.projection_requirements.items.len;
            var values: std.ArrayList(Type) = .empty;
            try values.append(self.arena, replacement);
            const storage = (try self.inferProjection(binding.ty, stmt.span, .{ .copied_storage = .{
                .writes = values,
                .when_present = if (guard) |scope| scope.subject else null,
            } })) orelse return false;
            if (guard) |scope| if (scope.comparison) |comparison| {
                try self.facts.null_guard_tests.put(self.arena, comparison.condition, comparison.comparison);
            };
            local.copied_storage_projection = index;
            local.ty = storage;
            info.locals.items[binding.ref.local] = storage;
        }
        self.invalidate(binding.ref);
        try self.facts.bindings.put(self.arena, stmt, binding.ref);
        return true;
    }

    fn assignmentDiagnosticSpan(self: *const Checker, span: Span) Span {
        const file = self.source.fileAt(span.start);
        var end = span.end;
        while (end < file.end and (self.source.text[end] == ' ' or self.source.text[end] == '\t')) : (end += 1) {}
        if (end == file.end) return span;
        return switch (self.source.text[end]) {
            ';' => .{ .start = span.start, .end = end + 1 },
            '#', '\r', '\n' => .{ .start = span.start, .end = end },
            else => span,
        };
    }

    fn checkPlaceAssignment(self: *Checker, stmt: *const ast.Stmt, name: []const u8, name_span: Span, target: *const ast.Expr, op: ast.AssignOp, value: *const ast.Expr) error{OutOfMemory}!void {
        const assignment_span = self.assignmentDiagnosticSpan(stmt.span);
        const binding = self.lookup(name) orelse {
            const message = try self.diags.fmt("unresolved name `{s}`", .{name});
            return self.err("check.unresolved-name", message, name_span, "unresolved name");
        };
        if (!binding.mutable) {
            const message = try self.diags.fmt("cannot assign to `{s}`: it is not a `var`; declare with `var` to allow reassignment", .{name});
            return self.err("check.assign-let", message, assignment_span, message);
        }
        if (self.ctx.kind == .pure and binding.ref == .global) return self.unsupported(stmt.span, "assignment to a module binding from a pure function");
        const root_type = try self.solver.substitute(binding.ty, &.{}, &.{});
        const target_ty = try self.checkPlaceType(target, root_type, op, assignment_span);
        if (target_ty == .poison) {
            if (target.kind == .field and self.facts.table.desc(root_type) == .variable) {
                if (self.ctx.func) |function| self.facts.funcs[function].refused_inferred_field_write = true;
            }
            return;
        }
        if (value.kind == .list or unparen(value).kind == .collect) self.list_expected = target_ty;
        const value_kind = unparen(value).kind;
        const contextual = value_kind == .scalar_match or (value_kind == .if_expr and self.isList(target_ty));
        const value_ty = if (op == .set and value.kind == .record and self.facts.table.view().isRecord(target_ty)) blk: {
            try self.checkArgAs(value, target_ty);
            break :blk self.facts.types[value.id];
        } else try self.checkExprExpected(value, if (op == .set and contextual) target_ty else null);
        if (target_ty == .poison or value_ty == .poison) return;
        if (op == .add and self.facts.table.desc(target_ty) == .map) return self.rejectMapAddition(assignment_span, target_ty);
        if (self.facts.table.isOpen(target_ty) or self.facts.table.isOpen(value_ty)) {
            if (op != .set or target.kind != .field) return self.unsupported(stmt.span, "a var store involving an inferred type");
            const function = self.ctx.func orelse return self.unsupported(stmt.span, "a var store involving an inferred type");
            const info = &self.facts.funcs[function];
            if (info.signature != .active) return self.unsupported(stmt.span, "a var store involving an inferred type");
            try info.operator_requirements.append(self.arena, .{ .store = .{
                .destination = target_ty,
                .value = value_ty,
                .span = value.span,
                .kind = .field,
            } });
        } else if (target_ty == .float and op == .rem) {
            return self.err("check.operator-type", "`%=` is not defined for Float", assignment_span, "compound assignment requires Int or Float operands");
        } else if (target_ty == .duration and op != .set) {
            const expected: Type = switch (op) {
                .add, .sub => .duration,
                .mul, .div => .int,
                else => return self.unsupported(stmt.span, "this Duration compound assignment"),
            };
            try self.mismatch(value.span, expected, value_ty);
        } else {
            if (op != .set and !(target_ty == .int or target_ty == .uint or target_ty == .float or (op == .add and (target_ty == .str or self.isList(target_ty))))) return self.unsupported(stmt.span, "this compound assignment");
            if (target_ty == .uint and (value_ty == .int or value_ty == .uint)) {} else if (!self.facts.table.view().recordUintConvertible(value_ty, target_ty)) try self.mismatch(value.span, target_ty, value_ty);
        }
        if (try self.projection(target)) |place| self.invalidateProjection(place) else self.invalidate(binding.ref);
        try self.capture(binding.ref);
        try self.facts.bindings.put(self.arena, stmt, binding.ref);
    }

    fn checkExpr(self: *Checker, e: *const ast.Expr) error{OutOfMemory}!Type {
        return self.checkExprExpected(e, null);
    }

    fn eagerRecoveryExpr(self: *Checker, e: *const ast.Expr) bool {
        return switch (e.kind) {
            .call, .@"try", .index, .field, .paren => true,
            .binary => |b| e.isEmptyListMembership() or (b.op.isSetSymbol() and
                (self.eagerRecoveryExpr(b.lhs) or !self.callsProc(b.lhs)) and
                (self.eagerRecoveryExpr(b.rhs) or !self.callsProc(b.rhs))),
            .method => |method| method.receiver.kind == .name and self.lookup(method.receiver.kind.name) == null and isStandardModule(method.receiver.kind.name),
            else => false,
        };
    }

    fn checkExprExpected(self: *Checker, e: *const ast.Expr, result_expected: ?Type) error{OutOfMemory}!Type {
        if (self.ctx.in_recovery and !self.eagerRecoveryExpr(e) and self.callsProc(e)) {
            try self.unsupported(e.span, "a proc call in a try block");
            return .poison;
        }
        try self.redundantParens(e, .none);
        return self.checkOperandExpected(e, result_expected);
    }

    fn invalidCliPathDefault(self: *Checker, expression: *const ast.Expr, ty: Type) bool {
        const value = unparen(expression);
        if (ty == .path) return value.kind == .path and std.mem.indexOfScalar(u8, value.kind.path, 0) != null;
        if (value.kind != .list or !self.isList(ty) or self.itemOf(ty) != .path) return false;
        for (value.kind.list) |item| {
            const element = unparen(item);
            if (element.kind == .path and std.mem.indexOfScalar(u8, element.kind.path, 0) != null) return true;
        }
        return false;
    }

    /// Checks an operand whose parentheses its operator already judged.
    fn checkOperand(self: *Checker, e: *const ast.Expr) error{OutOfMemory}!Type {
        return self.checkOperandExpected(e, null);
    }

    fn checkOperandExpected(self: *Checker, e: *const ast.Expr, result_expected: ?Type) error{OutOfMemory}!Type {
        self.expression_depth += 1;
        defer self.expression_depth -= 1;
        const inference = self.literalContext(e);
        const list_annotated = e.kind == .list and inference == null and self.isList(self.list_expected orelse .poison);
        const raw = try self.exprType(e, result_expected);
        if (try self.refuseDepth(e.span)) return .poison;
        if (self.solver.needsUnitData(raw, &.{}, &.{}, false)) {
            self.facts.types[e.id] = .poison;
            try self.unsupported(e.span, "a Unit value used as data");
            return .poison;
        }
        if (try self.refuseDepth(e.span)) return .poison;
        if (self.solver.needsNestedOptional(raw, &.{}, &.{})) {
            self.facts.types[e.id] = .poison;
            try self.unsupported(e.span, "an inferred nested or null optional type");
            return .poison;
        }
        if (try self.refuseDepth(e.span)) return .poison;
        const ty = try self.solver.substitute(raw, &.{}, &.{});
        if (try self.refuseDepth(e.span)) return .poison;
        if (self.facts.table.isOpen(ty)) std.debug.assert(self.facts.builtins[e.id] == .none);
        self.facts.types[e.id] = ty;
        if (self.origins) |origins| {
            const owner = if (self.ctx.func) |func| origins.functions[func] else @as(?u32, @intCast(self.statement_index));
            if (owner) |index| {
                if (index < origins.by_statement.len and e.kind != .paren and self.ctx.origin_bare_tail != e.id) {
                    try origins.by_statement[index].append(self.arena, .{ .expression = e, .parameter_default = self.ctx.origin_default });
                }
            }
        }
        if (e.kind == .is_type or e.kind == .is_result or self.facts.builtins[e.id] == .result_ok) self.producer_contracts_required = true;
        if (ty != .poison and self.lacksCollectionContract(e, inference != null, list_annotated)) {
            try self.missing_collection_contracts.put(self.arena, e.id, {});
        }
        if (inference) |scope| {
            if (scope.argument == null and self.facts.table.isOpen(ty)) try scope.open.append(self.arena, e);
        }
        if (self.ctx.func) |index| try self.facts.funcs[index].expressions.append(self.arena, e.id);
        return ty;
    }

    fn liftPureHandle(self: *Checker, expression: *const ast.Expr, target: u32) error{OutOfMemory}!Type {
        const info = &self.facts.funcs[target];
        if (info.decl.kind != .pure) {
            const found = if (info.decl.kind == .proc) "Proc" else "Stream";
            const label = try self.diags.fmt("expected Pure, found {s}", .{found});
            try self.err("check.type-mismatch", "type mismatch", expression.span, label);
            return .poison;
        }
        if (info.decl.cli or info.signature == .pending or info.signature == .active or info.scheme != null) {
            return self.unsupportedTypeExpr(expression, "a Pure handle without a concrete signature");
        }
        try self.facts.pure_values.put(self.arena, expression.id, .{ .target = target, .span = expression.span });
        return .pure_handle;
    }

    fn checkPureHandleContracts(self: *Checker) error{OutOfMemory}!void {
        var handles = self.facts.pure_values.valueIterator();
        while (handles.next()) |handle| {
            const info = self.facts.funcs[handle.target];
            var optional_parameter = false;
            for (info.params, info.decl.params) |ty, parameter| {
                if (parameter.rest or (optional_parameter and parameter.default == null) or
                    !self.facts.table.view().supportsPureHandleArgument(ty))
                {
                    try self.unsupported(handle.span, "this Pure handle parameter contract");
                    break;
                }
                optional_parameter = parameter.default != null;
            }
            if (!self.facts.table.assignable(info.ret, .any)) try self.unsupported(handle.span, "this Pure handle result contract");
        }
    }

    fn closedSignatureName(self: *Checker, signature: types.Callable) error{OutOfMemory}![]const u8 {
        var output: std.Io.Writer.Allocating = .init(self.arena);
        const writer = &output.writer;
        writer.writeAll(if (signature.pure) "pure(" else "proc(") catch return error.OutOfMemory;
        for (signature.params, 0..) |param, index| {
            if (index != 0) writer.writeAll(", ") catch return error.OutOfMemory;
            writer.print("{s}: {s}", .{ param.name, try self.typeName(param.ty) }) catch return error.OutOfMemory;
        }
        writer.writeAll(")") catch return error.OutOfMemory;
        if (!signature.pure) if (signature.effects) |effects| {
            writer.writeAll(" [") catch return error.OutOfMemory;
            var first = true;
            for (std.meta.tags(ast.Effect)) |effect| {
                if ((effects & (@as(u8, 1) << @intFromEnum(effect))) == 0) continue;
                if (!first) writer.writeAll(", ") catch return error.OutOfMemory;
                first = false;
                writer.writeAll(@tagName(effect)) catch return error.OutOfMemory;
            }
            writer.writeAll("]") catch return error.OutOfMemory;
        };
        writer.print(" -> {s}", .{try self.typeName(signature.ret)}) catch return error.OutOfMemory;
        return output.written();
    }

    fn liftClosedCallable(self: *Checker, expression: *const ast.Expr, target: u32, ty: Type) error{OutOfMemory}!Type {
        const signature = self.facts.table.desc(ty).callable;
        const info = self.facts.funcs[target];
        var reason: ?[]const u8 = null;
        if (info.scheme != null or info.decl.cli or (info.decl.kind != .pure and info.decl.kind != .proc)) return self.unsupportedTypeExpr(expression, "this callable value");
        if (signature.pure != (info.decl.kind == .pure)) {
            reason = if (signature.pure) "expected a pure function, found a proc" else "expected a proc, found a pure function";
        } else if (info.params.len != signature.params.len) {
            reason = try self.diags.fmt("expected {d} parameters, found {d}", .{ signature.params.len, info.params.len });
        } else {
            for (info.params, info.decl.params, signature.params, 0..) |actual, parameter, expected, index| {
                if (!std.mem.eql(u8, parameter.name, expected.name)) {
                    reason = try self.diags.fmt("parameter {d} is named `{s}`, expected `{s}`", .{ index + 1, parameter.name, expected.name });
                    break;
                }
                if (actual != expected.ty) {
                    reason = try self.diags.fmt("parameter `{s}` has type {s}, expected {s}", .{ expected.name, try self.typeName(actual), try self.typeName(expected.ty) });
                    break;
                }
                if (parameter.rest) return self.unsupportedTypeExpr(expression, "a callable value with rest parameters");
            }
            if (reason == null and info.ret != signature.ret) reason = try self.diags.fmt("it returns {s}, expected {s}", .{ try self.typeName(info.ret), try self.typeName(signature.ret) });
            if (reason == null) if (signature.effects) |expected| {
                var actual: u8 = 0;
                if (info.decl.effects) |effects| {
                    for (effects) |effect| actual |= @as(u8, 1) << @intFromEnum(effect);
                } else if (info.decl.kind == .proc) return self.unsupportedTypeExpr(expression, "a callable value without an effect clause");
                if (actual & ~expected != 0) {
                    const expected_name = try self.closedSignatureName(signature);
                    const effect = for (std.meta.tags(ast.Effect)) |item| {
                        const bit = @as(u8, 1) << @intFromEnum(item);
                        if (actual & bit != 0 and expected & bit == 0) break item;
                    } else null;
                    if (effect) |item| {
                        const brackets_start = std.mem.indexOfScalar(u8, expected_name, '[').?;
                        const brackets_end = std.mem.indexOfScalarPos(u8, expected_name, brackets_start, ']').?;
                        reason = try self.diags.fmt("it requires the `{s}` effect, which `{s}` does not allow", .{ @tagName(item), expected_name[brackets_start .. brackets_end + 1] });
                    } else reason = "its effects differ from the declared contract";
                }
            };
        }
        if (reason) |why| {
            const name = switch (unparen(expression).kind) { .name => |value| value, .field => |value| value.name, else => "callable" };
            const message = try self.diags.fmt("`{s}` does not fit `{s}`: {s}", .{ name, try self.closedSignatureName(signature), why });
            try self.err("check.callable-mismatch", message, expression.span, message);
            return .poison;
        }
        try self.facts.closed_values.put(self.arena, expression.id, target);
        return ty;
    }

    fn exprType(self: *Checker, e: *const ast.Expr, result_expected: ?Type) error{OutOfMemory}!Type {
        if (result_expected) |expected| {
            const present = self.facts.table.view().present(expected);
            if (self.facts.table.desc(present) == .callable) {
                if (self.callableAliasTarget(e)) |target| return self.liftClosedCallable(e, target, present);
            }
        }
        if ((result_expected == .pure_handle or self.ctx.in_default) and (e.kind == .name or e.kind == .field)) {
            if (self.callableAliasTarget(e)) |target| {
                if (result_expected == .pure_handle or self.facts.funcs[target].decl.kind == .pure) return self.liftPureHandle(e, target);
            }
        }
        switch (e.kind) {
            .result_match => return self.resultMatchValue(e),
            .result_match_values => return self.resultMatchConstructors(e, result_expected),
            .scalar_match => return self.scalarMatchType(e, result_expected),
            .int => return .int,
            .float => return .float,
            .uint => return .uint,
            .duration => return .duration,
            .regex => return .regex,
            .variant => |name| {
                const expected = self.variant_expected;
                self.variant_expected = null;
                if (expected) |want| {
                    const actual = self.facts.table.view().present(want);
                    const desc = self.facts.table.desc(actual);
                    if (desc == .enumeration) {
                        for (desc.enumeration.variants) |variant| if (std.mem.eql(u8, name, variant)) return actual;
                        var note: std.Io.Writer.Allocating = .init(self.diags.arena);
                        note.writer.writeAll("its variants are ") catch return error.OutOfMemory;
                        for (desc.enumeration.variants, 0..) |variant, i| {
                            if (i != 0) note.writer.writeAll(", ") catch return error.OutOfMemory;
                            note.writer.print("`{s}`", .{variant}) catch return error.OutOfMemory;
                        }
                        const message = try self.diags.fmt("`{s}` has no variant `{s}`", .{ desc.enumeration.name, name });
                        try self.diags.add(.{ .code = "check.inferred-variant", .message = message, .span = e.span, .label = "target-typed variant", .note = note.written() });
                        return .poison;
                    }
                }
                const message = try self.diags.fmt("`.{s}` has no expected enum or error family type to select a variant from", .{name});
                try self.diags.add(.{ .code = "check.inferred-variant", .message = message, .span = e.span, .label = "target-typed variant", .note = "give the target a type (an annotation, a parameter, or a declared return type), or qualify the variant where it is not the operand of `fail`; `.name` reads an item only inside a stream stage block" });
                return .poison;
            },
            .variant_payload => |payload| {
                const expected = self.variant_expected;
                self.variant_expected = null;
                const want = if (expected) |ty| self.facts.table.view().present(ty) else .poison;
                if (self.facts.table.desc(want) != .error_family) {
                    const message = try self.diags.fmt("`.{s}(...)` has no expected error family type to select a variant from", .{payload.name});
                    try self.diags.add(.{ .code = "check.inferred-variant", .message = message, .span = e.span, .label = "target-typed variant", .note = "give the target a typed Result error payload" });
                    return .poison;
                }
                const family = self.facts.table.desc(want).error_family;
                const index = errorVariantIndex(family, payload.name) orelse {
                    try self.unsupported(e.span, "this target-typed error variant");
                    return .poison;
                };
                const variant = family.variants[index];
                const implicit_message = variant.implicit_message and payload.named.len == 0 and payload.args.len <= 1;
                if (variant.implicit_message and payload.named.len != 0) {
                    try self.unsupported(e.span, "this target-typed error variant");
                    return .poison;
                }
                if (!implicit_message and payload.args.len != 0 and payload.named.len != 0) {
                    try self.unsupported(e.span, "this target-typed error variant");
                    return .poison;
                }
                const provided = payload.args.len + payload.named.len;
                if (!implicit_message and provided < variant.fields.len) {
                    try self.err("check.error-constructor", "missing error payload field", e.span, "missing error payload field");
                    return .poison;
                }
                if (!implicit_message and provided > variant.fields.len) {
                    try self.unsupported(e.span, "this target-typed error variant");
                    return .poison;
                }
                if (variant.implicit_message) {
                    if (payload.args.len == 1) try self.checkArgAs(payload.args[0], .str);
                } else if (payload.named.len == 0) {
                    for (payload.args, variant.fields) |arg, field| try self.checkArgAs(arg, field.ty);
                } else {
                    const plan = try self.arena.alloc(ArgSource, variant.fields.len);
                    for (variant.fields, plan) |field, *source| {
                        const argument = for (payload.named, 0..) |arg, i| {
                            if (std.mem.eql(u8, field.name, arg.name)) break i;
                        } else {
                            try self.unsupported(e.span, "this target-typed error variant");
                            return .poison;
                        };
                        try self.checkArgAsAt(payload.named[argument].value, field.ty, payload.named[argument].span);
                        source.* = .{ .named = @intCast(argument) };
                    }
                    try self.facts.call_plans.put(self.arena, e.id, plan);
                }
                self.facts.builtins[e.id] = .typed_error;
                self.facts.error_variants[e.id] = @intCast(index);
                return want;
            },
            .null => return .null,
            .string => return .str,
            .path => |value| {
                if (std.mem.indexOfScalar(u8, value, 0) != null) {
                    try self.unsupported(e.span, "this path literal");
                    return .poison;
                }
                return .path;
            },
            .bytes => return .bytes,
            .boolean => return .bool,
            .fstring, .fpath => |parts| {
                for (parts) |part| switch (part) {
                    .text => {},
                    .dollar_name => |d| if (self.lookup(d.name) != null) {
                        try self.diags.add(.{
                            .code = "check.fmt-dollar-name",
                            .message = try self.diags.fmt("f-strings interpolate with `{{{s}}}`; `${s}` is literal text", .{ d.name, d.name }),
                            .span = d.span,
                            .label = try self.diags.fmt("`{s}` is a binding in scope", .{d.name}),
                            .note = "write `\\$` for a literal dollar sign",
                            .help = try self.diags.fmt("interpolate with `{{{s}}}` -> {{{s}}}", .{ d.name, d.name }),
                        });
                    },
                    .expr => |inner| {
                        const ty = try self.checkExpr(inner);
                        if (self.facts.table.isOpen(ty)) {
                            if (e.kind == .fstring and self.facts.table.desc(ty) == .variable and self.ctx.func != null) {
                                try self.recordDisplayRequirement(inner, ty, .format);
                            } else try self.unsupported(inner.span, "display of an inferred type");
                        } else if (ty != .poison and !ty.isDisplayable()) try self.displayConversion(inner.span, ty, "fmt string");
                    },
                };
                return if (e.kind == .fpath) .path else .str;
            },
            .name => |name| {
                if (std.mem.eql(u8, name, "_")) {
                    const message = "`_` is only a whole argument placeholder in an immediate value pipeline call";
                    try self.err("check.pipeline-hole", message, e.span, message);
                    return .poison;
                }
                const binding = self.lookup(name) orelse {
                    if (self.forward_missing != null and self.pendingGlobal(name)) return .poison;
                    var found: ?Type = null;
                    var declarations = self.module_types[self.module].iterator();
                    while (declarations.next()) |entry| {
                        const decl = self.type_decls.items[entry.value_ptr.*];
                        if (decl.stmt.kind.type_decl.value.variants == null) continue;
                        const ty = try self.resolveDecl(entry.value_ptr.*, e.span);
                        if (ty == .poison) continue;
                        const enumeration = self.facts.table.desc(ty).enumeration;
                        for (enumeration.variants, 0..) |variant, variant_index| {
                            if (!std.mem.eql(u8, variant, name)) continue;
                            if (enumeration.payloads) |payloads| if (payloads[variant_index].len != 0) continue;
                            if (found != null) {
                                try self.unsupported(e.span, "an ambiguous enum variant");
                                return .poison;
                            }
                            found = ty;
                        }
                    }
                    if (found) |ty| {
                        self.facts.builtins[e.id] = .enum_variant;
                        return ty;
                    }
                    if (self.module_funcs[self.module].get(name)) |index| {
                        const info = self.facts.funcs[index];
                        try self.unsupported(e.span, if (info.scheme != null) "a generic function used as a value" else "a function used as a value");
                        return .poison;
                    }
                    if (self.forward_missing) |missing| {
                        missing.* = true;
                        return .poison;
                    }
                    const message = try self.diags.fmt("unresolved name `{s}`", .{name});
                    try self.err("check.unresolved-name", message, e.span, "unresolved name");
                    return .poison;
                };
                if (self.narrowed(binding) == .null) try self.facts.null_effect_arguments.put(self.arena, e.id, {}) else _ = self.facts.null_effect_arguments.remove(e.id);
                if (binding.entry_stream and self.ctx.func != null) return self.unsupportedTypeExpr(e, "capturing an entry stream");
                if (binding.ref == .module or (self.dynamicContractOf(binding) != null and result_expected != binding.ty)) {
                    try self.unsupported(e.span, "a module used as a value");
                    return .poison;
                }
                if (binding.ref == .callable) return self.unsupportedTypeExpr(e, "a function used as a value");
                if (binding.unproduced_pipeline_list) return self.unsupportedTypeExpr(e, "reading an unannotated result of a completing pipeline");
                if (self.facts.table.desc(binding.ty) == .stream) {
                    const expected_stream = if (result_expected) |ty| self.facts.table.desc(ty) == .stream else false;
                    if (binding.ref != .local or !expected_stream) return self.unsupportedTypeExpr(e, "using a stream as a value");
                }
                self.facts.refs[e.id] = binding.ref;
                if (binding.unknown) try self.unknown_expressions.put(self.arena, e.id, {});
                try self.capture(binding.ref);
                if (binding.missing_collection_contract) try self.missing_collection_contracts.put(self.arena, e.id, {});
                switch (binding.ref) {
                    .constant => |index| {
                        const c = self.constants.items[index];
                        if (c.state == .ready) return c.ty;
                        // A constant whose preparation failed is unresolved
                        // where it is read before its declaration ends.
                        if (e.span.start < c.stmt.span.end) {
                            const message = try self.diags.fmt("unresolved name `{s}`", .{name});
                            try self.err("check.unresolved-name", message, e.span, "unresolved name");
                        }
                        return .poison;
                    },
                    else => return self.narrowed(binding),
                }
            },
            .paren => |inner| {
                if (result_expected != null) return self.checkOperandExpected(inner, result_expected);
                return self.checkLiteralPart(inner, self.literalContext(e));
            },
            .unary => |u| {
                try self.redundantParens(u.operand, .unary);
                const operand = try self.checkOperand(u.operand);
                const ty = if (u.op == .neg) try self.solver.substitute(operand, &.{}, &.{}) else operand;
                if (u.op == .neg and self.facts.table.isOpen(ty)) {
                    if (self.ctx.func) |function| {
                        const info = &self.facts.funcs[function];
                        if (info.signature == .active) {
                            try info.operator_requirements.append(self.arena, .{ .negation = .{ .operand = ty, .source = .{ .local = u.operand.span } } });
                            return ty;
                        }
                    }
                    try self.unsupported(e.span, "negation of an inferred type");
                    return .poison;
                }
                const want: Type = if (u.op == .neg) (if (ty == .float) .float else .int) else .bool;
                if (u.op == .not and self.facts.table.isOpen(ty)) {
                    if (self.facts.table.desc(ty) != .variable) {
                        try self.unsupported(u.operand.span, "a boolean use of an inferred compound type");
                        return .poison;
                    }
                    try self.unifyTypes(want, ty, u.operand.span);
                    self.facts.types[u.operand.id] = .bool;
                } else try self.mismatch(u.operand.span, want, ty);
                return want;
            },
            .binary => |b| return self.binaryType(e, b, result_expected),
            .call => |call| return self.callType(e, call, result_expected),
            .list => |items| return self.listType(e, items),
            .collect => |body| return self.collectType(e, body),
            .retry_delays => |retry| return self.checkRetryDelays(e, retry.delays, retry.body, result_expected),
            .recovery => |body| {
                if (self.ctx.retry_attempt != null) return self.unsupportedTypeExpr(e, "try blocks inside retry attempts");
                if (self.ctx.in_recovery) {
                    try self.unsupported(e.span, "nested try blocks");
                    return .poison;
                }
                const expected = self.list_expected;
                self.list_expected = null;
                const always_fails = for (body.stmts) |stmt| {
                    if (stmt.kind == .assert and constantBoolean(stmt.kind.assert.cond, 0) == false) break true;
                } else false;
                if (always_fails and (expected == null or (self.facts.table.desc(expected.?) != .result and self.facts.table.desc(expected.?) != .typed_result))) {
                    if (self.ctx.ret == .poison and self.ctx.func != null and self.facts.funcs[self.ctx.func.?].decl.ret != null) return .poison;
                    const message = "cannot infer try success type; annotate Result success type";
                    try self.err("check.try-success-type", message, e.span, message);
                    return .poison;
                }
                self.ctx.in_recovery = true;
                self.ctx.direct_recovery = directRecoveryPropagation(body);
                const prior_recovery_failure = self.ctx.recovery_failure;
                const prior_recovery_broad = self.ctx.recovery_broad;
                const prior_expected_failure = self.ctx.recovery_expected_failure;
                const prior_invalid_failure = self.ctx.recovery_invalid_failure;
                self.ctx.recovery_failure = null;
                self.ctx.recovery_broad = false;
                self.ctx.recovery_expected_failure = if (expected) |ty| switch (self.facts.table.desc(ty)) {
                    .typed_result => |result| result.failure,
                    else => null,
                } else null;
                self.ctx.recovery_invalid_failure = false;
                defer {
                    self.ctx.in_recovery = false;
                    self.ctx.direct_recovery = null;
                    self.ctx.recovery_failure = prior_recovery_failure;
                    self.ctx.recovery_broad = prior_recovery_broad;
                    self.ctx.recovery_expected_failure = prior_expected_failure;
                    self.ctx.recovery_invalid_failure = prior_invalid_failure;
                }
                const value = try self.blockValue(body, .expression);
                if (self.ctx.recovery_invalid_failure) return .poison;
                if (value == .poison) return .poison;
                if (self.ctx.direct_recovery) |propagation| {
                    const call = propagation.kind.@"try";
                    const result = self.facts.types[call.id];
                    const layout = self.facts.table.desc(result);
                    if (layout == .typed_result and layout.typed_result.failure == .str) {
                        try self.facts.string_recoveries.put(self.arena, e.id, call);
                        return result;
                    }
                    if (layout == .typed_result and self.facts.table.desc(layout.typed_result.failure) == .error_family) return result;
                }
                if (expected) |context| {
                    const destination = self.facts.table.desc(context);
                    const source = self.facts.table.desc(value);
                    if (destination == .result and destination.result == .unit and source == .result and source.result == .unit) return context;
                }
                const expected_result = if (expected) |context| self.facts.table.desc(context) == .result else false;
                if (!expected_result and !self.ctx.recovery_broad) if (self.ctx.recovery_failure) |failure| return try self.facts.table.typedResult(self.arena, value, failure);
                if (value == .bool and expected != null and self.facts.table.desc(expected.?) == .result and self.facts.table.desc(expected.?).result == .unit) {
                    const tail = body.stmts[body.stmts.len - 1];
                    if (tail.kind == .expr) {
                        try self.statementValue(tail.kind.expr, value);
                        return .poison;
                    }
                }
                const descriptor = self.facts.table.desc(value);
                if (value != .unit and !value.isScalar() and descriptor != .list and descriptor != .set and descriptor != .result and descriptor != .typed_result) {
                    try self.unsupported(e.span, "this try success type");
                    return .poison;
                }
                if (expected) |context| {
                    if (self.facts.table.desc(context) == .result and self.facts.table.desc(context).result == .uint and value == .int) return context;
                }
                return self.facts.table.result(self.arena, value);
            },
            .spread => |inner| {
                _ = try self.checkExpr(inner);
                try self.unsupported(e.span, "argument spreads");
                return .poison;
            },
            .named_spread => |inner| {
                _ = try self.checkExpr(inner);
                try self.unsupported(e.span, "named argument spreads");
                return .poison;
            },
            .method => |m| return self.methodType(e, m, false, result_expected),
            .@"try" => |inner| return self.tryType(e, inner, result_expected),
            .record => |fields| {
                if (self.empty_map_expected) |expected| if (e.id == expected.id) return expected.ty;
                if (fields.len == 0) if (self.list_expected) |expected| {
                    if (self.facts.table.desc(expected) == .map) {
                        self.list_expected = null;
                        return expected;
                    }
                };
                return self.recordType(fields, self.literalContext(e));
            },
            .record_spread => |entries| return self.recordSpreadType(entries),
            .record_update => |entries| return self.recordUpdateType(e.span, entries),
            .map => |entries| {
                const expected = self.list_expected;
                self.list_expected = null;
                const want = if (expected) |t| if (self.facts.table.desc(t) == .map) self.facts.table.desc(t).map else null else null;
                var key: Type = if (want) |m| m.key else .poison;
                var value: Type = if (want) |m| m.value else .poison;
                for (entries, 0..) |entry, i| {
                    const actual_key = try self.checkExpr(entry.key);
                    const actual_value = try self.checkExpr(entry.value);
                    if (i == 0 and want == null) { key = actual_key; value = actual_value; }
                    if (key != .uint or actual_key != .int) try self.mismatch(entry.span, key, actual_key);
                    try self.mismatch(entry.span, value, actual_value);
                }
                if (key == .poison or value == .poison) return .poison;
                if (!mapKeyType(key)) {
                    const message = "Map keys require Str, Int, UInt, Bool, Bytes, Path, or Duration";
                    try self.err("check.map-key-type", message, e.span, message);
                    return .poison;
                }
                if (value == .unit or value == .null) {
                    try self.unsupported(e.span, "this type");
                    return .poison;
                }
                return self.facts.table.map(self.arena, key, value);
            },
            .text_conversion => |value| {
                const source = try self.checkOperand(value);
                if (!self.ctx.in_recovery) {
                    const result = self.facts.table.desc(self.ctx.ret);
                    if (result == .typed_result) {
                        const label = try self.diags.fmt("cannot propagate Error from function returning {s}", .{try self.typeName(result.typed_result.failure)});
                        try self.diags.add(.{ .code = "check.try-error", .message = "incompatible propagated error", .span = e.span, .label = label, .note = "`as` fails the enclosing function when the conversion fails, as `?` does" });
                        return .poison;
                    }
                    try self.requireResultPropagation(e.span, "`?` requires the `error` effect", "`as` fails the enclosing function when the conversion fails, as `?` does");
                }
                if (self.facts.table.desc(self.solver.resolve(source)) == .variable) {
                    if (self.ctx.func) |function| {
                        const result = self.solver.resolve(source);
                        for (self.facts.funcs[function].projection_requirements.items) |*requirement| {
                            if (requirement.selection == .slice and self.solver.resolve(requirement.types.field_type) == result) requirement.selection = .text_slice;
                        }
                        try self.unifyTypes(.bytes, source, value.span);
                    } else try self.unsupported(e.span, "an inferred Str conversion operand");
                } else if (source != .poison and self.solver.resolve(source) != .bytes) {
                    const message = try self.diags.fmt("no conversion from {s} to Str", .{try self.typeName(source)});
                    try self.err("check.conversion", message, e.span, message);
                }
                return .str;
            },
            .path_conversion => |value| {
                const source = try self.checkOperand(value);
                if (!self.ctx.in_recovery) {
                    const result = self.facts.table.desc(self.ctx.ret);
                    if (result == .typed_result) {
                        const label = try self.diags.fmt("cannot propagate Error from function returning {s}", .{try self.typeName(result.typed_result.failure)});
                        try self.diags.add(.{ .code = "check.try-error", .message = "incompatible propagated error", .span = e.span, .label = label, .note = "`as` fails the enclosing function when the conversion fails, as `?` does" });
                        return .poison;
                    }
                    try self.requireResultPropagation(e.span, "`as` requires the `error` effect", null);
                }
                if (self.facts.table.isOpen(source)) {
                    if (self.ctx.func) |function| {
                        try self.facts.funcs[function].operator_requirements.append(self.arena, .{ .path_operand = .{ .value = source, .span = e.span } });
                    } else try self.unsupported(e.span, "an inferred Path conversion operand");
                } else if (source != .poison and source != .str and source != .bytes) {
                    const message = try self.diags.fmt("no conversion from {s} to Path", .{try self.typeName(source)});
                    try self.err("check.conversion", message, e.span, message);
                }
                return .path;
            },
            .is_result => |x| {
                try self.redundantParens(x.value, .{ .lhs = .eq });
                const observed = try self.checkOperand(unparen(x.value));
                const value = if (observed == .unit) (try self.liftImplicitUnitResult(x.value)) orelse observed else observed;
                if (value == .poison) return .bool;
                const binding = switch (x.payload) {
                    .ok, .err => |name| name,
                    .err_facet => null,
                };
                if (binding) |name| {
                    const message = "pattern tests cannot bind names; use `_` or a non-binding pattern";
                    try self.err("check.pattern-test-binding", message, name, message);
                    return .bool;
                }
                const name = if (x.payload == .ok) "Ok" else "Err";
                if (self.module_types[self.module].contains(name)) return self.unsupportedTypeExpr(e, "a shadowed Result constructor test");
                var declarations = self.module_types[self.module].iterator();
                while (declarations.next()) |entry| {
                    const decl = self.type_decls.items[entry.value_ptr.*];
                    const variants = decl.stmt.kind.type_decl.value.variants orelse continue;
                    for (variants) |variant| {
                        if (std.mem.eql(u8, variant, name)) return self.unsupportedTypeExpr(e, "a shadowed Result constructor test");
                    }
                }
                if (value == .any or self.facts.table.isOpen(value)) return self.unsupportedTypeExpr(e, "a Result constructor test on a dynamic or inferred value");
                const ty = self.facts.table.desc(value);
                if (ty != .result and ty != .typed_result) {
                    const message = "constructor patterns require a Result value";
                    try self.err("check.pattern-type", message, x.pattern, message);
                } else if (x.payload == .err_facet) {
                    if (ty != .result or types.ErrorFacet.fromName(self.source.slice(x.payload.err_facet)) == null) {
                        return self.unsupportedTypeExpr(e, "this Result error facet");
                    }
                }
                return .bool;
            },
            .is_type => |x| {
                const value = try self.checkExpr(x.value);
                const bare_variant = if (x.error_variant == null and self.facts.table.desc(value) == .failure and x.ty.module != null)
                    x.ty.name
                else
                    null;
                var family_type = x.ty.*;
                if (bare_variant != null) {
                    family_type.name = x.ty.module.?;
                    family_type.module = null;
                }
                const tested = try self.resolveType(&family_type);
                if (value == .poison or tested == .poison) return .bool;
                const view = self.facts.table.view();
                if (view.desc(tested) == .nonempty) return self.unsupportedTypeExpr(e, "a NonEmpty type pattern");
                if (x.error_variant orelse bare_variant) |name| {
                    const result = view.desc(value);
                    const family = view.desc(tested);
                    if (family != .error_family or (result != .result and result != .typed_result and result != .failure)) {
                        return self.unsupportedTypeExpr(e, "this Result error pattern");
                    }
                    const variant = errorVariantIndex(family.error_family, name) orelse
                        return self.unsupportedTypeExpr(e, "this Result error variant");
                    self.facts.tested[e.id] = tested;
                    try self.facts.tested_error_variants.put(self.arena, e.id, @intCast(variant));
                    return .bool;
                }
                if (value == .any and tested != .null and tested != .unit and !tested.isScalar()) {
                    try self.unsupported(x.ty.span, "a non-scalar type pattern");
                    return .bool;
                }
                if (!view.isUnion(value) and value != .any) {
                    const message = "type patterns require a dynamic value";
                    try self.err("check.pattern-type", message, x.ty.span, message);
                    return .bool;
                }
                if (!view.within(tested, value) or view.isUnion(tested)) {
                    const message = try self.diags.fmt("`{s}` is not a member of {s}", .{ try self.typeName(tested), try self.typeName(value) });
                    try self.err("check.pattern-type", message, x.ty.span, message);
                    return .bool;
                }
                self.facts.tested[e.id] = tested;
                return .bool;
            },
            .field => |f| {
                if (f.access == .guarded) return self.checkGuardedSelection(e, f.target);
                if (f.target.kind == .name) {
                    if (self.lookup(f.target.kind.name)) |binding| {
                        if (self.dynamicContractOf(binding)) |contract| {
                            return self.dynamicValueRead(e, binding, contract, f.name, false);
                        }
                    }
                    if (self.lookup(f.target.kind.name)) |binding| if (binding.ref == .module) {
                        if (binding.contract) |index| {
                            const checked = self.type_decls.items[index].contract orelse return .poison;
                            for (checked.values) |value| {
                                if (!std.mem.eql(u8, value.name, f.name)) continue;
                                for (self.module_top[binding.ref.module]) |member| {
                                    if (member.exported and std.mem.eql(u8, member.name, f.name)) {
                                        if (member.ref == .callable) return .poison;
                                        const actual = try self.moduleMember(e, binding.ref.module, f.name);
                                        return if (actual == .poison) .poison else value.ty;
                                    }
                                }
                                return self.unsupportedTypeExpr(e, "an absent optional module field");
                            }
                            return self.unsupportedTypeExpr(e, "a member of a module contract used as a value");
                        }
                        return self.moduleMember(e, binding.ref.module, f.name);
                    };
                    if (std.mem.eql(u8, f.target.kind.name, "env") and std.mem.eql(u8, f.name, "PATH") and self.lookup("env") == null) {
                        try self.unsupported(e.span, "`env.PATH`");
                        return .poison;
                    }
                }
                try self.redundantParens(f.target, .unary);
                const target = try self.solver.substitute(try self.checkOperand(f.target), &.{}, &.{});
                if (self.facts.table.isOpen(target) and !self.facts.table.view().isRecord(target)) {
                    if (try self.inferredPresence(f.target)) return self.unsupportedTypeExpr(e, "a field access under an inferred null guard");
                    if (self.facts.table.desc(target) == .variable) {
                        const invalidated_root = blk: {
                            const proof = (try self.projectionProof(e)) orelse break :blk null;
                            if (proof.state != .place_overwritten) break :blk null;
                            var root = unparen(f.target);
                            while (root.kind == .field) root = unparen(root.kind.field.target);
                            break :blk self.facts.types[root.id];
                        };
                        if (try self.inferField(target, f.name, e.span, .{ .read = invalidated_root })) |ty| {
                            if (try self.inferredPresence(e)) {
                                if (try self.inferProjection(ty, e.span, .present_payload)) |payload| return payload;
                            }
                            return ty;
                        }
                    }
                    try self.unsupported(f.target.span, "field access on an inferred type");
                    return .poison;
                }
                if (target == .poison) {
                    const receiver = unparen(f.target);
                    if (receiver.kind == .name) if (self.lookup(receiver.kind.name)) |binding| {
                        if (binding.failed_constructor_default) {
                            const message = "field access requires a record-like value";
                            try self.err("check.field-access", message, e.span, message);
                        }
                    };
                    return .poison;
                }
                if (target == .any) {
                    const message = "unchecked Any used as a field receiver must be validated; validate with `.require(Type)` or use a checked type pattern";
                    try self.err("check.dynamic-boundary", message, f.target.span, message);
                    return .poison;
                }
                const view = self.facts.table.view();
                if (view.desc(target) == .error_family) {
                    const family = view.desc(target).error_family;
                    if (isAssertionFamily(view, target) and std.mem.eql(u8, f.name, "message")) return .str;
                    if (family.variants.len == 1 and family.variants[0].implicit_message) {
                        if (try self.ordinaryErrorField(f.name)) |field_type| return field_type;
                    }
                    return self.unsupportedTypeExpr(e, "this nominal Error field");
                }
                if (view.desc(target) == .failure) {
                    if (try self.ordinaryErrorField(f.name)) |field_type| return field_type;
                    if (std.mem.eql(u8, f.name, "kind")) {
                        const message = "error `.kind` was removed; match exact variants or facets instead";
                        try self.err("check.error-removed", message, e.span, message);
                        return .poison;
                    }
                    return self.unsupportedTypeExpr(e, "this Error field");
                }
                if (target == .erased_record) return .any;
                if (view.isRecord(target)) {
                    if (view.field(target, f.name)) |index| return self.narrowedProjection(e, view.desc(target).record[index].ty);
                    if (try self.projectionProof(e)) |fact| {
                        if (fact.declared == .poison and fact.state == .typed and fact.state.typed == .any) {
                            if (view.containsTypedError(target)) return self.unsupportedTypeExpr(e, "reading a guarded field of a record containing a typed error");
                            try self.guarded_record_uses.append(self.arena, .{ .id = e.id, .function = self.ctx.func });
                            return .any;
                        }
                    }
                    if (target == try self.testContext()) {
                        try self.unsupported(e.span, "this TestContext field");
                        return .poison;
                    }
                    const message = try self.diags.fmt("unknown field `{s}` on known record type", .{f.name});
                    try self.err("check.unknown-field", message, e.span, "unknown field on known record type");
                    return .poison;
                }
                if (view.isOptional(target)) {
                    const payload = view.present(target);
                    const name = if (view.isRecord(payload)) "Record" else try self.typeName(payload);
                    const message = try self.diags.fmt("field `{s}` needs a present value, found {s}?", .{ f.name, name });
                    const label = try self.diags.fmt("use `?.{s}` or test for null before reading a {s} field", .{ f.name, name });
                    try self.err("check.field-access", message, e.span, label);
                    return .poison;
                }
                const message = "field access requires a record-like value";
                try self.err("check.field-access", message, e.span, message);
                return .poison;
            },
            .slice => |slice| {
                if (slice.access == .guarded) return self.checkGuardedSelection(e, slice.target);
                const target = try self.checkOperand(slice.target);
                if (slice.start) |start| try self.checkArgAs(if (unparen(start).kind == .@"try") unparen(start) else start, .int);
                if (slice.end) |end| try self.checkArgAs(if (unparen(end).kind == .@"try") unparen(end) else end, .int);
                if (try self.sliceResult(target)) |result| return result;
                if (target == .any) {
                    const message = "unchecked Any used as a slice receiver must be validated; validate with `.require(Type)` or use a checked type pattern";
                    try self.err("check.dynamic-boundary", message, slice.target.span, message);
                    return .poison;
                }
                if (self.facts.table.desc(target) == .variable) {
                    if (try self.inferProjection(target, e.span, .slice)) |result| return result;
                }
                if (target != .poison) {
                    const message = "slicing requires List, Str, or Bytes";
                    try self.err("check.slice-type", message, e.span, message);
                }
                return .poison;
            },
            .index => |x| {
                if (x.access == .guarded) return self.checkGuardedSelection(e, x.target);
                try self.redundantParens(x.target, .unary);
                const receiver = unparen(x.target);
                if (receiver.kind == .name) {
                    if (self.lookup(receiver.kind.name)) |binding| {
                        if (self.dynamicContractOf(binding)) |contract| {
                            const key = (try self.dynamicModuleKey(x.index)) orelse return .poison;
                            if (try self.dynamicModuleProjection(e, binding, contract, key)) |ty| return ty;
                            return self.dynamicValueRead(e, binding, contract, key, false);
                        }
                    }
                }
                const target = try self.checkOperand(x.target);
                if (target == .erased_record) {
                    try self.mismatch(x.index.span, .str, try self.checkExpr(x.index));
                    return .any;
                }
                if (self.facts.table.isOpen(target)) {
                    const key = try self.checkExpr(x.index);
                    if (key == .int) {
                        if (self.isList(target)) return self.itemOf(target);
                        if (self.facts.table.desc(target) == .variable) {
                            if (try self.inferProjection(target, e.span, .list_index)) |item| return item;
                        }
                    }
                    try self.unsupported(e.span, "indexing an inferred type");
                    return .poison;
                }
                if (target != .poison and self.facts.table.view().isRecord(target)) {
                    const key_type = try self.checkExpr(x.index);
                    try self.mismatch(x.index.span, .str, key_type);
                    if (key_type == .str) {
                        if (try self.constantStringKey(x.index)) |key| {
                            const view = self.facts.table.view();
                            if (view.field(target, key)) |index| {
                                try self.facts.record_indexes.put(self.arena, e.id, index);
                                return view.desc(target).record[index].ty;
                            }
                        }
                    }
                    try self.unsupported(e.span, "dynamic record indexing");
                    return .poison;
                }
                const collection = self.facts.table.desc(target);
                if (collection == .map) {
                    const key = try self.checkExpr(x.index);
                    if (!self.mapKeyFits(collection.map.key, key)) try self.mismatch(x.index.span, collection.map.key, key);
                    return collection.map.value;
                }
                if (target != .poison and self.facts.table.view().isOptional(target)) {
                    const inner = try self.facts.table.name(self.diags.arena, self.facts.table.view().present(target));
                    const message = try self.diags.fmt("indexing needs a present value, found {s}?", .{inner});
                    const label = try self.diags.fmt("use `?[...]` or test for null before indexing {s}", .{inner});
                    try self.err("check.index-type", message, e.span, label);
                    return .poison;
                }
                if (target == .poison) {
                    _ = try self.checkExpr(x.index);
                    return .poison;
                }
                try self.mismatch(x.index.span, .int, try self.checkExpr(x.index));
                if (self.isList(target)) {
                    try self.checkLiteralIndex(x.target, x.index);
                    return self.itemOf(target);
                }
                try self.err("check.index-type", "indexing requires List or Record", e.span, "indexing requires List or Record");
                return .poison;
            },
            .error_context => |scope| {
                _ = try self.checkArgType(scope.label, .str, .branch_value);
                const completion = if (self.return_expression) |tail| tail.id == e.id and self.facts.table.desc(tail.expected) == .result else false;
                return self.blockValueExpected(scope.body, if (completion) .proc_completion else .expression, result_expected);
            },
            .block => |b| {
                const completion = if (self.return_expression) |tail| tail.id == e.id and self.facts.table.desc(tail.expected) == .result else false;
                return self.blockValue(b, if (completion) .proc_completion else .expression);
            },
            .take_stream => |take| {
                const input = unparen(take.source);
                const lazy = switch (input.kind) {
                    .pipeline => |stage| stage.stage == .where or stage.stage == .flat_map,
                    .key_pipeline => |stage| stage.operator == .unique,
                    else => false,
                };
                if (lazy or self.namedStreamProducer(take.source) != null) {
                    try self.unsupported(take.stage, "the `|>` operator");
                    return .poison;
                }
                const source = try self.checkExpr(take.source);
                if (source == .poison) return .poison;
                if (!self.isList(source)) return self.unsupportedTypeExpr(e, "the `|>` operator");
                try self.checkArgAs(take.limit, .int);
                return source;
            },
            .collect_stream => |iterable| {
                const source = unparen(iterable);
                if ((source.kind == .pipeline and (source.kind.pipeline.stage.transformsItems() or source.kind.pipeline.stage == .tee)) or source.kind == .sort_pipeline) {
                    const mapped = try self.checkExpr(iterable);
                    if (mapped == .poison or self.isList(mapped)) return mapped;
                    return self.unsupportedTypeExpr(e, "collecting this pipeline value");
                }
                if (source.kind == .parallel_pipeline) return self.checkExpr(iterable);
                if (source.kind == .name) {
                    if (self.lookup(source.kind.name)) |binding| {
                        if (try self.boundStream(binding)) |stream| {
                            try self.redundantParens(iterable, .none);
                            try self.facts.bound_stream_collections.put(self.arena, e.id, stream);
                            return (try self.listOf(self.facts.table.desc(stream.cursor).stream)) orelse .poison;
                        }
                    }
                }
                const item = try self.forItemType(null, e.id, iterable);
                if (item == .poison) return .poison;
                if (!self.facts.collected_streams.contains(e.id)) {
                    try self.unsupported(e.span, "the `|>` operator");
                    return .poison;
                }
                return (try self.listOf(item)) orelse .poison;
            },
            .pipeline => |p| return self.pipelineType(e, p),
            .aggregate_pipeline => |aggregate| return switch (aggregate.operator) {
                .sum => self.sumPipelineType(e, aggregate),
                .min, .max => self.extremaPipelineType(e, aggregate),
                .first => self.firstPipelineType(e, aggregate.source),
            },
            .fold_pipeline => |fold| return self.foldPipelineType(e, fold),
            .sort_pipeline => |sort| return self.sortPipelineType(e, sort),
            .count_pipeline => |count| return self.countPipelineType(e, count),
            .key_pipeline => |key| return self.keyPipelineType(e, key),
            .parallel_pipeline => |parallel| return self.parallelPipelineType(e, parallel),
            .reduce_by => |reduce| return self.reduceByType(e, reduce),
            .shape_pipeline => |stage| return self.shapePipelineType(e, stage),
            .buffer_adapter => |adapter| {
                if (adapter.invalid_arity) {
                    const message = "stream stage does not accept call arguments";
                    try self.err("check.arity", message, adapter.stage, message);
                }
                switch (adapter.source.kind) {
                    .pipeline, .collect_stream, .take_stream, .aggregate_pipeline, .sort_pipeline, .count_pipeline,
                    .key_pipeline, .shape_pipeline, .parallel_pipeline, .fold_pipeline, .reduce_by, .table_print, .buffer_adapter,
                    => {
                        const message = "adapter stages are valid only as the first structured pipeline stage";
                        try self.err("check.stream-adapter", message, adapter.stage, message);
                        return self.facts.table.list(self.arena, .any);
                    },
                    else => {},
                }
                const input = try self.checkExpr(adapter.source);
                const item: Type = if (adapter.kind == .bytes_chunks) .bytes else .str;
                if (self.facts.table.isOpen(input)) {
                    try self.unifyTypes(item, input, adapter.stage);
                } else try self.mismatch(adapter.stage, item, input);
                if (adapter.kind == .bytes_chunks) {
                    const size = adapter.kind.bytes_chunks;
                    try self.checkArgAs(size, .int);
                    if (isNonpositiveIntLiteral(size)) {
                        const message = "stream option must be positive";
                        try self.err("check.bytes-chunks", message, size.span, message);
                    }
                }
                return self.facts.table.list(self.arena, if (adapter.kind == .json_lines) .any else item);
            },
            .table_print => |table| return self.tablePrintType(e, table),
            .if_let_expr => |branch| {
                if (!isValueIf(branch)) return self.unsupportedTypeExpr(e, "a pattern guard with a non-value branch");
                return self.checkIfLet(branch, .value, result_expected);
            },
            .if_expr => |i| {
                const saved_empty_map = self.empty_map_expected;
                defer self.empty_map_expected = saved_empty_map;
                const expected = if (self.list_expected) |ty| if (self.facts.table.desc(ty) == .map) ty else null else null;
                if (expected != null) self.list_expected = null;
                try self.condition(i.cond, "check.if-condition");
                const want = if (result_expected) |ty|
                    if (ty.isScalar() or self.isList(ty) or self.facts.table.desc(ty) == .result or self.facts.table.desc(ty) == .typed_result) ty else self.guardedOptionalExpectation(i.cond, ty)
                else null;
                if (expected) |ty| self.expectEmptyMapTail(i.then, ty);
                const then_expected = want orelse try self.reverseResultExpectation(i.then, i.otherwise);
                const then, const otherwise = if (then_expected == null and isEmptyListBlock(i.then) and !isEmptyListBlock(i.otherwise)) blk: {
                    const alternative = try self.blockValueAssuming(i.otherwise, i.cond, false, .expression, null);
                    const matched = try self.blockValueAssuming(i.then, i.cond, true, .expression, if (self.isList(alternative)) alternative else null);
                    break :blk .{ matched, alternative };
                } else blk: {
                    const matched = try self.blockValueAssuming(i.then, i.cond, true, .expression, then_expected);
                    self.empty_map_expected = saved_empty_map;
                    self.expectEmptyMapTail(i.otherwise, expected orelse matched);
                    const alternative = try self.checkResultAlternative(i.otherwise, i.cond, .expression, want, matched, e.span);
                    break :blk .{ matched, alternative };
                };
                if (want) |ty| return ty;
                if (then == .poison and otherwise == .poison) return self.unsupportedTypeExpr(e, "a value conditional with no completing branch");
                if (then == .poison) return otherwise;
                if (otherwise == .poison) return then;
                if (try self.guardOptionalResult(i.cond, then, otherwise, e.span)) |ty| return ty;
                if (then == .null and otherwise.isScalar()) return self.facts.table.optional(self.arena, otherwise);
                if (otherwise == .null and then.isScalar()) return self.facts.table.optional(self.arena, then);
                if (self.facts.table.isOpen(then) or self.facts.table.isOpen(otherwise)) {
                    if (self.ctx.func != null) if (self.guardedCopiedBranch(then, otherwise)) |ty| return ty;
                    if (then == .null) return self.facts.table.optional(self.arena, otherwise);
                    if (otherwise == .null) return self.facts.table.optional(self.arena, then);
                    try self.unifyTypes(then, otherwise, e.span);
                    return self.solver.substitute(then, &.{}, &.{});
                }
                if (self.facts.table.assignable(then, otherwise)) return otherwise;
                if (self.facts.table.assignable(otherwise, then)) return then;
                if (i.otherwise.stmts.len != 0) {
                    const tail = i.otherwise.stmts[i.otherwise.stmts.len - 1];
                    try self.mismatch(tail.span, then, otherwise);
                }
                return then;
            },
        }
    }

    fn checkGuardedSelection(self: *Checker, expression: *const ast.Expr, target_expr: *const ast.Expr) error{OutOfMemory}!Type {
        try self.redundantParens(target_expr, .unary);
        const target = try self.solver.substitute(try self.checkOperand(target_expr), &.{}, &.{});
        if (target == .poison) return .poison;
        const view = self.facts.table.view();
        if (self.facts.table.isOpen(target)) return self.unsupportedTypeExpr(expression, "guarded access on an inferred value");
        const propagates = view.desc(target) == .result or view.desc(target) == .typed_result;
        if (target == .any) {
            const message = "unchecked Any used as a guarded receiver must be validated; validate with `.require(Type)` or use a checked type pattern";
            try self.err("check.dynamic-boundary", message, expression.span, message);
            return .poison;
        }
        if (!propagates and !view.isOptional(target)) {
            if (expression.kind == .field) {
                const message = "`?.` requires an Optional or Result value";
                try self.err("check.null-safe-field", message, expression.span, message);
            } else {
                const message = "guarded indexing requires a checked Optional or Result receiver";
                try self.err("check.null-safe-index", message, expression.span, message);
            }
            return .poison;
        }
        const present = if (propagates and self.ctx.in_recovery) switch (view.desc(target)) {
            .result => |payload| payload,
            else => return self.unsupportedTypeExpr(expression, "typed Result propagation in a try block"),
        } else if (propagates) try self.checkPropagationType(target, expression.span) else view.present(target);
        if (present == .poison) return .poison;
        const selected = switch (expression.kind) {
            .slice => |slice| blk: {
                if (slice.start) |start| try self.checkArgAs(unparen(start), .int);
                if (slice.end) |end| try self.checkArgAs(unparen(end), .int);
                break :blk try self.sliceResult(present) orelse {
                    const message = "slicing requires List, Str, or Bytes";
                    try self.err("check.slice-type", message, expression.span, message);
                    return .poison;
                };
            },
            .field => |field| blk: {
                if (!view.isRecord(present)) return self.unsupportedTypeExpr(expression, "guarded field access on this receiver");
                const index = view.field(present, field.name) orelse {
                    const message = try self.diags.fmt("unknown field `{s}` on known record type", .{field.name});
                    try self.err("check.unknown-field", message, expression.span, "unknown field on known record type");
                    return .poison;
                };
                break :blk view.desc(present).record[index].ty;
            },
            .index => |index| blk: {
                const collection = view.desc(present);
                if (collection == .map) {
                    const key = try self.checkExpr(index.index);
                    if (!self.mapKeyFits(collection.map.key, key)) try self.mismatch(index.index.span, collection.map.key, key);
                    break :blk collection.map.value;
                }
                if (!self.isList(present)) return self.unsupportedTypeExpr(expression, "guarded indexing on this receiver");
                try self.mismatch(index.index.span, .int, try self.checkExpr(index.index));
                break :blk self.itemOf(present);
            },
            else => unreachable,
        };
        return if (propagates) selected else self.facts.table.optional(self.arena, selected);
    }

    fn checkLiteralIndex(self: *Checker, target: *const ast.Expr, index: *const ast.Expr) error{OutOfMemory}!void {
        const base = unparen(target);
        const subscript = unparen(index);
        if (base.kind != .list or subscript.kind != .unary or subscript.kind.unary.op != .neg) return;
        const magnitude = unparen(subscript.kind.unary.operand);
        if (magnitude.kind != .int) return;
        const distance = std.math.cast(u32, magnitude.kind.int) orelse return;
        if (distance <= base.kind.list.len) return;
        for (base.kind.list) |item| if (item.kind == .spread) return;
        const message = try self.diags.fmt("index -{d} is out of range for a list of {d} item(s)", .{ distance, base.kind.list.len });
        try self.err("check.index-out-of-range", message, index.span, message);
    }

    fn firstPipelineType(self: *Checker, expression: *const ast.Expr, source: *const ast.Expr) error{OutOfMemory}!Type {
        if (self.namedStreamProducer(source)) |index| {
            const stream = (try self.checkNamedStream(index, source, .value_pipeline)) orelse return .poison;
            try self.facts.collected_streams.put(self.arena, expression.id, stream);
            return self.facts.table.result(self.arena, self.facts.table.desc(stream.cursor).stream);
        }
        const input = unparen(source);
        if (input.kind == .name) {
            if (self.lookup(input.kind.name)) |binding| {
                if (try self.boundStream(binding)) |stream| {
                    try self.redundantParens(source, .none);
                    try self.facts.bound_stream_collections.put(self.arena, expression.id, stream);
                    return self.facts.table.result(self.arena, self.facts.table.desc(stream.cursor).stream);
                }
            }
        }
        const upstream = if (input.kind == .take_stream) unparen(input.kind.take_stream.source) else input;
        switch (upstream.kind) {
            // Callback stages need to stop as soon as first has an item.
            .pipeline, .key_pipeline, .shape_pipeline, .parallel_pipeline, .buffer_adapter =>
                return self.unsupportedTypeExpr(expression, "this stage before pipeline first"),
            else => {},
        }
        const ty = try self.checkExpr(source);
        if (ty == .poison) return .poison;
        if (!self.isList(ty)) return self.unsupportedTypeExpr(expression, "the `|>` operator");
        return self.facts.table.result(self.arena, self.itemOf(ty));
    }

    fn extremaPipelineType(self: *Checker, expression: *const ast.Expr, aggregate: anytype) error{OutOfMemory}!Type {
        if (self.namedStreamProducer(aggregate.source)) |index| {
            const stream = (try self.checkNamedStream(index, aggregate.source, .aggregate)) orelse return .poison;
            const item = self.facts.table.desc(stream.cursor).stream;
            if (!try self.checkExtremaItem(item, aggregate.stage, .stage, false)) return .poison;
            try self.facts.collected_streams.put(self.arena, expression.id, stream);
            return self.facts.table.result(self.arena, item);
        }
        const source = try self.checkExpr(aggregate.source);
        if (source == .poison) return .poison;
        const item = if (self.isList(source))
            self.itemOf(source)
        else if (self.facts.table.desc(source) == .variable) blk: {
            const projected = (try self.inferProjection(source, aggregate.source.span, .extrema_source)) orelse return self.unsupportedTypeExpr(expression, "the `|>` operator");
            try self.facts.aggregate_sources.put(self.arena, unparen(aggregate.source).id, {});
            break :blk projected;
        } else return self.unsupportedTypeExpr(expression, "the `|>` operator");
        if (self.facts.table.isOpen(item)) {
            const function = self.ctx.func orelse return self.unsupportedTypeExpr(expression, "the `|>` operator");
            const info = &self.facts.funcs[function];
            if (info.signature != .active) return self.unsupportedTypeExpr(expression, "the `|>` operator");
            const source_expr = unparen(aggregate.source);
            try info.operator_requirements.append(self.arena, .{ .extrema_item = .{
                .item = item,
                .stage = aggregate.stage,
                .inferred_literal_operands = source_expr.kind == .list and source_expr.kind.list.len > 1,
            } });
        } else if (!try self.checkExtremaItem(item, aggregate.stage, .stage, false)) return .poison;
        return self.facts.table.result(self.arena, item);
    }

    const ExtremaSite = enum { stage, application };

    fn checkExtremaItem(self: *Checker, item: Type, at: Span, site: ExtremaSite, inferred_literal_operands: bool) error{OutOfMemory}!bool {
        const view = self.facts.table.view();
        if (inferred_literal_operands and view.isRecord(item) and containsAny(self.facts.table, item, 0)) {
            try self.unsupported(at, "an extrema stage over inferred record operands with Any");
            return false;
        }
        if (view.isExtremaItem(item)) return true;
        if (item != .any) {
            const message = try self.diags.fmt("{s}MinMaxItem does not support {s}", .{ if (site == .application) "callable application requirement failed: " else "", try self.typeName(item) });
            try self.err("check.dynamic-boundary", message, at, message);
            return false;
        }
        const message = switch (site) {
            .stage => "unchecked Any used as an ordering operand must be validated; validate with `.require(Type)` or use a checked type pattern",
            .application => "callable application requirement failed: MinMaxItem does not support Any",
        };
        try self.err("check.dynamic-boundary", message, at, message);
        return false;
    }

    fn sumPipelineType(self: *Checker, expression: *const ast.Expr, sum: anytype) error{OutOfMemory}!Type {
        if (self.namedStreamProducer(sum.source)) |index| {
            const stream = (try self.checkNamedStream(index, sum.source, .aggregate)) orelse return .poison;
            const item = self.facts.table.desc(stream.cursor).stream;
            if (!try self.checkSum(.{ .value = item, .shape = .item, .stage = sum.stage }, .stage)) return .poison;
            try self.facts.collected_streams.put(self.arena, expression.id, stream);
            return .int;
        }
        const source = try self.checkExpr(sum.source);
        if (source == .poison) return .poison;
        const list_item = self.facts.table.view().sumItem(source);
        const requirement: SumRequirement = .{
            .value = list_item orelse source,
            .shape = if (list_item != null) .item else .collection,
            .stage = sum.stage,
        };
        if (self.facts.table.isOpen(requirement.value)) {
            const function = self.ctx.func orelse return self.unsupportedTypeExpr(expression, "the `|>` operator");
            const info = &self.facts.funcs[function];
            if (info.signature != .active) return self.unsupportedTypeExpr(expression, "the `|>` operator");
            try info.operator_requirements.append(self.arena, .{ .sum = requirement });
            if (requirement.shape == .collection) try self.facts.aggregate_sources.put(self.arena, unparen(sum.source).id, {});
            return .int;
        }
        return if (try self.checkSum(requirement, .stage)) .int else .poison;
    }

    fn sumSourceItem(self: *Checker, source: Type) ?Type {
        const view = self.facts.table.view();
        const descriptor = view.desc(source);
        return if (descriptor == .stream) descriptor.stream else view.sumItem(source);
    }

    fn checkSum(self: *Checker, sum: SumRequirement, site: PipelineRequirementSite) error{OutOfMemory}!bool {
        const at = switch (site) {
            .stage => sum.stage,
            .application => |application| application.argument orelse application.call,
        };
        const collection = sum.shape == .collection;
        const item = if (collection)
            self.sumSourceItem(sum.value) orelse {
                try self.unsupported(at, "the `|>` operator");
                return false;
            }
        else
            sum.value;
        if (item == .int) return true;
        if (item == .uint) {
            try self.unsupported(at, "the `|>` operator");
            return false;
        }
        if (site == .application and collection) {
            const label = try self.diags.fmt("expected Int, found {s}", .{try self.typeName(item)});
            const notes = try self.arena.dupe(diag.Secondary, &.{
                .{ .span = site.application.call, .label = "type inference started here" },
            });
            try self.diags.add(.{
                .code = "check.type-mismatch",
                .message = "inferred types disagree",
                .span = at,
                .label = label,
                .secondary = notes,
            });
        } else try self.mismatch(at, .int, item);
        return false;
    }

    fn tablePrintType(self: *Checker, expression: *const ast.Expr, table: anytype) error{OutOfMemory}!Type {
        if (self.namedStreamProducer(table.source) != null) {
            const item = try self.forItemType(null, expression.id, table.source);
            if (table.columns) |columns| try self.checkArgAs(columns, (try self.listOf(.str)).?);
            if (item == .poison) return .poison;
            if (!try self.checkTableRows(.{ .value = item, .shape = .row, .stage = table.stage }, .stage)) return .poison;
            const stream = self.facts.collected_streams.get(expression.id).?;
            return if (try self.registerTableStream(stream, item)) .unit else .poison;
        }
        const source = try self.checkExpr(table.source);
        if (table.columns) |columns| try self.checkArgAs(columns, (try self.listOf(.str)).?);
        if (source == .poison) return .poison;
        const view = self.facts.table.view();
        const is_list = view.isList(source);
        const rows: TableRowsRequirement = .{
            .value = if (is_list) view.item(source) else source,
            .shape = if (is_list) .row else .collection,
            .stage = table.stage,
        };
        if (is_list and view.isRecord(rows.value)) return .unit;
        if (self.facts.table.isOpen(rows.value)) {
            const function = self.ctx.func orelse return self.unsupportedTypeExpr(expression, "the `|>` operator");
            const info = &self.facts.funcs[function];
            if (info.signature != .active) return self.unsupportedTypeExpr(expression, "the `|>` operator");
            try info.operator_requirements.append(self.arena, .{ .table_rows = rows });
            if (rows.shape == .collection) try self.facts.table_sources.put(self.arena, unparen(table.source).id, {});
            return .unit;
        }
        if (!is_list) return self.unsupportedTypeExpr(expression, "the `|>` operator");
        _ = try self.checkTableRows(rows, .stage);
        return .poison;
    }

    fn checkTableRows(self: *Checker, rows: TableRowsRequirement, site: PipelineRequirementSite) error{OutOfMemory}!bool {
        const view = self.facts.table.view();
        const list = rows.shape == .collection and view.isList(rows.value);
        const stream = rows.shape == .collection and view.desc(rows.value) == .stream;
        const actual = if (list)
            view.item(rows.value)
        else if (stream)
            view.desc(rows.value).stream
        else
            rows.value;
        if ((rows.shape == .row or list or stream) and view.isRecord(actual)) return true;
        const application = switch (site) {
            .stage => {
                const message = "table.print requires record stream items";
                try self.err("check.table-print", message, rows.stage, message);
                return false;
            },
            .application => |call| call,
        };
        if (actual == .any) {
            const message = "generic call instantiation failed: row argument remains unresolved";
            try self.err("check.local-inference", message, application.call, message);
            return false;
        }
        const label = try self.diags.fmt("expected <type needs an annotation>, found {s}", .{try self.typeName(actual)});
        const notes: []const diag.Secondary = &.{
            .{ .span = application.call, .label = "type inference started here" },
            .{ .span = application.call, .label = "type established here" },
        };
        try self.diags.add(.{
            .code = "check.type-mismatch",
            .message = "inferred types disagree",
            .span = application.argument orelse application.call,
            .label = label,
            .secondary = try self.arena.dupe(diag.Secondary, if (list or stream) notes[0..1] else notes),
        });
        return false;
    }

    fn enterPureCallback(self: *Checker) ?usize {
        const previous = self.ctx.pure_callback_scope;
        if (self.ctx.kind == .pure) self.ctx.pure_callback_scope = self.scopes.items.len;
        return previous;
    }

    fn pipelineCallbackValue(self: *Checker, body: *const ast.Block, expected: ?Type) error{OutOfMemory}!Type {
        const previous = self.enterPureCallback();
        defer self.ctx.pure_callback_scope = previous;
        const outer_loops = self.ctx.loops;
        self.ctx.loops = 0;
        defer self.ctx.loops = outer_loops;
        return self.blockValueExpected(body, .expression, expected);
    }

    fn foldPipelineType(self: *Checker, expression: *const ast.Expr, fold: anytype) error{OutOfMemory}!Type {
        const statements = fold.body.stmts;
        if (statements.len == 0) return self.unsupportedTypeExpr(expression, "the `|>` operator");
        const tail = statements[statements.len - 1];
        const result_match = tail.kind == .result_match and tail.kind.result_match.value_form != null;
        if (tail.kind != .expr and !result_match) return self.unsupportedTypeExpr(expression, "the `|>` operator");
        for (statements[0 .. statements.len - 1]) |statement| switch (statement.kind) {
            .let, .assign, .expr, .command, .deferred => {},
            else => return self.unsupportedTypeExpr(expression, "the `|>` operator"),
        };
        const item_type = if (self.namedStreamProducer(fold.source)) |index| blk: {
            var stream = (try self.checkNamedStream(index, fold.source, .value_pipeline)) orelse return .poison;
            const item = self.facts.table.desc(stream.cursor).stream;
            if (stream.limit != null) {
                stream.collected_list = (try self.listOf(item)) orelse return self.unsupportedTypeExpr(expression, "the `|>` operator");
            }
            try self.facts.collected_streams.put(self.arena, expression.id, stream);
            break :blk item;
        } else blk: {
            const leading = if (fold.source.kind == .take_stream) fold.source.kind.take_stream else null;
            const input = try self.checkExpr(if (leading) |take| take.source else fold.source);
            if (input == .poison) return .poison;
            if (!self.isList(input)) return self.unsupportedTypeExpr(expression, "the `|>` operator");
            if (leading) |take| try self.checkArgAs(take.limit, .int);
            break :blk self.itemOf(input);
        };
        const initial = try self.checkExpr(fold.initial);
        if (initial == .poison) return .poison;
        if (initial == .unit) return self.unsupportedTypeExpr(expression, "a Unit fold accumulator");
        try self.invalidateForLoop(fold.body);
        try self.pushScope();
        defer self.popScope();
        const accumulator = try self.declare(fold.accumulator, initial, false, fold.accumulator_span);
        const item = try self.declare(fold.item, item_type, false, fold.item_span);
        const previous = self.ctx.in_pipeline;
        self.ctx.in_pipeline = true;
        defer self.ctx.in_pipeline = previous;
        const updated = try self.pipelineCallbackValue(fold.body, if (result_match) initial else null);
        if (updated == .poison) return .poison;
        if (self.facts.table.isOpen(initial) or self.facts.table.isOpen(updated)) {
            try self.unifyTypes(initial, updated, fold.stage);
        } else try self.mismatch(fold.stage, initial, updated);
        try self.facts.fold_slots.put(self.arena, expression.id, .{ .accumulator = accumulator.local, .item = item.local });
        return initial;
    }

    fn shapeItemType(self: *Checker, source: *const ast.Expr, at: *const ast.Expr) error{OutOfMemory}!Type {
        if (self.namedStreamProducer(source)) |index| {
            var stream = (try self.checkNamedStream(index, source, .value_pipeline)) orelse return .poison;
            const item = self.facts.table.desc(stream.cursor).stream;
            stream.collected_list = try self.facts.table.list(self.arena, item);
            try self.facts.collected_streams.put(self.arena, source.id, stream);
            self.facts.types[source.id] = stream.cursor;
            if (self.ctx.func) |function| try self.facts.funcs[function].expressions.append(self.arena, source.id);
            return item;
        }
        const input = try self.checkExpr(source);
        if (input == .poison) return .poison;
        if (self.sumSourceItem(input)) |item| {
            _ = try self.facts.table.list(self.arena, item);
            return item;
        }
        if (self.facts.table.desc(input) == .variable) {
            const item = (try self.inferProjection(input, source.span, .shape_source)) orelse
                return self.unsupportedTypeExpr(at, "the `|>` operator");
            try self.facts.aggregate_sources.put(self.arena, unparen(source).id, {});
            return item;
        }
        return self.unsupportedTypeExpr(at, "this shape stage input");
    }

    fn shapePipelineType(self: *Checker, expression: *const ast.Expr, stage: anytype) error{OutOfMemory}!Type {
        if (stage.operator == .drop and self.namedStreamProducer(stage.source) != null) return self.unsupportedTypeExpr(expression, "drop on a stream");
        const item = try self.shapeItemType(stage.source, expression);
        if (item == .poison) return .poison;
        switch (stage.operator) {
            .batch => |batch| {
                var enabled = false;
                for (batch.arguments) |arg| {
                    const value = unparen(arg.value);
                    if (arg.option == .max_argv) {
                        try self.checkArgAs(value, .bool);
                        enabled = enabled or value.kind != .boolean or value.kind.boolean;
                    } else {
                        try self.checkArgAs(value, .int);
                        if (isNonpositiveIntLiteral(value)) {
                            const message = "stream option must be positive";
                            try self.err("check.stream-batch", message, value.span, message);
                        }
                        enabled = true;
                    }
                }
                if (!enabled) {
                    const message = "batch requires an enabled count or byte limit";
                    try self.err("check.stream-batch", message, stage.stage, message);
                }
                const row = try self.facts.table.list(self.arena, item);
                return self.facts.table.list(self.arena, row);
            },
            .zip => |other| {
                const right = try self.shapeItemType(other, expression);
                if (right == .poison) return .poison;
                const row = (try self.facts.table.record(self.arena, &.{
                    .{ .name = "left", .ty = item }, .{ .name = "right", .ty = right },
                })).?;
                return self.facts.table.list(self.arena, row);
            },
            .drop, .repeat => |count| try self.checkArgAs(count, .int),
            .shuffle => |seed| if (seed) |value| try self.checkArgAs(value, .int),
            .range => |bounds| for (bounds) |bound| try self.checkArgAs(bound.value, .int),
        }
        return self.facts.table.list(self.arena, if (stage.operator == .range) .int else item);
    }

    fn reduceByType(self: *Checker, expression: *const ast.Expr, reduce: anytype) error{OutOfMemory}!Type {
        if (!plainValueCallback(reduce.body)) return self.unsupportedTypeExpr(expression, "the `|>` operator");
        const item_type = if (self.namedStreamProducer(reduce.source)) |index| blk: {
            if (unparen(reduce.source).kind == .take_stream) return self.unsupportedTypeExpr(expression, "the `|>` operator");
            const stream = (try self.checkNamedStream(index, reduce.source, .value_pipeline)) orelse return .poison;
            try self.facts.collected_streams.put(self.arena, expression.id, stream);
            break :blk self.facts.table.desc(stream.cursor).stream;
        } else blk: {
            const iterable = try self.checkExpr(reduce.source);
            if (iterable == .poison) return .poison;
            if (!self.isList(iterable)) return self.unsupportedTypeExpr(expression, "the `|>` operator");
            break :blk self.itemOf(iterable);
        };
        switch (reduce.options) {
            .fixed => |fixed| if (fixed.jobs) |jobs| try self.checkReduceJobs(jobs),
            .configured => |configuration| for (configuration.arguments) |argument| {
                if (argument.option == .jobs) try self.checkReduceJobs(argument.value) else try self.checkArgAs(argument.value, .bool);
            },
            .invalid_literal => |maybe_jobs| {
                if (maybe_jobs) |jobs| try self.checkReduceJobs(jobs);
                const message = "reduce-by requires exactly one enabled reduction mode";
                try self.err("check.stream-reduce-mode", message, reduce.stage, message);
            },
        }
        try self.invalidateForLoop(reduce.body);
        try self.pushScope();
        defer self.popScope();
        const binding = try self.declare(reduce.binding, item_type, false, reduce.binding_span);
        const previous = self.ctx.in_pipeline;
        self.ctx.in_pipeline = true;
        defer self.ctx.in_pipeline = previous;
        const projected = self.solver.resolve(try self.pipelineCallbackValue(reduce.body, null));
        if (projected == .poison) return .poison;
        const key = (try self.reduceField(projected, "key", reduce.stage)) orelse return .poison;
        const value = (try self.reduceField(projected, "value", reduce.stage)) orelse return .poison;
        if (key == .any) return self.unsupportedTypeExpr(expression, "this reduce-by key type");
        switch (reduce.options) {
            .fixed => |fixed| if (!try self.requireReduceValue(value, fixed.mode, reduce.stage)) return .poison,
            .configured => |configuration| {
                for (configuration.possible_modes) |mode| {
                    if (!try self.requireReduceValue(value, mode, reduce.stage)) return .poison;
                }
            },
            .invalid_literal => {},
        }
        try self.facts.reduce_items.put(self.arena, expression.id, binding.local);
        return self.facts.table.map(self.arena, .str, value);
    }

    fn checkReduceJobs(self: *Checker, expression: *const ast.Expr) error{OutOfMemory}!void {
        try self.checkArgAs(expression, .int);
        if (isNonpositiveIntLiteral(expression)) {
            const message = "stream option must be positive";
            try self.err("check.stream-jobs", message, expression.span, message);
        }
    }

    fn reduceField(self: *Checker, record: Type, name: []const u8, stage: Span) error{OutOfMemory}!?Type {
        const view = self.facts.table.view();
        switch (view.desc(record)) {
            .variable => {
                if (try self.inferProjection(record, stage, .{ .field = .{ .name = name, .access = .{ .read = null } } })) |field| return field;
                try self.unsupported(stage, "an inferred reduce-by projection");
                return null;
            },
            .record => |fields| if (view.field(record, name)) |index| return fields[index].ty,
            else => {},
        }
        const message = "reduce-by requires a record with key and value fields";
        try self.err("check.type-mismatch", message, stage, message);
        return null;
    }

    fn requireReduceValue(self: *Checker, ty: Type, mode: ast.ReduceMode, stage: Span) error{OutOfMemory}!bool {
        const item = self.solver.resolve(ty);
        if (self.facts.table.isOpen(item)) {
            if (self.ctx.func) |function| {
                const info = &self.facts.funcs[function];
                if (info.signature == .active) {
                    try info.operator_requirements.append(self.arena, .{ .reduce_value = .{ .item = item, .mode = mode, .stage = stage } });
                    return true;
                }
            }
            try self.unsupported(stage, "this reduce-by value type");
            return false;
        }
        return self.checkReduceValue(item, mode, stage, .stage);
    }

    fn checkReduceValue(self: *Checker, item: Type, mode: ast.ReduceMode, at: Span, site: ExtremaSite) error{OutOfMemory}!bool {
        switch (mode) {
            .min, .max => return self.checkExtremaItem(item, at, site, false),
            .sum => if (self.facts.table.view().isReduceSumItem(item)) return true,
        }
        try self.unsupported(at, "this reduce-by value type");
        return false;
    }

    fn pipelineType(self: *Checker, e: *const ast.Expr, pipeline: anytype) error{OutOfMemory}!Type {
        return self.valuePipelineType(e, pipeline);
    }

    fn valuePipelineType(self: *Checker, expression: *const ast.Expr, pipeline: anytype) error{OutOfMemory}!Type {
        if (!self.runnableNamedStageCallback(pipeline.named_callback)) return self.unsupportedTypeExpr(expression, "the `|>` operator");
        const statements = pipeline.body.stmts;
        const observes = pipeline.stage == .each or pipeline.stage == .tee;
        if (statements.len == 0 and !observes) return self.unsupportedTypeExpr(expression, "the `|>` operator");
        for (statements[0 .. statements.len -| 1]) |statement| switch (statement.kind) {
            .let, .assign, .expr, .command, .deferred, .@"for", .@"if" => {},
            else => return self.unsupportedTypeExpr(expression, "the `|>` operator"),
        };
        const tail = if (statements.len == 0) null else statements[statements.len - 1];
        const saved_pipeline = self.ctx.in_pipeline;
        self.ctx.in_pipeline = true;
        defer self.ctx.in_pipeline = saved_pipeline;
        if (tail != null and tail.?.kind == .@"return" and pipeline.stage == .map) return self.returningPipelineType(expression, pipeline);
        if ((!observes and tail.?.kind != .expr and !isValueIf(tail.?)) or pipeline.suffix == .count or
            (pipeline.suffix == .sort and pipeline.suffix.sort.take != null)) {
            return self.unsupportedTypeExpr(expression, "the `|>` operator");
        }
        const item_type = if (self.namedStreamProducer(pipeline.iterable)) |index| blk: {
            if (pipeline.suffix == .sort or unparen(pipeline.iterable).kind == .take_stream) {
                return self.unsupportedTypeExpr(expression, "the `|>` operator");
            }
            const stream = (try self.checkNamedStream(index, pipeline.iterable, .value_pipeline)) orelse return .poison;
            try self.facts.collected_streams.put(self.arena, expression.id, stream);
            break :blk self.facts.table.desc(stream.cursor).stream;
        } else blk: {
            const input = pipeline.iterable;
            const leading = if (input.kind == .take_stream) input.kind.take_stream else null;
            const iterable = try self.checkExpr(if (leading) |take| take.source else input);
            if (iterable == .poison) return .poison;
            if (!self.isList(iterable)) return self.unsupportedTypeExpr(expression, "the `|>` operator");
            if (leading) |take| try self.checkArgAs(take.limit, .int);
            break :blk self.itemOf(iterable);
        };
        if (pipeline.suffix == .take) try self.checkArgAs(pipeline.suffix.take, .int);
        try self.invalidateForLoop(pipeline.body);
        const mapped = blk: {
            try self.pushScope();
            defer self.popScope();
            const binding = try self.declare(pipeline.binding, item_type, false, pipeline.binding_span);
            const saved_statement = self.ctx.statement_expr;
            if (observes) if (tail) |stmt| {
                if (stmt.kind == .expr) self.ctx.statement_expr = unparen(stmt.kind.expr).id;
            };
            defer self.ctx.statement_expr = saved_statement;
            break :blk .{ .local = binding.local, .item_type = try self.pipelineCallbackValue(pipeline.body, null) };
        };
        if (mapped.item_type == .poison) return .poison;
        const result = switch (pipeline.stage) {
            .map => (try self.listOf(mapped.item_type)) orelse return self.unsupportedTypeExpr(expression, "the `|>` operator"),
            .each, .tee => blk: {
                if (mapped.item_type != .unit) {
                    const result = self.facts.table.desc(mapped.item_type);
                    const view = self.facts.table.view();
                    const supported = switch (result) {
                        .result => |item| item == .unit,
                        .typed_result => |typed| typed.item == .unit,
                        else => false,
                    };
                    const at = if (tail) |stmt| stmt.span else pipeline.stage_span;
                    if (supported) {
                        if (result == .typed_result and !view.isStreamError(result.typed_result.failure))
                            return self.unsupportedTypeExpr(expression, "this observer Result failure type");
                        if (view.desc(self.ctx.ret) == .typed_result) return self.unsupportedTypeExpr(expression, "propagating an observer into a typed Result");
                        try self.requirePropagation(at);
                    } else if (mapped.item_type == .bool) {
                        try self.boolStatement(at);
                    } else try self.mismatch(at, .unit, mapped.item_type);
                }
                if (pipeline.stage == .each) break :blk .unit;
                break :blk (try self.listOf(item_type)) orelse return self.unsupportedTypeExpr(expression, "the `|>` operator");
            },
            .where, .any, .all => blk: {
                const predicate = self.solver.resolve(mapped.item_type);
                if (self.facts.table.desc(predicate) == .variable) {
                    try self.unifyTypes(predicate, .bool, pipeline.stage_span);
                } else if (predicate != .bool) {
                    try self.mismatch(pipeline.stage_span, .bool, predicate);
                    return .poison;
                }
                if (pipeline.stage != .where) break :blk .bool;
                break :blk (try self.listOf(item_type)) orelse return self.unsupportedTypeExpr(expression, "the `|>` operator");
            },
            .flat_map => blk: {
                if (self.isList(mapped.item_type)) break :blk mapped.item_type;
                if (self.facts.table.isOpen(mapped.item_type) or self.facts.table.desc(mapped.item_type) == .stream) {
                    return self.unsupportedTypeExpr(expression, "the `|>` operator");
                }
                const message = "flat-map blocks must produce List or Stream";
                try self.err("check.flat-map", message, pipeline.stage_span, message);
                return .poison;
            },
        };
        if (pipeline.suffix == .sort) {
            const sort = pipeline.suffix.sort;
            if (sort.descending) |descending| try self.checkArgAs(descending, .bool);
            if (!try self.requirePipelineKey(.sort, mapped.item_type, sort.span)) return .poison;
        }
        try self.facts.map_pipelines.put(self.arena, expression.id, .{ .item = mapped.local, .mode = .produce });
        return result;
    }

    fn returningPipelineType(self: *Checker, expression: *const ast.Expr, pipeline: anytype) error{OutOfMemory}!Type {
        const function = self.ctx.func orelse return self.unsupportedTypeExpr(expression, "the `|>` operator");
        const completion = self.ctx.completion_pipeline orelse return self.unsupportedTypeExpr(expression, "the `|>` operator");
        const kind = self.facts.funcs[function].decl.kind;
        if ((kind != .pure and kind != .proc) or completion.expression != expression.id) {
            return self.unsupportedTypeExpr(expression, "the `|>` operator");
        }
        const nonempty = self.knownNonemptyList(pipeline.iterable);
        const unbound_result = completion.binding == .inferred and self.facts.funcs[function].signature == .active;
        if (!nonempty and pipeline.suffix != .count and (pipeline.suffix != .sort or !unbound_result)) {
            return self.unsupportedTypeExpr(expression, "the `|>` operator");
        }
        const iterable = try self.checkExpr(pipeline.iterable);
        if (iterable == .poison) return .poison;
        if (!self.isList(iterable)) return self.unsupportedTypeExpr(expression, "the `|>` operator");
        switch (pipeline.suffix) {
            .none, .count => {},
            .take => |count| {
                const limit = unparen(count);
                if (limit.kind != .int) return self.unsupportedTypeExpr(expression, "the `|>` operator");
                if (limit.kind.int == 0) {
                    if (unbound_result) return self.unboundPipelineResult(function);
                    return self.unsupportedTypeExpr(expression, "the `|>` operator");
                }
                try self.checkArgAs(count, .int);
            },
            .sort => |sort| {
                if (sort.descending) |descending| try self.checkArgAs(descending, .bool);
                if (sort.take) |take| try self.checkArgAs(take, .int);
                if (!nonempty) {
                    const message = "SortKey does not support <unknown>";
                    try self.err("check.stream-sort", message, sort.span, message);
                    return self.unboundPipelineResult(function);
                }
            },
        }
        try self.pushScope();
        defer self.popScope();
        const binding = try self.declare(pipeline.binding, self.itemOf(iterable), false, pipeline.binding_span);
        const previous = self.enterPureCallback();
        defer self.ctx.pure_callback_scope = previous;
        try self.checkBlock(pipeline.body);
        const completes = nonempty or pipeline.suffix != .count;
        try self.facts.map_pipelines.put(self.arena, expression.id, .{
            .item = binding.local,
            .mode = if (completes) .complete else .count_empty,
        });
        if (completes) self.ctx.return_reachable = false;
        return if (pipeline.suffix == .count) .int else .poison;
    }

    fn sortPipelineType(self: *Checker, expression: *const ast.Expr, sort: anytype) error{OutOfMemory}!Type {
        const list = if (self.namedStreamProducer(sort.source)) |index| blk: {
            var stream = (try self.checkNamedStream(index, sort.source, .value_pipeline)) orelse return .poison;
            const item = self.facts.table.desc(stream.cursor).stream;
            const collected = (try self.listOf(item)) orelse return self.unsupportedTypeExpr(expression, "the `|>` operator");
            if (sort.key == null or stream.limit != null) stream.collected_list = collected;
            try self.facts.collected_streams.put(self.arena, expression.id, stream);
            break :blk collected;
        } else try self.checkExpr(sort.source);
        if (list == .poison) return .poison;
        if (!self.isList(list)) return self.unsupportedTypeExpr(expression, "the `|>` operator");
        if (sort.descending) |descending| try self.checkArgAs(descending, .bool);
        const item = self.itemOf(list);
        if (sort.key) |callback| {
            if (!self.runnableNamedStageCallback(callback.named)) return self.unsupportedTypeExpr(expression, "the `|>` operator");
            if (!plainValueCallback(callback.body)) return self.unsupportedTypeExpr(expression, "the `|>` operator");
            const keyed = try self.checkKeyCallback(callback, item);
            if (keyed.ty == .poison or !try self.requirePipelineKey(.sort, keyed.ty, sort.stage)) return .poison;
            const keys = (try self.listOf(keyed.ty)) orelse return self.unsupportedTypeExpr(expression, "the `|>` operator");
            try self.facts.key_stages.put(self.arena, expression.id, .{ .item = keyed.local, .keys = keys });
        } else if (!try self.requirePipelineKey(.sort, item, sort.stage)) return .poison;
        return list;
    }

    fn countPipelineType(self: *Checker, expression: *const ast.Expr, count: anytype) error{OutOfMemory}!Type {
        if (self.namedStreamProducer(count.source) != null) return self.unsupportedTypeExpr(expression, "the `|>` operator");
        const input = try self.checkExpr(count.source);
        if (input == .poison) return .poison;
        if (!self.isList(input) or !plainValueCallback(count.key.body)) return self.unsupportedTypeExpr(expression, "the `|>` operator");
        const keyed = try self.checkKeyCallback(count.key, self.itemOf(input));
        if (keyed.ty == .poison or !try self.requirePipelineKey(.count, keyed.ty, count.stage)) return .poison;
        try self.facts.key_stages.put(self.arena, expression.id, .{ .item = keyed.local });
        return self.facts.table.map(self.arena, .str, .int);
    }

    fn keyPipelineType(self: *Checker, expression: *const ast.Expr, stage: anytype) error{OutOfMemory}!Type {
        if (!plainValueCallback(stage.key.body)) return self.unsupportedTypeExpr(expression, "the `|>` operator");
        const list = if (self.namedStreamProducer(stage.source)) |index| blk: {
            if (unparen(stage.source).kind == .take_stream) return self.unsupportedTypeExpr(expression, "the `|>` operator");
            const stream = (try self.checkNamedStream(index, stage.source, .value_pipeline)) orelse return .poison;
            try self.facts.collected_streams.put(self.arena, expression.id, stream);
            break :blk (try self.listOf(self.facts.table.desc(stream.cursor).stream)) orelse
                return self.unsupportedTypeExpr(expression, "the `|>` operator");
        } else try self.checkExpr(stage.source);
        if (list == .poison) return .poison;
        if (!self.isList(list)) return self.unsupportedTypeExpr(expression, "the `|>` operator");
        const key = try self.checkKeyCallback(stage.key, self.itemOf(list));
        if (key.ty == .poison) return .poison;
        const keys = (try self.listOf(key.ty)) orelse return self.unsupportedTypeExpr(expression, "this pipeline key type");
        switch (stage.operator) {
            .unique => {
                try self.facts.key_stages.put(self.arena, expression.id, .{ .item = key.local, .keys = keys });
                return list;
            },
            .group => {
                const row = (try self.facts.table.record(self.arena, &.{
                    .{ .name = "items", .ty = list },
                    .{ .name = "key", .ty = key.ty },
                })).?;
                try self.facts.key_stages.put(self.arena, expression.id, .{ .item = key.local });
                return (try self.listOf(row)) orelse return self.unsupportedTypeExpr(expression, "this pipeline key type");
            },
        }
    }

    fn parallelPipelineType(self: *Checker, expression: *const ast.Expr, stage: anytype) error{OutOfMemory}!Type {
        const callback = stage.callback;
        if (!parallelValueCallback(callback.body)) return self.unsupportedTypeExpr(expression, "the `|>` operator");
        const statements = callback.body.stmts;
        const tail = statements[statements.len - 1].kind.expr;
        const identity = statements.len == 1 and tail.kind == .name and std.mem.eql(u8, tail.kind.name, callback.binding);
        const jobs = if (stage.jobs) |value| unparen(value) else null;
        const workers = !identity and (jobs == null or jobs.?.kind != .int or jobs.?.kind.int != 1);
        const list = if (self.namedStreamProducer(stage.source)) |index| blk: {
            if (workers) return self.unsupportedTypeExpr(expression, "a multi-worker par-map over a stream");
            if (unparen(stage.source).kind == .take_stream) return self.unsupportedTypeExpr(expression, "the `|>` operator");
            var stream = (try self.checkNamedStream(index, stage.source, .value_pipeline)) orelse return .poison;
            const item = self.facts.table.desc(stream.cursor).stream;
            const collected = (try self.listOf(item)) orelse return self.unsupportedTypeExpr(expression, "the `|>` operator");
            stream.collected_list = collected;
            try self.facts.collected_streams.put(self.arena, expression.id, stream);
            break :blk collected;
        } else try self.checkExpr(stage.source);
        if (list == .poison) return .poison;
        if (!self.isList(list)) return self.unsupportedTypeExpr(expression, "the `|>` operator");
        if (stage.jobs) |value| try self.checkArgAs(value, .int);
        if (identity) {
            try self.facts.parallel_stages.put(self.arena, expression.id, .identity);
            return list;
        }
        const previous_scope = self.ctx.parallel_scope;
        self.ctx.parallel_scope = self.scopes.items.len;
        defer self.ctx.parallel_scope = previous_scope;
        const previous_worker = self.ctx.parallel_worker;
        self.ctx.parallel_worker = previous_worker or workers;
        defer self.ctx.parallel_worker = previous_worker;
        const mapped = try self.checkKeyCallback(callback, self.itemOf(list));
        if (mapped.ty == .poison) return .poison;
        if (mapped.ty == .unit) {
            const message = "par-map requires a tail value";
            try self.err("check.map-tail", message, stage.stage, message);
            return .poison;
        }
        try self.facts.parallel_stages.put(self.arena, expression.id, if (workers) .{ .workers = mapped.local } else .{ .single_worker = mapped.local });
        return (try self.listOf(mapped.ty)) orelse return self.unsupportedTypeExpr(expression, "the `|>` operator");
    }

    fn runnableNamedStageCallback(self: *Checker, callback: ?*const ast.Expr) bool {
        const expression = callback orelse return true;
        if (expression.kind == .name) {
            if (self.bindingInScope(expression.kind.name)) |binding| {
                if (self.facts.table.desc(binding.ty) == .module_callable) return true;
            }
        }
        const target = self.callableAliasTarget(expression) orelse return false;
        const decl = self.facts.funcs[target].decl;
        return (decl.kind == .pure or decl.kind == .proc) and !decl.cli;
    }

    fn checkKeyCallback(self: *Checker, callback: ast.KeyCallback, item: Type) error{OutOfMemory}!struct { local: u32, ty: Type } {
        try self.invalidateForLoop(callback.body);
        try self.pushScope();
        defer self.popScope();
        const previous = self.ctx.in_pipeline;
        self.ctx.in_pipeline = true;
        defer self.ctx.in_pipeline = previous;
        const binding = try self.declare(callback.binding, item, false, callback.binding_span);
        return .{ .local = binding.local, .ty = try self.pipelineCallbackValue(callback.body, null) };
    }

    fn requirePipelineKey(self: *Checker, domain: PipelineKeyDomain, ty: Type, at: Span) error{OutOfMemory}!bool {
        const item = self.solver.resolve(ty);
        const key: OperatorRequirement = .{ .pipeline_key = .{ .item = item, .span = at, .domain = domain } };
        if (key.status(self.facts.table) != .open) return self.checkPipelineKey(domain, item, at, .stage);
        if (self.ctx.func) |function| {
            const info = &self.facts.funcs[function];
            if (info.signature == .active) {
                try info.operator_requirements.append(self.arena, key);
                return true;
            }
        }
        try self.unsupported(at, "the `|>` operator");
        return false;
    }

    fn checkPipelineKey(self: *Checker, domain: PipelineKeyDomain, item: Type, at: Span, site: enum { stage, application }) error{OutOfMemory}!bool {
        const accepted = switch (domain) {
            .sort => self.facts.table.view().isSortKey(item),
            .count => item == .int or item == .uint or item == .str or item == .bool,
        };
        if (accepted) return true;
        if ((domain == .sort and self.facts.table.view().isRecord(item)) or item == .any) {
            try self.unsupported(at, if (domain == .sort) "a sort key of this type" else "a count key of this type");
            return false;
        }
        const prefix = if (site == .application) "callable application requirement failed: " else "";
        const trait = if (domain == .sort) "SortKey" else "CountKey";
        const message = try self.diags.fmt("{s}{s} does not support {s}", .{ prefix, trait, try self.typeName(item) });
        try self.err(if (domain == .sort) "check.stream-sort" else "check.stream-count-key", message, at, message);
        return false;
    }

    fn unboundPipelineResult(self: *Checker, function: u32) error{OutOfMemory}!Type {
        const start = self.facts.funcs[function].decl.body.span.start;
        const message = "callable generalization failed: Build(RecoveryType)";
        try self.err("check.local-inference", message, .{ .start = start, .end = start + 1 }, message);
        return .poison;
    }

    fn knownNonemptyList(self: *Checker, expression: *const ast.Expr) bool {
        const input = unparen(expression);
        if (input.kind == .name) {
            const binding = self.lookup(input.kind.name) orelse return false;
            return binding.nonempty_list;
        }
        if (input.kind != .list) return false;
        for (input.kind.list) |element| {
            if (element.kind != .spread) return true;
            const spread = unparen(element.kind.spread);
            if (spread.kind == .list) {
                for (spread.kind.list) |item| if (item.kind != .spread) return true;
            }
        }
        return false;
    }

    fn literalContext(self: *Checker, e: *const ast.Expr) ?*LiteralInference {
        const scope = self.literal_inference orelse return null;
        return if (scope.next == e) scope else null;
    }

    fn missingCollectionContract(self: *Checker, e: *const ast.Expr) bool {
        return self.missing_collection_contracts.contains(e.id);
    }

    fn lacksCollectionContract(self: *Checker, e: *const ast.Expr, infer_empty: bool, list_annotated: bool) bool {
        return switch (e.kind) {
            .paren => |inner| self.missingCollectionContract(inner),
            .result_match => |m| self.missingCollectionContract(m.failure) or self.missingCollectionContract(m.otherwise),
            .result_match_values => |m| for (m.arms) |arm| {
                if (self.missingCollectionContract(arm.value)) break true;
            } else false,
            .scalar_match => |m| for (m.arms) |arm| {
                if (self.missingCollectionContract(arm.value)) break true;
            } else false,
            .field => |f| self.missingCollectionContract(f.target),
            .index => |x| self.missingCollectionContract(x.target),
            .binary => |b| b.op == .add and (self.missingCollectionContract(b.lhs) or self.missingCollectionContract(b.rhs)),
            .record => |fields| for (fields) |field| {
                if (self.missingCollectionContract(field.value)) break true;
            } else false,
            .record_spread, .record_update => |entries| for (entries) |entry| {
                if (self.missingCollectionContract(entry.expression())) break true;
            } else false,
            .list => |items| if (list_annotated) false else if (items.len == 0) infer_empty else for (items) |item| {
                if (item.kind == .spread) {
                    const operand = item.kind.spread;
                    if (operand.kind == .list and operand.kind.list.len == 0) continue;
                    if (self.missingCollectionContract(operand)) break true;
                } else if (self.missingCollectionContract(item)) break true;
            } else false,
            else => false,
        };
    }

    fn checkLiteralPart(self: *Checker, e: *const ast.Expr, context: ?*LiteralInference) error{OutOfMemory}!Type {
        const scope = context orelse return self.checkExpr(e);
        const previous = scope.next;
        scope.next = e;
        defer scope.next = previous;
        return self.checkExpr(e);
    }

    fn recordType(self: *Checker, fields: []const ast.RecordField, context: ?*LiteralInference) error{OutOfMemory}!Type {
        var typed: std.ArrayList(types.Field) = .empty;
        var poisoned = false;
        for (fields, 0..) |f, i| {
            const ty = try self.checkLiteralPart(f.value, context);
            const duplicate = for (fields[0..i]) |earlier| {
                if (std.mem.eql(u8, earlier.name, f.name)) break true;
            } else false;
            if (duplicate) {
                try self.err("check.duplicate-record-field", "duplicate record field", f.span, "duplicate record field");
                poisoned = true;
                continue;
            }
            if (ty == .poison) poisoned = true;
            if (ty == .unit) {
                try self.unsupported(f.value.span, "a record field of this type");
                poisoned = true;
            }
            try typed.append(self.arena, .{ .name = f.name, .ty = ty });
        }
        if (poisoned) return .poison;
        return (try self.facts.table.record(self.arena, typed.items)).?;
    }

    fn recordSpreadType(self: *Checker, entries: []const ast.RecordEntry) error{OutOfMemory}!Type {
        const WrittenField = struct { ty: Type, span: Span, obscured_by: ?Span = null };
        var fields: std.StringArrayHashMapUnmanaged(WrittenField) = .empty;
        var saw_spread = false;
        var poisoned = false;
        for (entries) |entry| {
            const value = entry.expression();
            const ty = try self.checkExpr(value);
            if (ty == .poison) poisoned = true;
            switch (entry) {
                .field => |field| {
                    if (!saw_spread and fields.contains(field.name)) {
                        try self.err("check.duplicate-record-field", "duplicate record field", field.span, "duplicate record field");
                        poisoned = true;
                    }
                    if (ty == .null or ty == .unit) {
                        try self.unsupported(value.span, "a record field of this type");
                        poisoned = true;
                    }
                    try fields.put(self.arena, field.name, .{ .ty = ty, .span = field.span });
                },
                .spread => |spread| {
                    saw_spread = true;
                    const view = self.facts.table.view();
                    const desc = view.desc(ty);
                    if (ty == .poison) continue;
                    if (ty == .any) {
                        const message = "unchecked Any used as a record spread must be validated; validate with `.require(Type)` or use a checked type pattern";
                        try self.err("check.dynamic-boundary", message, value.span, message);
                        poisoned = true;
                        continue;
                    }
                    if (self.facts.table.isOpen(ty)) {
                        try self.unsupported(value.span, "a spread of an inferred record type");
                        poisoned = true;
                        continue;
                    }
                    if (desc != .record) {
                        try self.err("check.spread-not-record", "spread must be a record", spread.span, "spread must be a record");
                        poisoned = true;
                        continue;
                    }
                    for (fields.keys(), fields.values()) |name, *written| {
                        if (written.obscured_by == null and view.field(ty, name) == null) written.obscured_by = spread.span;
                    }
                    for (desc.record) |field| {
                        try fields.put(self.arena, field.name, .{ .ty = field.ty, .span = spread.span });
                    }
                },
            }
        }
        const typed = try self.arena.alloc(types.Field, fields.count());
        for (fields.keys(), fields.values(), typed) |name, written, *field| {
            field.* = .{ .name = name, .ty = written.ty };
            if (written.obscured_by) |spread| {
                const message = try self.diags.fmt("field `{s}` is written before a spread whose type does not name it, so the spread may replace it with a field of another type", .{name});
                try self.diags.add(.{
                    .code = "check.spread-hides-field",
                    .message = message,
                    .span = written.span,
                    .label = message,
                    .secondary = try self.arena.dupe(diag.Secondary, &.{.{ .span = spread, .label = "this spread's type does not name the field" }}),
                    .note = try self.diags.fmt("write `{s}` after the spread, or name `{s}` in the type of the spread's operand", .{ name, name }),
                });
                poisoned = true;
            }
        }
        if (poisoned) return .poison;
        return (try self.facts.table.record(self.arena, typed)).?;
    }

    fn recordUpdateType(self: *Checker, span: Span, entries: []const ast.RecordEntry) error{OutOfMemory}!Type {
        const base = if (entries[0] == .spread) blk: {
            const value = try self.checkExpr(entries[0].spread.value);
            if (value == .poison) return .poison;
            if (self.facts.table.isOpen(value)) {
                try self.unsupported(span, "a record update of an inferred record type");
                return .poison;
            }
            break :blk value;
        } else blk: {
            const message = "nested record updates require one leading record spread";
            try self.err("check.record-update-base", message, span, message);
            break :blk .poison;
        };
        if (base == .any) {
            const message = "unchecked Any used as a record update base must be validated; validate with `.require(Type)` or use a checked type pattern";
            try self.err("check.dynamic-boundary", message, span, message);
        } else if (!self.facts.table.view().isRecord(base) or self.facts.table.desc(base).record.len == 0) {
            const message = "nested record updates require a statically known record shape";
            try self.err("check.record-update-shape", message, span, message);
        }
        for (entries, 0..) |entry, index| switch (entry) {
            .spread => |spread| {
                if (index == 0) continue;
                const message = "nested record updates permit only the leading spread";
                try self.err("check.record-update-base", message, spread.span, message);
                _ = try self.checkExpr(spread.value);
            },
            .field => |field| {
                for (entries[0..index]) |previous| {
                    if (previous != .field or !recordUpdatePathsOverlap(previous.field, field)) continue;
                    const message = "record update targets must be disjoint";
                    try self.err("check.record-update-overlap", message, field.span, message);
                    break;
                }
                var selected = self.recordUpdateField(base, field.name);
                for (field.path_tail) |name| selected = self.recordUpdateField(selected, name);
                if (selected == .poison) {
                    const message = "every update target must select an existing field through known records";
                    try self.err("check.record-update-field", message, field.span, message);
                }
                const value = unparen(field.value);
                if (value.kind == .list or value.kind == .map or value.kind == .collect) self.list_expected = selected;
                if (value.kind == .variant or value.kind == .variant_payload) self.variant_expected = selected;
                if (field.value.kind == .record and self.facts.table.view().isRecord(selected)) {
                    try self.checkArgAs(field.value, selected);
                    continue;
                }
                const actual = try self.pathLiteralAs(value, try self.checkExpr(field.value), selected);
                if (updateNeedsValidation(self.facts.table.view(), actual, selected)) {
                    const message = "record update replacements require a checked field type";
                    try self.err("check.record-update-value", message, field.span, message);
                } else try self.mismatch(field.span, selected, actual);
            },
        };
        return base;
    }

    fn updateNeedsValidation(view: types.View, actual: Type, expected: Type) bool {
        if (actual == expected or actual == .poison or expected == .poison or expected == .any) return false;
        if (actual == .any or (actual == .erased_record and view.isRecord(expected))) return true;
        const source = view.desc(actual);
        return switch (view.desc(expected)) {
            .optional => |item| updateNeedsValidation(view, view.present(actual), item),
            .list => |item| source == .list and updateNeedsValidation(view, source.list, item),
            .result => |item| source == .result and updateNeedsValidation(view, source.result, item),
            .map => |map| source == .map and (updateNeedsValidation(view, source.map.key, map.key) or
                updateNeedsValidation(view, source.map.value, map.value)),
            .record => |fields| blk: {
                if (source != .record) break :blk false;
                if (source.record.len == 0) break :blk fields.len != 0;
                for (fields) |field| {
                    const i = view.field(actual, field.name) orelse continue;
                    if (updateNeedsValidation(view, source.record[i].ty, field.ty)) break :blk true;
                }
                break :blk false;
            },
            else => false,
        };
    }

    fn recordUpdateField(self: *Checker, parent: Type, name: []const u8) Type {
        const view = self.facts.table.view();
        if (!view.isRecord(parent)) return .poison;
        const index = view.field(parent, name) orelse return .poison;
        return view.desc(parent).record[index].ty;
    }

    fn recordUpdatePathsOverlap(a: ast.RecordField, b: ast.RecordField) bool {
        if (!std.mem.eql(u8, a.name, b.name)) return false;
        const shared = @min(a.path_tail.len, b.path_tail.len);
        for (a.path_tail[0..shared], b.path_tail[0..shared]) |left, right| {
            if (!std.mem.eql(u8, left, right)) return false;
        }
        return true;
    }

    fn expectCollectType(self: *Checker, expression: *const ast.Expr, expected: Type) void {
        if (unparen(expression).kind != .collect) return;
        const desc = self.facts.table.desc(expected);
        self.list_expected = if (desc == .result) desc.result else expected;
    }

    fn collectType(self: *Checker, e: *const ast.Expr, body: *const ast.Block) error{OutOfMemory}!Type {
        const expected_list = self.facts.table.view().present(self.list_expected orelse .poison);
        self.list_expected = null;
        var scope: CollectScope = .{ .expected = if (self.isList(expected_list)) self.itemOf(expected_list) else null, .kind = .collect };
        const outer = self.ctx.collect;
        self.ctx.collect = &scope;
        defer self.ctx.collect = outer;
        try self.checkBlock(body);
        if (scope.expected == null) try self.missing_collection_contracts.put(self.arena, e.id, {});
        const item = scope.expected orelse scope.item orelse {
            if (scope.empty_splices.items.len != 0) {
                try self.unsupported(e.span, "a collect block with only untyped empty list splices");
                return .poison;
            }
            const message = "cannot infer the item type of a `collect` block that never yields; annotate the binding as `List[T]`";
            try self.err("check.collect-item", message, e.span, message);
            return .poison;
        };
        const resolved = try self.solver.substitute(item, &.{}, &.{});
        if (resolved == .poison) return .poison;
        const list = try self.listOf(resolved) orelse {
            try self.unsupported(e.span, "a list of this type");
            return .poison;
        };
        for (scope.empty_splices.items) |empty| self.facts.types[empty.id] = list;
        return list;
    }

    fn checkCollectItem(self: *Checker, item: Type, at: Span, site: enum { stage, application }) error{OutOfMemory}!bool {
        if (self.facts.table.desc(item) != .stream) return true;
        const message = switch (site) {
            .stage => "`yield` does not accept a stream; in a `collect` block use `yield @stream.collect()`",
            .application => try self.diags.fmt("callable application requirement failed: CollectItem does not support {s}", .{try self.typeName(item)}),
        };
        try self.err("check.yield-stream", message, at, message);
        return false;
    }

    fn checkYield(self: *Checker, span: Span, value: *const ast.Expr, splice: bool) error{OutOfMemory}!void {
        const scope = self.ctx.collect orelse {
            const message = "`yield` is valid only in stream producers";
            try self.err("check.yield", message, span, message);
            return;
        };
        const operand = unparen(value);
        if (!splice) {
            if (operand.kind == .call) {
                const call = operand.kind.call;
                if (call.args.len == 0 and call.named.len == 0 and self.lookup(call.callee) == null) {
                    if (self.moduleFuncs().get(call.callee)) |index| {
                        const decl = self.facts.funcs[index].decl;
                        if (decl.kind == .stream and decl.params.len == 0) {
                            const message = "`yield` does not accept a stream; use `yield @stream`";
                            return self.err("check.yield-stream", message, value.span, message);
                        }
                    }
                }
            }
            if (scope.expected) |want| return self.checkArgAs(value, want);
        }
        const context_item = scope.expected orelse scope.item;
        if (scope.kind == .collect and context_item == null and splice and value.kind == .list and value.kind.list.len == 0) {
            try scope.empty_splices.append(self.arena, value);
            if (self.ctx.func) |owner| try self.facts.funcs[owner].expressions.append(self.arena, value.id);
            return;
        }
        if (value.kind == .list or unparen(value).kind == .collect) {
            if (context_item) |wanted| {
                self.list_expected = if (splice) try self.listOf(wanted) else wanted;
            }
        }
        var delegated: ?Type = null;
        if (splice and value.kind == .call and self.ctx.func != null and self.facts.funcs[self.ctx.func.?].decl.kind == .stream) {
            const call = value.kind.call;
            if (self.moduleFuncs().get(call.callee)) |index| if (self.lookup(call.callee) == null) {
                const child = self.facts.funcs[index];
                if (child.decl.kind == .stream) {
                    if (call.args.len != 0 or call.named.len != 0 or child.decl.params.len != 0 or child.scheme != null or child.decl.effects == null) return self.unsupported(value.span, "this delegated stream call");
                    const item = child.stream_item orelse return;
                    const cursor = try self.facts.table.stream(self.arena, item);
                    const next = try self.facts.table.optional(self.arena, item);
                    try self.facts.delegated_streams.put(self.arena, value.id, .{ .direct = .{ .owner = self.ctx.func.?, .stream = .{ .function = index, .cursor = cursor, .next = next } } });
                    try self.facts.funcs[self.ctx.func.?].sites.append(self.arena, .{ .call = .{ .callee = index, .span = value.span } });
                    delegated = item;
                }
            };
        }
        if (splice and value.kind == .name and self.ctx.func != null and self.facts.funcs[self.ctx.func.?].decl.kind == .stream) {
            if (self.lookup(value.kind.name)) |binding| {
                if (try self.boundStream(binding)) |stream| {
                    try self.requireEffect(.@"error", value.span, "`?` requires the `error` effect");
                    try self.facts.delegated_streams.put(self.arena, value.id, .{ .bound = stream });
                    delegated = self.facts.table.desc(stream.cursor).stream;
                }
            }
        }
        const in_stream = if (self.ctx.func) |function| self.facts.funcs[function].decl.kind == .stream else false;
        const line_method = if (splice and in_stream and operand.kind == .@"try" and operand.kind.@"try".kind == .method and
            std.mem.eql(u8, operand.kind.@"try".kind.method.name, "lines"))
            operand.kind.@"try"
        else
            null;
        const saved_method = self.path_line_method;
        self.path_line_method = if (line_method) |method| method.id else null;
        defer self.path_line_method = saved_method;
        var item = if (delegated) |known| known else try self.checkExpr(value);
        if (line_method) |method| {
            if (self.facts.table.desc(item) == .stream) {
                const next = try self.facts.table.optional(self.arena, .str);
                try self.facts.delegated_streams.put(self.arena, value.id, .{ .file_lines = .{
                    .path = method.kind.method.receiver,
                    .method_span = method.span,
                    .cursor = item,
                    .next = next,
                } });
                delegated = .str;
                item = .str;
            }
        }
        if (!splice and scope.kind == .collect) {
            const resolved = self.solver.resolve(item);
            if (!try self.checkCollectItem(resolved, value.span, .stage)) {
                if (scope.item == null) scope.item = .poison;
                return;
            }
            if (self.facts.table.desc(resolved) == .variable) {
                if (self.ctx.func) |function| {
                    const info = &self.facts.funcs[function];
                    if (info.signature == .active) try info.operator_requirements.append(self.arena, .{ .collect_item = .{ .item = resolved, .span = value.span } });
                }
            }
        }
        if (splice and delegated == null and item != .poison) {
            if (self.isList(item)) {
                item = self.itemOf(item);
            } else if (self.facts.table.desc(item) == .variable) {
                const inferred_item = scope.expected orelse try self.solver.fresh(value.span);
                const list = try self.facts.table.list(self.arena, inferred_item);
                try self.unifyTypes(list, item, value.span);
                if (scope.kind == .collect) {
                    if (self.ctx.func) |function| {
                        const info = &self.facts.funcs[function];
                        if (info.signature == .active) try info.operator_requirements.append(self.arena, .{ .collect_item = .{
                            .item = list, .span = value.span, .kind = .delegation,
                        } });
                    }
                }
                item = inferred_item;
            } else {
                const message = "yield delegation requires a List or Stream; handle Results explicitly";
                try self.err("check.yield-delegation", message, value.span, message);
                item = .poison;
            }
        }
        if (scope.expected orelse scope.item) |prior_type| {
            const prior = try self.solver.substitute(prior_type, &.{}, &.{});
            if (self.facts.table.isOpen(prior) or self.facts.table.isOpen(item)) {
                try self.unifyTypes(prior, item, value.span);
            } else if (scope.expected != null) {
                try self.mismatch(value.span, prior, item);
            } else if (prior == .poison or item == .poison or self.facts.table.assignable(item, prior)) {
                return;
            } else if (self.facts.table.assignable(prior, item)) {
                scope.item = item;
            } else if ((prior == .str and item == .path) or (prior == .path and item == .str)) {
                scope.item = .any;
            } else try self.mismatch(value.span, prior, item);
        } else scope.item = item;
    }

    fn listType(self: *Checker, e: *const ast.Expr, items: []const *ast.Expr) error{OutOfMemory}!Type {
        const expected = self.list_expected;
        self.list_expected = null;
        const surrounding = self.literalContext(e);
        if (items.len == 0) {
            if (expected) |t| if (self.facts.table.desc(t) == .nonempty) {
                const message = try self.diags.fmt("an empty list literal is not a {s}", .{try self.typeName(t)});
                try self.err("check.validated-literal", message, e.span, "write at least one element outside an `@` splice");
                return .poison;
            };
            if (expected) |t| if (self.isList(t)) return t;
            if (self.erased_record_literal_depth != 0) return (try self.listOf(.any)).?;
            if (surrounding) |scope| {
                try scope.noteEmpty(self.arena, e);
                return self.facts.table.list(self.arena, try self.solver.fresh(e.span));
            }
            try self.unsupported(e.span, "an empty list without a declared type");
            return .poison;
        }
        if (expected) |t| if (self.isList(t)) {
            if (self.facts.table.desc(t) == .nonempty) for (items) |item| {
                if (item.kind == .spread) return self.unsupportedTypeExpr(e, "a NonEmpty literal with a splice");
            };
            const want = self.itemOf(t);
            if (want == .uint and self.facts.table.desc(t) == .nonempty) return self.unsupportedTypeExpr(e, "a NonEmpty UInt literal");
            if (want == .uint) try self.facts.uint_list_inputs.put(self.arena, e.id, (try self.listOf(.int)).?);
            for (items) |item| {
                if (item.kind == .list and self.isList(want)) self.list_expected = want;
                if (item.kind == .variant or item.kind == .variant_payload) self.variant_expected = want;
                const actual = if (self.facts.table.desc(want) == .callable and item.kind != .spread) blk: {
                    break :blk try self.checkExprExpected(item, want);
                } else if (item.kind == .record and self.facts.table.view().isRecord(want)) blk: {
                    try self.checkArgAs(item, want);
                    break :blk self.facts.types[item.id];
                } else try self.listItemType(item, want, surrounding);
                const found = try self.pathLiteralAs(item, actual, want);
                if (self.facts.table.isOpen(want) or self.facts.table.isOpen(found)) {
                    try self.unifyTypes(want, found, item.span);
                } else if (want != .uint or found != .int) try self.mismatch(item.span, want, found);
            }
            return t;
        };
        var inference: LiteralInference = .{};
        const scope = surrounding orelse &inference;
        const outer = self.literal_inference;
        self.literal_inference = scope;
        defer self.literal_inference = outer;
        defer {
            inference.open.deinit(self.arena);
            inference.empty.deinit(self.arena);
        }
        const first = try self.listItemType(items[0], null, scope);
        for (items[1..]) |item| {
            if (item.kind == .list) self.list_expected = first;
            const actual = try self.listItemType(item, first, scope);
            if (self.facts.table.isOpen(first) or self.facts.table.isOpen(actual)) {
                try self.unifyTypes(first, actual, item.span);
            } else try self.mismatch(item.span, first, actual);
        }
        if (inference.empty.items.len != 0) {
            for (inference.open.items) |part| {
                self.facts.types[part.id] = try self.solver.substitute(self.facts.types[part.id], &.{}, &.{});
            }
            for (inference.empty.items) |empty| {
                if (self.facts.table.isOpen(self.facts.types[empty.expression.id])) {
                    try self.unsupported(empty.expression.span, "an empty list without a declared type");
                }
            }
        }
        if (first == .poison) return .poison;
        return try self.listOf(try self.solver.substitute(first, &.{}, &.{})) orelse {
            try self.unsupported(items[0].span, "a list of this type");
            return .poison;
        };
    }

    fn listItemType(self: *Checker, item: *const ast.Expr, expected: ?Type, context: ?*LiteralInference) error{OutOfMemory}!Type {
        if (item.kind != .spread) return self.checkLiteralPart(item, context);
        const operand = item.kind.spread;
        if (operand.kind == .list and operand.kind.list.len == 0) {
            if (expected) |ty| self.list_expected = try self.listOf(ty);
        }
        const actual = try self.checkExpr(operand);
        if (actual == .poison) return .poison;
        if (!self.isList(actual)) {
            const message = "list literal splice requires List; handle Results explicitly and collect Streams explicitly";
            try self.err("check.list-splice-type", message, item.span, message);
            return .poison;
        }
        const ty = self.itemOf(actual);
        self.facts.types[item.id] = ty;
        return ty;
    }

    /// A method call, or a standard module function. `propagated` is true
    /// under `?`, the only place zxsh accepts a `Result` yet.
    fn sqliteTable(self: *Checker) error{OutOfMemory}!Type {
        const member = try self.facts.table.@"union"(self.arena, &.{ .int, .float, .str, .bytes });
        const cell = try self.facts.table.optional(self.arena, member);
        const row = try self.facts.table.list(self.arena, cell);
        const rows = try self.facts.table.list(self.arena, row);
        const columns = try self.facts.table.list(self.arena, .str);
        return (try self.facts.table.record(self.arena, &.{ .{ .name = "columns", .ty = columns }, .{ .name = "rows", .ty = rows } })).?;
    }

    fn narrowedOptionalUnion(self: *Checker, value: *const ast.Expr) bool {
        if (value.kind != .name) return false;
        const binding = self.lookup(value.kind.name) orelse return false;
        const view = self.facts.table.view();
        return binding.ref == .local and view.isOptional(binding.ty) and view.isUnion(view.present(binding.ty)) and self.narrowed(binding) != binding.ty;
    }

    fn compactGroundFailure(self: *Checker) error{OutOfMemory}!void {
        try self.err("compact.indexed-build", "indexed IR could not encode full_ir_verification", .{ .start = 0, .end = 1 }, "indexed IR could not encode full_ir_verification");
    }

    fn methodType(self: *Checker, e: *const ast.Expr, m: anytype, propagated: bool, expected: ?Type) error{OutOfMemory}!Type {
        if (m.indexed_call) {
            const receiver = try self.checkExpr(m.receiver);
            const descriptor = self.facts.table.desc(receiver);
            if (descriptor != .callable) {
                for (m.args) |arg| _ = try self.checkExpr(arg);
                for (m.named) |arg| _ = try self.checkExpr(arg.value);
                try self.unsupported(m.name_span, "calling an indexed value");
                return .poison;
            }
            const signature = descriptor.callable;
            const params = try self.arena.alloc(ast.Param, signature.params.len);
            const wanted = try self.arena.alloc(Type, signature.params.len);
            for (signature.params, params, wanted) |param, *syntax, *ty| {
                syntax.* = .{ .name = param.name, .span = e.span, .ty = null };
                ty.* = param.ty;
            }
            _ = try self.bindNamedArguments(e, params, wanted, .runtime, m.args, m.named);
            if (!signature.pure) {
                if (self.ctx.kind == .pure) try self.err("check.pure-effect", "effectful proc is not allowed in pure functions", e.span, "effectful proc is not allowed in pure functions");
                if (signature.effects == null and self.ctx.kind == .proc and self.facts.funcs[self.ctx.func.?].declared != null) {
                    try self.err("check.effect-violation", "indexed callable has an unknown or unrestricted effect contract", e.span, "indexed callable has an unknown or unrestricted effect contract");
                } else for (std.meta.tags(ast.Effect)) |effect| {
                    if (signature.effects == null or (signature.effects.? & (@as(u8, 1) << @intFromEnum(effect))) != 0) {
                        const message = try self.diags.fmt("indexed callable requires the `{s}` effect", .{@tagName(effect)});
                        try self.recordEffect(.{ .effect = effect, .span = e.span, .message = message });
                    }
                }
                self.invalidateMutableFacts(.globals);
            }
            self.facts.builtins[e.id] = .indexed_closed_call;
            return signature.ret;
        }

        const result_receiver = if (m.receiver.kind == .name) blk: {
            const binding = self.lookup(m.receiver.kind.name) orelse break :blk false;
            const desc = self.facts.table.desc(binding.ty);
            break :blk desc == .result or desc == .typed_result;
        } else true;
        if (!propagated and result_receiver and std.mem.eql(u8, m.name, "context")) {
            if (m.args.len > 2 or m.args.len + m.named.len > 2) return self.unsupportedTypeExpr(e, "these arguments to `Result.context`");
            const nested = unparen(m.receiver);
            if (nested.kind == .@"try" and resultConstructor(nested.kind.@"try") and std.mem.eql(u8, unparen(nested.kind.@"try").kind.call.callee, "Err")) {
                const message = "method `context` receiver needs an annotation";
                try self.err("check.local-inference", message, m.receiver.span, message);
                return .poison;
            }
            const needs_context = resultConstructor(m.receiver) or (nested.kind == .method and std.mem.eql(u8, nested.kind.method.name, "context"));
            const target = if (needs_context) expected else null;
            const receiver = try self.checkExprExpected(m.receiver, target);
            const descriptor = self.facts.table.desc(receiver);
            if (descriptor != .result and descriptor != .typed_result) return self.unsupportedTypeExpr(e, "`context` on this receiver");
            const plan = try self.arena.alloc(ArgSource, 2);
            plan[0] = .callee_default;
            plan[1] = .callee_default;
            for (m.args, 0..) |arg, index| {
                try self.checkArgAs(arg, .str);
                plan[index] = .{ .positional = @intCast(index) };
            }
            for (m.named, 0..) |arg, index| {
                const position: usize = if (std.mem.eql(u8, arg.name, "kind")) 0 else if (std.mem.eql(u8, arg.name, "message")) 1 else return self.unsupportedTypeExpr(e, "this named argument to `Result.context`");
                if (plan[position] != .callee_default) return self.unsupportedTypeExpr(e, "duplicate arguments to `Result.context`");
                try self.checkArgAs(arg.value, .str);
                plan[position] = .{ .named = @intCast(index) };
            }
            if (plan[0] == .callee_default) return self.unsupportedTypeExpr(e, "`Result.context` without a kind");
            try self.facts.call_plans.put(self.arena, e.id, plan);
            self.facts.builtins[e.id] = .result_context;
            return receiver;
        }
        const saved_receiver = self.optional_record_receiver;
        defer self.optional_record_receiver = saved_receiver;
        if (!propagated and (guardedRecordReceiver(m) != null or guardedBuiltinReceiver(m) != null)) self.optional_record_receiver = m.receiver.id;
        if (m.receiver.kind == .name and std.mem.eql(u8, m.receiver.kind.name, "json") and
            std.mem.eql(u8, m.name, "get") and self.lookup("json") == null)
        {
            if (m.args.len != 2 or m.named.len != 0) return self.unsupportedTypeExpr(e, "this json.get call");
            _ = try self.checkExpr(m.args[0]);
            const path = m.args[1];
            const list_type = try self.facts.table.list(self.arena, .any);
            if (path.kind == .list) {
                try self.checkArgAs(path, list_type);
            } else {
                const actual = try self.checkExpr(path);
                if (!self.isList(actual)) try self.mismatch(path.span, list_type, actual);
            }
            self.facts.builtins[e.id] = .json_get;
            return self.facts.table.result(self.arena, .any);
        }
        if (!propagated and m.receiver.kind == .name and std.mem.eql(u8, m.receiver.kind.name, "map") and
            std.mem.eql(u8, m.name, "empty") and m.args.len == 0 and m.named.len == 0 and
            self.lookup("map") == null and !self.module_types[self.module].contains("map"))
        {
            if (self.literalContext(e)) |scope| {
                if (scope.argument != null) {
                    const key = try self.solver.fresh(e.span);
                    const value = try self.solver.fresh(e.span);
                    try scope.noteEmpty(self.arena, e);
                    return self.facts.table.map(self.arena, key, value);
                }
            }
        }
        if (m.receiver.kind == .name) {
            if (self.module_types[self.module].get(m.receiver.kind.name)) |declaration| {
                const syntax = self.type_decls.items[declaration].stmt.kind.type_decl.value;
                if (syntax.error_variants.len != 0) {
                    if (self.lookup(m.receiver.kind.name) != null) {
                        try self.unsupported(e.span, "an error constructor with a shadowed family name");
                        return .poison;
                    }
                    const ty = try self.resolveDecl(declaration, m.receiver.span);
                    if (ty == .poison) return .poison;
                    const family = self.facts.table.desc(ty).error_family;
                    const variant_index = errorVariantIndex(family, m.name) orelse {
                        for (m.args) |arg| _ = try self.checkExpr(arg);
                        for (m.named) |arg| _ = try self.checkExpr(arg.value);
                        try self.unsupported(e.span, "this error constructor");
                        return .poison;
                    };
                    const variant = family.variants[variant_index];
                    if (variant.implicit_message) {
                        if (propagated or m.named.len != 0 or m.args.len > 1) {
                            try self.unsupported(e.span, "this fieldless error constructor");
                            return .poison;
                        }
                        if (m.args.len == 1) try self.checkArgAs(m.args[0], .str);
                        self.facts.builtins[e.id] = .typed_error;
                        self.facts.error_variants[e.id] = @intCast(variant_index);
                        return ty;
                    }
                    if (propagated or (m.args.len != 0 and m.named.len != 0) or m.args.len + m.named.len != variant.fields.len) {
                        try self.unsupported(e.span, "this error constructor");
                        return .poison;
                    }
                    if (m.named.len == 0) {
                        for (m.args, variant.fields) |arg, field| try self.checkArgAs(arg, field.ty);
                    } else {
                        const plan = try self.arena.alloc(ArgSource, variant.fields.len);
                        for (variant.fields, plan) |field, *source| {
                            const argument = for (m.named, 0..) |arg, i| {
                                if (std.mem.eql(u8, field.name, arg.name)) break i;
                            } else {
                                try self.unsupported(e.span, "this error constructor");
                                return .poison;
                            };
                            try self.checkArgAs(m.named[argument].value, field.ty);
                            source.* = .{ .named = @intCast(argument) };
                        }
                        try self.facts.call_plans.put(self.arena, e.id, plan);
                    }
                    self.facts.builtins[e.id] = .typed_error;
                    self.facts.error_variants[e.id] = @intCast(variant_index);
                    return ty;
                }
            }
            const binding = self.lookup(m.receiver.kind.name) orelse {
                for (m.args) |arg| if (arg.kind == .spread) {
                    _ = try self.checkExpr(arg.kind.spread);
                    try self.unsupported(arg.span, "argument spreads");
                    return .poison;
                };
                return self.moduleCall(e, m, propagated, expected);
            };
            if (binding.ref == .callable and std.mem.eql(u8, m.name, "call")) {
                self.facts.builtins[e.id] = .module_call;
                return self.checkCall(e, binding.ref.callable, m.args, m.named, null, expected);
            }
            const receiver = self.facts.table.desc(binding.ty);
            if (receiver == .loaded_module and std.mem.eql(u8, m.name, "require")) {
                _ = try self.checkExprExpected(m.receiver, binding.ty);
                return self.dynamicModuleCheck(e, m);
            }
            if (receiver == .module_callable and std.mem.eql(u8, m.name, "call")) {
                const target = receiver.module_callable;
                const result = try self.dynamicCall(e, binding, target.contract, target.index, m.args, m.named);
                return if (propagated) self.checkPropagationType(result, e.span) else result;
            }
            if (self.dynamicContractOf(binding)) |contract| {
                const methods = self.facts.dynamic_contracts.items[contract].methods;
                const method_index = for (methods, 0..) |method, i| {
                    if (std.mem.eql(u8, method.syntax.name, m.name)) break i;
                } else {
                    if (std.mem.eql(u8, m.name, "require")) {
                        _ = try self.checkExprExpected(m.receiver, binding.ty);
                        return self.dynamicModuleCheck(e, m);
                    }
                    if (std.mem.eql(u8, m.name, "get") and m.args.len == 1 and m.named.len == 0) {
                        const key = (try self.dynamicModuleKey(m.args[0])) orelse return .poison;
                        if (propagated) if (try self.dynamicModuleProjection(e, binding, contract, key)) |ty| return ty;
                        return self.dynamicValueRead(e, binding, contract, key, true);
                    }
                    for (m.args) |arg| _ = try self.checkExpr(arg);
                    const message = try self.diags.fmt("unknown method `{s}` on Record", .{m.name});
                    try self.err("check.unknown-method", message, e.span, try self.diags.fmt("`{s}` is not defined for Record", .{m.name}));
                    return .poison;
                };
                return self.dynamicCall(e, binding, contract, @intCast(method_index), m.args, m.named);
            }
            if (binding.ref == .module) {
                if (binding.contract) |contract| {
                    const entries = if (self.type_decls.items[contract].contract) |checked| checked.methods else &.{};
                    const listed = for (entries) |entry| {
                        if (std.mem.eql(u8, entry.syntax.name, m.name)) break true;
                    } else false;
                    if (!listed) {
                        for (m.args) |arg| _ = try self.checkExpr(arg);
                        const message = try self.diags.fmt("unknown method `{s}` on Record", .{m.name});
                        try self.err("check.unknown-method", message, e.span, try self.diags.fmt("`{s}` is not defined for Record", .{m.name}));
                        return .poison;
                    }
                }
                if (self.module_types[binding.ref.module].get(m.name)) |decl| {
                    if (self.type_decls.items[decl].exported) return self.constructorType(e, decl, m.args, m.named);
                }
                const index = self.exportedFunc(binding.ref.module, m.name) orelse {
                    for (m.args) |arg| _ = try self.checkExpr(arg);
                    if (isXshName(m.name)) {
                        try self.unsupported(e.span, try self.diags.fmt("`{s}` on a module value", .{m.name}));
                        return .poison;
                    }
                    const message = try self.diags.fmt("unknown method `{s}` on Record", .{m.name});
                    try self.err("check.unknown-method", message, e.span, try self.diags.fmt("`{s}` is not defined for Record", .{m.name}));
                    return .poison;
                };
                const contract_entry: ?ContractExport = if (binding.contract) |contract| blk: {
                    for (if (self.type_decls.items[contract].contract) |checked| checked.methods else &.{}) |entry| {
                        if (std.mem.eql(u8, entry.syntax.name, m.name)) break :blk entry;
                    }
                    break :blk null;
                } else null;
                const result = try self.checkCall(e, index, m.args, m.named, contract_entry, if (!propagated) expected else null);
                if (self.facts.table.isOpen(result)) {
                    try self.facts.generic_module_calls.put(self.arena, e.id, {});
                } else {
                    self.facts.builtins[e.id] = .module_call;
                }
                return result;
            }
        }
        for (m.args) |arg| if (arg.kind == .spread) {
            if (m.args.len == 1 and m.named.len == 0) {
                const receiver = try self.checkOperand(m.receiver);
                if ((receiver == .regex and std.mem.eql(u8, m.name, "matches")) or (self.isList(receiver) and std.mem.eql(u8, m.name, "len"))) {
                    const code = if (receiver == .regex) "check.named-arg" else "check.arity";
                    const message = if (receiver == .regex) "positional splice must bind a rest parameter when combined with named spreading" else "too many positional arguments";
                    try self.err(code, message, arg.span, message);
                    try self.err("check.call-splice", "`@` splice is not valid here", arg.span, "`@` splice is not valid here");
                    if (arg.kind.spread.kind != .list or arg.kind.spread.kind.list.len != 0) _ = try self.checkExpr(arg.kind.spread);
                    return .poison;
                }
            }
            _ = try self.checkExpr(arg.kind.spread);
            try self.unsupported(arg.span, "argument spreads");
            return .poison;
        };
        if (std.mem.eql(u8, m.name, "join") and !propagated) {
            if (guardedBuiltinReceiver(m)) |source| {
                const receiver = try self.checkOperand(m.receiver);
                const view = self.facts.table.view();
                if (view.isOptional(receiver) and self.isList(view.present(receiver))) {
                    const result = try self.listJoinType(e, m, view.present(receiver));
                    try self.facts.guarded_method_receivers.put(self.arena, e.id, source);
                    return self.facts.table.optional(self.arena, result);
                }
                if (self.isList(receiver)) return self.listJoinType(e, m, receiver);
                return self.unsupportedTypeExpr(e, "guarded join on this receiver");
            }
        }
        if (std.mem.eql(u8, m.name, "replace") and !propagated) {
            const receiver = try self.checkOperand(m.receiver);
            const view = self.facts.table.view();
            const guarded = if (guardedBuiltinReceiver(m)) |candidate| view.isOptional(receiver) and view.present(receiver) == .str and self.facts.types[candidate.id] == receiver else false;
            if (receiver == .str or guarded) {
                var from: ?*const ast.Expr = null;
                var with: ?*const ast.Expr = null;
                var binding_error = false;
                for (m.args, 0..) |arg, i| {
                    _ = try self.checkExpr(arg);
                    if (i == 0) {
                        from = arg;
                        try self.mismatch(arg.span, .str, self.facts.types[arg.id]);
                    } else {
                        binding_error = true;
                        const message = if (i == 1) "this argument is passed by position; it takes the label `with`" else "too many positional arguments";
                        try self.err(if (i == 1) "check.named-arg" else "check.arity", message, arg.span, message);
                    }
                }
                for (m.named) |arg| {
                    const ty = try self.checkExpr(arg.value);
                    const target = if (std.mem.eql(u8, arg.name, "from")) &from else if (std.mem.eql(u8, arg.name, "with")) &with else {
                        binding_error = true;
                        const message = try self.diags.fmt("unknown named parameter `{s}`", .{arg.name});
                        try self.err("check.named-arg", message, arg.span, message);
                        continue;
                    };
                    if (target.* != null) {
                        binding_error = true;
                        const message = try self.diags.fmt("parameter `{s}` supplied more than once", .{arg.name});
                        try self.err("check.arity", message, arg.span, message);
                    } else target.* = arg.value;
                    try self.mismatch(arg.span, .str, ty);
                }
                if (!binding_error) {
                    if (from == null) {
                        const message = "missing required parameter `from`";
                        try self.err("check.arity", message, e.span, message);
                    } else if (with == null) {
                        const message = "missing required parameter `with`";
                        try self.err("check.arity", message, e.span, message);
                    }
                }
                if (binding_error or from == null or with == null) return .poison;
                self.facts.builtins[e.id] = .str_replace;
                if (guarded) {
                    try self.facts.guarded_method_receivers.put(self.arena, e.id, guardedBuiltinReceiver(m).?);
                    return self.facts.table.optional(self.arena, .str);
                }
                return .str;
            }
        }
        if (m.receiver.kind == .name and self.lookup(m.receiver.kind.name) != null and self.lookup(m.receiver.kind.name).?.ty == .sqlite_db) {
            const receiver = try self.checkOperand(m.receiver);
            if (receiver == .sqlite_db and std.mem.eql(u8, m.name, "close") and m.args.len == 0 and m.named.len == 0) {
                if (self.ctx.kind == .pure) try self.err("check.pure-effect", "effectful method is not allowed in pure functions", e.span, "effectful method is not allowed in pure functions");
                try self.requireEffect(.fs, e.span, "sqlite operation requires the `fs` effect");
                self.facts.builtins[e.id] = .sqlite_close;
                return self.facts.table.result(self.arena, .unit);
            }
            if (receiver == .sqlite_db and (std.mem.eql(u8, m.name, "execute") or std.mem.eql(u8, m.name, "query")) and m.args.len >= 1 and m.args.len <= 2 and m.named.len == 0) {
                try self.mismatch(m.args[0].span, .str, try self.checkExpr(m.args[0]));
                if (m.args.len == 2) {
                    if (m.args[1].kind == .list) for (m.args[1].kind.list) |item| {
                        if (self.narrowedOptionalUnion(item)) {
                            try self.compactGroundFailure();
                            break;
                        }
                    };
                    const member = try self.facts.table.@"union"(self.arena, &.{ .int, .float, .str, .bytes, .bool });
                    const cell = try self.facts.table.optional(self.arena, member);
                    const list = try self.facts.table.list(self.arena, cell);
                    self.list_expected = list;
                    const actual = try self.checkExpr(m.args[1]);
                    try self.mismatch(m.args[1].span, list, actual);
                }
                if (self.ctx.kind == .pure) try self.err("check.pure-effect", "effectful method is not allowed in pure functions", e.span, "effectful method is not allowed in pure functions");
                try self.requireEffect(.fs, e.span, "sqlite operation requires the `fs` effect");
                const query = std.mem.eql(u8, m.name, "query");
                self.facts.builtins[e.id] = if (query) .sqlite_query else .sqlite_execute;
                const result_type = if (query) try self.sqliteTable() else Type.int;
                return self.facts.table.result(self.arena, result_type);
            }
            if (receiver == .sqlite_db and std.mem.eql(u8, m.name, "begin") and m.args.len == 0 and m.named.len <= 1) {
                if (m.named.len == 1) {
                    const arg = m.named[0];
                    if (!std.mem.eql(u8, arg.name, "mode")) {
                        _ = try self.checkExpr(arg.value);
                        try self.unsupported(e.span, "these named arguments to this method");
                        return .poison;
                    }
                    const mode = try self.facts.table.enumeration(self.arena, std.math.maxInt(u32), "sqlite.TransactionMode", &.{ "Deferred", "Immediate", "Exclusive" }, null);
                    self.variant_expected = mode;
                    try self.mismatch(arg.value.span, mode, try self.checkExpr(arg.value));
                }
                if (self.ctx.kind == .pure) try self.err("check.pure-effect", "effectful method is not allowed in pure functions", e.span, "effectful method is not allowed in pure functions");
                try self.requireEffect(.fs, e.span, "sqlite operation requires the `fs` effect");
                self.facts.builtins[e.id] = .sqlite_begin;
                return self.facts.table.result(self.arena, .unit);
            }
            if (receiver == .sqlite_db and (std.mem.eql(u8, m.name, "commit") or std.mem.eql(u8, m.name, "rollback")) and m.args.len == 0 and m.named.len == 0) {
                if (self.ctx.kind == .pure) try self.err("check.pure-effect", "effectful method is not allowed in pure functions", e.span, "effectful method is not allowed in pure functions");
                try self.requireEffect(.fs, e.span, "sqlite operation requires the `fs` effect");
                self.facts.builtins[e.id] = if (std.mem.eql(u8, m.name, "commit")) .sqlite_commit else .sqlite_rollback;
                return self.facts.table.result(self.arena, .unit);
            }
        }
        const find = !propagated and std.mem.eql(u8, m.name, "find");
        if (m.named.len != 0) {
            const receiver = try self.checkExpr(m.receiver);
            if (receiver == .pure_handle and std.mem.eql(u8, m.name, "call")) {
                const message = "named arguments require a statically checked callable signature";
                try self.err("check.named-arg", message, m.named[0].span, message);
                return .poison;
            }
            if (self.facts.table.desc(receiver) == .set and isSetMethod(m.name)) return self.setMethodType(e, m, receiver);
            if (self.isList(receiver) and !self.facts.table.isOpen(receiver) and !propagated and std.mem.eql(u8, m.name, "push") and
                m.args.len == 0 and m.named.len == 1 and std.mem.eql(u8, m.named[0].name, "item"))
            {
                return self.listPushType(e, m.named[0].value, receiver);
            }
            if (receiver == .str and !propagated and std.mem.eql(u8, m.name, "byte_slice")) return self.byteSliceType(e, m, .str);
            if (receiver == .bytes and !propagated and std.mem.eql(u8, m.name, "slice")) return self.byteSliceType(e, m, .bytes);
            if (receiver == .bytes and !propagated and std.mem.eql(u8, m.name, "base64")) {
                for (m.args) |arg| _ = try self.checkExpr(arg);
                for (m.named) |arg| _ = try self.checkExpr(arg.value);
                if (m.args.len != 0) {
                    try self.err("check.arity", "too many positional arguments", m.args[0].span, "too many positional arguments");
                } else {
                    const message = try self.diags.fmt("unknown named parameter `{s}`", .{m.named[0].name});
                    try self.err("check.arity", message, m.named[0].span, message);
                }
                return .poison;
            }
            if (try self.recordGetType(e, m, receiver)) |result| return result;
            if (find and self.findMethodReceiver(receiver)) return self.checkFindMethod(e, m, receiver);
            if (receiver == .str and std.mem.eql(u8, m.name, "lower") and !propagated) {
                for (m.args) |arg| _ = try self.checkExpr(arg);
                for (m.named) |arg| _ = try self.checkExpr(arg.value);
                if (m.args.len != 0) {
                    try self.err("check.arity", "too many positional arguments", m.args[0].span, "too many positional arguments");
                } else {
                    const message = try self.diags.fmt("unknown named parameter `{s}`", .{m.named[0].name});
                    try self.err("check.arity", message, m.named[0].span, message);
                }
                return .poison;
            }
            if (self.facts.table.isOpen(receiver)) {
                for (m.args) |arg| _ = try self.checkExpr(arg);
                for (m.named) |arg| _ = try self.checkExpr(arg.value);
                try self.unsupported(e.span, try self.diags.fmt("method `{s}` on an inferred type", .{m.name}));
                return .poison;
            }
            if (self.isList(receiver) and std.mem.eql(u8, m.name, "join") and !propagated) return self.listJoinType(e, m, receiver);
            if (self.isList(receiver) and std.mem.eql(u8, m.name, "get") and m.args.len <= 1) {
                if (m.args.len == 1 and m.named[0].span.start < m.args[0].span.start and std.mem.eql(u8, m.named[0].name, "index")) {
                    _ = try self.checkExpr(m.named[0].value);
                    _ = try self.checkExpr(m.args[0]);
                    const message = "too many positional arguments";
                    try self.err("check.arity", message, m.args[0].span, message);
                    return .poison;
                }
                var given = m.args.len != 0;
                for (m.args) |arg| try self.mismatch(arg.span, .int, try self.checkExpr(arg));
                for (m.named) |arg| {
                    if (!std.mem.eql(u8, arg.name, "index")) {
                        _ = try self.checkExpr(arg.value);
                        const message = try self.diags.fmt("unknown named parameter `{s}`", .{arg.name});
                        try self.err("check.named-arg", message, arg.span, message);
                        return .poison;
                    }
                    if (given) {
                        _ = try self.checkExpr(arg.value);
                        const message = "parameter `index` supplied more than once";
                        try self.err("check.arity", message, arg.span, message);
                        return .poison;
                    }
                    given = true;
                    try self.mismatch(arg.value.span, .int, try self.checkExpr(arg.value));
                }
                if (!propagated) return self.resultValue(e);
                self.facts.builtins[e.id] = .list_get;
                return self.itemOf(receiver);
            }
            if (receiver == .path and (std.mem.eql(u8, m.name, "write") or std.mem.eql(u8, m.name, "write_atomic")) and (m.args.len == 0 or m.named.len != 0)) {
                const has_mode = std.mem.eql(u8, m.name, "write") and
                    ((m.args.len == 1 and std.mem.eql(u8, m.named[0].name, "mode") and m.args[0].span.start < m.named[0].span.start) or
                    (m.args.len == 0 and m.named.len == 2 and
                    ((std.mem.eql(u8, m.named[0].name, "data") and std.mem.eql(u8, m.named[1].name, "mode")) or
                    (std.mem.eql(u8, m.named[0].name, "mode") and std.mem.eql(u8, m.named[1].name, "data")))));
                if (has_mode) {
                    const data_expr = if (m.args.len == 1) m.args[0] else if (std.mem.eql(u8, m.named[0].name, "data")) m.named[0].value else m.named[1].value;
                    const mode_expr = if (m.args.len == 1) m.named[0].value else if (std.mem.eql(u8, m.named[0].name, "mode")) m.named[0].value else m.named[1].value;
                    const data_type, const mode_type = if (data_expr.span.start < mode_expr.span.start)
                        .{ try self.checkExpr(data_expr), try self.checkExpr(mode_expr) }
                    else
                        .{ try self.checkExpr(mode_expr), try self.checkExpr(data_expr) };
                    const data = if (data_expr.span.start < mode_expr.span.start) data_type else mode_type;
                    const mode = if (data_expr.span.start < mode_expr.span.start) mode_type else data_type;
                    if (data != .str and data != .bytes and data != .poison) try self.mismatch(data_expr.span, .str, data);
                    if (mode != .int and mode != .poison) try self.mismatch(mode_expr.span, .int, mode);
                    if (self.ctx.kind == .pure) try self.err("check.pure-effect", "effectful method is not allowed in pure functions", e.span, "effectful method is not allowed in pure functions");
                    try self.requireEffect(.fs, e.span, "path operation requires the `fs` effect");
                    try self.requireEffect(.@"error", e.span, "path operation requires the `error` effect");
                    self.facts.builtins[e.id] = .path_write;
                    return .unit;
                }
                if (m.named.len > 1 or m.args.len != 0) {
                    for (m.args) |positional| _ = try self.checkExpr(positional);
                    for (m.named) |named| _ = try self.checkExpr(named.value);
                    for (m.named) |named| if (!std.mem.eql(u8, named.name, "data")) {
                        try self.unsupported(e.span, "these named arguments to this method");
                        return .poison;
                    };
                    const duplicate = if (m.args.len != 0) m.named[0] else m.named[1];
                    try self.err("check.named-arg", "unexpected named parameter", e.span, "unexpected named parameter");
                    const message = try self.diags.fmt("parameter `{s}` supplied more than once", .{duplicate.name});
                    try self.err("check.named-arg", message, duplicate.span, message);
                    return .poison;
                }
                const arg = m.named[0];
                if (!std.mem.eql(u8, arg.name, "data")) {
                    _ = try self.checkExpr(arg.value);
                    try self.err("check.named-arg", "unexpected named parameter", arg.span, "unexpected named parameter");
                    const message = try self.diags.fmt("unknown named parameter `{s}`", .{arg.name});
                    try self.err("check.named-arg", message, arg.span, message);
                    return .poison;
                }
                const data = try self.checkExpr(arg.value);
                if (data != .str and data != .bytes and data != .poison) try self.mismatch(arg.value.span, .str, data);
                if (self.ctx.kind == .pure) try self.err("check.pure-effect", "effectful method is not allowed in pure functions", e.span, "effectful method is not allowed in pure functions");
                try self.requireEffect(.fs, e.span, "path operation requires the `fs` effect");
                try self.requireEffect(.@"error", e.span, "path operation requires the `error` effect");
                self.facts.builtins[e.id] = if (std.mem.eql(u8, m.name, "write")) .path_write else .path_write_atomic;
                return .unit;
            }
            for (m.args) |arg| _ = try self.checkExpr(arg);
            for (m.named) |arg| _ = try self.checkExpr(arg.value);
            try self.unsupported(e.span, if ((self.isList(receiver) and std.mem.eql(u8, m.name, "get")) or (receiver == .path and (std.mem.eql(u8, m.name, "write") or std.mem.eql(u8, m.name, "write_atomic")))) "named arguments to this method" else "this method");
            return .poison;
        }
        try self.redundantParens(m.receiver, .unary);
        var receiver = try self.checkOperand(m.receiver);
        if (self.unknown_expressions.contains(unparen(m.receiver).id)) {
            for (m.args) |argument| _ = try self.checkExpr(argument);
            for (m.named) |argument| _ = try self.checkExpr(argument.value);
            try self.unknown_expressions.put(self.arena, e.id, {});
            return .poison;
        }
        if (receiver == .poison and (std.mem.eql(u8, m.name, "add") or std.mem.eql(u8, m.name, "remove"))) {
            self.refuseMutableEmptySetInference(m.receiver);
        }
        if (m.pipeline_count and !self.isList(receiver)) {
            if (receiver == .poison) return .poison;
            if (self.facts.table.isOpen(receiver) or self.facts.table.desc(receiver) == .stream) return self.unsupportedTypeExpr(e, "pipeline count on this input");
            const message = "structured pipelines require Stream or List input";
            try self.err("check.stream-input", message, m.receiver.span, message);
            return .poison;
        }
        if (self.facts.table.desc(receiver) == .loaded_module and std.mem.eql(u8, m.name, "require")) return self.dynamicModuleCheck(e, m);
        if (find and self.findMethodReceiver(receiver)) return self.checkFindMethod(e, m, receiver);
        if (!propagated and m.args.len == 0 and std.mem.eql(u8, m.name, "byte_len") and self.facts.table.view().isOptional(receiver)) {
            return self.rejectOptionalMethod(e, m.name, receiver);
        }
        if (m.args.len == 0 and !propagated) {
            if (std.meta.stringToEnum(ReceiverMethod, m.name)) |method| {
                if (method != .len and method.accepts(receiver, self.facts.table.view())) {
                    self.facts.builtins[e.id] = method.builtin();
                    return if (method == .lines) self.facts.table.list(self.arena, receiver) else if (method.preservesReceiver()) receiver else .int;
                }
                if (self.facts.table.desc(receiver) == .variable) {
                    if (self.ctx.func) |function| {
                        const info = &self.facts.funcs[function];
                        if (info.signature == .active) {
                            const guarded = try self.inferredPresence(m.receiver);
                            if (guarded) {
                                if (method != .parent and method != .normalize) return self.unsupportedTypeExpr(e, "this inferred guarded method");
                                const scope = self.scoped_null_guard orelse return self.unsupportedTypeExpr(e, "this inferred guarded method");
                                if (scope.function != function or self.solver.resolve(scope.source) != self.solver.resolve(receiver)) return self.unsupportedTypeExpr(e, "this inferred guarded method");
                                try self.facts.null_guard_tests.put(self.arena, scope.condition, scope.comparison);
                                try self.facts.guarded_inferred_methods.put(self.arena, e.id, {});
                            }
                            try info.operator_requirements.append(self.arena, .{ .receiver_method = .{
                                .receiver = receiver,
                                .method = method,
                                .span = if (method == .lines) e.span else m.receiver.span,
                                .guarded = guarded,
                            } });
                            try self.facts.inferred_methods.put(self.arena, e.id, method.builtin());
                            return if (method == .lines) self.facts.table.list(self.arena, receiver) else if (method.preservesReceiver()) receiver else .int;
                        }
                    }
                }
            }
            const receiver_kind = unparen(m.receiver).kind;
            if (self.facts.table.desc(receiver) == .variable and (receiver_kind == .name or receiver_kind == .field) and
                std.mem.eql(u8, m.name, "byte_len") and !try self.inferredPresence(m.receiver))
            {
                try self.unifyTypes(.str, receiver, m.receiver.span);
                receiver = .str;
                self.facts.types[m.receiver.id] = .str;
            }
        }
        if (m.args.len == 1 and !propagated and std.mem.eql(u8, m.name, "byte_at") and
            (receiver == .str or receiver == .bytes or
                (self.facts.table.desc(receiver) == .variable and !try self.inferredPresence(m.receiver))))
        {
            const index = try self.checkExpr(m.args[0]);
            if (self.facts.table.isOpen(receiver) or self.facts.table.isOpen(index)) {
                const function = self.ctx.func orelse return self.unsupportedTypeExpr(e, "`byte_at` on an inferred type");
                const info = &self.facts.funcs[function];
                if (info.signature != .active) return self.unsupportedTypeExpr(e, "`byte_at` on an inferred type");
                try info.operator_requirements.append(self.arena, .{ .byte_at = .{ .receiver = receiver, .index = index, .span = e.span } });
            } else try self.mismatch(m.args[0].span, .int, index);
            self.facts.builtins[e.id] = .str_byte_at;
            return self.facts.table.optional(self.arena, .int);
        }
        if (self.facts.table.isOpen(receiver) and m.args.len == 0 and m.named.len == 0 and !propagated and (std.mem.eql(u8, m.name, "name") or std.mem.eql(u8, m.name, "display"))) {
            try self.unifyTypes(.path, receiver, m.receiver.span);
            receiver = .path;
            self.facts.types[m.receiver.id] = .path;
        }
        if (self.facts.table.desc(receiver) == .variable and !propagated and m.args.len == 1 and std.mem.eql(u8, m.name, "get")) {
            const key = try self.checkExpr(m.args[0]);
            if (key == .poison) return .poison;
            if (try self.inferProjection(receiver, e.span, .{ .map_lookup = key })) |value| {
                try self.facts.inferred_methods.put(self.arena, e.id, .map_get);
                return self.facts.table.result(self.arena, value);
            }
            return self.unsupportedTypeExpr(e, "method `get` on an inferred type");
        }
        if (m.args.len == 0 and m.named.len == 0 and !propagated and std.mem.eql(u8, m.name, "keys")) {
            if (self.facts.table.view().keysItem(receiver)) |item| {
                self.facts.builtins[e.id] = .map_keys;
                return self.facts.table.list(self.arena, item);
            }
            if (self.facts.table.desc(receiver) == .variable) {
                if (try self.inferProjection(receiver, e.span, .map_key_list)) |key| {
                    try self.facts.inferred_methods.put(self.arena, e.id, .map_keys);
                    return self.facts.table.list(self.arena, key);
                }
            }
        }
        if (self.isList(receiver) and self.facts.table.isOpen(receiver) and std.mem.eql(u8, m.name, "extend") and m.args.len == 1 and m.named.len == 0 and !propagated) {
            try self.checkConvertedArgument(m.args[0], receiver, .expression);
            try self.facts.inferred_methods.put(self.arena, e.id, .list_extend);
            return receiver;
        }
        if (self.facts.table.isOpen(receiver) and !(self.isList(receiver) and std.mem.eql(u8, m.name, "len") and m.args.len == 0 and m.named.len == 0 and !propagated)) {
            for (m.args) |arg| _ = try self.checkExpr(arg);
            for (m.named) |arg| _ = try self.checkExpr(arg.value);
            try self.unsupported(e.span, try self.diags.fmt("method `{s}` on an inferred type", .{m.name}));
            return .poison;
        }
        if (m.args.len == 0 and m.named.len == 0) {
            const parse_builtin: ?Builtin = if (std.mem.eql(u8, m.name, "parse_int")) .str_parse_int else if (std.mem.eql(u8, m.name, "parse_uint")) .str_parse_uint else null;
            if (parse_builtin) |builtin| {
                if (guardedBuiltinReceiver(m)) |source| {
                    const view = self.facts.table.view();
                    if (!propagated and view.isOptional(receiver) and view.present(receiver) == .str and self.facts.types[source.id] == receiver) {
                        self.facts.builtins[e.id] = builtin;
                        try self.facts.guarded_method_receivers.put(self.arena, e.id, source);
                        return self.facts.table.optional(self.arena, try self.facts.table.result(self.arena, .int));
                    }
                }
                if (receiver == .str) {
                    self.facts.builtins[e.id] = builtin;
                    return if (propagated) .int else self.facts.table.result(self.arena, .int);
                }
            }
        }
        if (receiver == .process_status and m.args.len == 0 and m.named.len == 0 and std.mem.eql(u8, m.name, "exit_code")) {
            self.facts.builtins[e.id] = .process_exit_code;
            return self.facts.table.result(self.arena, .int);
        }
        if (receiver == .bytes and m.args.len == 0 and m.named.len == 0 and std.mem.eql(u8, m.name, "utf8")) {
            self.facts.builtins[e.id] = .bytes_utf8;
            return if (propagated) .str else self.facts.table.result(self.arena, .str);
        }
        if (receiver == .str and !propagated and std.mem.eql(u8, m.name, "byte_slice")) return self.byteSliceType(e, m, .str);
        if (receiver == .bytes and !propagated and std.mem.eql(u8, m.name, "slice")) return self.byteSliceType(e, m, .bytes);
        if (receiver == .bytes and !propagated and std.mem.eql(u8, m.name, "base64")) {
            for (m.args) |arg| _ = try self.checkExpr(arg);
            if (m.args.len != 0) {
                try self.err("check.arity", "too many positional arguments", m.args[0].span, "too many positional arguments");
                return .poison;
            }
            self.facts.builtins[e.id] = .bytes_base64;
            return .str;
        }
        if (receiver == .str and std.mem.eql(u8, m.name, "lower") and !propagated and m.named.len == 0) {
            if (m.args.len != 0) {
                for (m.args) |arg| _ = try self.checkExpr(arg);
                try self.err("check.arity", "too many positional arguments", m.args[0].span, "too many positional arguments");
                return .poison;
            }
            self.facts.builtins[e.id] = .str_lower;
            return .str;
        }
        if (try self.recordGetType(e, m, receiver)) |result| return result;
        if (self.facts.table.desc(receiver) == .map and std.mem.eql(u8, m.name, "get") and m.args.len == 1 and m.named.len == 0) {
            const map = self.facts.table.desc(receiver).map;
            const key = try self.checkExpr(m.args[0]);
            if (self.facts.table.isOpen(key)) {
                const function = self.ctx.func orelse return self.unsupportedTypeExpr(m.args[0], "an inferred map key");
                const info = &self.facts.funcs[function];
                if (info.signature != .active) return self.unsupportedTypeExpr(m.args[0], "an inferred map key");
                try info.operator_requirements.append(self.arena, .{ .map_key = .{ .map = receiver, .key = key, .span = m.args[0].span } });
            } else if (!self.mapKeyFits(map.key, key)) {
                try self.mismatch(m.args[0].span, map.key, key);
            }
            self.facts.builtins[e.id] = .map_get;
            return self.facts.table.result(self.arena, map.value);
        }
        if (receiver == .pure_handle and std.mem.eql(u8, m.name, "call")) {
            for (m.args) |argument| {
                if (argument.kind == .spread) return self.unsupportedTypeExpr(argument, "a splice in a dynamic Pure call");
                const ty = try self.checkExpr(argument);
                if (ty == .poison) return .poison;
                if (ty == .unit or !self.facts.table.assignable(ty, .any)) return self.unsupportedTypeExpr(argument, "this dynamic Pure call argument");
            }
            self.facts.builtins[e.id] = .pure_call;
            return .any;
        }
        if (receiver == .poison and std.mem.eql(u8, m.name, "require") and m.named.len == 0) return .poison;
        if (receiver != .unit and receiver != .poison and self.facts.table.assignable(receiver, .any) and std.mem.eql(u8, m.name, "require") and m.named.len == 0) {
            const wanted = if (m.args.len == 1) (try self.schemaArgument(m.args[0])) orelse return self.unsupportedTypeExpr(m.args[0], "this schema argument") else if (m.args.len == 0 and propagated and expected != null) expected.? else return self.unsupportedTypeExpr(e, "this method");
            if (wanted == .poison) return .poison;
            if (self.facts.table.view().isOpaqueReference(wanted)) return self.unsupportedTypeExpr(e, "a schema containing callable values");
            if (wanted != .null and !self.facts.table.view().isRecord(wanted) and self.facts.table.desc(wanted) != .list and !wanted.isScalar()) {
                try self.unsupported(if (m.args.len == 0) e.span else m.args[0].span, "a non-scalar schema argument");
                return .poison;
            }
            self.facts.builtins[e.id] = .any_require;
            return if (propagated) wanted else self.facts.table.result(self.arena, wanted);
        }
        if ((receiver == .str or receiver == .bytes) and !propagated and m.named.len == 0) {
            if (receiver == .str and std.mem.eql(u8, m.name, "split") and (m.args.len == 1 or m.args.len == 2)) {
                try self.mismatch(m.args[0].span, .str, try self.checkExpr(m.args[0]));
                if (m.args.len == 2) try self.mismatch(m.args[1].span, .int, try self.checkExpr(m.args[1]));
                self.facts.builtins[e.id] = .str_split;
                return self.facts.table.list(self.arena, .str);
            }
            if (m.args.len == 0) {
                if (std.mem.eql(u8, m.name, "is_empty")) {
                    self.facts.builtins[e.id] = .str_is_empty;
                    return .bool;
                }
                if (receiver == .str and std.mem.eql(u8, m.name, "count_chars")) {
                    self.facts.builtins[e.id] = .str_count_chars;
                    return .int;
                }
                if (receiver == .str and std.mem.eql(u8, m.name, "upper")) {
                    self.facts.builtins[e.id] = .str_upper;
                    return .str;
                }
                if ((receiver == .str and std.mem.eql(u8, m.name, "byte_len")) or (receiver == .bytes and std.mem.eql(u8, m.name, "len"))) {
                    self.facts.builtins[e.id] = .str_byte_len;
                    return .int;
                }
                if (std.mem.eql(u8, m.name, "lines")) {
                    self.facts.builtins[e.id] = .str_lines;
                    return self.facts.table.list(self.arena, receiver);
                }
            }
            if (m.args.len == 1 and (std.mem.eql(u8, m.name, "starts_with") or std.mem.eql(u8, m.name, "ends_with"))) {
                try self.checkArgAs(m.args[0], receiver);
                self.facts.builtins[e.id] = if (std.mem.eql(u8, m.name, "starts_with")) .str_starts_with else .str_ends_with;
                return .bool;
            }
        }
        if (receiver == .regex and !propagated) {
            if (!std.mem.eql(u8, m.name, "matches")) {
                for (m.args) |arg| _ = try self.checkExpr(arg);
                try self.unsupported(e.span, try self.diags.fmt("`Regex.{s}`", .{m.name}));
                return .poison;
            }
            for (m.args) |arg| _ = try self.checkExpr(arg);
            if (m.args.len == 0) {
                const message = "missing required parameter `text`";
                try self.err("check.arity", message, e.span, message);
                return .poison;
            }
            if (m.args.len > 1) {
                const message = "too many positional arguments";
                try self.err("check.arity", message, m.args[1].span, message);
                return .poison;
            }
            try self.mismatch(m.args[0].span, .str, self.facts.types[m.args[0].id]);
            self.facts.builtins[e.id] = .regex_matches;
            return .bool;
        }
        if ((receiver == .path or receiver == .rel_path) and std.mem.eql(u8, m.name, "bytes") and m.args.len == 0 and m.named.len == 0 and !propagated) {
            self.facts.builtins[e.id] = .path_bytes;
            return .bytes;
        }
        if (receiver == .path and std.mem.eql(u8, m.name, "strip_prefix") and m.args.len == 1 and m.named.len == 0) {
            try self.checkArgAs(m.args[0], .path);
            self.facts.builtins[e.id] = .path_strip_prefix;
            return self.facts.table.result(self.arena, .rel_path);
        }
        if ((receiver == .path or receiver == .rel_path) and std.mem.eql(u8, m.name, "display") and m.args.len == 0 and !propagated) {
            self.facts.builtins[e.id] = .path_display;
            return .str;
        }
        if (receiver == .path and m.args.len == 0 and !propagated) {
            if (std.mem.eql(u8, m.name, "name") or std.mem.eql(u8, m.name, "basename")) {
                self.facts.builtins[e.id] = if (std.mem.eql(u8, m.name, "name")) .path_name else .path_basename;
                return .str;
            }
        }
        if (receiver == .path and propagated and self.path_line_method == e.id and
            m.args.len == 0 and m.named.len == 0 and std.mem.eql(u8, m.name, "lines"))
        {
            try self.requireEffect(.fs, e.span, "method `lines` requires the `fs` effect");
            return self.facts.table.stream(self.arena, .str);
        }
        if (receiver == .path and self.ctx.kind == .pure and !propagated and m.args.len == 0 and m.named.len == 0 and std.mem.eql(u8, m.name, "lines")) {
            try self.err("check.pure-effect", "effectful method is not allowed in pure functions", e.span, "effectful method is not allowed in pure functions");
            return self.facts.table.result(self.arena, try self.facts.table.stream(self.arena, .str));
        }
        if (receiver == .path and m.args.len == 0 and
            (std.mem.eql(u8, m.name, "read_text") or std.mem.eql(u8, m.name, "read_bytes") or std.mem.eql(u8, m.name, "exists") or std.mem.eql(u8, m.name, "is_dir")))
        {
            if (self.ctx.kind == .pure) {
                try self.err("check.pure-effect", "effectful method is not allowed in pure functions", e.span, "effectful method is not allowed in pure functions");
            }
            try self.requireEffect(.fs, e.span, "path operation requires the `fs` effect");
            const read_text = std.mem.eql(u8, m.name, "read_text");
            const read_bytes = std.mem.eql(u8, m.name, "read_bytes");
            if (read_text or read_bytes) {
                self.facts.builtins[e.id] = if (read_text) .path_read_text else .path_read_bytes;
                const output: Type = if (read_text) .str else .bytes;
                if (!propagated) return self.facts.table.result(self.arena, output);
                return output;
            }
            self.facts.builtins[e.id] = if (std.mem.eql(u8, m.name, "exists")) .path_exists else .path_is_dir;
            if (!propagated) {
                if (self.implicit_path_condition != e.id) return self.facts.table.result(self.arena, .bool);
                try self.requireResultPropagation(e.span, "condition failure propagation requires the `error` effect", null);
            }
            return .bool;
        }
        if (receiver == .path and m.args.len == 1 and m.named.len == 0 and (std.mem.eql(u8, m.name, "write") or std.mem.eql(u8, m.name, "write_atomic"))) {
            const data = try self.checkExpr(m.args[0]);
            if (data != .str and data != .bytes and data != .poison) try self.mismatch(m.args[0].span, .str, data);
            if (self.ctx.kind == .pure) try self.err("check.pure-effect", "effectful method is not allowed in pure functions", e.span, "effectful method is not allowed in pure functions");
            try self.requireEffect(.fs, e.span, "path operation requires the `fs` effect");
            try self.requireEffect(.@"error", e.span, "path operation requires the `error` effect");
            self.facts.builtins[e.id] = if (std.mem.eql(u8, m.name, "write")) .path_write else .path_write_atomic;
            return .unit;
        }
        if (receiver == .path and m.args.len == 0 and std.mem.eql(u8, m.name, "mkdir")) {
            if (self.ctx.kind == .pure) try self.err("check.pure-effect", "effectful method is not allowed in pure functions", e.span, "effectful method is not allowed in pure functions");
            try self.requireEffect(.fs, e.span, "path operation requires the `fs` effect");
            try self.requireEffect(.@"error", e.span, "path operation requires the `error` effect");
            self.facts.builtins[e.id] = .path_mkdir;
            return .unit;
        }
        if (self.facts.table.desc(receiver) == .map and std.mem.eql(u8, m.name, "len") and !propagated) {
            if (m.args.len != 0) {
                for (m.args) |arg| _ = try self.checkExpr(arg);
                try self.err("check.arity", "too many positional arguments", m.args[0].span, "too many positional arguments");
                return .poison;
            }
            self.facts.builtins[e.id] = .map_len;
            return .int;
        }
        if (self.facts.table.desc(receiver) == .set and isSetMethod(m.name)) return self.setMethodType(e, m, receiver);
        if (self.isList(receiver)) {
            if (std.mem.eql(u8, m.name, "join") and !propagated) return self.listJoinType(e, m, receiver);
            if (std.mem.eql(u8, m.name, "push") and !propagated and m.args.len == 1) {
                return self.listPushType(e, m.args[0], receiver);
            }
            if (std.mem.eql(u8, m.name, "extend") and !propagated and m.args.len == 1) {
                try self.checkConvertedArgument(m.args[0], receiver, .expression);
                self.facts.builtins[e.id] = .list_extend;
                return receiver;
            }
            const is_empty = std.mem.eql(u8, m.name, "is_empty");
            if ((is_empty or std.mem.eql(u8, m.name, "len")) and m.args.len == 0 and !propagated) {
                self.collection_method_without_contract = self.collection_method_without_contract or self.missingCollectionContract(m.receiver);
                self.facts.builtins[e.id] = if (is_empty) .list_is_empty else .list_len;
                return if (is_empty) .bool else .int;
            }
            if (std.mem.eql(u8, m.name, "get") and m.args.len == 1) {
                try self.mismatch(m.args[0].span, .int, try self.checkExpr(m.args[0]));
                if (!propagated) return self.resultValue(e);
                self.collection_method_without_contract = self.collection_method_without_contract or self.missingCollectionContract(m.receiver);
                self.facts.builtins[e.id] = .list_get;
                return self.itemOf(receiver);
            }
        }
        for (m.args) |arg| _ = try self.checkExpr(arg);
        if (receiver != .poison) {
            if (self.facts.table.view().isOptional(receiver)) return self.rejectOptionalMethod(e, m.name, receiver);
            try self.unsupported(e.span, "this method");
        }
        return .poison;
    }

    fn findMethodReceiver(self: *const Checker, receiver: Type) bool {
        const desc = self.facts.table.desc(receiver);
        return receiver == .str or receiver == .bytes or desc == .variable or desc == .optional;
    }

    fn byteSliceType(self: *Checker, e: *const ast.Expr, method: anytype, receiver: Type) error{OutOfMemory}!Type {
        if (method.named.len == 0 and method.args.len == 0) {
            const message = "missing required parameter `offset`";
            try self.err("check.arity", message, e.span, message);
            return .poison;
        }
        if (method.named.len == 0 and method.args.len > 2) {
            for (method.args) |arg| _ = try self.checkExpr(arg);
            const message = "too many positional arguments";
            try self.err("check.arity", message, method.args[2].span, message);
            return .poison;
        }
        var omitted: ast.Expr = .{ .id = e.id, .span = e.span, .kind = .null };
        const params = [_]ast.Param{
            .{ .name = "offset", .span = e.span, .ty = null },
            .{ .name = "length", .span = e.span, .ty = null, .default = &omitted },
        };
        const before = self.diags.items.items.len;
        _ = try self.bindNamedArguments(e, &params, &.{ .int, .int }, .runtime, method.args, method.named);
        if (self.diags.items.items.len != before) return .poison;
        self.facts.builtins[e.id] = if (receiver == .str) .str_byte_slice else .bytes_slice;
        return receiver;
    }

    fn rejectOptionalMethod(self: *Checker, e: *const ast.Expr, name: []const u8, receiver: Type) error{OutOfMemory}!Type {
        const actual = try self.typeName(receiver);
        const payload = try self.typeName(self.facts.table.view().present(receiver));
        const message = try self.diags.fmt("method `{s}` needs a present value, found {s}", .{ name, actual });
        const label = try self.diags.fmt("use `?.{s}(...)` or test for null before calling a {s} method", .{ name, payload });
        try self.err("check.optional-method", message, e.span, label);
        return .poison;
    }

    fn checkFindMethod(self: *Checker, e: *const ast.Expr, method: anytype, receiver: Type) error{OutOfMemory}!Type {
        if (self.facts.table.view().isOptional(receiver)) return self.rejectOptionalMethod(e, method.name, receiver);
        if (method.named.len == 0) {
            if (method.args.len == 0) {
                const message = "missing required parameter `needle`";
                try self.err("check.arity", message, e.span, message);
                return .poison;
            }
            if (method.args.len > 2) {
                for (method.args) |arg| _ = try self.checkExpr(arg);
                const message = "too many positional arguments";
                try self.err("check.arity", message, method.args[2].span, message);
                return .poison;
            }
        }
        var default_start: ast.Expr = .{ .id = e.id, .span = e.span, .kind = .{ .int = 0 } };
        const params = [_]ast.Param{
            .{ .name = "needle", .span = e.span, .ty = null },
            .{ .name = "start", .span = e.span, .ty = null, .default = &default_start },
        };
        const before = self.diags.items.items.len;
        _ = try self.bindNamedArguments(e, &params, &.{ .str, .int }, .runtime, method.args, method.named);
        if (receiver == .poison or self.diags.items.items.len != before) return .poison;
        if (self.facts.table.desc(receiver) == .variable) {
            const function = self.ctx.func orelse return self.unsupportedTypeExpr(e, "method `find` on an inferred type");
            const info = &self.facts.funcs[function];
            if (info.signature != .active or try self.inferredPresence(method.receiver)) {
                return self.unsupportedTypeExpr(e, "method `find` on an inferred type");
            }
            if (self.isPresencePayload(info, receiver)) {
                try self.unifyTypes(.str, receiver, method.receiver.span);
                self.facts.types[method.receiver.id] = .str;
            } else {
                try info.operator_requirements.append(self.arena, .{ .receiver_method = .{ .receiver = receiver, .method = .find, .span = method.receiver.span } });
            }
        } else if (receiver != .str) {
            const actual = try self.typeName(receiver);
            const message = try self.diags.fmt("unknown method `find` on {s}", .{actual});
            const label = try self.diags.fmt("`find` is not defined for {s}", .{actual});
            try self.err("check.unknown-method", message, e.span, label);
            return .poison;
        }
        self.facts.builtins[e.id] = ReceiverMethod.find.builtin();
        return self.facts.table.optional(self.arena, .int);
    }

    fn isSetMethod(name: []const u8) bool {
        return std.mem.eql(u8, name, "len") or std.mem.eql(u8, name, "is_empty") or std.mem.eql(u8, name, "add") or std.mem.eql(u8, name, "remove") or std.mem.eql(u8, name, "to_list");
    }

    fn setMethodType(self: *Checker, expression: *const ast.Expr, method: anytype, receiver: Type) error{OutOfMemory}!Type {
        const updates = std.mem.eql(u8, method.name, "add") or std.mem.eql(u8, method.name, "remove");
        const item = self.facts.table.desc(receiver).set;
        var argument: ?*const ast.Expr = null;
        var invalid = false;
        for (method.args, 0..) |arg, i| {
            if (updates and i == 0) {
                argument = arg;
                try self.checkConvertedArgument(arg, item, .expression);
            } else {
                _ = try self.checkExpr(arg);
                try self.err("check.arity", "too many positional arguments", arg.span, "too many positional arguments");
                invalid = true;
            }
        }
        for (method.named) |arg| {
            if (!updates or !std.mem.eql(u8, arg.name, "item")) {
                _ = try self.checkExpr(arg.value);
                const message = try self.diags.fmt("unknown named parameter `{s}`", .{arg.name});
                try self.err(if (updates) "check.named-arg" else "check.arity", message, arg.span, message);
                invalid = true;
            } else if (argument != null) {
                _ = try self.checkExpr(arg.value);
                try self.err("check.arity", "parameter `item` supplied more than once", arg.span, "parameter `item` supplied more than once");
                invalid = true;
            } else {
                argument = arg.value;
                try self.checkConvertedArgument(arg.value, item, .expression);
            }
        }
        if (updates and argument == null and !invalid) {
            try self.err("check.arity", "missing required parameter `item`", expression.span, "missing required parameter `item`");
            return .poison;
        }
        if (invalid) return .poison;
        self.facts.builtins[expression.id] = if (std.mem.eql(u8, method.name, "add")) .set_add else if (std.mem.eql(u8, method.name, "remove")) .set_remove else if (std.mem.eql(u8, method.name, "to_list")) .set_to_list else if (std.mem.eql(u8, method.name, "is_empty")) .list_is_empty else .list_len;
        if (updates) return receiver;
        if (std.mem.eql(u8, method.name, "to_list")) return self.facts.table.list(self.arena, item);
        return if (std.mem.eql(u8, method.name, "is_empty")) .bool else .int;
    }

    fn listPushType(self: *Checker, expression: *const ast.Expr, argument: *const ast.Expr, receiver: Type) error{OutOfMemory}!Type {
        try self.checkConvertedArgument(argument, self.itemOf(receiver), .expression);
        self.facts.builtins[expression.id] = .list_push;
        return receiver;
    }

    fn rejectMapAddition(self: *Checker, span: Span, ty: Type) error{OutOfMemory}!void {
        const message = try self.diags.fmt("`+=` is not defined for {s}", .{try self.typeName(ty)});
        return self.err("check.operator-type", message, span, "compound assignment requires Int or Float operands");
    }

    fn listJoinType(self: *Checker, e: *const ast.Expr, m: anytype, receiver: Type) error{OutOfMemory}!Type {
        const item = self.itemOf(receiver);
        if (item != .str) {
            const message = try self.diags.fmt("method `join` requires Str; found {s}", .{try self.typeName(item)});
            try self.err("check.type-mismatch", message, e.span, message);
        }
        var positional: usize = 0;
        var named: usize = 0;
        var supplied = false;
        while (positional < m.args.len or named < m.named.len) {
            const by_position = named == m.named.len or (positional < m.args.len and m.args[positional].span.start < m.named[named].span.start);
            const arg = if (by_position) m.args[positional] else m.named[named].value;
            const span = if (by_position) arg.span else m.named[named].span;
            const ty = try self.checkExpr(arg);
            if (!by_position and !std.mem.eql(u8, m.named[named].name, "separator")) {
                const message = try self.diags.fmt("unknown named parameter `{s}`", .{m.named[named].name});
                try self.err("check.named-arg", message, span, message);
            } else if (supplied) {
                const message = if (by_position) "too many positional arguments" else "parameter `separator` supplied more than once";
                try self.err("check.arity", message, span, message);
            } else {
                try self.mismatch(arg.span, .str, ty);
                supplied = true;
            }
            if (by_position) positional += 1 else named += 1;
        }
        self.facts.builtins[e.id] = .list_join;
        return .str;
    }

    fn guardedBuiltinReceiver(method: anytype) ?*const ast.Expr {
        if (method.receiver.kind != .@"try") return null;
        if (!std.mem.eql(u8, method.name, "replace") and !std.mem.eql(u8, method.name, "parse_int") and !std.mem.eql(u8, method.name, "parse_uint") and !std.mem.eql(u8, method.name, "join")) return null;
        if (method.name_span.start <= method.receiver.span.end or method.name_span.start - method.receiver.span.end != 1) return null;
        return method.receiver.kind.@"try";
    }

    fn guardedRecordReceiver(method: anytype) ?*const ast.Expr {
        if (!std.mem.eql(u8, method.name, "get") or method.receiver.kind != .@"try") return null;
        if (method.name_span.start <= method.receiver.span.end or method.name_span.start - method.receiver.span.end != 1) return null;
        return method.receiver.kind.@"try";
    }

    fn recordGetType(self: *Checker, expression: *const ast.Expr, method: anytype, receiver: Type) error{OutOfMemory}!?Type {
        if (!std.mem.eql(u8, method.name, "get") or self.facts.table.isOpen(receiver)) return null;
        const view = self.facts.table.view();
        const guarded = if (guardedRecordReceiver(method)) |candidate|
            if (view.isOptional(receiver) and self.facts.types[candidate.id] == receiver) candidate else null
        else
            null;
        const present = if (guarded != null) view.present(receiver) else receiver;
        if (present != .erased_record and !view.isRecord(present)) return null;
        const argument = recordGetArgument(method.args, method.named) orelse return null;
        const selected = try self.checkRecordGet(expression, present, argument);
        if (selected == .poison or guarded == null) return selected;
        self.facts.record_gets.getPtr(expression.id).?.optional_receiver = guarded.?;
        const wrapped = try self.facts.table.optional(self.arena, selected);
        return wrapped;
    }

    fn recordGetArgument(args: []const *ast.Expr, named: []const ast.NamedArg) ?*const ast.Expr {
        if (args.len == 0 and named.len == 1 and std.mem.eql(u8, named[0].name, "field")) return named[0].value;
        if (args.len != 1 or named.len != 0) return null;
        const argument = args[0];
        if (argument.kind != .named_spread) return argument;
        const shape = unparen(argument.kind.named_spread);
        if (shape.kind != .record or shape.kind.record.len != 1 or !std.mem.eql(u8, shape.kind.record[0].name, "field")) return null;
        return shape.kind.record[0].value;
    }

    fn checkRecordGet(self: *Checker, expression: *const ast.Expr, receiver: Type, key: *const ast.Expr) error{OutOfMemory}!Type {
        const key_type = try self.checkExpr(key);
        try self.mismatch(key.span, .str, key_type);
        if (key_type != .str) return .poison;
        if (self.facts.table.view().isRecord(receiver)) {
            if (try self.constantStringKey(key)) |name| {
                const view = self.facts.table.view();
                if (view.field(receiver, name)) |field| {
                    const item = view.desc(receiver).record[field].ty;
                    try self.facts.record_gets.put(self.arena, expression.id, .{ .access = .{ .field = field } });
                    self.facts.builtins[expression.id] = .record_get;
                    return self.facts.table.result(self.arena, item);
                }
            }
        }
        if (self.facts.table.view().containsTypedError(receiver)) {
            return self.unsupportedTypeExpr(expression, "dynamic lookup on a record containing a typed error or Result");
        }
        try self.facts.record_gets.put(self.arena, expression.id, .{ .access = .{ .key = key } });
        self.facts.builtins[expression.id] = .record_get;
        return self.facts.table.result(self.arena, .any);
    }

    fn constantStringKey(self: *Checker, expression: *const ast.Expr) error{OutOfMemory}!?[]const u8 {
        const saved_steps = self.const_steps;
        defer self.const_steps = saved_steps;
        self.const_steps = 0;
        const key = try self.constExpr(expression, 0);
        return if (key == .value and key.value == .str) key.value.str else null;
    }

    fn dynamicModuleKey(self: *Checker, expression: *const ast.Expr) error{OutOfMemory}!?[]const u8 {
        const ty = try self.checkExpr(expression);
        if (ty == .poison) return null;
        try self.mismatch(expression.span, .str, ty);
        if (ty != .str) return null;
        if (try self.constantStringKey(expression)) |key| return key;
        try self.unsupported(expression.span, "a dynamic key on a module value");
        return null;
    }

    fn dynamicValueRead(self: *Checker, e: *const ast.Expr, binding: Binding, contract: u32, name: []const u8, returns_result: bool) error{OutOfMemory}!Type {
        for (self.facts.dynamic_contracts.items[contract].values, 0..) |field, index| {
            if (!std.mem.eql(u8, field.name, name)) continue;
            try self.capture(binding.ref);
            try self.facts.dynamic_value_reads.put(self.arena, e.id, .{ .access = .{ .field = @intCast(index) }, .receiver = binding.ref });
            return if (returns_result) self.facts.table.result(self.arena, field.ty) else field.ty;
        }
        if (returns_result) {
            try self.capture(binding.ref);
            try self.facts.dynamic_value_reads.put(self.arena, e.id, .{ .access = .{ .key = name }, .receiver = binding.ref });
            return self.facts.table.result(self.arena, .any);
        }
        return self.unsupportedTypeExpr(e, "a module projection outside the checked value exports");
    }

    fn dynamicModuleProjection(self: *Checker, e: *const ast.Expr, binding: Binding, contract: u32, key: []const u8) error{OutOfMemory}!?Type {
        for (self.facts.dynamic_contracts.items[contract].methods, 0..) |method, i| {
            if (!std.mem.eql(u8, method.syntax.name, key)) continue;
            try self.capture(binding.ref);
            try self.facts.dynamic_projections.put(self.arena, e.id, binding.ref);
            const callable = try self.facts.table.moduleCallable(self.arena, .{ .contract = contract, .index = @intCast(i) });
            return callable;
        }
        return null;
    }

    fn dynamicModuleCheck(self: *Checker, e: *const ast.Expr, m: anytype) error{OutOfMemory}!Type {
        if (m.args.len != 1 or m.named.len != 0 or m.args[0].kind != .name) {
            return self.unsupportedTypeExpr(e, "this dynamic module requirement");
        }
        const argument = m.args[0];
        const decl = self.module_types[self.module].get(argument.kind.name) orelse return self.unsupportedTypeExpr(argument, "this dynamic module contract");
        if (self.type_decls.items[decl].stmt.kind.type_decl.value.module_contract == null) {
            return self.unsupportedTypeExpr(argument, "this dynamic module contract");
        }
        const contract = try self.runtimeModuleContract(decl, argument.span) orelse return .poison;
        const ty = try self.facts.table.moduleHandle(self.arena, contract);
        self.facts.builtins[e.id] = .module_check;
        return self.facts.table.result(self.arena, ty);
    }

    fn dynamicCall(self: *Checker, e: *const ast.Expr, binding: Binding, contract: u32, index: u32, args: []const *ast.Expr, named: []const ast.NamedArg) error{OutOfMemory}!Type {
        const method = self.facts.dynamic_contracts.items[contract].methods[index];
        for (args) |argument| {
            if (argument.kind == .spread or argument.kind == .named_spread) return self.unsupportedTypeExpr(argument, "argument spreads to a dynamic module");
        }
        _ = try self.bindNamedArguments(e, method.syntax.params, method.params, .runtime, args, named);
        try self.capture(binding.ref);
        try self.facts.dynamic_calls.put(self.arena, e.id, .{ .contract = contract, .method = index, .receiver = binding.ref });
        return method.ret;
    }

    fn requireClosedExport(self: *Checker, statement: *const ast.Stmt, value: *const ast.Expr, ty: Type) error{OutOfMemory}!void {
        const expression = unparen(value);
        if (self.facts.generic_calls.contains(expression.id)) {
            const message = "generic call instantiation failed: type argument remains unresolved";
            try self.err("check.local-inference", message, expression.span, message);
            if (self.module == 0) return;
        }
        var variables: std.ArrayList(Type) = .empty;
        try self.solver.collect(ty, &variables);
        const secondary = if (variables.items.len != 0) secondary: {
            const index = self.facts.table.desc(variables.items[0]).variable;
            const origin = self.solver.variables.items[index].origin;
            break :secondary try self.arena.dupe(diag.Secondary, &.{.{ .span = origin, .label = "type inference started here" }});
        } else &.{};
        try self.diags.add(.{
            .code = "check.local-inference",
            .message = "material type needs an annotation",
            .span = statement.span,
            .label = "no unique concrete type is established for this value",
            .secondary = secondary,
        });
    }

    fn exportedBindingType(self: *const Checker, member: Binding) Type {
        return switch (member.ref) {
            .constant => |index| if (self.constants.items[index].state == .ready) self.constants.items[index].ty else .poison,
            else => member.ty,
        };
    }

    fn moduleMember(self: *Checker, e: *const ast.Expr, module: u32, name: []const u8) error{OutOfMemory}!Type {
        for (self.module_top[module]) |member| {
            if (!member.exported or !std.mem.eql(u8, member.name, name)) continue;
            if (member.ref == .callable) return self.unsupportedTypeExpr(e, "a function used as a value");
            const ty = self.exportedBindingType(member);
            if (ty == .poison) return .poison;
            self.facts.refs[e.id] = member.ref;
            self.facts.builtins[e.id] = .module_member;
            try self.capture(member.ref);
            return ty;
        }
        if (self.exportedFunc(module, name) != null) {
            try self.unsupported(e.span, "a function used as a value");
            return .poison;
        }
        const message = "unknown export on known module contract";
        try self.err("check.unknown-field", message, e.span, message);
        return .poison;
    }

    fn exportedFunc(self: *Checker, module: u32, name: []const u8) ?u32 {
        if (self.module_funcs[module].get(name)) |index| {
            if (self.facts.funcs[index].decl.exported) return index;
        }
        for (self.module_top[module]) |member| {
            if (member.exported and member.ref == .callable and std.mem.eql(u8, member.name, name)) return member.ref.callable;
        }
        return null;
    }

    fn checkCliDefaults(self: *Checker, expression: *const ast.Expr, args: []const *ast.Expr) error{OutOfMemory}!Type {
        const argv_type = try self.listOf(.str);
        if (argv_type) |want| try self.checkArgAs(args[0], want);
        const descriptor = args[1];
        if (try self.checkExpr(descriptor) == .poison) return .poison;
        const saved_steps = self.const_steps;
        defer self.const_steps = saved_steps;
        self.const_steps = 0;
        const constant = try self.constExpr(descriptor, 0);
        const reason = "this cli.parse descriptor";
        if (constant != .value or constant.value != .record) return self.unsupportedTypeExpr(descriptor, reason);
        const schema = constant.value.record;
        const view = self.facts.table.view();
        const fields = view.desc(schema.ty).record;
        const output_fields = try self.arena.alloc(types.Field, fields.len);
        const defaults = try self.arena.alloc(ConstValue, fields.len);
        for (fields, schema.values, output_fields, defaults) |field, option, *output, *default| {
            if (!simpleCliOptionName(field.name)) return self.unsupportedTypeExpr(descriptor, reason);
            if (option == .str and std.mem.eql(u8, option.str, "Bool")) {
                output.* = .{ .name = field.name, .ty = .bool };
                default.* = .{ .boolean = false };
                continue;
            }
            if (option != .record) return self.unsupportedTypeExpr(descriptor, reason);
            const members = option.record.values;
            if (members.len != 2) return self.unsupportedTypeExpr(descriptor, reason);
            const kind = view.field(option.record.ty, "kind") orelse return self.unsupportedTypeExpr(descriptor, reason);
            const value = view.field(option.record.ty, "default") orelse return self.unsupportedTypeExpr(descriptor, reason);
            if (members[kind] != .str) return self.unsupportedTypeExpr(descriptor, reason);
            const ty = members[value].typeOf();
            const name = switch (ty) {
                .int => "Int",
                .str => "Str",
                .bool => "Bool",
                else => return self.unsupportedTypeExpr(descriptor, reason),
            };
            if (!std.mem.eql(u8, members[kind].str, name)) return self.unsupportedTypeExpr(descriptor, reason);
            output.* = .{ .name = field.name, .ty = ty };
            default.* = members[value];
        }
        const result = (try self.facts.table.record(self.arena, output_fields)) orelse return .poison;
        const record: ConstValue = .{ .record = .{ .ty = result, .values = defaults } };
        const argv = unparen(args[0]);
        if (argv.kind == .list and argv.kind.list.len == 0) {
            try self.facts.cli_default_records.put(self.arena, expression.id, record);
        } else {
            try self.facts.cli_parse_records.put(self.arena, expression.id, record);
        }
        return self.facts.table.result(self.arena, result);
    }

    fn moduleCall(self: *Checker, e: *const ast.Expr, m: anytype, propagated: bool, result_expected: ?Type) error{OutOfMemory}!Type {
        const module = m.receiver.kind.name;
        if (std.mem.eql(u8, module, "process") and std.mem.eql(u8, m.name, "command_argv") and m.args.len == 7 and m.named.len == 0) {
            const target = try self.checkExpr(m.args[0]);
            if (target != .path and target != .str and target != .poison) try self.mismatch(m.args[0].span, .path, target);
            const argv = try self.checkExpr(m.args[1]);
            if (!self.isList(argv) or (self.itemOf(argv) != .str and self.itemOf(argv) != .path)) return self.unsupportedTypeExpr(e, "these command argv items");
            try self.checkArgAs(m.args[2], .path);
            const environment = try self.checkExpr(m.args[3]);
            if (environment != .erased_record) {
                if (!self.facts.table.view().isRecord(environment)) return self.unsupportedTypeExpr(e, "this command environment");
                for (self.facts.table.desc(environment).record) |field| {
                    if (field.ty == .str or field.ty == .path) continue;
                    if (self.isList(field.ty) and self.itemOf(field.ty) == .path) continue;
                    return self.unsupportedTypeExpr(e, "this command environment value");
                }
            }
            const input = try self.checkExpr(m.args[4]);
            if (input == .path) return self.unsupportedTypeExpr(e, "file-backed standard input in a command plan");
            try self.mismatch(m.args[4].span, .bytes, input);
            try self.checkArgAs(m.args[5], .path);
            try self.checkArgAs(m.args[6], .path);
            self.facts.builtins[e.id] = .process_command;
            return .command;
        }
        if (std.mem.eql(u8, module, "process") and std.mem.eql(u8, m.name, "run") and m.args.len == 1 and m.named.len == 0) {
            try self.checkArgAs(m.args[0], .command);
            if (self.ctx.kind == .pure) try self.err("check.pure-effect", "effectful module API is not allowed in pure functions", e.span, "effectful module API is not allowed in pure functions");
            try self.requireEffect(.process, e.span, "`process.run` requires the `process` effect");
            self.facts.builtins[e.id] = .process_run;
            return self.facts.table.result(self.arena, .process_status);
        }
        if (std.mem.eql(u8, module, "module") and std.mem.eql(u8, m.name, "load")) {
            if (self.ctx.in_default) return self.unsupportedTypeExpr(e, "loading a module in a default expression");
            const path = if (m.args.len == 1 and m.named.len == 0) m.args[0]
                else if (m.args.len == 0 and m.named.len == 1 and std.mem.eql(u8, m.named[0].name, "path")) m.named[0].value
                else return self.unsupportedTypeExpr(e, "these arguments to `module.load`");
            try self.checkArgAs(path, .path);
            if (self.ctx.kind == .pure) return self.unsupportedTypeExpr(e, "loading a module in a pure function");
            try self.requireEffect(.fs, e.span, "`module.load` requires the `fs` effect");
            self.facts.builtins[e.id] = .module_load;
            return self.facts.table.result(self.arena, try self.facts.table.loadedModule(self.arena));
        }
        if (std.mem.eql(u8, module, "cli") and std.mem.eql(u8, m.name, "parse") and m.args.len == 2 and m.named.len == 0) {
            return self.checkCliDefaults(e, m.args);
        }
        if (std.mem.eql(u8, module, "time") and std.mem.eql(u8, m.name, "now") and m.args.len == 0 and m.named.len == 0) {
            if (propagated) {
                try self.unsupported(e.span, "propagation from a non-Result clock value");
                return .poison;
            }
            if (self.ctx.kind == .pure) try self.err("check.pure-effect", "effectful module API is not allowed in pure functions", e.span, "effectful module API is not allowed in pure functions");
            try self.requireEffect(.time, e.span, "`time.now` requires the `time` effect");
            self.facts.builtins[e.id] = .time_now;
            return .int;
        }
        if (std.mem.eql(u8, module, "io") and std.mem.eql(u8, m.name, "stdin_bytes") and m.args.len == 0 and m.named.len == 0) {
            if (self.ctx.kind == .pure) try self.err("check.pure-effect", "effectful module API is not allowed in pure functions", e.span, "effectful module API is not allowed in pure functions");
            try self.requireEffect(.io, e.span, "`io.stdin_bytes` requires the `io` effect");
            self.facts.builtins[e.id] = .io_stdin_bytes;
            return self.facts.table.result(self.arena, .bytes);
        }
        if (std.mem.eql(u8, module, "io") and std.mem.eql(u8, m.name, "write_stderr")) {
            const argument = if (m.args.len == 1 and m.named.len == 0) m.args[0]
            else if (m.args.len == 0 and m.named.len == 1 and std.mem.eql(u8, m.named[0].name, "text")) m.named[0].value
            else return self.unsupportedTypeExpr(e, "these arguments to `io.write_stderr`");
            try self.checkArgAs(argument, .str);
            if (self.ctx.kind == .pure) try self.err("check.pure-effect", "effectful module API is not allowed in pure functions", e.span, "effectful module API is not allowed in pure functions");
            try self.requireEffect(.io, e.span, "`io.write_stderr` requires the `io` effect");
            self.facts.builtins[e.id] = .io_write_stderr;
            return self.facts.table.result(self.arena, .unit);
        }
        if (std.mem.eql(u8, module, "io") and (std.mem.eql(u8, m.name, "write_stdout") or std.mem.eql(u8, m.name, "write_stdout_bytes") or std.mem.eql(u8, m.name, "flush_stdout"))) {
            const flush = std.mem.eql(u8, m.name, "flush_stdout");
            const bytes = std.mem.eql(u8, m.name, "write_stdout_bytes");
            if (flush) {
                if (m.args.len != 0 or m.named.len != 0) return self.unsupportedTypeExpr(e, "these arguments to `io.flush_stdout`");
            } else {
                const name = if (bytes) "data" else "text";
                const argument = if (m.args.len == 1 and m.named.len == 0) m.args[0]
                else if (m.args.len == 0 and m.named.len == 1 and std.mem.eql(u8, m.named[0].name, name)) m.named[0].value
                else return self.unsupportedTypeExpr(e, "these arguments to stdout write");
                try self.checkArgAs(argument, if (bytes) .bytes else .str);
            }
            if (self.ctx.kind == .pure) try self.err("check.pure-effect", "effectful module API is not allowed in pure functions", e.span, "effectful module API is not allowed in pure functions");
            try self.requireEffect(.io, e.span, "stdout operation requires the `io` effect");
            self.facts.builtins[e.id] = if (flush) .io_flush_stdout else if (bytes) .io_write_stdout_bytes else .io_write_stdout;
            return self.facts.table.result(self.arena, .unit);
        }
        const failure_value = std.mem.eql(u8, m.name, "failure");
        if (std.mem.eql(u8, module, "error") and (failure_value or std.mem.eql(u8, m.name, "fail"))) {
            for (m.named, 0..) |arg, i| {
                if (!std.mem.eql(u8, arg.name, "message")) {
                    const message = try self.diags.fmt("unknown named parameter `{s}`", .{arg.name});
                    try self.err("check.named-arg", message, arg.span, message);
                    return .poison;
                }
                if (i != 0 or m.args.len != 0) {
                    try self.err("check.named-arg", "parameter `message` supplied more than once", arg.span, "parameter `message` supplied more than once");
                    return .poison;
                }
            }
            if (m.args.len + m.named.len != 1) {
                const message = try self.diags.fmt("incorrect function arity: expected 1 argument, found {d}", .{m.args.len + m.named.len});
                try self.err("check.arity", message, e.span, message);
                return .poison;
            }
            const value = if (m.args.len == 1) m.args[0] else m.named[0].value;
            try self.mismatch(if (m.args.len == 1) value.span else m.named[0].span, .str, try self.checkExpr(value));
            self.facts.builtins[e.id] = .error_fail;
            if (failure_value) return self.facts.table.errorValue(self.arena);
            return self.facts.table.result(self.arena, .unit);
        }
        if (std.mem.eql(u8, module, "fs") and std.mem.eql(u8, m.name, "cwd")) {
            if (m.args.len != 0 or m.named.len != 0) {
                for (m.args) |arg| _ = try self.checkExpr(arg);
                for (m.named) |arg| _ = try self.checkExpr(arg.value);
                const named_first = m.named.len != 0 and (m.args.len == 0 or m.named[0].span.start < m.args[0].span.start);
                const message = if (named_first) try self.diags.fmt("unknown named parameter `{s}`", .{m.named[0].name}) else "too many positional arguments";
                try self.err("check.arity", message, if (named_first) m.named[0].span else m.args[0].span, message);
                return .poison;
            }
            if (self.ctx.kind == .pure) try self.diags.add(.{
                .phase = phase_purity,
                .code = "check.pure-effect",
                .message = "effectful module API is not allowed in pure functions",
                .span = e.span,
                .label = "effectful module API is not allowed in pure functions",
            });
            try self.requireEffect(.fs, e.span, "`fs.cwd` requires the `fs` effect");
            self.facts.builtins[e.id] = .fs_cwd;
            return self.facts.table.result(self.arena, .path);
        }
        if (!propagated) if (setConstructor(e)) |constructor| {
            const expected = self.setContext(result_expected orelse self.list_expected);
            self.list_expected = null;
            if (constructor == .empty) {
                const item = expected orelse {
                    try self.diags.add(.{
                        .code = "check.local-inference",
                        .message = "the empty set needs an element type",
                        .span = e.span,
                        .label = "annotate the binding as `Set[T]`, or write this where a `Set[T]` is expected",
                    });
                    return .poison;
                };
                self.facts.builtins[e.id] = .set_empty;
                return self.facts.table.set(self.arena, item);
            }
            const argument = unparen(m.args[0]);
            if (expected) |item| {
                if (argument.kind == .list) self.list_expected = try self.listOf(item);
            }
            const input = try self.checkExpr(m.args[0]);
            if (input == .poison) return .poison;
            if (!self.isList(input)) {
                const message = try self.diags.fmt("`set.from` requires a list, not {s}", .{try self.typeName(input)});
                try self.err("check.type-mismatch", message, argument.span, message);
                return .poison;
            }
            const item = self.itemOf(input);
            if (expected) |want| {
                if (item != want) {
                    try self.mismatch(argument.span, (try self.listOf(want)).?, input);
                    return .poison;
                }
            }
            if (!item.isSetItem()) {
                try self.rejectSetElement(item, argument.span);
                return .poison;
            }
            self.facts.builtins[e.id] = .set_from;
            return self.facts.table.set(self.arena, item);
        };
        if (std.mem.eql(u8, module, "bytes") and std.mem.eql(u8, m.name, "concat") and !propagated) {
            var argument: ?*const ast.Expr = null;
            var positional: usize = 0;
            var named: usize = 0;
            while (positional < m.args.len or named < m.named.len) {
                if (named == m.named.len or (positional < m.args.len and m.args[positional].span.start < m.named[named].span.start)) {
                    const arg = m.args[positional];
                    if (argument != null) {
                        const message = "too many positional arguments";
                        try self.err("check.arity", message, arg.span, message);
                        return .poison;
                    }
                    argument = arg;
                    positional += 1;
                } else {
                    const arg = m.named[named];
                    if (!std.mem.eql(u8, arg.name, "chunks")) {
                        const message = try self.diags.fmt("unknown named parameter `{s}`", .{arg.name});
                        try self.err(if (m.args.len + m.named.len == 1) "check.named-arg" else "check.arity", message, arg.span, message);
                        return .poison;
                    }
                    if (argument != null) {
                        const message = "parameter `chunks` supplied more than once";
                        try self.err("check.arity", message, arg.span, message);
                        return .poison;
                    }
                    argument = arg.value;
                    named += 1;
                }
            }
            if (argument == null) {
                const message = "missing required parameter `chunks`";
                try self.err("check.arity", message, e.span, message);
                return .poison;
            }
            try self.checkArgAs(argument.?, try self.facts.table.list(self.arena, .bytes));
            self.facts.builtins[e.id] = .bytes_concat;
            return .bytes;
        }
        if (std.mem.eql(u8, module, "bytes") and std.mem.eql(u8, m.name, "from_ints")) {
            const argument = if (m.args.len == 1 and m.named.len == 0) m.args[0]
                else if (m.args.len == 0 and m.named.len == 1 and std.mem.eql(u8, m.named[0].name, "values")) m.named[0].value
                else return self.unsupportedTypeExpr(e, "these arguments to `bytes.from_ints`");
            try self.checkArgAs(argument, try self.facts.table.list(self.arena, .int));
            self.facts.builtins[e.id] = .bytes_from_ints;
            return self.facts.table.result(self.arena, .bytes);
        }
        if (std.mem.eql(u8, module, "bytes") and std.mem.eql(u8, m.name, "unpack_be")) {
            var omitted: ast.Expr = .{ .id = e.id, .span = e.span, .kind = .null };
            const params = [_]ast.Param{
                .{ .name = "data", .span = e.span, .ty = null },
                .{ .name = "width", .span = e.span, .ty = null },
                .{ .name = "offset", .span = e.span, .ty = null, .default = &omitted },
            };
            const before = self.diags.items.items.len;
            _ = try self.bindNamedArguments(e, &params, &.{ .bytes, .int, .uint }, .runtime, m.args, m.named);
            for (self.diags.items.items[before..]) |*diagnostic| {
                if (std.mem.eql(u8, diagnostic.code, "check.named-arg") and std.mem.startsWith(u8, diagnostic.message, "missing required parameter")) diagnostic.code = "check.arity";
            }
            if (self.diags.items.items.len != before) return .poison;
            self.facts.builtins[e.id] = .bytes_unpack_be;
            return self.facts.table.result(self.arena, .int);
        }
        if (std.mem.eql(u8, module, "bytes") and std.mem.eql(u8, m.name, "from_text") and m.args.len == 1 and m.named.len == 0 and !propagated) {
            try self.checkArgAs(m.args[0], .str);
            self.facts.builtins[e.id] = .bytes_from_text;
            return .bytes;
        }
        if (std.mem.eql(u8, module, "sqlite") and m.named.len == 0 and
            ((std.mem.eql(u8, m.name, "memory") and m.args.len == 0) or (std.mem.eql(u8, m.name, "open") and m.args.len == 1)))
        {
            if (m.args.len == 1) try self.mismatch(m.args[0].span, .path, try self.checkExpr(m.args[0]));
            if (self.ctx.kind == .pure) try self.err("check.pure-effect", "effectful module API is not allowed in pure functions", e.span, "effectful module API is not allowed in pure functions");
            try self.requireEffect(.fs, e.span, "sqlite operation requires the `fs` effect");
            self.facts.builtins[e.id] = if (m.args.len == 0) .sqlite_memory else .sqlite_open;
            return self.facts.table.result(self.arena, .sqlite_db);
        }
        if (std.mem.eql(u8, module, "test")) {
            if (std.mem.eql(u8, m.name, "error_kind")) return self.testAssertionType(e, m, .test_error_kind);
            if (std.mem.eql(u8, m.name, "eq")) return self.testAssertionType(e, m, .test_eq);
            if (std.mem.eql(u8, m.name, "ne")) return self.testAssertionType(e, m, .test_ne);
        }
        if (std.mem.eql(u8, module, "test") and std.mem.eql(u8, m.name, "timeout")) {
            var args: [2]?*const ast.Expr = .{ null, null };
            const names = [_][]const u8{ "ctx", "limit" };
            const wants = [_]Type{ try self.testContext(), .duration };
            var invalid = false;
            for (m.args, 0..) |arg, i| {
                if (i >= args.len) {
                    _ = try self.checkExpr(arg);
                    try self.err("check.arity", "too many positional arguments", arg.span, "too many positional arguments");
                    invalid = true;
                } else {
                    args[i] = arg;
                    try self.mismatch(arg.span, wants[i], try self.checkExpr(arg));
                }
            }
            for (m.named) |arg| {
                const i = for (names, 0..) |name, j| {
                    if (std.mem.eql(u8, name, arg.name)) break j;
                } else {
                    _ = try self.checkExpr(arg.value);
                    try self.err("check.named-arg", "unknown named parameter", arg.span, "unknown named parameter");
                    invalid = true;
                    continue;
                };
                if (args[i] != null) {
                    _ = try self.checkExpr(arg.value);
                    try self.err("check.named-arg", "parameter supplied more than once", arg.span, "parameter supplied more than once");
                    invalid = true;
                } else {
                    args[i] = arg.value;
                    try self.mismatch(arg.span, wants[i], try self.checkExpr(arg.value));
                }
            }
            for (args, 0..) |arg, i| if (arg == null) {
                const message = try self.diags.fmt("missing required parameter `{s}`", .{names[i]});
                try self.err("check.arity", message, e.span, message);
                invalid = true;
            };
            if (invalid) return .poison;
            if (self.ctx.kind == .pure) {
                const message = "effectful module API is not allowed in pure functions";
                try self.err("check.pure-effect", message, e.span, message);
            }
            self.facts.builtins[e.id] = .test_timeout;
            try self.facts.test_timeouts.put(self.arena, e.id, args);
            return .unit;
        }
        if (std.mem.eql(u8, module, "test") and (std.mem.eql(u8, m.name, "run_script") or std.mem.eql(u8, m.name, "run_xsh") or std.mem.eql(u8, m.name, "expect"))) {
            return self.testScriptType(e, m, propagated);
        }
        if (std.mem.eql(u8, module, "test") and (std.mem.eql(u8, m.name, "temp_path") or std.mem.eql(u8, m.name, "temp_dir") or std.mem.eql(u8, m.name, "temp_file"))) {
            return self.testTempType(e, m, propagated);
        }
        if (m.named.len != 0 and isStandardModule(module)) {
            for (m.args) |arg| _ = try self.checkExpr(arg);
            for (m.named) |arg| _ = try self.checkExpr(arg.value);
            const what = try self.diags.fmt("`{s}.{s}` with named arguments", .{ module, m.name });
            try self.unsupported(e.span, what);
            return .poison;
        }
        if (!isStandardModule(module)) {
            for (m.args) |arg| _ = try self.checkExpr(arg);
            if (self.forward_missing) |missing| {
                missing.* = true;
                return .poison;
            }
            const message = try self.diags.fmt("unresolved name `{s}`", .{module});
            try self.err("check.unresolved-name", message, m.receiver.span, "unresolved name");
            return .poison;
        }
        if (std.mem.eql(u8, module, "test") and self.ctx.in_test and m.args.len <= 1 and
            (std.mem.eql(u8, m.name, "skip") or std.mem.eql(u8, m.name, "fail")))
        {
            // `test.skip(message)` and `test.fail(message)` end the test;
            // as statements their Result propagates, as it does under `?`.
            if (m.args.len == 1) try self.mismatch(m.args[0].span, .str, try self.checkExpr(m.args[0]));
            try self.requireEffect(.@"error", e.span, "statement failure propagation requires the `error` effect");
            self.facts.builtins[e.id] = if (std.mem.eql(u8, m.name, "skip")) .test_skip else .test_fail;
            return .unit;
        }
        if (std.mem.eql(u8, module, "process") and std.mem.eql(u8, m.name, "script_path") and m.args.len == 0) {
            if (self.ctx.kind == .pure) try self.err("check.pure-effect", "effectful module API is not allowed in pure functions", e.span, "effectful module API is not allowed in pure functions");
            try self.requireEffect(.process, e.span, "`process.script_path` requires the `process` effect");
            self.facts.builtins[e.id] = .process_script_path;
            return self.facts.table.result(self.arena, .path);
        }
        if (std.mem.eql(u8, module, "env") and (std.mem.eql(u8, m.name, "get") or std.mem.eql(u8, m.name, "get_or")) and
            (m.args.len == 1 or (std.mem.eql(u8, m.name, "get_or") and m.args.len == 2)))
        {
            for (m.args) |arg| try self.checkArgAs(arg, .str);
            if (self.ctx.kind == .pure) try self.err("check.pure-effect", "effectful module API is not allowed in pure functions", e.span, "effectful module API is not allowed in pure functions");
            try self.requireEffect(.env, e.span, "environment access requires the `env` effect");
            self.facts.builtins[e.id] = if (std.mem.eql(u8, m.name, "get")) .env_get else .env_get_or;
            return self.facts.table.result(self.arena, .str);
        }
        if (std.mem.eql(u8, module, "env") and std.mem.eql(u8, m.name, "int") and (m.args.len == 1 or m.args.len == 2)) {
            try self.mismatch(m.args[0].span, .str, try self.checkExpr(m.args[0]));
            if (m.args.len == 2) try self.mismatch(m.args[1].span, .int, try self.checkExpr(m.args[1]));
            if (self.ctx.kind == .pure) {
                try self.diags.add(.{
                    .phase = phase_purity,
                    .code = "check.pure-effect",
                    .message = "effectful module API is not allowed in pure functions",
                    .span = e.span,
                    .label = "effectful module API is not allowed in pure functions",
                });
            }
            try self.requireEffect(.env, e.span, "`env.int` requires the `env` effect");
            if (!propagated) return self.resultValue(e);
            self.facts.builtins[e.id] = .env_int;
            return .int;
        }
        for (m.args) |arg| _ = try self.checkExpr(arg);
        const what = try self.diags.fmt("`{s}.{s}`", .{ module, m.name });
        try self.unsupported(e.span, what);
        return .poison;
    }

    fn testAssertionType(self: *Checker, e: *const ast.Expr, m: anytype, builtin: Builtin) error{OutOfMemory}!Type {
        const names: [3][]const u8 = if (builtin == .test_error_kind) .{ "value", "kind", "message" } else .{ "left", "right", "message" };
        var values: [3]?*const ast.Expr = @splat(null);
        var pi: usize = 0;
        var ni: usize = 0;
        var invalid = false;
        while (pi < m.args.len or ni < m.named.len) {
            const positional = ni == m.named.len or (pi < m.args.len and m.args[pi].span.start < m.named[ni].span.start);
            const arg = if (positional) m.args[pi] else m.named[ni].value;
            const span = if (positional) arg.span else m.named[ni].span;
            const index = if (positional) for (values, 0..) |slot, i| {
                if (slot == null) break i;
            } else names.len else for (names, 0..) |name, i| {
                if (std.mem.eql(u8, name, m.named[ni].name)) break i;
            } else names.len;
            if (index == names.len) {
                _ = try self.checkExpr(arg);
                if (positional) {
                    if (!invalid) try self.err("check.arity", "too many positional arguments", span, "too many positional arguments");
                } else {
                    const message = try self.diags.fmt("unknown named parameter `{s}`", .{m.named[ni].name});
                    try self.err("check.named-arg", message, span, message);
                }
                invalid = true;
            } else if (values[index] != null) {
                _ = try self.checkExpr(arg);
                const message = try self.diags.fmt("parameter `{s}` supplied more than once", .{names[index]});
                try self.err("check.named-arg", message, span, message);
                invalid = true;
            } else {
                values[index] = arg;
                if (index == 0 or (index == 1 and builtin != .test_error_kind)) _ = try self.checkExpr(arg) else try self.checkArgAs(arg, .str);
            }
            if (positional) pi += 1 else ni += 1;
        }
        if (invalid) return .poison;
        for (names[0..2], 0..) |name, i| if (values[i] == null) {
            const message = try self.diags.fmt("missing required parameter `{s}`", .{name});
            const at = if (m.args.len != 0) m.args[0].span.join(if (m.named.len != 0) m.named[m.named.len - 1].span else m.args[m.args.len - 1].span) else if (m.named.len != 0) m.named[0].span.join(m.named[m.named.len - 1].span) else e.span;
            try self.err("check.arity", message, at, message);
            return .poison;
        };
        self.facts.builtins[e.id] = builtin;
        try self.facts.test_assertion_args.put(self.arena, e.id, values);
        if (builtin != .test_error_kind) return self.facts.table.typedResult(self.arena, .unit, try self.facts.table.assertionError(self.arena));
        return self.facts.table.result(self.arena, .unit);
    }

    fn testTempType(self: *Checker, e: *const ast.Expr, m: anytype, propagated: bool) error{OutOfMemory}!Type {
        var plan: TestTemp = .{ .kind = if (std.mem.eql(u8, m.name, "temp_path")) .path else if (std.mem.eql(u8, m.name, "temp_dir")) .dir else .file };
        const names = [_][]const u8{ "ctx", "name", "contents" };
        const count: usize = if (plan.kind == .file) 3 else 2;
        const wants = [_]Type{ try self.testContext(), .str, .bytes };
        var pi: usize = 0;
        var ni: usize = 0;
        var invalid = false;
        while (pi < m.args.len or ni < m.named.len) {
            if (ni == m.named.len or (pi < m.args.len and m.args[pi].span.start < m.named[ni].span.start)) {
                const arg = m.args[pi];
                const index = for (plan.args[0..count], 0..) |slot, i| {
                    if (slot == null) break i;
                } else {
                    _ = try self.checkExpr(arg);
                    if (!invalid) try self.err("check.arity", "too many positional arguments", arg.span, "too many positional arguments");
                    invalid = true;
                    pi += 1;
                    continue;
                };
                plan.args[index] = arg;
                try self.mismatch(arg.span, wants[index], try self.checkExpr(arg));
                pi += 1;
            } else {
                const arg = m.named[ni];
                const index = for (names[0..count], 0..) |name, i| {
                    if (std.mem.eql(u8, arg.name, name)) break i;
                } else {
                    _ = try self.checkExpr(arg.value);
                    const message = try self.diags.fmt("unknown named parameter `{s}`", .{arg.name});
                    try self.err("check.named-arg", message, arg.span, message);
                    invalid = true;
                    ni += 1;
                    continue;
                };
                if (plan.args[index] != null) {
                    _ = try self.checkExpr(arg.value);
                    const message = try self.diags.fmt("parameter `{s}` supplied more than once", .{arg.name});
                    try self.err("check.named-arg", message, arg.span, message);
                    invalid = true;
                } else {
                    plan.args[index] = arg.value;
                    try self.mismatch(arg.span, wants[index], try self.checkExpr(arg.value));
                }
                ni += 1;
            }
        }
        if (plan.args[0] == null and !invalid) {
            const message = "missing required parameter `ctx`";
            const at = if (m.args.len != 0) m.args[0].span.join(if (m.named.len != 0) m.named[m.named.len - 1].span else m.args[m.args.len - 1].span) else if (m.named.len != 0) m.named[0].span.join(m.named[m.named.len - 1].span) else e.span;
            try self.err("check.named-arg", message, at, message);
            return .poison;
        }
        if (invalid) return .poison;
        if (plan.kind != .path and !propagated) return self.resultValue(e);
        self.facts.builtins[e.id] = .test_temp;
        try self.facts.test_temps.put(self.arena, e.id, plan);
        return .path;
    }

    /// The record `test.run_script` and `test.expect` return.
    pub fn scriptOutput(self: *Checker) error{OutOfMemory}!Type {
        return (try self.facts.table.record(self.arena, &.{
            .{ .name = "status", .ty = .int },
            .{ .name = "stderr", .ty = .str },
            .{ .name = "stderr_bytes", .ty = .bytes },
            .{ .name = "stdout", .ty = .str },
            .{ .name = "stdout_bytes", .ty = .bytes },
            .{ .name = "success", .ty = .bool },
        })).?;
    }

    /// `test.run_script(ctx, source[, args])`, `test.run_xsh(ctx, source)`
    /// and `test.expect(ctx, source, status:, stdout:, stderr:, args:,
    /// name:)`: a script run by the native test host in its own process.
    /// `run_xsh`'s third argument is options for xsh itself, which zxsh has
    /// none of yet.
    fn testScriptType(self: *Checker, e: *const ast.Expr, m: anytype, propagated: bool) error{OutOfMemory}!Type {
        const expect = std.mem.eql(u8, m.name, "expect");
        const xsh = std.mem.eql(u8, m.name, "run_xsh");
        const names: []const []const u8 = if (expect)
            &.{ "ctx", "source", "status", "stderr", "stdout", "args", "env", "stdin", "name" }
        else if (xsh)
            &.{ "ctx", "source", "xsh_args", "script_args", "env", "stdin", "name" }
        else
            &.{ "ctx", "source", "args", "env", "stdin", "name" };
        var values: [9]?*const ast.Expr = @splat(null);
        const list_str = try self.facts.table.list(self.arena, .str);
        var pi: usize = 0;
        var ni: usize = 0;
        var invalid = false;
        while (pi < m.args.len or ni < m.named.len) {
            const positional = ni == m.named.len or (pi < m.args.len and m.args[pi].span.start < m.named[ni].span.start);
            const arg = if (positional) m.args[pi] else m.named[ni].value;
            const span = if (positional) arg.span else m.named[ni].span;
            const index = if (positional) for (values[0..names.len], 0..) |slot, i| {
                if (slot == null) break i;
            } else names.len else for (names, 0..) |name, i| {
                if (std.mem.eql(u8, name, m.named[ni].name)) break i;
            } else names.len;
            if (index == names.len) {
                _ = try self.checkExpr(arg);
                if (positional) {
                    if (!invalid) try self.err("check.arity", "too many positional arguments", span, "too many positional arguments");
                } else {
                    const message = try self.diags.fmt("unknown named parameter `{s}`", .{m.named[ni].name});
                    try self.err("check.named-arg", message, span, message);
                }
                invalid = true;
            } else if (values[index] != null) {
                _ = try self.checkExpr(arg);
                const message = try self.diags.fmt("parameter `{s}` supplied more than once", .{names[index]});
                try self.err("check.named-arg", message, span, message);
                invalid = true;
            } else {
                values[index] = arg;
                const name = names[index];
                if (std.mem.eql(u8, name, "env")) {
                    const actual = try self.checkExpr(arg);
                    if (actual != .poison and !self.facts.table.view().isRecord(actual)) {
                        const label = try self.diags.fmt("expected Record, found {s}", .{try self.typeName(actual)});
                        try self.err("check.type-mismatch", "type mismatch", span, label);
                    }
                } else if (std.mem.eql(u8, name, "args")) {
                    try self.checkScriptArgv(arg, span);
                } else if (std.mem.eql(u8, name, "script_args")) {
                    if (arg.kind == .list) self.list_expected = list_str;
                    try self.mismatch(span, list_str, try self.checkExpr(arg));
                } else if (std.mem.eql(u8, name, "xsh_args")) {
                    const before = self.diags.items.items.len;
                    if (arg.kind == .list) try self.checkArgAs(arg, list_str) else try self.mismatch(span, list_str, try self.checkExpr(arg));
                    if (self.diags.items.items.len == before and (arg.kind != .list or arg.kind.list.len != 0)) try self.unsupported(span, "`test.run_xsh` with `xsh_args:`");
                } else if (std.mem.eql(u8, name, "stdout") or std.mem.eql(u8, name, "stderr")) {
                    if (arg.kind == .list) try self.checkArgAs(arg, list_str) else try self.mismatch(span, list_str, try self.checkExpr(arg));
                } else {
                    const want: Type = if (std.mem.eql(u8, name, "ctx")) try self.testContext() else if (std.mem.eql(u8, name, "status")) .int else if (std.mem.eql(u8, name, "stdin")) .bytes else .str;
                    try self.mismatch(span, want, try self.checkExpr(arg));
                }
            }
            if (positional) pi += 1 else ni += 1;
        }
        if (invalid) return .poison;
        for (names[0..if (expect) 3 else 2], 0..) |name, i| {
            if (values[i] == null) {
                const at = if (m.args.len != 0) m.args[0].span.join(if (m.named.len != 0) m.named[m.named.len - 1].span else m.args[m.args.len - 1].span) else if (m.named.len != 0) m.named[0].span.join(m.named[m.named.len - 1].span) else e.span;
                const message = try self.diags.fmt("missing required parameter `{s}`", .{name});
                try self.err("check.named-arg", message, at, message);
                return .poison;
            }
        }
        var plan: TestScript = .{ .expect = expect, .xsh = xsh, .ctx = values[0].?, .source = values[1].? };
        if (expect) {
            plan.status = values[2]; plan.stderr = values[3]; plan.stdout = values[4];
            plan.args = values[5]; plan.env = values[6]; plan.stdin = values[7]; plan.name = values[8];
        } else if (xsh) {
            plan.args = values[3]; plan.env = values[4]; plan.stdin = values[5]; plan.name = values[6];
        } else {
            plan.args = values[2]; plan.env = values[3]; plan.stdin = values[4]; plan.name = values[5];
        }
        if (!propagated) return self.resultValue(e);
        self.facts.builtins[e.id] = .test_script;
        try self.facts.test_scripts.put(self.arena, e.id, plan);
        return self.scriptOutput();
    }

    fn checkScriptArgv(self: *Checker, arg: *const ast.Expr, span: Span) error{OutOfMemory}!void {
        const word = try self.facts.table.@"union"(self.arena, &types.argv_word_types);
        const want = try self.facts.table.list(self.arena, word);
        if (arg.kind == .list) self.list_expected = want;
        const actual = try self.checkExpr(arg);
        if (!self.facts.table.view().isArgvWordList(actual)) try self.mismatch(span, want, actual);
    }

    fn resultValue(self: *Checker, e: *const ast.Expr) error{OutOfMemory}!Type {
        try self.unsupported(e.span, "a `Result` value that is not propagated with `?`");
        return .poison;
    }

    fn checkRetryDelays(self: *Checker, expr: *const ast.Expr, delays: *const ast.Expr, body: *const ast.Block, expected: ?Type) error{OutOfMemory}!Type {
        if (self.ctx.in_recovery or self.ctx.retry_attempt != null or self.ctx.in_defer or self.ctx.in_default or
            self.ctx.parallel_worker or (self.ctx.func != null and self.facts.funcs[self.ctx.func.?].decl.kind == .stream))
        {
            return self.unsupportedTypeExpr(expr, "retry in this context");
        }
        self.list_expected = null;
        for (delays.kind.list) |delay| try self.checkArgAs(delay, .duration);
        if (delays.kind.list.len != 0) {
            self.facts.types[delays.id] = try self.facts.table.list(self.arena, .duration);
            if (self.ctx.kind == .pure) {
                const message = "retry delays are not allowed in pure functions";
                try self.err("check.pure-effect", message, expr.span, message);
            } else try self.requireEffect(.time, expr.span, "`retry` with delays requires the `time` effect");
            try self.invalidateForLoop(body);
        }
        const proofs = if (delays.kind.list.len == 0) try self.saveProofState() else null;
        const before = self.diags.items.items.len;
        var attempt: RetryAttempt = .{};
        self.ctx.retry_attempt = &attempt;
        defer self.ctx.retry_attempt = null;
        const want = if (expected) |ty| self.facts.table.desc(ty) else null;
        const item_expected: ?Type = if (want) |desc| switch (desc) {
            .result => desc.result,
            .typed_result => desc.typed_result.item,
            else => null,
        } else null;
        const item = try self.blockValue(body, .expression);
        if (item == .poison or self.diags.items.items.len != before) return .poison;
        if (proofs) |entry| {
            // The pinned verifier cannot carry an outer narrowing through a
            // single attempt that overwrites that place.
            for (entry.narrowings, self.narrowings.items[0..entry.narrowings.len]) |old, current| {
                if ((old == .typed or old == .inferred_present) and (current.state == .invalidated or current.state == .place_overwritten)) {
                    return self.unsupportedTypeExpr(expr, "overwriting a narrowed value in a delay-free retry");
                }
            }
            for (entry.aliases) |alias| {
                if ((alias.value == .typed or alias.value == .inferred_present) and (alias.slot.* == .invalidated or alias.slot.* == .place_overwritten)) {
                    return self.unsupportedTypeExpr(expr, "overwriting a narrowed value in a delay-free retry");
                }
            }
        }
        const result_kind = self.facts.table.desc(item);
        // A Result tail already carries its own error type. Every explicit
        // propagation in this attempt must use that same error representation.
        if (result_kind == .result or result_kind == .typed_result) {
            const failure: Type = if (result_kind == .result) .any else result_kind.typed_result.failure;
            if (attempt.failure != null and attempt.failure.? != failure) return self.unsupportedTypeExpr(expr, "mixed retry failure types");
            return item;
        }
        const noncompleting = for (body.stmts) |stmt| {
            if (stmt.kind == .assert and ast.literalBool(stmt.kind.assert.cond) == false) break true;
        } else false;
        if (noncompleting) try self.facts.noncompleting_retries.put(self.arena, expr.id, {});
        if (!noncompleting) if (item_expected) |ty| try self.mismatch(body.span, ty, item);
        const success = if (noncompleting) item_expected orelse item else item;
        if (expected) |context| if (attempt.assertion_span) |assertion_span| {
            const failure = attempt.failure.?;
            const desc = self.facts.table.desc(context);
            if (desc == .typed_result and desc.typed_result.failure != failure) try self.mismatch(assertion_span, desc.typed_result.failure, failure);
            if (desc == .result or desc == .typed_result) return context;
        };
        const failure = attempt.failure orelse if (want != null and want.? == .typed_result) want.?.typed_result.failure else .any;
        return if (failure == .any) self.facts.table.result(self.arena, success) else self.facts.table.typedResult(self.arena, success, failure);
    }

    fn checkPropagationType(self: *Checker, ty: Type, at: Span) error{OutOfMemory}!Type {
        if (ty == .poison) return .poison;
        const descriptor = self.facts.table.desc(ty);
        if (self.ctx.retry_attempt) |attempt| {
            if (self.ctx.in_defer) {
                try self.unsupported(at, "Result propagation during retry cleanup");
                return .poison;
            }
            const item = switch (descriptor) {
                .result => |value| value,
                .typed_result => |value| value.item,
                else => {
                    const message = "`?` can be applied only to Result values";
                    try self.err("check.try-result", message, at, message);
                    return .poison;
                },
            };
            const failure: Type = if (descriptor == .result) .any else descriptor.typed_result.failure;
            if (attempt.failure != null and attempt.failure.? != failure) {
                try self.unsupported(at, "mixed retry failure types");
                return .poison;
            }
            attempt.failure = failure;
            return item;
        }
        const in_stream = if (self.ctx.func) |index| self.facts.funcs[index].decl.kind == .stream else false;
        switch (descriptor) {
            .typed_result => |result| {
                if (self.ctx.parallel_worker) {
                    try self.unsupported(at, "Result propagation out of a multi-worker par-map callback");
                    return .poison;
                }
                const context = self.facts.table.desc(self.ctx.ret);
                const stream_failure = in_stream and self.facts.table.desc(result.failure) == .error_family;
                const entry_failure = self.ctx.kind == .entry and !self.ctx.in_defer and !self.ctx.in_default and self.facts.table.desc(result.failure) == .error_family;
                if (self.ctx.inferred_proc and !self.ctx.in_default and result.failure == .str) {
                    try self.noteInferredFailure(.string, at);
                } else if (!stream_failure and !entry_failure and (context != .typed_result or context.typed_result.failure != result.failure)) {
                    try self.unsupported(at, "propagating this typed error");
                    return .poison;
                }
                try self.requireEffect(.@"error", at, "`?` requires the `error` effect");
                return result.item;
            },
            .result => |item| {
                if (self.ctx.in_defer) {
                    const payload = self.facts.table.desc(item);
                    if (payload == .loaded_module or payload == .module_handle) {
                        try self.unsupported(at, "propagating a module Result during deferred cleanup");
                        return .poison;
                    }
                }
                if (self.ctx.in_default) _ = try self.facts.table.errorValue(self.arena);
                if (self.facts.table.desc(self.ctx.ret) == .typed_result) {
                    try self.unsupported(at, "propagating an untyped error into a typed Result");
                    return .poison;
                }
                if (in_stream and self.ctx.in_defer) {
                    try self.requireEffect(.@"error", at, "`?` requires the `error` effect");
                } else try self.requirePropagation(at);
                return item;
            },
            else => {
                try self.unsupported(at, "`?` on this expression");
                return .poison;
            },
        }
    }

    fn noteRecoveryFailure(self: *Checker, failure: Type) void {
        if (self.ctx.recovery_failure) |prior| {
            if (prior != failure) self.ctx.recovery_broad = true;
        } else self.ctx.recovery_failure = failure;
    }

    fn tryType(self: *Checker, e: *const ast.Expr, inner: *const ast.Expr, expected: ?Type) error{OutOfMemory}!Type {
        const operand = unparen(inner);
        if (self.ctx.in_default_return and operand.kind != .call and operand.kind != .name) return self.unsupportedTypeExpr(e, "this propagation in a parameter-default return");
        if (self.ctx.retry_attempt == null and (operand.kind == .call or operand.kind == .method)) try self.facts.eager_result_uses.put(self.arena, operand.id, {});
        if (inner.kind == .method) {
            const method = inner.kind.method;
            if (method.receiver.kind == .name and std.mem.eql(u8, method.receiver.kind.name, "test") and self.lookup("test") == null and
                (std.mem.eql(u8, method.name, "eq") or std.mem.eql(u8, method.name, "ne")))
            {
                const ty = try self.checkExpr(inner);
                if (ty == .poison) return .poison;
                if (self.ctx.in_recovery) {
                    self.noteRecoveryFailure(self.facts.table.desc(ty).typed_result.failure);
                    return .unit;
                }
                if (self.facts.table.desc(self.ctx.ret) == .result or self.ctx.in_test) {
                    try self.requirePropagation(e.span);
                    return .unit;
                }
                return self.checkPropagationType(ty, e.span);
            }
        }
        if (self.ctx.in_recovery) {
            if (inner.kind == .call or inner.kind == .name) {
                const ty = try self.checkExpr(inner);
                const descriptor = self.facts.table.desc(ty);
                if (self.ctx.in_pipeline and descriptor == .typed_result and self.facts.table.desc(descriptor.typed_result.failure) == .error_family) {
                    const failure = descriptor.typed_result.failure;
                    if (self.ctx.recovery_failure) |prior| if (prior != failure) {
                        try self.unsupported(e.span, "mixed typed error families in a try block");
                        return .poison;
                    };
                    self.noteRecoveryFailure(failure);
                    return descriptor.typed_result.item;
                }
                if (self.ctx.direct_recovery == e) {
                    if (descriptor == .typed_result and descriptor.typed_result.failure == .str) return descriptor.typed_result.item;
                    if (descriptor == .typed_result and self.facts.table.desc(descriptor.typed_result.failure) == .error_family) return descriptor.typed_result.item;
                    if (descriptor != .result and self.callsProc(inner)) return self.unsupportedTypeExpr(e, "a proc call in a try block");
                }
                if (descriptor == .result) {
                    self.ctx.recovery_broad = true;
                    return descriptor.result;
                }
                if (ty == .poison) return .poison;
            }
            try self.unsupported(e.span, "Result propagation in a try block");
            return .poison;
        }
        if (inner.kind == .paren and operand.kind == .binary and operand.kind.binary.op == .fallback) {
            try self.redundantParens(inner, .unary);
            const result = try self.checkOperand(operand);
            self.facts.types[inner.id] = result;
            return self.checkPropagationType(result, e.span);
        }
        if (operand.kind == .retry_delays) return self.checkPropagationType(try self.checkExpr(inner), e.span);
        if (self.ctx.retry_attempt != null and operand.kind != .call and operand.kind != .name) {
            return self.unsupportedTypeExpr(e, "this Result propagation in a retry attempt");
        }
        if (inner.kind == .aggregate_pipeline and inner.kind.aggregate_pipeline.operator != .sum) {
            return self.checkPropagationType(try self.checkExpr(inner), e.span);
        }
        const static_module = if (inner.kind == .method and inner.kind.method.receiver.kind == .name)
            self.lookup(inner.kind.method.receiver.kind.name)
        else null;
        if (inner.kind == .call or inner.kind == .name or inner.kind == .index or (static_module != null and static_module.?.ref == .module)) {
            const saved_callback_try = self.ctx.callback_try;
            self.ctx.callback_try = if (inner.kind == .call) inner.id else null;
            defer self.ctx.callback_try = saved_callback_try;
            const operand_expected = if (expected) |payload| result: {
                const descriptor = self.facts.table.desc(payload);
                if (descriptor != .typed_result or descriptor.typed_result.failure != .str) break :result null;
                break :result try self.facts.table.result(self.arena, payload);
            } else null;
            const ty = try self.checkExprExpected(inner, operand_expected);
            if (self.optional_record_receiver == e.id) {
                const view = self.facts.table.view();
                if (view.isOptional(ty)) {
                    const item = view.present(ty);
                    if (item == .str or item == .erased_record or view.isRecord(item) or self.isList(item)) return ty;
                }
            }
            if (ty == .unit and self.facts.main_spreads.contains(inner.id)) return .unit;
            if (ty == .unit) {
                if (try self.liftImplicitUnitResult(inner)) |result| return self.checkPropagationType(result, e.span);
                if (operand.kind == .call) {
                    if (self.callableTarget(operand.kind.call.callee)) |index| {
                        if (self.ctx.in_default or self.facts.funcs[index].decl.kind == .proc) {
                            const message = "`?` can be applied only to Result values";
                            try self.err("check.try-result", message, e.span, message);
                            return .poison;
                        }
                    }
                }
            }
            return self.checkPropagationType(ty, e.span);
        }
        if (inner.kind != .method) {
            _ = try self.checkExpr(inner);
            try self.unsupported(e.span, "`?` on this expression");
            return .poison;
        }
        if (self.facts.table.desc(self.ctx.ret) == .typed_result) {
            const method = inner.kind.method;
            if (std.mem.eql(u8, method.name, "get") and method.args.len == 1 and method.named.len == 0) {
                const receiver = try self.checkOperand(method.receiver);
                if (self.facts.table.desc(receiver) == .map) {
                    const ty = try self.methodType(inner, method, true, expected);
                    self.facts.types[inner.id] = ty;
                    if (self.facts.builtins[inner.id] == .map_get) {
                        const failure = self.facts.table.desc(self.ctx.ret).typed_result.failure;
                        const label = try self.diags.fmt("cannot propagate Error from function returning {s}", .{try self.typeName(failure)});
                        try self.err("check.try-error", "incompatible propagated error", e.span, label);
                        return .poison;
                    }
                }
            }
            try self.unsupported(e.span, "propagating this method error into a typed Result");
            return .poison;
        }
        const ty = try self.methodType(inner, inner.kind.method, true, expected);
        self.facts.types[inner.id] = ty;
        if (ty != .poison and isSetMethod(inner.kind.method.name) and self.facts.table.desc(self.facts.types[inner.kind.method.receiver.id]) == .set) {
            const message = "`?` can be applied only to Result values";
            try self.err("check.try-result", message, e.span, message);
            return .poison;
        }
        if (self.facts.builtins[inner.id] == .module_load or self.facts.builtins[inner.id] == .module_check) {
            return self.checkPropagationType(ty, e.span);
        }
        if (self.path_line_method == inner.id and self.facts.table.desc(ty) == .stream) {
            try self.requireEffect(.@"error", e.span, "`?` requires the `error` effect");
            return ty;
        }
        try self.requirePropagation(e.span);
        if (self.facts.table.desc(ty) == .result) return self.facts.table.desc(ty).result;
        return ty;
    }

    fn blockValueAssuming(self: *Checker, block: *const ast.Block, cond: *const ast.Expr, outcome: bool, position: ValuePosition, expected: ?Type) error{OutOfMemory}!Type {
        const guard = self.inferredNullComparison(cond);
        const function = self.ctx.func;
        const start = if (function) |index| self.facts.funcs[index].sites.items.len else 0;
        const result = scope: {
            try self.pushScope();
            defer self.popScope();
            try self.assume(cond, outcome);
            const saved = self.scoped_null_guard;
            defer self.scoped_null_guard = saved;
            self.activateNullGuard(cond, outcome);
            const saved_store = self.scoped_copied_store;
            defer self.scoped_copied_store = saved_store;
            if (self.scoped_null_guard) |current| {
                if (current.condition == cond.id and current.comparison.present_outcome == outcome and current.subject_on_left) {
                    self.scoped_copied_store = .{ .function = current.function, .block = block, .subject = current.source, .comparison = current };
                }
            }
            if (diverges(block)) {
                try self.checkBlock(block);
                break :scope .poison;
            }
            break :scope try self.blockValueExpected(block, position, expected);
        };
        try self.guardEffects(guard, function, start, outcome);
        return result;
    }

    fn isEmptyListBlock(block: *const ast.Block) bool {
        if (block.stmts.len != 1) return false;
        const tail = block.stmts[0];
        return tail.kind == .expr and tail.kind.expr.kind == .list and tail.kind.expr.kind.list.len == 0;
    }

    fn expectEmptyMapTail(self: *Checker, block: *const ast.Block, expected: Type) void {
        if (self.facts.table.desc(expected) != .map or block.stmts.len == 0) return;
        const tail = block.stmts[block.stmts.len - 1];
        if (tail.kind == .expr and tail.kind.expr.kind == .record and tail.kind.expr.kind.record.len == 0) self.empty_map_expected = .{ .id = tail.kind.expr.id, .ty = expected };
    }

    fn checkValueExpression(self: *Checker, expression: *const ast.Expr, position: ValuePosition) error{OutOfMemory}!Type {
        if (position != .proc_completion) return self.checkExpr(expression);
        const saved_tail = self.ctx.callback_tail;
        self.ctx.callback_tail = unparen(expression).id;
        defer self.ctx.callback_tail = saved_tail;
        const saved_return = self.return_expression;
        defer self.return_expression = saved_return;
        if (saved_return) |tail| if (expression.kind == .block) {
            self.return_expression = .{ .id = expression.id, .expected = tail.expected };
        };
        return self.checkExpr(expression);
    }

    fn blockValue(self: *Checker, block: *const ast.Block, position: ValuePosition) error{OutOfMemory}!Type {
        return self.blockValueExpected(block, position, null);
    }

    fn blockValueExpected(self: *Checker, block: *const ast.Block, position: ValuePosition, expected: ?Type) error{OutOfMemory}!Type {
        if ((expected != null or self.ctx.in_default or self.ctx.inferred_pure or self.ctx.inferred_proc) and diverges(block)) {
            try self.checkBlock(block);
            return .poison;
        }
        try self.pushScope();
        defer self.popScope();
        if (block.stmts.len == 0) {
            if (expected) |want| try self.mismatch(block.span, want, .unit);
            return if (expected != null) .poison else .unit;
        }
        try self.hoistConstants(block.stmts);
        for (block.stmts[0 .. block.stmts.len - 1]) |stmt| try self.checkStmt(stmt);
        const tail = block.stmts[block.stmts.len - 1];
        if (isValueIf(tail)) return self.ifValueExpected(tail, position, expected);
        if (tail.kind == .result_match) if (tail.kind.result_match.value_form) |expression| {
            const ty = try self.checkExprExpected(expression, expected);
            try self.facts.result_match_value_forms.put(self.arena, tail, expression);
            return ty;
        };
        if (tail.kind != .expr) {
            try self.checkStmt(tail);
            if (expected) |want| try self.mismatch(tail.span, want, .unit);
            return if (expected != null) .poison else .unit;
        }
        const expression = tail.kind.expr;
        if (expected) |want| {
            if (position == .proc_completion) {
                const item: ?Type = switch (self.facts.table.desc(want)) {
                    .result => |result| result,
                    .typed_result => |result| result.item,
                    else => null,
                };
                if (item) |success| return self.checkResultCompletionArm(expression, want, success);
            }
            _ = try self.checkArgType(expression, want, .branch_value);
            return want;
        }
        if (block.stmts.len == 1 and expression.kind == .paren and expression.kind.paren.kind == .name) return self.checkOperand(expression);
        return self.checkValueExpression(expression, position);
    }

    fn checkResultCompletionArm(self: *Checker, expression: *const ast.Expr, result: Type, item: Type) error{OutOfMemory}!Type {
        const actual = if (contextualResultConstructor(expression))
            try self.checkExprExpected(expression, result)
        else switch (expression.kind) {
            .list, .record, .map, .variant, .variant_payload => try self.checkArgType(expression, item, .result_constructor),
            else => try self.checkValueExpression(expression, .proc_completion),
        };
        if (self.facts.table.assignable(actual, result)) return result;

        const view = self.facts.table.view();
        const actual_desc = view.desc(actual);
        const actual_result = actual_desc == .result or actual_desc == .typed_result;
        if (!actual_result) {
            const converted = try self.pathLiteralAs(expression, actual, item);
            if (self.facts.table.isOpen(converted)) {
                try self.unifyTypes(item, converted, expression.span);
                return result;
            }
            if (view.assignable(converted, item)) return result;
        }
        try self.mismatch(expression.span, if (item == .unit and !actual_result) item else result, actual);
        return result;
    }

    fn narrowPresentPattern(self: *Checker, expression: *const ast.Expr, subject: Type, item: Type) error{OutOfMemory}!void {
        if (!self.facts.table.view().isOptional(subject) and self.facts.table.desc(subject) != .variable) return;
        const source = unparen(expression);
        if (try self.projection(source)) |place| try self.narrowings.append(self.arena, .{
            .ref = place.ref,
            .path = place.path,
            .state = .{ .typed = item },
            .declared = self.projectionDeclared(source),
            .mutable = place.mutable,
        });
    }

    fn checkIfLet(self: *Checker, stmt: *const ast.Stmt, position: enum { statement, value, proc_completion }, expected: ?Type) error{OutOfMemory}!Type {
        const branch = stmt.kind.if_let;
        const subject = try self.checkExpr(branch.value);
        if (subject == .poison) return .poison;
        const item: Type = switch (branch.pattern) {
            .ok => switch (self.facts.table.desc(subject)) {
                .result => |value| value,
                .typed_result => |value| value.item,
                .variable => (try self.inferProjection(subject, branch.value.span, .{ .result_part = .success })) orelse
                    return self.unsupportedTypeExpr(branch.value, "this `if let` subject"),
                else => return self.unsupportedTypeExpr(branch.value, "this `if let` subject"),
            },
            .error_variant => switch (self.facts.table.desc(subject)) {
                .typed_result => |value| value.failure,
                else => return self.unsupportedTypeExpr(branch.value, "this error variant subject"),
            },
            .err => switch (self.facts.table.desc(subject)) {
                .result => try self.facts.table.errorValue(self.arena),
                .typed_result => |value| value.failure,
                .variable => (try self.inferProjection(subject, branch.value.span, .{ .result_part = .failure })) orelse
                    return self.unsupportedTypeExpr(branch.value, "this `if let` subject"),
                else => return self.unsupportedTypeExpr(branch.value, "this `if let` subject"),
            },
            .present => |let_span| blk: {
                const view = self.facts.table.view();
                if (view.isOptional(subject)) break :blk view.present(subject);
                if (branch.continuation) switch (view.desc(subject)) {
                    .result => |payload| break :blk payload,
                    .typed_result => |result| break :blk result.item,
                    .variable => {},
                    else => {
                        const message = "`guard let` binding must produce a Result or an optional value";
                        try self.err("check.guard-binding", message, stmt.span, message);
                        break :blk subject;
                    },
                };
                if (self.facts.table.isOpen(subject)) {
                    if (self.facts.table.desc(subject) == .variable and unparen(branch.value).kind == .name and branch.name != null) {
                        if (try self.inferProjection(subject, branch.value.span, .present_payload)) |payload| break :blk payload;
                    }
                    return self.unsupportedTypeExpr(branch.value, "this `if let` pattern");
                }
                const message = "pattern condition cannot fail; bind the subject with `let` instead";
                try self.err("check.irrefutable-pattern-condition", message, let_span.join(branch.value.span), message);
                break :blk subject;
            },
            .text => |text| blk: {
                if (subject != .any and subject != .str) {
                    if (self.facts.table.isOpen(subject) or self.facts.table.view().isUnion(subject) or self.facts.table.view().isOptional(subject)) return self.unsupportedTypeExpr(branch.value, "this text pattern subject");
                    const message = try self.diags.fmt("a text pattern matches a Str, but the value is {s}", .{try self.typeName(subject)});
                    try self.err("check.text-pattern", message, text.span, "this pattern matches text");
                    return .poison;
                }
                break :blk .str;
            },
        };
        if (branch.continuation) {
            const failure = branch.otherwise.?;
            const before = try self.saveProofState();
            if (branch.failure_binding) |binding| {
                const failure_type: ?Type = switch (self.facts.table.desc(subject)) {
                    .result => try self.facts.table.errorValue(self.arena),
                    .typed_result => |result| result.failure,
                    else => null,
                };
                if (failure_type) |ty| {
                    try self.pushScope();
                    defer self.popScope();
                    const ref = try self.declare(binding.name, ty, false, binding.span);
                    try self.facts.guard_failure_bindings.put(self.arena, stmt, ref);
                    try self.checkBlock(failure);
                } else {
                    try self.err("check.block-params", "a guard failure parameter requires a Result subject", binding.span, "this failure block has no error value");
                    try self.checkBlock(failure);
                }
            } else try self.checkBlock(failure);
            self.restoreProofState(before);
            if (!diverges(failure)) {
                const message = "guard failure branch must leave the enclosing continuation on every reachable path";
                try self.err("check.guard-fallthrough", message, failure.span, message);
            }
            if (branch.pattern == .present) try self.narrowPresentPattern(branch.value, subject, item);
            if (branch.name) |name| try self.facts.bindings.put(self.arena, stmt, try self.declare(name, item, false, branch.name_span));
            if (branch.pattern == .text) if (branch.pattern.text.alias) |span| {
                try self.facts.pattern_aliases.put(self.arena, stmt, try self.declare(self.source.slice(span), .str, false, span));
            };
            return .unit;
        }
        const view = self.facts.table.view();
        const value_type = if (expected) |ty| if (ty.isScalar() or view.desc(ty) == .result or view.desc(ty) == .typed_result or
            (branch.pattern == .present and view.desc(subject) == .variable and view.isOptional(ty) and
                view.present(ty).isScalar() and view.present(ty) != .uint)) ty else null else null;
        const matched = blk: {
            try self.pushScope();
            defer self.popScope();
            const saved_store = self.scoped_copied_store;
            defer self.scoped_copied_store = saved_store;
            if (branch.pattern == .present) {
                try self.narrowPresentPattern(branch.value, subject, item);
                if (self.ctx.func) |function| {
                    if (view.desc(subject) == .variable and position != .statement) {
                        self.scoped_copied_store = .{ .function = function, .block = branch.then, .subject = subject };
                    }
                }
            }
            if (branch.pattern == .error_variant) {
                const descriptor = view.desc(item);
                if (descriptor != .error_family) return self.unsupportedTypeExpr(branch.value, "this error variant subject");
                const pattern = branch.pattern.error_variant;
                const index = errorVariantIndex(descriptor.error_family, pattern.name) orelse return self.unsupportedTypeExpr(branch.value, "this error match pattern");
                var fields: std.ArrayList(BindingField) = .empty;
                if (!try self.bindVariantFields(branch.value, descriptor.error_family.variants[index], pattern.fields, &fields)) return .poison;
                try self.facts.if_error_variants.put(self.arena, stmt, .{ .variant = @intCast(index), .fields = try fields.toOwnedSlice(self.arena) });
            }
            if (branch.name) |name| {
                const ref = try self.declare(name, item, false, branch.name_span);
                try self.facts.bindings.put(self.arena, stmt, ref);
            }
            if (branch.pattern == .text) if (branch.pattern.text.alias) |span| {
                const name = self.source.slice(span);
                if (branch.name != null and std.mem.eql(u8, branch.name.?, name)) {
                    try self.err("check.pattern-binding", "duplicate name in pattern", span, "duplicate name in pattern");
                    return .poison;
                }
                try self.facts.pattern_aliases.put(self.arena, stmt, try self.declare(name, .str, false, span));
            };
            if (position != .statement) {
                if (value_type) |ty| {
                    if (view.isOptional(ty)) {
                        const value = try self.blockValue(branch.then, .expression);
                        const span = if (branch.then.stmts.len != 0) branch.then.stmts[branch.then.stmts.len - 1].span else branch.then.span;
                        if (self.facts.table.isOpen(value)) {
                            if (!try self.recordNullableStore(.{ .destination = ty, .value = value, .span = span, .kind = .nullable_local })) {
                                try self.unsupported(span, "an inferred value in nullable storage");
                            }
                        } else {
                            try self.mismatch(span, ty, value);
                        }
                        break :blk ty;
                    }
                }
                break :blk try self.blockValueExpected(branch.then, if (position == .proc_completion) .proc_completion else .expression, value_type);
            }
            try self.checkBlock(branch.then);
            break :blk Type.unit;
        };
        const other = branch.otherwise orelse return .unit;
        if (position == .statement) {
            try self.checkBlock(other);
            return .unit;
        }
        const fallback_type = if (value_type == null and self.isList(matched) and isEmptyListBlock(other)) matched else value_type;
        const fallback = try self.blockValueExpected(other, if (position == .proc_completion) .proc_completion else .expression, fallback_type);
        if (position == .proc_completion and try self.joinProcResult(stmt, matched, fallback)) return self.ctx.ret;
        return self.joinIfValues(stmt, matched, fallback, if (other.stmts.len > 0) other.stmts[other.stmts.len - 1].span else other.span);
    }

    fn ifValue(self: *Checker, stmt: *const ast.Stmt, position: ValuePosition) error{OutOfMemory}!Type {
        return self.ifValueExpected(stmt, position, null);
    }

    fn guardEffects(self: *Checker, guard: ?NullGuardTest, function: ?u32, start: usize, outcome: bool) error{OutOfMemory}!void {
        const index = function orelse return;
        const comparison = guard orelse return;
        if (comparison.present_outcome != outcome) return;
        const info = &self.facts.funcs[index];
        const binding = self.lookup(comparison.subject.kind.name) orelse return;
        if (info.declared != null or binding.ref != .local or binding.ref.local >= info.params.len or info.decl.params[binding.ref.local].ty != null) return;
        for (info.sites.items[start..]) |*site| switch (site.*) {
            .direct => |*direct| direct.guards = try std.mem.concat(self.arena, u32, &.{ direct.guards, &.{binding.ref.local} }),
            .call => |*call| call.guards = try std.mem.concat(self.arena, u32, &.{ call.guards, &.{binding.ref.local} }),
        };
    }

    fn inferredNullComparison(self: *const Checker, condition_expr: *const ast.Expr) ?NullGuardTest {
        const guard = unparen(condition_expr);
        if (guard.kind != .binary) return null;
        const comparison = guard.kind.binary;
        if (!comparison.op.isEquality() or comparison.lhs.kind != .name or comparison.rhs.kind != .null) return null;
        if (self.facts.table.desc(self.facts.types[comparison.lhs.id]) != .variable) return null;
        return .{ .subject = comparison.lhs, .present_outcome = comparison.op == .ne };
    }

    fn guardedOptionalExpectation(self: *const Checker, condition_expr: *const ast.Expr, wanted: Type) ?Type {
        const view = self.facts.table.view();
        if (!view.isOptional(wanted)) return null;
        const payload = view.present(wanted);
        if (!payload.isScalar() or payload == .uint) return null;
        return if (self.inferredNullComparison(condition_expr) == null) null else wanted;
    }

    fn guardOptionalResult(self: *Checker, condition_expr: *const ast.Expr, then: Type, otherwise: Type, span: Span) error{OutOfMemory}!?Type {
        const comparison = self.inferredNullComparison(condition_expr) orelse return null;
        const source = self.facts.types[comparison.subject.id];
        const present, const absent = if (comparison.present_outcome) .{ then, otherwise } else .{ otherwise, then };
        if (absent != .null or self.solver.resolve(present) != self.solver.resolve(source)) return null;
        const projected = (try self.inferProjection(source, span, .guarded_optional)) orelse return null;
        try self.facts.null_guard_tests.put(self.arena, condition_expr.id, comparison);
        return projected;
    }

    fn ifValueExpected(self: *Checker, stmt: *const ast.Stmt, position: ValuePosition, contextual: ?Type) error{OutOfMemory}!Type {
        if (stmt.kind == .if_let) {
            const expected = if (contextual) |ty| if (ty.isScalar() or self.facts.table.desc(ty) == .result or self.facts.table.desc(ty) == .typed_result) ty else null else null;
            return self.checkIfLet(stmt, if (position == .proc_completion) .proc_completion else .value, expected);
        }
        const i = stmt.kind.@"if";
        try self.condition(i.cond, "check.if-condition");
        const expected = if (contextual) |ty| if (self.facts.table.view().isOptional(ty)) self.guardedOptionalExpectation(i.cond, ty) else ty else null;
        const then_expected = expected orelse switch (i.otherwise.?) {
            .block => |block| if (position != .proc_completion) try self.reverseResultExpectation(i.then, block) else null,
            .@"if" => null,
        };
        const then, const otherwise = if (position != .proc_completion and then_expected == null and isEmptyListBlock(i.then) and i.otherwise.? == .block and !isEmptyListBlock(i.otherwise.?.block)) blk: {
            const alternative = try self.blockValueAssuming(i.otherwise.?.block, i.cond, false, position, null);
            const matched = try self.blockValueAssuming(i.then, i.cond, true, position, if (self.isList(alternative)) alternative else null);
            break :blk .{ matched, alternative };
        } else blk: {
            const matched = try self.blockValueAssuming(i.then, i.cond, true, position, then_expected);
            const alternative = switch (i.otherwise.?) {
                .block => |block| try self.checkResultAlternative(block, i.cond, position, expected, matched, stmt.span),
                .@"if" => |nested| alternative: {
                    try self.pushScope();
                    defer self.popScope();
                    try self.assume(i.cond, false);
                    const saved = self.scoped_null_guard;
                    defer self.scoped_null_guard = saved;
                    self.activateNullGuard(i.cond, false);
                    break :alternative try self.ifValueExpected(nested, position, expected);
                },
            };
            break :blk .{ matched, alternative };
        };
        if (then == .poison and otherwise == .poison) {
            try self.unsupported(stmt.span, "a value conditional with no completing branch");
            return .poison;
        }
        if (contextual == null) if (try self.guardOptionalResult(i.cond, then, otherwise, stmt.span)) |guarded_result| {
            try self.facts.value_ifs.put(self.arena, stmt, guarded_result);
            return guarded_result;
        };
        if (position == .proc_completion and (then == .unit or otherwise == .unit) and then != otherwise) {
            const value = if (then == .unit) otherwise else then;
            if (value != .poison and !self.facts.table.isOpen(value) and hasUnitAlternative(stmt)) {
                return self.rejectProcCompletion(value, .unit, i.otherwise.?.block.span);
            }
        }
        if (position == .proc_completion and try self.joinProcResult(stmt, then, otherwise)) return self.ctx.ret;
        const else_span = switch (i.otherwise.?) {
            .block => |b| if (b.stmts.len != 0) b.stmts[b.stmts.len - 1].span else b.span,
            .@"if" => |nested| nested.span,
        };
        return self.joinIfValues(stmt, then, otherwise, else_span);
    }

    fn joinProcResult(self: *Checker, stmt: *const ast.Stmt, then: Type, otherwise: Type) error{OutOfMemory}!bool {
        const ret_desc = self.facts.table.desc(self.ctx.ret);
        if (ret_desc != .result or then == .unit or otherwise == .unit) return false;
        if (!((self.facts.table.assignable(then, self.ctx.ret) and self.facts.table.assignable(otherwise, ret_desc.result)) or
            (self.facts.table.assignable(otherwise, self.ctx.ret) and self.facts.table.assignable(then, ret_desc.result)))) return false;
        try self.facts.value_ifs.put(self.arena, stmt, self.ctx.ret);
        return true;
    }

    fn reverseResultExpectation(self: *Checker, first: *const ast.Block, second: *const ast.Block) error{OutOfMemory}!?Type {
        const failure = resultTail(first, "Err") orelse return null;
        if (resultTail(second, "Ok") == null) return null;
        const arguments = failure.kind.call.args;
        if (arguments.len != 1) return null;
        const payload = unparen(arguments[0]);
        if (payload.kind != .method and payload.kind != .field) return null;
        const item = try self.solver.fresh(failure.span);
        const result = try self.facts.table.result(self.arena, item);
        return result;
    }

    fn checkResultAlternative(self: *Checker, block: *const ast.Block, condition_expr: *const ast.Expr, position: ValuePosition, expected: ?Type, prior: Type, span: Span) error{OutOfMemory}!Type {
        const saved = self.ctx.result_branch;
        defer self.ctx.result_branch = saved;
        var want = expected;
        if (want == null and self.isList(prior) and block.stmts.len != 0) {
            const tail = block.stmts[block.stmts.len - 1];
            if (tail.kind == .expr and tail.kind.expr.kind == .list and tail.kind.expr.kind.list.len == 0) want = prior;
        }
        if (want == null and position != .proc_completion and self.facts.table.desc(prior) == .result) {
            if (resultTail(block, "Err")) |failure| {
                self.ctx.result_branch = .{ .expression = failure.id, .span = span };
                want = prior;
            }
        }
        return self.blockValueAssuming(block, condition_expr, false, position, want);
    }

    fn guardedCopiedBranch(self: *const Checker, then: Type, otherwise: Type) ?Type {
        const info = &self.facts.funcs[self.ctx.func.?];
        const first = self.solver.resolve(then);
        const second = self.solver.resolve(otherwise);
        for (info.projection_requirements.items) |requirement| {
            if (requirement.selection != .copied_storage or requirement.selection.copied_storage.when_present == null) continue;
            const storage = self.solver.resolve(requirement.types.field_type);
            const source = self.solver.resolve(requirement.types.receiver);
            if ((first == storage and second == source) or (second == storage and first == source)) return storage;
        }
        return null;
    }

    fn joinIfValues(self: *Checker, stmt: *const ast.Stmt, then: Type, otherwise: Type, else_span: Span) error{OutOfMemory}!Type {
        const view = self.facts.table.view();
        const declared_payload = view.present(self.ctx.ret);
        const declared_optional_join = view.isOptional(self.ctx.ret) and
            ((then == .null and otherwise == declared_payload) or (then == declared_payload and otherwise == .null));
        const inferred_pattern = stmt.kind == .if_let and (self.facts.table.isOpen(then) or self.facts.table.isOpen(otherwise));
        const inferred_branch = if (self.ctx.func) |function|
            self.facts.funcs[function].signature == .active and (view.desc(then) == .variable or view.desc(otherwise) == .variable)
        else
            false;
        const copied = if (inferred_branch) self.guardedCopiedBranch(then, otherwise) else null;
        const joined = if (copied) |ty| ty else if (then == .poison) otherwise else if (otherwise == .poison) then else if (declared_optional_join) self.ctx.ret else if (self.ctx.inferred_pure or self.ctx.inferred_proc or inferred_pattern or inferred_branch) try self.joinReturnTypes(then, otherwise, stmt.span) else if (self.facts.table.assignable(then, otherwise)) otherwise else if (self.facts.table.assignable(otherwise, then)) then else blk: {
            try self.mismatch(else_span, then, otherwise);
            break :blk then;
        };
        try self.facts.value_ifs.put(self.arena, stmt, joined);
        return joined;
    }

    fn transferFallbackType(self: *Checker, lhs: *const ast.Expr, rhs: *const ast.Expr) error{OutOfMemory}!Type {
        const source = try self.checkOperand(lhs);
        const block = rhs.kind.block;
        const transfer = block.stmts[block.stmts.len - 1];
        if (self.ctx.loops == 0 and !self.ctx.in_defer) {
            const message = if (transfer.kind == .@"break")
                "`break` is valid only inside while or for loops"
            else
                "`continue` is valid only inside while or for loops";
            try self.err("check.loop-control", message, transfer.span, message);
            return .poison;
        }
        const success_proofs = try self.saveProofState();
        try self.checkBlock(block);
        self.restoreProofState(success_proofs);
        self.facts.types[rhs.id] = .unit;
        if (source == .poison) return .poison;
        return switch (self.facts.table.desc(source)) {
            .result => |item| item,
            .typed_result => |result| result.item,
            else => self.unsupportedTypeExpr(lhs, "a loop transfer fallback on a non-Result"),
        };
    }

    fn emptySetDiagnostic(self: *Checker, expression: *const ast.Expr, mutable: bool, diagnostics_start: usize) ?usize {
        const source = unparen(expression);
        if (source.kind == .name) {
            const binding = self.lookup(source.kind.name) orelse return null;
            return binding.empty_set_diagnostic;
        }
        if (!mutable or self.ctx.func == null or setConstructor(source) != .empty) return null;
        for (self.diags.items.items[diagnostics_start..], diagnostics_start..) |diagnostic, index| {
            if (diagnostic.span.start == source.span.start and diagnostic.span.end == source.span.end and
                std.mem.eql(u8, diagnostic.code, "check.local-inference")) return index;
        }
        return null;
    }

    fn refuseMutableEmptySetInference(self: *Checker, expression: *const ast.Expr) void {
        const source = unparen(expression);
        if (source.kind != .name) return;
        const binding = self.lookup(source.kind.name) orelse return;
        const index = binding.empty_set_diagnostic orelse return;
        const diagnostic = &self.diags.items.items[index];
        // A Set update can supply the absent type. Keep the ordinary missing
        // context diagnostic for bindings whose uses never supply that type.
        diagnostic.code = "zxsh.unsupported";
        diagnostic.message = "inferring the element type of a mutable empty set is not supported by zxsh yet";
        diagnostic.label = "unsupported";
    }

    fn setContext(self: *Checker, expected: ?Type) ?Type {
        const want = expected orelse return null;
        const view = self.facts.table.view();
        const descriptor = view.desc(view.present(want));
        return if (descriptor == .set) descriptor.set else null;
    }

    fn rejectSetElement(self: *Checker, item: Type, span: Span) error{OutOfMemory}!void {
        const message = try self.diags.fmt("Set elements require Str, Int, UInt, Bool, Bytes, Path, or Duration, not {s}", .{try self.typeName(item)});
        try self.err("check.set-element-type", message, span, message);
    }

    fn rejectSetOperand(self: *Checker, op: ast.BinaryOp, actual: Type, at: Span, left: bool) error{OutOfMemory}!void {
        if (actual == .poison) return;
        const message = if (left and actual == .bool)
            try self.diags.fmt("`{s}` joins two sets; the boolean operator is `{s}`", .{ op.text(), if (op == .set_union) "or" else "and" })
        else
            try self.diags.fmt("`{s}` requires two sets, not {s}", .{ op.text(), try self.typeName(actual) });
        try self.err("check.set-operator", message, at, message);
    }

    fn binaryType(self: *Checker, e: *const ast.Expr, b: anytype, result_expected: ?Type) error{OutOfMemory}!Type {
        if (b.op == .fallback and b.rhs.kind == .block and b.rhs.kind.block.fallback_handler) return self.transferFallbackType(b.lhs, b.rhs);
        for ([_]*ast.Expr{ b.lhs, b.rhs }) |operand| {
            if (operand.kind == .aggregate_pipeline or operand.kind == .sort_pipeline or operand.kind == .count_pipeline or operand.kind == .key_pipeline or
                operand.kind == .parallel_pipeline or operand.kind == .fold_pipeline or
                (operand.kind == .pipeline and operand.kind.pipeline.stage != .each) or (operand.kind == .method and operand.kind.method.pipeline_count) or isValueCallPipeline(operand)) {
                try self.diags.add(.{
                    .phase = phase_grouping,
                    .code = "check.ambiguous-grouping",
                    .message = "group a pipeline that an operator applies to",
                    .span = operand.span,
                    .label = "add parentheses around this operand",
                    .help = try self.diags.fmt("add parentheses -> ({s})", .{self.source.slice(operand.span)}),
                });
            } else if (b.op.isLogical() and operand.kind == .binary and operand.kind.binary.op.isLogical() and operand.kind.binary.op != b.op) {
                // XSH reports the grouping and keeps checking the operands.
                try self.diags.add(.{
                    .phase = phase_grouping,
                    .code = "check.mixed-logical",
                    .message = "group `and`, `or`, and `??` explicitly when mixing them",
                    .span = operand.span,
                    .label = "add parentheses around the intended operand",
                    .help = try self.diags.fmt("add parentheses -> ({s})", .{self.source.slice(operand.span)}),
                });
            }
        }
        try self.redundantParens(b.lhs, .{ .lhs = b.op });
        try self.redundantParens(b.rhs, .{ .rhs = b.op });
        const equality = b.op.isEquality();
        const right_first: ?Type = if (equality and (b.lhs.kind == .variant or (freshTextErr(b.lhs) and !freshTextErr(b.rhs)) or (resultConstructor(b.lhs) and !resultConstructor(b.rhs))))
            try self.checkOperand(b.rhs)
        else
            null;
        if (b.lhs.kind == .variant) if (right_first) |ty| {
            self.variant_expected = ty;
        };
        const set_expected = if ((b.op.isSetSymbol() or b.op == .sub) and self.setContext(result_expected) != null) result_expected else null;
        const left_expected = if (right_first) |ty|
            if ((freshTextErr(b.lhs) and self.isTextFailureResult(ty)) or (resultConstructor(b.lhs) and (self.facts.table.desc(ty) == .result or self.facts.table.desc(ty) == .typed_result))) ty else null
        else set_expected;
        var lhs = try self.checkOperandExpected(b.lhs, left_expected);
        if (e.isEmptyListMembership() and !self.facts.table.isOpen(lhs)) {
            self.list_expected = try self.facts.table.list(self.arena, .any);
            _ = try self.checkOperand(b.rhs);
            return .bool;
        }
        const declared_lhs = self.projectionDeclared(unparen(b.lhs));
        const proven_fallback = b.op == .fallback and self.facts.table.view().isOptional(declared_lhs) and lhs == self.facts.table.view().present(declared_lhs);
        const before_fallback = if (proven_fallback) try self.saveProofState() else null;
        const fallback_effects = if (proven_fallback and self.ctx.kind == .proc) blk: {
            const info = self.facts.funcs[self.ctx.func.?];
            break :blk .{ .effects = info.effects, .sites = info.sites.items.len };
        } else null;
        if (b.rhs.kind == .list and self.isList(lhs)) self.list_expected = if (self.facts.table.desc(lhs) == .nonempty) try self.facts.table.list(self.arena, self.itemOf(lhs)) else lhs;
        if ((b.rhs.kind == .variant or b.rhs.kind == .variant_payload) and b.op.isEquality()) self.variant_expected = lhs;
        // The right operand of `and` runs only where the left held, and of
        // `or` only where it failed, so it sees those facts.
        var rhs = rhs: {
            try self.pushScope();
            defer self.popScope();
            if (b.op == .fallback and b.rhs.kind == .block) if (b.rhs.kind.block.fallback_binding) |binding| {
                const descriptor = self.facts.table.desc(lhs);
                const failure: ?Type = switch (descriptor) {
                    .result => try self.facts.table.errorValue(self.arena),
                    .typed_result => |result| result.failure,
                    else => null,
                };
                if (failure == null) try self.err("check.fallback-block-result", "error fallback block requires a Result value", b.lhs.span, "error fallback block requires a Result value");
                if (!binding.used) try self.err("check.fallback-block-params", "error fallback block requires one parameter: name it with `{ |error| ... }` or use `.`", b.rhs.span, "error fallback block requires one parameter: name it with `{ |error| ... }` or use `.`");
                if (failure) |ty| {
                    const ref = try self.declare(binding.name, ty, false, binding.span);
                    try self.facts.fallback_bindings.put(self.arena, b.rhs.id, ref);
                }
                const value = try self.blockValue(b.rhs.kind.block, .expression);
                self.facts.types[b.rhs.id] = value;
                break :rhs value;
            };
            if (b.op == .@"and") try self.assume(b.lhs, true);
            if (b.op == .@"or") try self.assume(b.lhs, false);
            if (b.op == .fallback and (b.rhs.kind == .list or b.rhs.kind == .record)) {
                const view = self.facts.table.view();
                const expected = view.fallbackPayload(lhs) orelse lhs;
                if (b.rhs.kind == .list or view.desc(expected) == .map) self.list_expected = expected;
                if (b.rhs.kind == .record and view.isRecord(expected)) {
                    try self.checkArgAs(b.rhs, expected);
                    break :rhs self.facts.types[b.rhs.id];
                }
            }
            const result = self.facts.table.desc(lhs);
            const right_expected = if ((b.op.isSetSymbol() or b.op == .sub or (equality and setFromEmptyList(b.rhs))) and result == .set)
                lhs
            else if (equality and ((freshTextErr(b.rhs) and self.isTextFailureResult(lhs)) or
                (result == .result and namedErrorConstructor(b.rhs)) or
                (resultConstructor(b.rhs) and (result == .result or result == .typed_result)))) lhs else set_expected;
            break :rhs if (right_first) |ty| ty else try self.checkOperandExpected(b.rhs, right_expected);
        };
        if (before_fallback) |state| self.restoreProofState(state);
        if (fallback_effects) |state| {
            const info = &self.facts.funcs[self.ctx.func.?];
            info.effects = state.effects;
            info.sites.shrinkRetainingCapacity(state.sites);
        }
        if (b.op == .@"and" or b.op == .@"or") {
            if (self.facts.table.isOpen(lhs)) {
                if (self.facts.table.desc(lhs) != .variable) {
                    try self.unsupported(b.lhs.span, "a boolean use of an inferred compound type");
                    return .poison;
                }
                try self.unifyTypes(.bool, lhs, b.lhs.span);
                lhs = .bool;
                self.facts.types[b.lhs.id] = .bool;
            }
            if (self.facts.table.isOpen(rhs)) {
                if (self.facts.table.desc(rhs) != .variable) {
                    try self.unsupported(b.rhs.span, "a boolean use of an inferred compound type");
                    return .poison;
                }
                try self.unifyTypes(.bool, rhs, b.rhs.span);
                rhs = .bool;
                self.facts.types[b.rhs.id] = .bool;
            }
        }
        lhs = try self.solver.substitute(lhs, &.{}, &.{});
        rhs = try self.solver.substitute(rhs, &.{}, &.{});
        if (b.op.isSetSymbol() or (b.op == .sub and self.facts.table.desc(lhs) == .set)) {
            const left_is_set = self.facts.table.desc(lhs) == .set;
            if (!left_is_set) {
                try self.rejectSetOperand(b.op, lhs, b.lhs.span, true);
                return .poison;
            }
            if (b.op.isSetSymbol() and self.facts.table.desc(rhs) != .set) {
                try self.rejectSetOperand(b.op, rhs, b.rhs.span, false);
            } else {
                try self.mismatch(b.rhs.span, lhs, rhs);
            }
            return lhs;
        }
        const returned = if (self.return_expression) |position| (if (position.id == e.id) position.expected else null) else null;
        if (returned == .uint and b.op == .div and self.facts.table.desc(lhs) == .variable and
            (rhs == .int or self.facts.table.desc(rhs) == .variable))
        {
            if (self.ctx.func) |func| {
                if (self.facts.funcs[func].signature == .active) {
                    try self.facts.funcs[func].operator_requirements.append(self.arena, .{ .binary = .{ .kind = .uint_div, .left = lhs, .right = rhs } });
                    return .int;
                }
            }
        }
        if (b.op == .fallback) {
            const result = self.facts.table.desc(lhs);
            if (rhs == .bytes and result == .result and self.facts.table.isOpen(result.result) and
                self.facts.inferred_methods.get(unparen(b.lhs).id) == .map_get)
            {
                try self.unifyTypes(result.result, rhs, b.rhs.span);
                return rhs;
            }
        }
        if ((self.facts.table.isOpen(lhs) or self.facts.table.isOpen(rhs)) and b.op != .@"and" and b.op != .@"or") {
            if (b.op.isEquality() and (lhs == .null or rhs == .null)) return .bool;
            if (b.op == .fallback and self.facts.table.desc(lhs) == .variable) {
                const constructor = unparen(b.rhs);
                const desc = self.facts.table.desc(rhs);
                if (self.facts.builtins[constructor.id] == .result_ok and desc == .result and
                    !self.facts.table.isOpen(rhs) and desc.result != .unit)
                {
                    if (try self.inferProjection(lhs, e.span, .{ .fallback_constructor = desc.result })) |result| {
                        self.facts.builtins[constructor.id] = .none;
                        try self.facts.generic_constructors.put(self.arena, constructor.id, .result_ok);
                        self.facts.types[constructor.id] = result;
                        self.facts.types[b.rhs.id] = result;
                        return result;
                    }
                }
            }
            if (b.op == .fallback and self.facts.table.desc(lhs) == .variable and (rhs == .int or rhs == .str)) {
                if (self.ctx.func) |function| {
                    const info = &self.facts.funcs[function];
                    if (info.signature == .active) {
                        const unsigned_return = returned == .uint and rhs == .int;
                        if (returned != null and returned.? != rhs and !unsigned_return) {
                            return self.unsupportedTypeExpr(e, "an inferred fallback with a different declared result type");
                        }
                        try info.operator_requirements.append(self.arena, .{ .fallback = .{
                            .value = lhs,
                            .default_type = rhs,
                            .span = b.lhs.span,
                            .projected = unparen(b.lhs).kind == .field,
                            .guarded_sibling = try self.fallbackOnGuardedSibling(b.lhs),
                            .declared_result = returned != null,
                            .unsigned_return = unsigned_return,
                        } });
                        return rhs;
                    }
                }
            }
            if (self.ctx.func) |function| {
                const info = &self.facts.funcs[function];
                if (info.signature == .active) {
                    const left_variable = self.facts.table.desc(lhs) == .variable;
                    const right_variable = self.facts.table.desc(rhs) == .variable;
                    if (left_variable != right_variable) {
                        const known = if (left_variable) rhs else lhs;
                        if (known == .int and (b.op == .mul or b.op == .div or b.op == .rem) and
                            !try self.inferredPresence(b.lhs) and !try self.inferredPresence(b.rhs))
                        {
                            const operand = if (left_variable) lhs else rhs;
                            const result = try self.inferProjection(operand, e.span, .{ .integer_arithmetic = .{
                                .operation = switch (b.op) { .mul => .multiply, .div => .divide, .rem => .remainder, else => unreachable },
                                .inferred_operand = if (left_variable) .left else .right,
                            } });
                            if (result) |resolved| return resolved;
                        }
                        if (((known == .float and (b.op == .add or b.op == .mul)) or (known == .str and b.op == .add)) and
                            !try self.inferredPresence(b.lhs) and !try self.inferredPresence(b.rhs))
                        {
                            try self.unifyTypes(known, if (left_variable) lhs else rhs, if (left_variable) b.lhs.span else b.rhs.span);
                            return known;
                        }
                    }
                    if (b.op == .add and left_variable and right_variable) {
                        if (info.recursive_return) |recursive_return| {
                            const recursive = self.solver.resolve(recursive_return);
                            if ((lhs == recursive or rhs == recursive) and
                                !try self.inferredPresence(b.lhs) and !try self.inferredPresence(b.rhs))
                            {
                                try self.unifyTypes(lhs, rhs, b.rhs.span);
                                try info.operator_requirements.append(self.arena, .{ .binary = .{ .kind = .recursive_add, .left = lhs, .right = rhs } });
                                return self.solver.resolve(lhs);
                            }
                        }
                    }
                }
            }
            const integer_add = b.op == .add and (lhs == .int or rhs == .int);
            const subtraction_result = if (b.op == .sub)
                subtractionResult(if (self.facts.table.isOpen(lhs)) rhs else lhs)
            else
                null;
            const ordering = b.op.isOrdering();
            if (b.op.isEquality() or ordering or integer_add or subtraction_result != null) if (self.ctx.func) |function| {
                if (self.facts.funcs[function].signature == .active) {
                    if (!b.op.isEquality() and (try self.inferredPresence(b.lhs) or try self.inferredPresence(b.rhs))) {
                        return self.unsupportedTypeExpr(e, "arithmetic or ordering on an inferred payload under a null guard");
                    }
                    if (ordering) {
                        if (lhs == .poison or rhs == .poison) return .poison;
                        const left_invalid = !self.facts.table.isOpen(lhs) and !orderingOperand(lhs);
                        const right_invalid = !self.facts.table.isOpen(rhs) and !orderingOperand(rhs);
                        if (left_invalid or right_invalid) {
                            const message = "comparison requires Int, Float, Str, or Duration";
                            try self.err("check.operator-type", message, b.lhs.span, message);
                            return .poison;
                        }
                        try self.unifyTypes(lhs, rhs, b.rhs.span);
                    }
                    const kind: @FieldType(BinaryRequirement, "kind") = if (ordering)
                        .ordering
                    else if (integer_add)
                        .integer_add
                    else if (subtraction_result != null)
                        .subtract
                    else
                        .equality;
                    try self.facts.funcs[function].operator_requirements.append(self.arena, .{ .binary = .{ .kind = kind, .left = lhs, .right = rhs } });
                    return if (integer_add) .int else subtraction_result orelse .bool;
                }
            };
            try self.unsupported(e.span, try self.diags.fmt("`{s}` on an inferred type", .{b.op.text()}));
            return .poison;
        }
        if (b.op.isEquality() and ((lhs == .bytes and self.narrowedOptionalUnion(b.lhs)) or (rhs == .bytes and self.narrowedOptionalUnion(b.rhs)))) try self.compactGroundFailure();
        if (b.op.isEquality() and (lhs == .regex or rhs == .regex)) {
            try self.unsupported(e.span, "regex equality");
            return .poison;
        }
        if (b.op.isEquality()) {
            lhs = try self.pathLiteralAs(b.lhs, lhs, if (rhs == .rel_path) .path else rhs);
            rhs = try self.pathLiteralAs(b.rhs, rhs, if (lhs == .rel_path) .path else lhs);
        }
        if (b.op == .fallback and lhs == .poison and self.unknown_expressions.contains(unparen(b.lhs).id)) {
            const message = "`??` requires a Result or Optional value";
            try self.err("check.result-fallback", message, b.lhs.span, message);
            try self.unknown_expressions.put(self.arena, e.id, {});
            return .poison;
        }
        const view = self.facts.table.view();
        const fallback_payload = view.fallbackPayload(lhs);
        const typed_fallback = b.op == .fallback and (fallback_payload == rhs or (fallback_payload == .uint and rhs == .int));
        const typed_map_membership = b.op.isMembership() and view.desc(rhs) == .map and !view.containsTypedError(lhs);
        const optional_typed_result_null_test = b.op.isEquality() and
            ((lhs == .null and view.isOptional(rhs) and view.supportsTypedErrorEquality(view.present(rhs))) or
                (rhs == .null and view.isOptional(lhs) and view.supportsTypedErrorEquality(view.present(lhs))));
        if ((view.containsTypedError(lhs) or view.containsTypedError(rhs)) and
            !typed_fallback and
            !typed_map_membership and
            !optional_typed_result_null_test and
            !(b.op.isEquality() and view.supportsTypedErrorEquality(lhs) and view.supportsTypedErrorEquality(rhs)))
        {
            try self.unsupported(e.span, "an operator on a typed error or Result");
            return .poison;
        }
        if (b.op == .add and view.desc(lhs) == .map) {
            const shown = try self.typeName(lhs);
            try self.err("check.operator-type", try self.diags.fmt("`+` is not defined for {s}", .{shown}), b.lhs.span, try self.diags.fmt("this operand is {s}", .{shown}));
            return .poison;
        }
        if (!b.op.isEquality() and b.op != .fallback and !b.op.isBoolean() and !b.op.isMembership()) {
            for ([_]struct { *const ast.Expr, Type }{ .{ b.lhs, lhs }, .{ b.rhs, rhs } }) |operand| {
                if (!view.isOptional(operand[1]) and operand[1] != .null) continue;
                if (b.op.isOrdering()) {
                    const message = "comparison requires Int, Float, Str, or Duration";
                    try self.err("check.operator-type", message, operand[0].span, message);
                    return .poison;
                }
                const shown = try self.typeName(operand[1]);
                try self.diags.add(.{
                    .code = "check.operator-type",
                    .message = try self.diags.fmt("`{s}` is not defined for {s}", .{ b.op.text(), shown }),
                    .span = operand[0].span,
                    .label = try self.diags.fmt("this operand is {s}", .{shown}),
                    .note = "handle `null` with `??` or a null test before using the value",
                });
                return .poison;
            }
        }
        // XSH locates an operand's type error inside its parentheses.
        const lhs_span = unparen(b.lhs).span;
        const rhs_span = unparen(b.rhs).span;
        if ((lhs == .duration or rhs == .duration) and !b.op.isMembership()) {
            if (b.op.isEquality()) {
                try self.mismatch(rhs_span, lhs, rhs);
                return .bool;
            }
            if (b.op.isOrdering() and lhs == .duration and rhs == .duration) return .bool;
            if ((b.op == .add or b.op == .sub) and lhs == .duration and rhs == .duration) return .duration;
            if (b.op == .mul and ((lhs == .duration and rhs == .int) or (lhs == .int and rhs == .duration))) return .duration;
            if (b.op == .div and lhs == .duration and rhs == .int) return .duration;
            if (b.op == .div and lhs == .duration and rhs == .duration) return .int;
            try self.err("check.operator-type", "invalid Duration arithmetic dimensions", lhs_span, "invalid Duration arithmetic dimensions");
            return .poison;
        }
        if ((lhs == .uint or rhs == .uint) and (lhs == .int or lhs == .uint) and (rhs == .int or rhs == .uint)) {
            switch (b.op) {
                .eq, .ne, .lt, .le, .gt, .ge => return .bool,
                .add, .sub, .mul, .div, .rem => return .int,
                else => {},
            }
        }
        switch (b.op) {
            .in, .not_in => {
                if (lhs == .poison or rhs == .poison) return .bool;
                if (rhs == .str or rhs == .erased_record or view.isRecord(rhs)) {
                    try self.mismatch(lhs_span, .str, lhs);
                    return .bool;
                }
                const collection = view.desc(rhs);
                if (collection == .list or collection == .set) {
                    const item = if (collection == .list) collection.list else collection.set;
                    const fits = if (collection == .set) view.setMembershipFits(lhs, item) else view.assignable(lhs, item);
                    if (!fits) try self.mismatch(lhs_span, item, lhs);
                    return .bool;
                }
                if (collection == .map) {
                    const key = collection.map.key;
                    if (key != .uint or lhs != .int) try self.mismatch(lhs_span, key, lhs);
                    return .bool;
                }
                const message = "membership requires List, Set, Map, Record, Str, Bytes, Path, or env.PATH";
                try self.err("check.membership-type", message, rhs_span, message);
                return .bool;
            },
            .fallback => {
                if (lhs == .poison) return .poison;
                if (proven_fallback) {
                    if (lhs != .uint or rhs != .int) try self.mismatch(rhs_span, lhs, rhs);
                    return lhs;
                }
                if (fallback_payload) |item| {
                    if (item != .uint or rhs != .int) try self.mismatch(rhs_span, item, rhs);
                    return item;
                }
                const message = "`??` requires a Result or Optional value";
                try self.err("check.result-fallback", message, b.lhs.span, message);
                return .poison;
            },
            .@"and", .@"or" => {
                try self.mismatch(lhs_span, .bool, lhs);
                try self.mismatch(rhs_span, .bool, rhs);
                return .bool;
            },
            .eq, .ne => {
                if (view.resultPathEquality(lhs, rhs)) return .bool;
                if (view.moduleCallableEquality(lhs, rhs)) return .bool;
                if (((lhs == .any and view.containsTypedError(rhs)) or (rhs == .any and view.containsTypedError(lhs))) and view.supportsTypedErrorEquality(lhs) and view.supportsTypedErrorEquality(rhs)) return .bool;
                if (view.isRecord(lhs) and view.isRecord(rhs) and lhs != rhs) {
                    if (view.recordNumericEquality(lhs, rhs)) return .bool;
                    try self.unsupported(e.span, "comparing records of different shapes");
                    return .poison;
                }
                // Either side may be the optional one.
                if (!self.facts.table.assignable(lhs, rhs)) try self.mismatch(b.rhs.span, lhs, rhs);
                return .bool;
            },
            .lt, .le, .gt, .ge => {
                if (lhs != .int and lhs != .uint and lhs != .float and lhs != .str and lhs != .poison) {
                    try self.mismatch(b.lhs.span, .int, lhs);
                    return .bool;
                }
                try self.mismatch(b.rhs.span, lhs, rhs);
                return .bool;
            },
            .add => {
                if (self.isList(lhs)) {
                    if (self.isList(rhs) and self.itemOf(lhs) == self.itemOf(rhs)) {
                        if (self.facts.table.desc(lhs) == .nonempty) return lhs;
                        if (self.facts.table.desc(rhs) == .nonempty) return rhs;
                        return lhs;
                    }
                    try self.mismatch(b.rhs.span, lhs, rhs);
                    return lhs;
                }
                if (lhs != .int and lhs != .uint and lhs != .float and lhs != .str and lhs != .poison) {
                    try self.mismatch(b.lhs.span, .int, lhs);
                    return .poison;
                }
                try self.mismatch(b.rhs.span, lhs, rhs);
                return lhs;
            },
            .set_union, .set_intersect => unreachable,
            .sub, .mul, .div, .rem => {
                const want: Type = if (b.op != .rem and lhs == .float) .float else if (lhs == .uint) .uint else .int;
                try self.mismatch(b.lhs.span, want, lhs);
                if (lhs == want or lhs == .poison or (b.op == .rem and lhs == .float)) try self.mismatch(b.rhs.span, want, rhs);
                return want;
            },
        }
    }

    fn streamSimpleExpr(expr: *const ast.Expr, depth: usize) bool {
        if (depth > types.max_type_depth) return false;
        std.debug.assert(depth <= types.max_type_depth);
        return switch (expr.kind) {
            .int, .uint, .float, .duration, .string, .path, .bytes, .boolean, .null, .name => true,
            .paren => |inner| streamSimpleExpr(inner, depth + 1),
            .unary => |unary| streamSimpleExpr(unary.operand, depth + 1),
            .binary => |binary| streamSimpleExpr(binary.lhs, depth + 1) and streamSimpleExpr(binary.rhs, depth + 1),
            .list => |items| for (items) |item| {
                if (!streamSimpleExpr(item, depth + 1)) break false;
            } else true,
            .fstring => |parts| for (parts) |part| {
                if (part == .expr and !streamSimpleExpr(part.expr, depth + 1)) break false;
            } else true,
            .record => |fields| for (fields) |field| {
                if (!streamSimpleExpr(field.value, depth + 1)) break false;
            } else true,
            else => false,
        };
    }

    fn runnableStream(self: *Checker, index: u32, chain: *[64]u32, depth: usize, at: Span) error{OutOfMemory}!bool {
        if (depth == chain.len) {
            try self.unsupported(at, "deep stream delegation");
            return false;
        }
        std.debug.assert(depth < chain.len);
        for (chain[0..depth]) |ancestor| if (ancestor == index) {
            try self.unsupported(at, "recursive stream delegation");
            return false;
        };
        chain[depth] = index;
        const info = self.facts.funcs[index];
        try self.checkFunc(info.decl);
        return self.runnableStreamBlock(info.decl.body, chain, depth, 0);
    }

    fn runnableStreamBlock(self: *Checker, block: *const ast.Block, chain: *[64]u32, stream_depth: usize, block_depth: usize) error{OutOfMemory}!bool {
        if (block_depth == 64) {
            try self.unsupported(block.span, "deep stream control flow");
            return false;
        }
        std.debug.assert(block_depth < 64);
        for (block.stmts) |part| switch (part.kind) {
            .yield => |yielded| {
                if (yielded.splice) if (self.facts.delegated_streams.get(yielded.value.id)) |child| {
                    if (child == .direct and !try self.runnableStream(child.direct.stream.function, chain, stream_depth + 1, yielded.value.span)) return false;
                    continue;
                };
                const operand = unparen(yielded.value);
                if (yielded.splice and self.isList(self.facts.types[operand.id])) {
                    if (operand.kind == .call) continue;
                    if (operand.kind == .@"try" and operand.kind.@"try".kind == .call) continue;
                }
                if (!streamSimpleExpr(yielded.value, 0)) {
                    try self.unsupported(part.span, "this stream yield");
                    return false;
                }
            },
            .assign => |assign| if (assign.target != null or !streamSimpleExpr(assign.value, 0)) {
                try self.unsupported(part.span, "this stream assignment");
                return false;
            },
            .let => |binding| {
                const value = unparen(binding.value);
                const parse = value.kind == .@"try" and value.kind.@"try".kind == .method and
                    self.facts.builtins[value.kind.@"try".id] == .str_parse_int and
                    streamSimpleExpr(value.kind.@"try".kind.method.receiver, 0);
                if (!parse and !streamSimpleExpr(binding.value, 0)) {
                    try self.unsupported(part.span, "this stream binding");
                    return false;
                }
            },
            .deferred => {},
            .@"for" => |loop| {
                const iterable = self.facts.types[loop.iterable.id];
                const indexed = (self.isList(iterable) or iterable == .str or iterable == .bytes) and streamSimpleExpr(loop.iterable, 0);
                if (!self.facts.for_ranges.contains(part) and !self.facts.bound_stream_loops.contains(part) and !indexed) {
                    try self.unsupported(part.span, "this stream loop");
                    return false;
                }
                if (!try self.runnableStreamBlock(loop.body, chain, stream_depth, block_depth + 1)) return false;
            },
            .@"if" => |branch| {
                if (!streamSimpleExpr(branch.cond, 0)) {
                    try self.unsupported(branch.cond.span, "this stream condition");
                    return false;
                }
                if (!try self.runnableStreamBlock(branch.then, chain, stream_depth, block_depth + 1)) return false;
                if (branch.otherwise) |alternative| {
                    if (alternative != .block) {
                        try self.unsupported(alternative.@"if".span, "an else-if in a stream producer");
                        return false;
                    }
                    if (!try self.runnableStreamBlock(alternative.block, chain, stream_depth, block_depth + 1)) return false;
                }
            },
            .command => |command| if (command.kind == .run) {
                try self.unsupported(part.span, "this stream command");
                return false;
            },
            .expr => |expression| {
                if (expression.kind == .error_context) {
                    if (!try self.runnableStreamBlock(expression.kind.error_context.body, chain, stream_depth, block_depth + 1)) return false;
                    continue;
                }
                if (expression.kind == .@"try") {
                    const operand = expression.kind.@"try";
                    const descriptor = self.facts.table.desc(self.facts.types[operand.id]);
                    if (descriptor == .result and descriptor.result == .unit and (operand.kind == .call or self.facts.builtins[operand.id] == .error_fail)) continue;
                }
                if (expression.kind == .@"try" and expression.kind.@"try".kind == .call) {
                    const descriptor = self.facts.table.desc(self.facts.types[expression.kind.@"try".id]);
                    if (descriptor == .typed_result and descriptor.typed_result.item == .unit and
                        self.facts.table.desc(descriptor.typed_result.failure) == .error_family) continue;
                }
                try self.unsupported(part.span, "this stream producer body");
                return false;
            },
            else => {
                try self.unsupported(part.span, "this stream producer body");
                return false;
            },
        };
        return true;
    }

    fn namedStreamProducer(self: *Checker, expression: *const ast.Expr) ?u32 {
        const argument = unparen(expression);
        const value = if (argument.kind == .take_stream) unparen(argument.kind.take_stream.source) else argument;
        const index = switch (value.kind) {
            .call => |call| index: {
                if (self.lookup(call.callee) != null) return null;
                break :index self.moduleFuncs().get(call.callee) orelse return null;
            },
            .method => |method| index: {
                if (method.receiver.kind != .name) return null;
                const receiver = self.lookup(method.receiver.kind.name) orelse return null;
                if (receiver.ref != .module or receiver.contract != null) return null;
                break :index self.exportedFunc(receiver.ref.module, method.name) orelse return null;
            },
            else => return null,
        };
        return if (self.facts.funcs[index].decl.kind == .stream) index else null;
    }

    fn checkNamedStream(self: *Checker, index: u32, iterable: *const ast.Expr, consumer: enum { loop, pipeline, aggregate, value_pipeline }) error{OutOfMemory}!?ForStream {
        var info = self.facts.funcs[index];
        for (self.diags.items.items) |diagnostic| {
            if (std.mem.eql(u8, diagnostic.code, "check.defer-control-flow") and diagnostic.span.start >= info.decl.span.start and diagnostic.span.end <= info.decl.span.end) return null;
        }
        try self.redundantParens(iterable, .none);
        if (self.ctx.kind == .pure) {
            const message = "stream producer is not allowed in pure functions";
            try self.err("check.pure-effect", message, iterable.span, message);
            if (consumer == .loop) {
                const iterator = "`for` iterates over List, Stream, Map, Str, or Bytes values";
                try self.err("check.for-iterator", iterator, iterable.span, iterator);
            } else {
                const pipeline = "structured pipelines require Stream or List input";
                try self.err("check.stream-input", pipeline, iterable.span, pipeline);
            }
            return null;
        }
        const source = unparen(iterable);
        const limited = source.kind == .take_stream;
        const accepts_positional = consumer != .pipeline;
        if (limited and (consumer == .loop or !accepts_positional)) {
            try self.unsupported(source.kind.take_stream.stage, "the `|>` operator");
            return null;
        }
        const producer = if (limited) unparen(source.kind.take_stream.source) else source;
        const call: struct { args: []const *ast.Expr, named: []const ast.NamedArg } = switch (producer.kind) {
            .call => |local| .{ .args = local.args, .named = local.named },
            .method => |imported| .{ .args = imported.args, .named = imported.named },
            else => unreachable,
        };
        if (!accepts_positional and (call.args.len != 0 or call.named.len != 0 or info.decl.effects == null or info.decl.ret == null)) {
            try self.unsupported(iterable.span, "this stream producer call");
            return null;
        }
        for (info.decl.params) |param| if (param.rest) {
            try self.unsupported(iterable.span, "this stream producer call");
            return null;
        };
        for (call.args) |argument| if (argument.kind == .spread or argument.kind == .named_spread) {
            try self.unsupported(iterable.span, "this stream producer call");
            return null;
        };
        var chain: [64]u32 = undefined;
        if (!try self.runnableStream(index, &chain, 0, iterable.span)) return null;
        info = self.facts.funcs[index];
        const declared_item = info.stream_item orelse return null;
        const provisional = info.signature == .active;
        const parameters, const result = if (provisional) blk: {
            const grounded_arguments = call.args.len + call.named.len == 0 or for (info.params) |ty| {
                if (self.facts.table.isOpen(ty)) break false;
            } else true;
            if (!self.ctx.in_default or info.decl.ret == null or self.facts.table.isOpen(declared_item) or
                !grounded_arguments or !self.enterRecursiveDefault(index))
            {
                try self.unsupported(iterable.span, "recursive stream producers");
                return null;
            }
            break :blk .{ info.params, declared_item };
        } else blk: {
            const signature = try self.instantiateCallable(iterable, index, info, declared_item);
            break :blk .{ signature.params, signature.ret };
        };
        _ = try self.bindNamedArguments(iterable, info.decl.params, parameters, .stream, call.args, call.named);
        const plan = self.facts.call_plans.get(iterable.id) orelse return null;
        const limit = if (limited) source.kind.take_stream.limit else null;
        if (limit) |count| try self.checkArgAs(count, .int);
        const checked_item = try self.checkCallRequirements(iterable, result, call.args, call.named);
        const item = try self.solver.substitute(checked_item, &.{}, &.{});
        if (item == .poison) return null;
        const view = self.facts.table.view();
        if (!view.isStreamItem(item) and !(consumer == .value_pipeline and view.desc(item) == .variable)) {
            try self.unsupported(iterable.span, "a non-scalar stream item");
            return null;
        }
        const cursor = try self.facts.table.stream(self.arena, item);
        const next = try self.facts.table.optional(self.arena, item);
        if (self.ctx.kind == .proc) try self.facts.funcs[self.ctx.func.?].sites.append(self.arena, .{ .call = .{ .callee = index, .span = iterable.span } });
        return .{ .function = index, .cursor = cursor, .next = next, .arguments = call.args, .named = call.named, .plan = plan, .application = if (info.scheme != null) iterable.id else null, .limit = limit };
    }

    fn boundStream(self: *Checker, binding: Binding) error{OutOfMemory}!?BoundStream {
        const descriptor = self.facts.table.desc(binding.ty);
        if (binding.ref != .local or descriptor != .stream or (binding.entry_stream and self.ctx.func != null)) return null;
        return .{ .slot = binding.ref.local, .cursor = binding.ty, .next = try self.facts.table.optional(self.arena, descriptor.stream) };
    }

    fn forItemType(self: *Checker, stmt: ?*const ast.Stmt, collected: ?u32, iterable: *const ast.Expr) error{OutOfMemory}!Type {
        const expression = unparen(iterable);
        if (expression.kind == .name) if (self.lookup(expression.kind.name)) |binding| {
            if (self.facts.table.desc(binding.ty) == .stream) {
                if (binding.entry_stream and self.ctx.func != null) {
                    try self.unsupported(iterable.span, "capturing an entry stream");
                    return .poison;
                }
                if (stmt == null or binding.ref != .local) {
                    try self.unsupported(iterable.span, "using this stream value");
                    return .poison;
                }
                try self.redundantParens(iterable, .none);
                if (self.ctx.func) |function| {
                    if (binding.stream_may_fail or binding.ref.local < self.facts.funcs[function].params.len) {
                        try self.requireEffect(.@"error", iterable.span, "`?` requires the `error` effect");
                    }
                }
                const stream = (try self.boundStream(binding)).?;
                try self.facts.bound_stream_loops.put(self.arena, stmt.?, stream);
                return self.facts.table.desc(stream.cursor).stream;
            }
        };
        if (self.namedStreamProducer(iterable)) |index| {
            const stream = (try self.checkNamedStream(index, iterable, if (collected == null) .loop else .value_pipeline)) orelse return .poison;
            if (stmt) |statement| try self.facts.for_streams.put(self.arena, statement, stream);
            if (collected) |id| try self.facts.collected_streams.put(self.arena, id, stream);
            return self.facts.table.desc(stream.cursor).stream;
        }
        if (expression.kind == .call) {
            const call = expression.kind.call;
            if (std.mem.eql(u8, call.callee, "range") and !self.moduleFuncs().contains(call.callee) and
                !self.module_types[self.module].contains(call.callee) and self.lookup(call.callee) == null)
            {
                try self.redundantParens(iterable, .none);
                if (stmt) |statement| try self.checkForRange(statement, expression, call) else {
                    try self.unsupported(iterable.span, "the `|>` operator");
                    return .poison;
                }
                return .int;
            }
        }
        const ty = try self.checkExpr(iterable);
        if (self.ctx.kind == .pure and expression.kind == .method and std.mem.eql(u8, expression.kind.method.name, "lines")) {
            const desc = self.facts.table.desc(ty);
            if (desc == .result and self.facts.table.desc(desc.result) == .stream) {
                try self.requireResultPropagation(iterable.span, "`?` requires the `error` effect", null);
                return self.facts.table.desc(desc.result).stream;
            }
        }
        if (self.isList(ty)) return self.itemOf(ty);
        if (stmt != null and !stmt.?.kind.@"for".pipeline) {
            const scalar = switch (self.facts.table.desc(ty)) {
                .result => |item| item,
                .typed_result => |result| result.item,
                else => ty,
            };
            if (scalar == .bytes or scalar == .str) {
                if (scalar != ty) try self.requirePropagation(iterable.span);
                return if (scalar == .bytes) .int else .str;
            }
        }
        if (stmt) |loop| {
            if (!loop.kind.@"for".pipeline and self.facts.table.desc(ty) == .variable) {
                if (try self.inferProjection(ty, iterable.span, .loop_item)) |item| return item;
            }
        }
        if (collected != null and self.facts.table.desc(ty) == .result) {
            const inner = self.facts.table.desc(ty).result;
            if (self.facts.table.desc(inner) == .result) {
                const message = "structured pipelines require Stream or List input";
                try self.err("check.stream-input", message, iterable.span, message);
                return .poison;
            }
        }
        if (self.facts.table.isOpen(ty)) {
            try self.unsupported(iterable.span, "iteration over an inferred type");
        } else if (ty != .poison) try self.unsupported(iterable.span, "iterating this value");
        return .poison;
    }

    fn checkForRange(self: *Checker, stmt: *const ast.Stmt, expression: *const ast.Expr, call: anytype) error{OutOfMemory}!void {
        const count = call.args.len + call.named.len;
        if (count < 1 or count > 2) {
            const message = "range expects one or two integer bounds";
            try self.err("check.arity", message, expression.span, message);
        }
        for (call.args) |arg| {
            if (arg.kind == .spread) {
                const message = "`@` splice is not valid here";
                try self.err("check.call-splice", message, arg.span, message);
                try self.mismatch(arg.span, .int, try self.checkExpr(arg.kind.spread));
            } else try self.checkArgAs(arg, .int);
        }
        for (call.named) |arg| {
            const message = "range bounds must be positional arguments";
            try self.err("check.named-arg", message, arg.span, message);
            try self.mismatch(arg.span, .int, try self.checkExpr(arg.value));
        }
        if (call.named.len == 0 and count >= 1 and count <= 2) {
            try self.facts.for_ranges.put(self.arena, stmt, .{
                .start = if (count == 2) call.args[0] else null,
                .end = call.args[count - 1],
            });
        }
    }

    fn rejectResultBranch(self: *Checker, span: Span, join: Span, result: Type, item: Type, failure: Type) error{OutOfMemory}!void {
        const actual = try self.typeName(failure);
        if (self.ctx.inferred_pure) {
            const resolved = self.solver.resolve(item);
            const item_desc = self.facts.table.desc(resolved);
            if (item_desc == .variable) {
                const label = try self.diags.fmt("expected Error, found {s}", .{actual});
                const origin = self.solver.variables.items[item_desc.variable].origin;
                const secondary = try self.arena.dupe(diag.Secondary, &.{.{ .span = origin, .label = "type inference started here" }});
                return self.diags.add(.{ .code = "check.type-mismatch", .message = "inferred types disagree", .span = join, .label = label, .secondary = secondary });
            }
        }
        const item_name = if (self.ctx.inferred_pure) "<unknown>" else try self.typeName(item);
        const label = try self.diags.fmt("expected {s}, found Result[{s}, {s}]", .{ try self.typeName(result), item_name, actual });
        try self.err("check.type-mismatch", "type mismatch", if (self.ctx.inferred_pure) join else span, label);
    }

    const EnumConstructor = struct { ty: Type, variant: u32, fields: []const Type };

    fn enumConstructor(self: *Checker, name: []const u8, span: Span) error{OutOfMemory}!?EnumConstructor {
        if (self.lookup(name) != null or self.moduleFuncs().contains(name)) return null;
        var declarations = self.module_types[self.module].iterator();
        while (declarations.next()) |entry| {
            const declaration = self.type_decls.items[entry.value_ptr.*].stmt.kind.type_decl.value;
            const variants = declaration.variants orelse continue;
            for (variants, 0..) |variant, index| {
                if (!std.mem.eql(u8, variant, name)) continue;
                const ty = try self.resolveDecl(entry.value_ptr.*, span);
                if (ty == .poison) return null;
                const enumeration = self.facts.table.desc(ty).enumeration;
                const payloads = enumeration.payloads orelse return null;
                if (payloads[index].len == 0) return null;
                return .{ .ty = ty, .variant = @intCast(index), .fields = payloads[index] };
            }
        }
        return null;
    }

    fn callType(self: *Checker, e: *const ast.Expr, call: anytype, result_expected: ?Type) error{OutOfMemory}!Type {
        if (try self.enumConstructor(call.callee, e.span)) |constructor| {
            if (call.named.len != 0) return self.unsupportedTypeExpr(e, "named enum payload arguments");
            if (call.args.len != constructor.fields.len) {
                for (call.args) |arg| _ = try self.checkExpr(arg);
                const message = try self.diags.fmt("tag constructor `{s}` expects {d} argument(s), got {d}", .{ call.callee, constructor.fields.len, call.args.len });
                try self.err("check.arity", message, e.span, message);
                return .poison;
            }
            for (call.args, constructor.fields) |arg, field| try self.checkArgAs(arg, field);
            try self.facts.enum_constructors.put(self.arena, e.id, constructor.variant);
            return constructor.ty;
        }
        if (self.deferred_copied_oks.get(e.id)) |pending| {
            const item = try self.checkExpr(call.args[0]);
            if (item == .poison) return .poison;
            self.deferred_copied_oks.getPtr(e.id).?.item = item;
            try self.facts.generic_constructors.put(self.arena, e.id, .result_ok);
            return pending.result;
        }
        const wanted = result_expected orelse self.ctx.ret;
        const wanted_desc = self.facts.table.desc(wanted);
        if (std.mem.eql(u8, call.callee, "Err") and call.args.len == 1 and call.named.len == 1 and std.mem.eql(u8, call.named[0].name, "cause")) {
            if (wanted_desc != .result and wanted_desc != .typed_result) return self.unsupportedTypeExpr(e, "`Err` with cause without a result type");
            const failure = try self.checkExpr(call.args[0]);
            const failure_desc = self.facts.table.desc(failure);
            if (failure_desc != .failure and failure_desc != .error_family) return self.unsupportedTypeExpr(e, "this error payload");
            if (wanted_desc == .typed_result and !self.facts.table.assignable(failure, wanted_desc.typed_result.failure)) try self.mismatch(call.args[0].span, wanted_desc.typed_result.failure, failure);
            const cause = try self.checkExpr(call.named[0].value);
            const cause_desc = self.facts.table.desc(cause);
            if (cause_desc != .failure and cause_desc != .error_family) return self.unsupportedTypeExpr(e, "this error cause");
            self.facts.builtins[e.id] = .result_error;
            return wanted;
        }
        if (wanted_desc == .typed_result and
            (result_expected != null or !std.mem.eql(u8, call.callee, "Ok")) and
            (wanted_desc.typed_result.failure == .str or self.facts.table.desc(wanted_desc.typed_result.failure) == .error_family) and
            call.named.len == 0 and call.args.len == 1 and resultConstructor(e))
        {
            const failure = std.mem.eql(u8, call.callee, "Err");
            const item = wanted_desc.typed_result.item;
            const expected = if (failure) wanted_desc.typed_result.failure else item;
            const argument = try self.checkArgType(call.args[0], expected, .result_constructor);
            if (argument == .poison) return .poison;
            if (!self.facts.table.isOpen(argument) and !self.facts.table.assignable(argument, expected) and
                !self.facts.table.view().recordUintConvertible(argument, expected))
            {
                const label = try self.diags.fmt("expected {s}, found Result[{s}, {s}]", .{
                    try self.typeName(wanted),
                    try self.typeName(if (failure) item else argument),
                    try self.typeName(if (failure) argument else wanted_desc.typed_result.failure),
                });
                try self.err("check.type-mismatch", "type mismatch", e.span, label);
                return .poison;
            }
            const constructor: Builtin = if (failure) .result_error else .result_ok;
            if (self.facts.table.isOpen(wanted)) {
                try self.facts.generic_constructors.put(self.arena, e.id, constructor);
            } else {
                self.facts.builtins[e.id] = constructor;
            }
            return wanted;
        }
        if (std.mem.eql(u8, call.callee, "Err") and call.named.len == 0 and call.args.len == 1) {
            if ((self.ctx.inferred_proc or self.ctx.inferred_pure) and self.ctx.callback_tail == e.id) {
                const payload = try self.checkExpr(call.args[0]);
                if (payload == .poison) return .poison;
                const existing_failure = self.facts.table.desc(payload) == .failure;
                if (self.ctx.inferred_pure and !existing_failure and payload != .str) {
                    try self.mismatch(call.args[0].span, try self.facts.table.errorValue(self.arena), payload);
                    return .poison;
                }
                if (!existing_failure and !payload.isDisplayable()) return self.unsupportedTypeExpr(e, "this authored proc error payload");
                const success = try self.solver.fresh(e.span);
                if (!self.ctx.inferred_pure and self.ctx.authored_error == null) {
                    self.ctx.authored_error = .{ .success = success, .payload = payload, .span = e.span };
                }
                if (!self.ctx.inferred_pure) try self.noteInferredFailure(.ordinary, e.span);
                if (self.ctx.inferred_pure) {
                    try self.facts.generic_constructors.put(self.arena, e.id, .result_error);
                    return if (payload == .str)
                        self.facts.table.typedResult(self.arena, success, .str)
                    else
                        self.facts.table.result(self.arena, success);
                }
                try self.facts.generic_constructors.put(self.arena, e.id, if (existing_failure) .result_error else .authored_proc_error);
                return self.facts.table.result(self.arena, success);
            }
            if (wanted_desc == .result) {
                const argument_expr = unparen(call.args[0]);
                const branch = if (self.ctx.result_branch) |site| if (site.expression == e.id) site.span else null else null;
                if (branch != null or argument_expr.kind == .method or argument_expr.kind == .field or
                    argument_expr.kind == .string or argument_expr.kind == .int or argument_expr.kind == .name)
                {
                    const failure = try self.checkExpr(call.args[0]);
                    if (failure == .poison) return .poison;
                    const failure_desc = self.facts.table.desc(failure);
                    if (branch == null and self.ctx.inferred_pure and failure == .str) {
                        const typed = try self.facts.table.typedResult(self.arena, wanted_desc.result, .str);
                        if (self.facts.table.isOpen(typed)) {
                            try self.facts.generic_constructors.put(self.arena, e.id, .result_error);
                        } else {
                            self.facts.builtins[e.id] = .result_error;
                        }
                        return typed;
                    }
                    if (failure_desc == .error_family or failure_desc == .failure) {
                        if (self.facts.table.isOpen(wanted)) {
                            try self.facts.generic_constructors.put(self.arena, e.id, .result_error);
                        } else {
                            self.facts.builtins[e.id] = .result_error;
                        }
                        return wanted;
                    }
                    if (branch) |join| {
                        try self.rejectResultBranch(e.span, join, wanted, wanted_desc.result, failure);
                        return .poison;
                    }
                    if (argument_expr.kind == .string or argument_expr.kind == .int) {
                        const label = try self.diags.fmt("expected {s}, found Result[{s}, {s}]", .{
                            try self.typeName(wanted), try self.typeName(wanted_desc.result), try self.typeName(failure),
                        });
                        try self.err("check.type-mismatch", "type mismatch", e.span, label);
                        return .poison;
                    }
                    return self.unsupportedTypeExpr(e, "`Err` with this failure payload");
                }
            }
        }
        if (std.mem.eql(u8, call.callee, "Err") and call.named.len == 0 and call.args.len == 1 and wanted_desc == .typed_result) {
            const result = wanted_desc.typed_result;
            const actual = try self.checkExpr(call.args[0]);
            if (actual != .poison and actual != result.failure) {
                const actual_desc = self.facts.table.desc(actual);
                if (actual_desc == .error_family) {
                    const label = try self.diags.fmt("expected {s}, found Result[{s}, {s}]", .{ try self.typeName(wanted), try self.typeName(result.item), try self.typeName(actual) });
                    try self.err("check.type-mismatch", "type mismatch", e.span, label);
                } else try self.mismatch(call.args[0].span, result.failure, actual);
            }
            self.facts.builtins[e.id] = .result_error;
            return wanted;
        }
        if (std.mem.eql(u8, call.callee, "Ok") and call.named.len == 0 and call.args.len <= 1 and result_expected != null and wanted_desc == .typed_result) {
            const item = wanted_desc.typed_result.item;
            if (call.args.len == 1) try self.checkArgAs(call.args[0], item) else try self.mismatch(e.span, item, .unit);
            self.facts.builtins[e.id] = .result_ok;
            return wanted;
        }
        if (std.mem.eql(u8, call.callee, "Ok") and call.named.len == 0 and call.args.len <= 1 and result_expected != null and wanted_desc == .result) {
            const item = wanted_desc.result;
            if (call.args.len == 1) try self.checkArgAs(call.args[0], item) else try self.mismatch(e.span, item, .unit);
            self.facts.builtins[e.id] = .result_ok;
            return wanted;
        }
        if (std.mem.eql(u8, call.callee, "Ok") and call.named.len == 0 and call.args.len <= 1) {
            const item: Type = if (call.args.len == 0) .unit else try self.checkExpr(call.args[0]);
            const result = try self.facts.table.result(self.arena, item);
            if (self.facts.table.isOpen(result)) {
                try self.facts.generic_constructors.put(self.arena, e.id, .result_ok);
            } else {
                self.facts.builtins[e.id] = .result_ok;
            }
            return result;
        }
        if (std.mem.eql(u8, call.callee, "Path") and call.args.len == 1 and call.named.len == 0) {
            try self.checkArgAs(call.args[0], .str);
            self.facts.builtins[e.id] = .path_construct;
            return .path;
        }
        if (self.bindingInScope(call.callee)) |binding| {
            if (binding.ref == .callable and self.facts.funcs[binding.ref.callable].rejected_default_cycle) {
                for (call.args) |argument| _ = try self.checkExpr(argument);
                for (call.named) |argument| _ = try self.checkExpr(argument.value);
                const message = try self.diags.fmt("unresolved pure function call `{s}`", .{call.callee});
                try self.err("check.unresolved-call", message, e.span, "unresolved pure function call");
                return .poison;
            }
            const binding_type = self.narrowed(binding);
            const descriptor = self.facts.table.desc(binding_type);
            if (descriptor == .callable) {
                const signature = descriptor.callable;
                const params = try self.arena.alloc(ast.Param, signature.params.len);
                const types_wanted = try self.arena.alloc(Type, signature.params.len);
                for (signature.params, params, types_wanted) |param, *syntax, *expected_type| {
                    syntax.* = .{ .name = param.name, .span = e.span, .ty = null };
                    expected_type.* = param.ty;
                }
                _ = try self.bindNamedArguments(e, params, types_wanted, .runtime, call.args, call.named);
                if (!signature.pure) {
                    if (self.ctx.kind == .pure) try self.err("check.pure-effect", "effectful proc is not allowed in pure functions", e.span, "effectful proc is not allowed in pure functions");
                    if (signature.effects == null and self.ctx.kind == .proc and self.facts.funcs[self.ctx.func.?].declared != null) {
                        const message = try self.diags.fmt("callable `{s}` has an unknown or unrestricted effect contract; use a named callable with checked effects or establish an explicit checked contract at its declaration", .{call.callee});
                        try self.err("check.effect-violation", message, e.span, message);
                    } else for (std.meta.tags(ast.Effect)) |effect| {
                        if (signature.effects == null or (signature.effects.? & (@as(u8, 1) << @intFromEnum(effect))) != 0) {
                            const message = try self.diags.fmt("effect `{s}` required by `{s}` is not in caller's declared effects", .{ @tagName(effect), call.callee });
                            const note = if (self.ctx.func) |owner| try self.diags.fmt("call chain: {s} -> {s}", .{ self.facts.funcs[owner].decl.name, call.callee }) else null;
                            try self.recordEffect(.{ .effect = effect, .span = e.span, .message = message, .note = note });
                        }
                    }
                    self.invalidateMutableFacts(.globals);
                }
                try self.capture(binding.ref);
                try self.facts.closed_calls.put(self.arena, e.id, binding.ref);
                return signature.ret;
            }
            if (descriptor == .module_callable) {
                const target = descriptor.module_callable;
                return self.dynamicCall(e, binding, target.contract, target.index, call.args, call.named);
            }
        }
        const index = self.callableTarget(call.callee) orelse {
            if (self.module_types[self.module].get(call.callee)) |decl| return self.constructorType(e, decl, call.args, call.named);
            if (self.bindingInScope(call.callee)) |binding| {
                if (try self.checkCallbackCall(e, call, binding)) |result| return result;
            }
            for (call.args) |arg| _ = try self.checkExpr(arg);
            if (std.mem.eql(u8, call.callee, "abort")) {
                const args_text = if (call.args.len == 0) "" else self.source.slice(call.args[0].span.join(call.args[call.args.len - 1].span));
                try self.diags.add(.{
                    .code = "check.removed-abort",
                    .message = "`abort` was removed",
                    .span = e.span,
                    .label = "`abort` is no longer a function",
                    .note = "`abort` was removed; a deliberate exit is the statement `exit STATUS`",
                    .help = try self.diags.fmt("use the `exit` statement -> exit {s}", .{args_text}),
                });
                return .poison;
            }
            if (self.lookup(call.callee) != null) {
                try self.unsupported(e.span, "calling a local value");
                return .poison;
            }
            if (std.ascii.isUpper(call.callee[0]) or isXshName(call.callee)) {
                const what = try self.diags.fmt("`{s}`", .{call.callee});
                try self.unsupported(e.span, what);
                return .poison;
            }
            if (self.forward_missing) |missing| {
                missing.* = true;
                return .poison;
            }
            const message = try self.diags.fmt("unresolved pure function call `{s}`", .{call.callee});
            try self.err("check.unresolved-call", message, e.span, "unresolved pure function call");
            return .poison;
        };
        const actual = try self.checkCall(e, index, call.args, call.named, null, result_expected);
        if (result_expected != null and actual == .unit and wanted_desc == .result and wanted_desc.result == .unit) {
            if (try self.liftImplicitUnitResult(e)) |result| return result;
        }
        return actual;
    }

    fn liftImplicitUnitResult(self: *Checker, e: *const ast.Expr) error{OutOfMemory}!?Type {
        const call = unparen(e);
        if (call.kind != .call) return null;
        const index = self.callableTarget(call.kind.call.callee) orelse return null;
        const decl = self.facts.funcs[index].decl;
        if (decl.kind != .proc or decl.ret != null) return null;
        const result = try self.facts.table.result(self.arena, .unit);
        try self.facts.implicit_unit_results.put(self.arena, call.id, {});
        self.facts.types[call.id] = result;
        self.facts.types[e.id] = result;
        return result;
    }

    fn checkCallbackCall(self: *Checker, e: *const ast.Expr, call: anytype, binding: Binding) error{OutOfMemory}!?Type {
        const function = self.ctx.func orelse return null;
        const owner = &self.facts.funcs[function];
        if (owner.signature != .active or self.ctx.in_recovery or self.ctx.in_defer or self.ctx.in_default or
            call.args.len + call.named.len > 1 or (call.args.len == 1 and call.args[0].kind == .spread) or
            binding.ref != .local or binding.ref.local >= owner.params.len or self.facts.table.desc(binding.ty) != .variable)
            return null;
        if (owner.decl.kind != .pure and owner.decl.kind != .proc) return null;
        const use: CallbackUse = if (self.ctx.callback_try == e.id)
            .propagation
        else if (self.ctx.callback_tail == e.id)
            .{ .proc_tail = try self.solver.fresh(e.span) }
        else if (self.ctx.statement_expr != e.id)
            .value
        else if (owner.decl.kind == .pure)
            .pure_statement
        else if (self.ctx.inferred_proc or self.facts.table.desc(self.ctx.ret) == .result)
            .proc_statement
        else
            return null;
        const argument = if (call.args.len == 1)
            try self.checkExpr(call.args[0])
        else if (call.named.len == 1)
            try self.checkExpr(call.named[0].value)
        else
            null;
        if (owner.decl.kind == .proc) self.invalidateMutableFacts(.globals);
        const result = try self.inferProjection(binding.ty, e.span, .{ .callback = .{
            .expression = e,
            .argument = argument,
            .use = use,
            .function = function,
        } });
        if (result == null) return null;
        try self.facts.callback_calls.put(self.arena, e.id, {});
        if (call.named.len == 1) try self.facts.call_plans.put(self.arena, e.id, &.{.{ .named = 0 }});
        if (use == .proc_tail) {
            const completion = try self.facts.table.result(self.arena, use.proc_tail);
            return completion;
        }
        return result;
    }

    /// `Schema(args, named...)`: positional arguments fill fields in
    /// declaration order, named ones fill fields by name, and defaults fill
    /// the rest (SPEC 4.7).
    fn constructorTypeAnchored(self: *Checker, ty: Type) error{OutOfMemory}!bool {
        if (self.ctx.in_default) return false;
        const function = self.ctx.func orelse return false;
        const info = self.facts.funcs[function];
        if (info.signature != .active) return false;
        var variables: std.ArrayList(Type) = .empty;
        try self.solver.collect(ty, &variables);
        if (variables.items.len == 0) return false;
        for (variables.items) |variable| {
            const anchored = for (info.params) |param| {
                if (self.solver.occurs(variable, param)) break true;
            } else false;
            if (!anchored) return false;
        }
        return true;
    }

    fn constructorType(self: *Checker, e: *const ast.Expr, index: u32, args: []const *ast.Expr, named: []const ast.NamedArg) error{OutOfMemory}!Type {
        const declaration = self.type_decls.items[index].stmt.kind.type_decl;
        const diagnostic_start = self.diags.items.items.len;
        const variables = try self.arena.alloc(Type, declaration.parameters.len);
        for (variables) |*variable| variable.* = try self.solver.fresh(e.span);
        var explicitly_grounded = false;
        var missing_context = false;
        if (self.constructor_annotation) |annotation| {
            if (annotation.expr == e.id and annotation.decl == index) {
                if (annotation.args) |arguments| {
                    if (arguments.len == variables.len) {
                        explicitly_grounded = true;
                        for (variables, arguments) |variable, arg| try self.unifyTypes(variable, arg, e.span);
                    }
                } else missing_context = true;
            }
        }
        for (args) |arg| if (arg.kind == .spread) {
            _ = try self.checkExpr(arg.kind.spread);
            try self.unsupported(arg.span, "argument spreads");
            return .poison;
        };
        const ty = if (variables.len == 0) try self.resolveDecl(index, e.span) else try self.specializeDecl(index, variables, e.span);
        const schema = (if (variables.len == 0) self.type_decls.items[index].schema else self.specialized_schema) orelse {
            for (args) |arg| _ = try self.checkExpr(arg);
            for (named) |arg| _ = try self.checkExpr(arg.value);
            try self.unsupported(e.span, "calling a type alias");
            return .poison;
        };
        if (ty == .poison) return .poison;
        for (args) |arg| if (arg.kind == .named_spread) {
            if (variables.len != 0) {
                _ = try self.checkExpr(arg.kind.named_spread);
                try self.unsupported(arg.span, "a named spread in an inferred generic record constructor");
                return .poison;
            }
            return self.constructorWithNamedSpreads(e, ty, schema, args, named);
        };
        if (args.len > schema.len) {
            for (args) |arg| _ = try self.checkExpr(arg);
            try self.unsupported(e.span, "more positional arguments than fields");
            return .poison;
        }
        // Positional fields must not be able to hold one another's values.
        const view = self.facts.table.view();
        outer: for (schema[0..args.len], 0..) |a, i| {
            for (schema[i + 1 .. args.len]) |b| {
                const variable_overlap = variables.len != 0 and (view.desc(view.present(a.ty)) == .variable or view.desc(view.present(b.ty)) == .variable);
                if (!variable_overlap and !shareable(view, a.ty, b.ty)) continue;
                try self.diags.add(.{
                    .code = "check.record-constructor",
                    .message = try self.diags.fmt("fields `{s}` and `{s}` can hold the same value, so they must be passed by name", .{ a.name, b.name }),
                    .span = e.span,
                    .label = "positional arguments could be swapped unnoticed",
                    .note = try self.diags.fmt("write `{s}: ...` and `{s}: ...`; positional constructor fields must have types no single value fits both of", .{ a.name, b.name }),
                });
                break :outer;
            }
        }
        const filled = try self.arena.alloc(?ArgSource, schema.len);
        @memset(filled, null);
        for (args, 0..) |arg, i| {
            filled[i] = .{ .positional = @intCast(i) };
            if (variables.len == 0) try self.checkUintArgAs(arg, schema[i].ty) else try self.checkInferredConstructorArg(arg, schema[i].ty, arg.span, self.sharedNullableConstructorField(schema, i));
        }
        for (named, 0..) |arg, k| {
            const field = for (schema, 0..) |f, fi| {
                if (std.mem.eql(u8, f.name, arg.name)) break fi;
            } else {
                _ = try self.checkExpr(arg.value);
                try self.err("check.record-constructor", "unknown constructor field", arg.span, "unknown constructor field");
                continue;
            };
            if (filled[field] != null) {
                _ = try self.checkExpr(arg.value);
                try self.err("check.record-constructor", "duplicate constructor field", arg.span, "duplicate constructor field");
                continue;
            }
            filled[field] = .{ .named = @intCast(k) };
            const diagnostics_start = self.diags.items.items.len;
            if (variables.len == 0) try self.checkUintArgAs(arg.value, schema[field].ty) else try self.checkInferredConstructorArg(arg.value, schema[field].ty, arg.span, self.sharedNullableConstructorField(schema, field));
            self.spanNamedArgumentMismatch(diagnostics_start, arg);
        }
        for (schema, filled) |f, *slot| {
            if (slot.* != null) continue;
            if (f.default) |default| {
                const source = self.fieldDefault(f.ty, default);
                if (source == .empty_collection and self.facts.table.isOpen(try self.solver.substitute(source.empty_collection, &.{}, &.{})) and self.facts.table.view().isOptional(f.ty)) {
                    try self.unsupported(default.span, "an inferred optional collection constructor default");
                    return .poison;
                }
                slot.* = source;
                continue;
            }
            const message = try self.diags.fmt("missing required constructor field `{s}`", .{f.name});
            try self.err("check.record-constructor", message, e.span, message);
        }
        for (variables, declaration.parameters) |variable, parameter| {
            const resolved = try self.solver.substitute(variable, &.{}, &.{});
            if (self.facts.table.isOpen(resolved) and try self.constructorTypeAnchored(resolved)) continue;
            if (self.facts.table.isOpen(resolved) or resolved == .poison or (resolved == .null and !explicitly_grounded)) {
                if (self.diags.items.items.len != diagnostic_start) return .poison;
                if (missing_context or self.expression_depth > 1 or (!self.ctx.in_default and self.ctx.func != null and self.facts.table.view().isRecord(self.ctx.ret))) {
                    try self.unsupported(e.span, "a generic constructor requiring enclosing type context");
                    return .poison;
                }
                const message = try self.diags.fmt("constructor `{s}` cannot infer parameter `{s}`; supply a concrete schema annotation or a non-null, non-empty field value", .{ declaration.name, parameter });
                try self.err("check.constructor-inference", message, e.span, message);
                return .poison;
            }
        }
        if (variables.len != 0) {
            for (schema, filled) |field, maybe| {
                const source = maybe orelse continue;
                const arg = switch (source) {
                    .positional => |at| args[at],
                    .named => |at| named[at].value,
                    else => continue,
                };
                const expected = try self.solver.substitute(field.ty, &.{}, &.{});
                if (arg.kind == .null and expected != .null and !self.facts.table.view().isOptional(expected)) {
                    try self.unsupported(arg.span, "null in an inferred generic constructor field");
                    return .poison;
                }
                self.facts.types[arg.id] = try self.solver.substitute(self.facts.types[arg.id], &.{}, &.{});
            }
        }
        const concrete = try self.solver.substitute(ty, &.{}, &.{});
        const record = self.facts.table.view().desc(concrete).record;
        const plan = try self.arena.alloc(ArgSource, record.len);
        for (record, plan) |sorted, *source| {
            for (schema, filled) |f, maybe| {
                if (std.mem.eql(u8, f.name, sorted.name)) {
                    source.* = maybe orelse .{ .default = undefined };
                    if (source.* == .empty_collection) source.* = .{ .empty_collection = try self.solver.substitute(source.empty_collection, &.{}, &.{}) };
                }
            }
        }
        if (self.facts.table.isOpen(concrete)) {
            try self.facts.generic_constructors.put(self.arena, e.id, .construct);
        } else self.facts.builtins[e.id] = .construct;
        try self.facts.constructs.put(self.arena, e.id, plan);
        return concrete;
    }

    fn sharedNullableConstructorField(self: *Checker, schema: []const SchemaField, index: usize) bool {
        const view = self.facts.table.view();
        if (!view.isOptional(schema[index].ty)) return false;
        const item = self.solver.resolve(view.present(schema[index].ty));
        if (view.desc(item) != .variable) return false;
        for (schema, 0..) |field, i| {
            if (i != index and self.solver.occurs(item, field.ty)) return true;
        }
        return false;
    }

    fn checkInferredConstructorArg(self: *Checker, arg: *const ast.Expr, want: Type, span: Span, shared_nullable: bool) error{OutOfMemory}!void {
        const resolved_want = try self.solver.substitute(want, &.{}, &.{});
        if (!self.facts.table.isOpen(resolved_want)) return self.checkUintArgAs(arg, resolved_want);
        const optional = self.facts.table.view().isOptional(want);
        const target = if (optional and arg.kind != .null) self.facts.table.view().present(want) else want;
        if (self.facts.table.desc(target) == .map) {
            if (arg.kind == .record and arg.kind.record.len == 0) {
                self.facts.types[arg.id] = target;
                return;
            }
            if (arg.kind == .map) {
                try self.unsupported(arg.span, "inferring a generic constructor from map entries");
                return;
            }
        }
        if (arg.kind == .list or arg.kind == .map or unparen(arg).kind == .collect) self.list_expected = target;
        const actual = try self.checkExpr(arg);
        if (optional and self.facts.table.isOpen(actual) and self.ctx.func != null) {
            if (shared_nullable) {
                try self.unsupported(arg.span, "an inferred nullable constructor argument shared with another field");
                return;
            }
            if (self.facts.funcs[self.ctx.func.?].decl.ret != null and self.facts.table.view().isRecord(self.ctx.ret)) {
                try self.unsupported(arg.span, "an inferred nullable constructor argument constrained by a return type");
                return;
            }
        }
        if (actual == .null or actual == .any or actual == .poison) return;
        try self.unifyTypes(if (optional and self.facts.table.view().isOptional(actual)) want else target, actual, span);
    }

    fn constructorWithNamedSpreads(self: *Checker, e: *const ast.Expr, ty: Type, schema: []const SchemaField, args: []const *ast.Expr, named: []const ast.NamedArg) error{OutOfMemory}!Type {
        const filled = try self.arena.alloc(?ArgSource, schema.len);
        @memset(filled, null);
        for (args, 0..) |arg, argument| {
            if (arg.kind != .named_spread) {
                try self.unsupported(arg.span, "a positional argument with a named spread");
                return .poison;
            }
            const source_type = try self.checkExpr(arg.kind.named_spread);
            if (!self.facts.table.view().isRecord(source_type)) {
                try self.err("check.named-spread", "named argument spread requires a checked finite Record", arg.span, "named argument spread requires a checked finite Record");
                return .poison;
            }
            const source_fields = self.facts.table.view().desc(source_type).record;
            for (source_fields, 0..) |field, source_index| {
                const target = for (schema, 0..) |candidate, i| {
                    if (std.mem.eql(u8, candidate.name, field.name)) break i;
                } else {
                    try self.err("check.record-constructor", "unknown constructor field", arg.span, "unknown constructor field");
                    continue;
                };
                if (filled[target] != null or !self.facts.table.assignable(field.ty, schema[target].ty)) {
                    try self.unsupported(arg.span, "a duplicate or incompatible named spread field");
                    return .poison;
                }
                filled[target] = .{ .spread_field = .{ .argument = @intCast(argument), .field = @intCast(source_index), .ty = field.ty } };
            }
        }
        for (named, 0..) |arg, position| {
            const target = for (schema, 0..) |candidate, i| {
                if (std.mem.eql(u8, candidate.name, arg.name)) break i;
            } else {
                try self.unsupported(arg.span, "an unknown constructor field with a named spread");
                return .poison;
            };
            if (filled[target] != null) {
                const previous = filled[target].?;
                const collision = if (previous == .spread_field and args[previous.spread_field.argument].span.start > arg.span.start) args[previous.spread_field.argument].span else arg.span;
                const message = try self.diags.fmt("parameter `{s}` supplied more than once", .{arg.name});
                try self.err("check.named-arg", message, collision, message);
                try self.err("check.record-constructor", "duplicate constructor field", collision, "duplicate constructor field");
                return .poison;
            }
            try self.checkUintArgAs(arg.value, schema[target].ty);
            filled[target] = .{ .named = @intCast(position) };
        }
        for (schema, filled) |field, *slot| {
            if (slot.* != null) continue;
            const default = field.default orelse {
                const message = try self.diags.fmt("missing required constructor field `{s}`", .{field.name});
                try self.err("check.record-constructor", message, e.span, message);
                return .poison;
            };
            slot.* = self.fieldDefault(field.ty, default);
        }
        const record = self.facts.table.view().desc(ty).record;
        const plan = try self.arena.alloc(ArgSource, record.len);
        for (record, plan) |sorted, *source| {
            for (schema, filled) |field, maybe| if (std.mem.eql(u8, field.name, sorted.name)) { source.* = maybe.?; break; };
        }
        self.facts.builtins[e.id] = .construct;
        try self.facts.constructs.put(self.arena, e.id, plan);
        return ty;
    }

    fn checkArgAs(self: *Checker, arg: *const ast.Expr, want: Type) error{OutOfMemory}!void {
        _ = try self.checkArgType(arg, want, .expression);
    }

    fn checkArgAsAt(self: *Checker, arg: *const ast.Expr, want: Type, diagnostic_span: Span) error{OutOfMemory}!void {
        _ = try self.checkArgTypeAt(arg, want, .expression, diagnostic_span);
    }

    fn checkParameterArgAs(self: *Checker, arg: *const ast.Expr, want: Type) error{OutOfMemory}!void {
        if (self.facts.table.desc(want) == .stream and unparen(arg).kind != .take_stream) {
            if (self.namedStreamProducer(arg)) |index| {
                const stream = (try self.checkNamedStream(index, arg, .value_pipeline)) orelse return;
                try self.mismatch(arg.span, want, stream.cursor);
                self.facts.types[arg.id] = stream.cursor;
                try self.facts.pipeline_stream_arguments.put(self.arena, arg.id, stream);
                return;
            }
        }
        return self.checkConvertedArgument(arg, want, .parameter);
    }

    fn checkCallParameter(self: *Checker, arg: *const ast.Expr, want: Type, literals: ?*LiteralInference) error{OutOfMemory}!void {
        const scope = literals orelse return self.checkParameterArgAs(arg, want);
        if (!self.facts.table.isOpen(want)) return self.checkParameterArgAs(arg, want);
        const saved = self.literal_inference;
        self.literal_inference = scope;
        defer self.literal_inference = saved;
        const next = scope.next;
        const argument = scope.argument;
        scope.next = arg;
        scope.argument = arg;
        defer {
            scope.next = next;
            scope.argument = argument;
        }
        return self.checkParameterArgAs(arg, want);
    }

    fn recordNullableArgument(self: *Checker, arg: *const ast.Expr, want: Type, actual: Type, site: ArgumentSite) error{OutOfMemory}!bool {
        if (!self.facts.table.view().isOptional(want)) return false;
        if (site == .branch_value) {
            const scope = self.scoped_null_guard orelse return false;
            if (!scope.subject_on_left or self.solver.resolve(scope.source) != self.solver.resolve(actual)) return false;
            return self.recordNullableStore(.{ .destination = want, .value = actual, .span = arg.span, .kind = .nullable_branch });
        }
        return if (site == .parameter) self.recordNullableStore(.{ .destination = want, .value = actual, .span = arg.span, .kind = .nullable_parameter }) else false;
    }

    fn checkArgType(self: *Checker, arg: *const ast.Expr, want: Type, site: ArgumentSite) error{OutOfMemory}!Type {
        return self.checkArgTypeAt(arg, want, site, arg.span);
    }

    fn checkArgTypeAt(self: *Checker, arg: *const ast.Expr, want: Type, site: ArgumentSite, diagnostic_span: Span) error{OutOfMemory}!Type {
        if (self.splice_checked.get(arg.id)) |actual| {
            if (try self.recordNullableArgument(arg, want, actual, site)) return actual;
            const found = try self.pathLiteralAs(arg, actual, want);
            try self.mismatch(arg.span, want, found);
            return found;
        }
        const view = self.facts.table.view();
        if (arg.kind == .record and view.desc(want) == .map and (arg.kind.record.len == 0 or view.desc(want).map.key == .str)) {
            const map = view.desc(want).map;
            for (arg.kind.record) |field| {
                const actual = try self.checkArgType(field.value, map.value, .expression);
                if (actual == .unit or actual == .null) try self.unsupported(field.value.span, "this type");
            }
            self.facts.types[arg.id] = want;
            return want;
        }
        if (arg.kind == .record and view.isRecord(want)) {
            const fields = arg.kind.record;
            const expected = view.desc(want).record;
            var matching = fields.len == expected.len;
            for (fields, 0..) |field, i| {
                if (view.field(want, field.name) == null) matching = false;
                for (fields[0..i]) |earlier| if (std.mem.eql(u8, field.name, earlier.name)) {
                    matching = false;
                };
            }
            if (matching) {
                var actual_fields: std.ArrayList(types.Field) = .empty;
                var input_fields: std.ArrayList(types.Field) = .empty;
                for (fields) |field| {
                    const field_type = for (expected) |item| {
                        if (std.mem.eql(u8, field.name, item.name)) break item.ty;
                    } else unreachable;
                    const present = self.facts.table.view().present(field_type);
                    const numeric = present == .uint or (present == .int and self.facts.table.view().isOptional(field_type));
                    const actual = if (numeric) blk: {
                        const found = try self.checkExpr(field.value);
                        const converted = (present == .uint and found == .int) or (present == .int and found == .uint);
                        if (self.facts.table.isOpen(found)) {
                            if (self.facts.table.view().isOptional(field_type)) {
                                try self.unsupported(field.value.span, "an open argument to a nullable parameter");
                            } else if (field_type == .uint and try self.recordUnsignedStore(found, field.value.span)) {
                                break :blk .int;
                            } else try self.unifyTypes(field_type, found, field.value.span);
                        } else if (!converted) try self.mismatch(field.value.span, field_type, found);
                        break :blk found;
                    } else try self.checkArgType(field.value, field_type, .expression);
                    const converted = !self.facts.table.assignable(actual, field_type) and ((present == .uint and actual == .int) or (present == .int and actual == .uint));
                    const record_conversion = self.facts.table.view().recordUintConvertible(actual, field_type);
                    const accepted = self.facts.table.assignable(actual, field_type) or converted or record_conversion;
                    try actual_fields.append(self.arena, .{ .name = field.name, .ty = if (accepted) field_type else actual });
                    const input = if (converted or (record_conversion and actual != field_type)) actual else self.facts.uint_record_inputs.get(field.value.id) orelse if (accepted) field_type else actual;
                    try input_fields.append(self.arena, .{ .name = field.name, .ty = input });
                }
                const actual = (try self.facts.table.record(self.arena, actual_fields.items)).?;
                if (site != .inferred_record_store) try self.mismatch(arg.span, want, actual);
                const input = (try self.facts.table.record(self.arena, input_fields.items)).?;
                if (input != want and self.facts.table.view().recordUintConvertible(input, want)) try self.facts.uint_record_inputs.put(self.arena, arg.id, input);
                self.facts.types[arg.id] = want;
                return actual;
            }
        }
        if (arg.kind == .list or arg.kind == .map or unparen(arg).kind == .collect or unparen(arg).kind == .recovery or (arg.kind == .if_expr and view.desc(want) == .map)) self.list_expected = want;
        if (site == .parameter and arg.kind == .list and arg.kind.list.len == 0 and
            self.facts.table.desc(self.solver.resolve(want)) == .variable and
            self.ctx.func == null and self.statement_index < self.module_statements.len)
        {
            const statement = self.module_statements[self.statement_index];
            if (statement.kind == .let and statement.kind.let.exported) {
                self.list_expected = try self.facts.table.list(self.arena, try self.solver.fresh(arg.span));
            }
        }
        if (arg.kind == .variant or arg.kind == .variant_payload) self.variant_expected = want;
        if (want == .erased_record) self.erased_record_literal_depth += 1;
        defer if (want == .erased_record) { self.erased_record_literal_depth -= 1; };
        const child = unparen(arg);
        const context = contextualResultConstructor(arg) or arg.kind == .if_expr or (child.kind == .error_context and view.desc(want) == .map) or child.kind == .if_let_expr or
            child.kind == .result_match_values or child.kind == .scalar_match or child.kind == .@"try" or child.kind == .retry_delays or setExpression(child);
        const wanted = view.desc(want);
        const call_result = child.kind == .call and wanted == .result and wanted.result == .unit;
        const checked_handle = site == .parameter and (wanted == .module_handle or wanted == .stream);
        const closed_callable = view.desc(view.present(want)) == .callable;
        const actual = try self.checkExprExpected(arg, if (context or call_result or checked_handle or closed_callable or want == .pure_handle) want else null);
        if (site == .parameter and self.facts.table.isOpen(want)) {
            const current = self.facts.table.view();
            if (current.isOptional(want)) {
                if (actual == .null or actual == want) return actual;
                if ((!self.facts.table.isOpen(actual) or current.isOptional(actual)) and actual != .any) {
                    try self.unifyTypes(current.present(want), current.present(actual), arg.span);
                    return actual;
                }
            }
        }
        if (self.facts.table.isOpen(want) or self.facts.table.isOpen(actual)) {
            if (site == .parameter and self.facts.table.isOpen(want) and self.facts.table.isOpen(actual) and self.inferredMethodResult(arg)) {
                return self.unsupportedTypeExpr(arg, "an inferred method result passed to a generic function");
            }
            if (self.facts.table.view().isOptional(want) and self.facts.table.isOpen(actual)) {
                if (!try self.recordNullableArgument(arg, want, actual, site)) {
                    try self.unsupported(arg.span, if (site == .branch_value) "an inferred value in a nullable branch" else "an open argument to a nullable parameter");
                }
                return actual;
            }
            try self.unifyTypes(want, actual, arg.span);
            return actual;
        }
        const found = try self.pathLiteralAs(arg, actual, want);
        if (site != .result_constructor and site != .inferred_record_store and !self.facts.table.view().recordUintConvertible(found, want)) try self.mismatch(diagnostic_span, want, found);
        return found;
    }

    fn checkUintArgAs(self: *Checker, arg: *const ast.Expr, want: Type) error{OutOfMemory}!void {
        return self.checkConvertedArgument(arg, want, .expression);
    }

    fn checkConvertedArgument(self: *Checker, arg: *const ast.Expr, want: Type, site: ArgumentSite) error{OutOfMemory}!void {
        if (self.facts.table.view().present(want) != .uint) {
            _ = try self.checkArgType(arg, want, site);
            return;
        }
        const actual = self.splice_checked.get(arg.id) orelse try self.checkExpr(arg);
        if (self.facts.table.isOpen(actual)) {
            if (self.facts.table.view().isOptional(want)) {
                if (!try self.recordNullableArgument(arg, want, actual, site)) {
                    try self.unsupported(arg.span, "an open argument to a nullable parameter");
                }
                return;
            }
            return self.unifyTypes(want, actual, arg.span);
        }
        if (actual != .int) try self.mismatch(arg.span, want, actual);
    }

    fn pathLiteralAs(self: *Checker, expr: *const ast.Expr, actual: Type, expected: Type) error{OutOfMemory}!Type {
        const target = self.facts.table.view().present(expected);
        if (target == .rel_path) {
            const literal = unparen(expr);
            const bytes = switch (literal.kind) {
                .path => |path| if (actual == .path) path else return actual,
                .string => |string| if (actual == .str) string else return actual,
                else => return actual,
            };
            if (std.mem.indexOfScalar(u8, bytes, 0) != null) return actual;
            if (types.relativePathProblem(bytes)) |problem| {
                const detail = switch (problem) {
                    .empty => "is empty",
                    .absolute => "is absolute",
                    .escapes_start => "climbs above where it starts",
                };
                const message = try self.diags.fmt("this path {s}, so it is not a RelPath", .{detail});
                try self.err("check.validated-literal", message, literal.span, "a RelPath is not empty, does not start with `/`, and has no `..` that leaves where it starts");
                return .poison;
            }
            self.facts.types[literal.id] = .rel_path;
            self.facts.types[expr.id] = .rel_path;
            return .rel_path;
        }
        if (actual != .str or target != .path or expr.kind != .string) return actual;
        if (std.mem.indexOfScalar(u8, expr.kind.string, 0) != null) return actual;
        self.facts.types[expr.id] = .path;
        return .path;
    }

    fn copiedParameterPosition(self: *Checker, params: []const Type, value: Type) ?usize {
        const root = self.solver.resolve(value);
        if (self.facts.table.desc(root) != .variable) return null;
        for (params, 0..) |parameter, position| {
            if (self.solver.resolve(parameter) == root) return position;
        }
        return null;
    }

    fn copiedStorageCycles(self: *Checker, info: FuncInfo) error{OutOfMemory}!?CopiedCycle {
        const scheme = info.scheme orelse return null;
        if (info.callProjections().len < 2) return null;
        var writes: std.ArrayList(CopiedCycle.Write) = .empty;
        for (info.callProjections()) |requirement| {
            if (requirement.selection != .copied_storage or requirement.selection.copied_storage.when_present != null) continue;
            const source = self.copiedParameterPosition(scheme.params, requirement.types.receiver) orelse continue;
            for (requirement.selection.copied_storage.writes.items) |replacement| {
                const target: @FieldType(CopiedCycle.Write, "replacement") = if (self.copiedParameterPosition(scheme.params, replacement)) |position|
                    .{ .parameter = position }
                else
                    .{ .concrete = self.solver.resolve(replacement) };
                try writes.append(self.arena, .{ .source = source, .replacement = target });
            }
        }
        if (writes.items.len < 2) return null;
        const components = try self.arena.alloc(?usize, scheme.params.len);
        @memset(components, null);
        const forward = try self.arena.alloc(bool, components.len);
        const reverse = try self.arena.alloc(bool, components.len);
        var contains_cycle = false;
        for (components, 0..) |component, start| {
            if (component != null) continue;
            @memset(forward, false);
            @memset(reverse, false);
            forward[start] = true;
            reverse[start] = true;
            var changed = true;
            while (changed) {
                changed = false;
                for (writes.items) |write| {
                    if (write.replacement != .parameter) continue;
                    const target = write.replacement.parameter;
                    if (forward[write.source] and !forward[target]) {
                        forward[target] = true;
                        changed = true;
                    }
                    if (reverse[target] and !reverse[write.source]) {
                        reverse[write.source] = true;
                        changed = true;
                    }
                }
            }
            var member_count: usize = 0;
            for (forward, reverse) |out, in| {
                if (out and in) member_count += 1;
            }
            if (member_count < 2) continue;
            for (components, forward, reverse) |*member, out, in| {
                if (out and in) member.* = start;
            }
            contains_cycle = true;
        }
        if (!contains_cycle) return null;
        return .{ .components = components, .writes = writes.items };
    }

    fn mergeCopiedCycleBound(self: *Checker, into: *CopiedCycle.Bound, other: CopiedCycle.Bound, at: Span) error{OutOfMemory}!bool {
        if (into.payload != .null and other.payload != .null and into.payload != other.payload) {
            return self.rejectCopiedStorage(into.payload, other.payload, at);
        }
        if (into.payload == .null) into.payload = other.payload;
        into.nullable = into.nullable or other.nullable;
        into.open = into.open or other.open;
        if (into.nullable and into.payload == .any) return self.rejectCopiedStorage(.null, .any, at);
        return true;
    }

    fn copiedCycleBound(self: *const Checker, ty: Type) CopiedCycle.Bound {
        const view = self.facts.table.view();
        return .{ .payload = view.present(ty), .nullable = ty == .null or view.isOptional(ty), .open = self.facts.table.isOpen(ty) };
    }

    fn bindCopiedStorageCycles(self: *Checker, info: FuncInfo, cycle: CopiedCycle, args: []const *ast.Expr, at: Span) error{OutOfMemory}!bool {
        const bounds = try self.arena.alloc(CopiedCycle.Bound, cycle.components.len);
        @memset(bounds, .{});
        for (args, cycle.components) |arg, component| {
            const root = component orelse continue;
            const bound = self.copiedCycleBound(self.facts.types[arg.id]);
            if (bound.open) bounds[root].open = true else if (!try self.mergeCopiedCycleBound(&bounds[root], bound, at)) return false;
        }
        var changed = true;
        while (changed) {
            changed = false;
            for (cycle.writes) |write| {
                const root = cycle.components[write.source] orelse continue;
                const replacement = switch (write.replacement) {
                    .concrete => |ty| self.copiedCycleBound(ty),
                    .parameter => |position| if (cycle.components[position]) |component|
                        bounds[component]
                    else
                        self.copiedCycleBound(self.facts.types[args[position].id]),
                };
                const before = bounds[root];
                if (replacement.open) bounds[root].open = true else if (!try self.mergeCopiedCycleBound(&bounds[root], replacement, at)) return false;
                changed = changed or !std.meta.eql(before, bounds[root]);
            }
        }
        for (args, info.params, cycle.components) |arg, parameter, component| {
            const bound = bounds[component orelse continue];
            const wanted = if (bound.open) self.facts.types[arg.id] else if (bound.nullable)
                try self.facts.table.optional(self.arena, bound.payload)
            else
                bound.payload;
            try self.unifyTypes(parameter, wanted, arg.span);
        }
        return true;
    }

    fn isSharedCopiedParameter(self: *Checker, info: FuncInfo, position: usize) bool {
        const scheme = info.scheme orelse return false;
        const shared = self.solver.resolve(scheme.params[position]);
        if (self.facts.table.desc(shared) != .variable) return false;
        for (info.callProjections()) |requirement| {
            if (requirement.selection == .copied_storage and self.solver.resolve(requirement.types.receiver) == shared) return true;
        }
        return false;
    }

    fn primeCopiedArgumentOptionals(self: *Checker, info: FuncInfo, arguments: []const *ast.Expr) error{OutOfMemory}!void {
        for (arguments, info.params, 0..) |argument, parameter, position| {
            if (argument.kind != .null or !self.isSharedCopiedParameter(info, position) or
                self.facts.table.desc(self.solver.resolve(parameter)) != .variable) continue;
            for (arguments, info.params) |peer, peer_parameter| {
                if (peer_parameter != parameter or peer.kind == .null) continue;
                const payload = try self.solver.fresh(argument.span);
                const optional = try self.facts.table.optional(self.arena, payload);
                try self.unifyTypes(parameter, optional, argument.span);
                break;
            }
        }
    }

    fn deferCopiedEmptyArgument(self: *Checker, info: FuncInfo, arguments: []const *ast.Expr, position: usize) bool {
        const argument = arguments[position];
        if (argument.kind != .list or argument.kind.list.len != 0 or !self.isSharedCopiedParameter(info, position)) return false;
        const parameter = info.params[position];
        for (arguments, info.params) |peer, peer_parameter| {
            if (peer_parameter == parameter and peer.kind == .list and peer.kind.list.len != 0) return true;
        }
        return false;
    }

    fn copiedResultArgument(info: FuncInfo, args: []const *ast.Expr, named: []const ast.NamedArg, position: usize) ?*const ast.Expr {
        if (named.len == 0) return if (position < args.len) args[position] else null;
        if (args.len != 0) return null;
        for (named) |argument| {
            if (std.mem.eql(u8, argument.name, info.decl.params[position].name)) return argument.value;
        }
        return null;
    }

    fn reportFreshCopiedResultAnnotation(self: *Checker, expression: *const ast.Expr, failure: Type) error{OutOfMemory}!bool {
        const call_node = unparen(expression);
        if (call_node.kind != .call or resultConstructor(call_node) or !self.freshCopiedSuccess(call_node)) return false;
        const call = call_node.kind.call;
        const established = if (call.args.len != 0) call.args[0].span else call.named[0].value.span;
        const ordinary_error = try self.facts.table.errorValue(self.arena);
        try self.reportInferenceConflict(.{
            .origin = call_node.span,
            .established = established,
            .expected = failure,
            .found = ordinary_error,
        }, call_node.span);
        return true;
    }

    fn knownCopiedResult(self: *Checker, expression: *const ast.Expr) ?Type {
        const value = unparen(expression);
        if (value.kind != .name) return null;
        const binding = self.lookup(value.kind.name) orelse return null;
        const given = self.solver.resolve(binding.ty);
        return if (self.facts.table.desc(given) == .typed_result) given else null;
    }

    fn freshCopiedSuccess(self: *Checker, expression: *const ast.Expr) bool {
        const value = unparen(expression);
        if (value.kind != .call) return false;
        const call = value.kind.call;
        if (std.mem.eql(u8, call.callee, "Ok")) return call.args.len == 1 and call.named.len == 0;
        const callee = self.callableTarget(call.callee) orelse return false;
        const info = self.facts.funcs[callee];
        const scheme = info.scheme orelse return false;
        if (call.args.len + call.named.len != 2 or scheme.params.len != 2) return false;
        for (info.callProjections()) |requirement| {
            if (requirement.selection != .copied_storage) continue;
            const copied = requirement.selection.copied_storage;
            if (copied.when_present != null or copied.writes.items.len != 1) continue;
            const source = self.copiedParameterPosition(scheme.params, requirement.types.receiver) orelse continue;
            const replacement = self.copiedParameterPosition(scheme.params, copied.writes.items[0]) orelse continue;
            if (source == replacement or info.decl.kind != .pure or
                self.solver.resolve(scheme.result) != self.solver.resolve(requirement.types.field_type)) continue;
            const left = copiedResultArgument(info, call.args, call.named, source) orelse continue;
            const right = copiedResultArgument(info, call.args, call.named, replacement) orelse continue;
            return self.freshCopiedSuccess(left) and self.freshCopiedSuccess(right);
        }
        return false;
    }

    fn primeCopiedResultArguments(self: *Checker, expression: *const ast.Expr, info: FuncInfo, args: []const *ast.Expr, named: []const ast.NamedArg) error{OutOfMemory}!void {
        const scheme = info.scheme orelse return;
        if (args.len + named.len != info.params.len) return;
        for (info.callProjections()) |requirement| {
            if (requirement.selection != .copied_storage) continue;
            const copied = requirement.selection.copied_storage;
            if (copied.when_present != null or copied.writes.items.len != 1) continue;
            const source = self.copiedParameterPosition(scheme.params, requirement.types.receiver) orelse continue;
            const replacement = self.copiedParameterPosition(scheme.params, copied.writes.items[0]) orelse continue;
            const left = copiedResultArgument(info, args, named, source) orelse continue;
            const right = copiedResultArgument(info, args, named, replacement) orelse continue;
            if (self.facts.table.desc(self.solver.resolve(info.params[source])) != .variable or
                self.facts.table.desc(self.solver.resolve(info.params[replacement])) != .variable) continue;
            const result = result: {
                if (freshTextErr(left) or freshTextErr(right)) {
                    const item = try self.solver.fresh(if (freshTextErr(left)) left.span else right.span);
                    break :result try self.facts.table.typedResult(self.arena, item, .str);
                }
                const left_is_fresh = self.freshCopiedSuccess(left);
                const right_is_fresh = self.freshCopiedSuccess(right);
                const context = if (left_is_fresh and right_is_fresh)
                    self.copied_constructor_contexts.get(expression.id)
                else if (left_is_fresh)
                    self.knownCopiedResult(right)
                else if (right_is_fresh)
                    self.knownCopiedResult(left)
                else
                    null;
                const wanted = context orelse {
                    if (left_is_fresh and resultConstructor(left) and unparen(right).kind == .name) {
                        if (self.ctx.func) |function| {
                            if (self.facts.funcs[function].signature == .active) {
                                if (self.lookup(unparen(right).kind.name)) |binding| {
                                    if (binding.ref == .local and self.facts.table.desc(self.solver.resolve(binding.ty)) == .variable) {
                                        try self.deferred_copied_oks.put(self.arena, unparen(left).id, .{ .result = info.params[source] });
                                    }
                                }
                            }
                        }
                    }
                    continue;
                };
                if (left_is_fresh and !resultConstructor(left)) try self.copied_constructor_contexts.put(self.arena, unparen(left).id, wanted);
                if (right_is_fresh and !resultConstructor(right)) try self.copied_constructor_contexts.put(self.arena, unparen(right).id, wanted);
                break :result wanted;
            };
            try self.unifyTypes(info.params[source], result, left.span);
            try self.unifyTypes(info.params[replacement], result, right.span);
            info.params[source] = result;
            info.params[replacement] = result;
        }
    }

    fn isTextFailureResult(self: *const Checker, value: Type) bool {
        const descriptor = self.facts.table.desc(value);
        return descriptor == .typed_result and descriptor.typed_result.failure == .str;
    }

    fn contextualizeForwardedError(self: *Checker, info: FuncInfo, args: []const *ast.Expr, named: []const ast.NamedArg, expected: Type) error{OutOfMemory}!void {
        const result = self.facts.table.desc(info.ret);
        const wanted = self.facts.table.desc(expected);
        if (result != .result or wanted != .result or !self.isTextFailureResult(wanted.result)) return;
        const payload = self.solver.resolve(result.result);
        if (self.facts.table.desc(payload) != .variable) return;
        for (info.params, 0..) |*parameter, position| {
            if (self.solver.resolve(parameter.*) != payload) continue;
            const argument = copiedResultArgument(info, args, named, position) orelse continue;
            if (!freshTextErr(argument)) continue;
            try self.unifyTypes(payload, wanted.result, argument.span);
            parameter.* = wanted.result;
            break;
        }
    }

    fn instantiateCallable(self: *Checker, e: *const ast.Expr, index: u32, info: FuncInfo, result: Type) error{OutOfMemory}!struct { params: []Type, ret: Type } {
        const scheme = info.scheme orelse return .{ .params = info.params, .ret = result };
        self.producer_contracts_required = true;
        const replacements = try self.arena.alloc(Type, scheme.variables.len);
        for (replacements) |*replacement| replacement.* = try self.solver.fresh(e.span);
        const params = try self.arena.alloc(Type, scheme.params.len);
        for (scheme.params, params) |param, *out| out.* = try self.solver.substitute(param, scheme.variables, replacements);
        const ret = try self.solver.substitute(scheme.result, scheme.variables, replacements);
        try self.facts.generic_calls.put(self.arena, e.id, .{ .callee = index, .owner = if (self.ctx.in_default) null else self.ctx.func, .arguments = replacements, .span = e.span });
        return .{ .params = params, .ret = ret };
    }

    fn mutableNonemptyArgument(self: *Checker, expression: *const ast.Expr) bool {
        const value = unparen(expression);
        if (value.kind != .name) return false;
        const binding = self.lookup(value.kind.name) orelse return false;
        return self.facts.table.desc(binding.ty) == .nonempty and (binding.mutable or binding.nonempty_from_mutable);
    }

    fn checkCall(self: *Checker, e: *const ast.Expr, index: u32, args: []const *ast.Expr, named: []const ast.NamedArg, contract: ?ContractExport, expected_result: ?Type) error{OutOfMemory}!Type {
        var expanded: std.ArrayList(*ast.Expr) = .empty;
        var changed = false;
        for (args) |arg| {
            if (arg.kind == .spread and arg.kind.spread.kind == .list) {
                const items = arg.kind.spread.kind.list;
                const nested = for (items) |item| {
                    if (item.kind == .spread) break true;
                } else false;
                if (!nested) {
                    if (items.len != 0) {
                        const before = self.diags.items.items.len;
                        _ = try self.listType(arg.kind.spread, items);
                        if (self.diags.items.items.len != before) {
                            const first = self.facts.types[items[0].id];
                            const params = self.facts.funcs[index].params;
                            for (items, expanded.items.len..) |item, position| {
                                if (position >= params.len) break;
                                const want = params[position];
                                if (self.facts.types[item.id] == want and !self.facts.table.assignable(first, want)) try self.mismatch(item.span, want, first);
                            }
                            return .poison;
                        }
                        for (items) |item| try self.splice_checked.put(self.arena, item.id, self.facts.types[item.id]);
                    }
                    try expanded.appendSlice(self.arena, items);
                    changed = true;
                    continue;
                }
            }
            try expanded.append(self.arena, arg);
        }
        if (changed) {
            const flattened = try expanded.toOwnedSlice(self.arena);
            try self.facts.expanded_calls.put(self.arena, e.id, flattened);
            return self.checkCall(e, index, flattened, named, contract, expected_result);
        }
        var info = self.facts.funcs[index];
        if (info.decl.kind == .stream) {
            if (self.ctx.kind == .pure) {
                const message = "stream producer is not allowed in pure functions";
                try self.diags.add(.{
                    .phase = phase_purity,
                    .code = "check.pure-effect",
                    .message = message,
                    .span = e.span,
                    .label = message,
                });
            } else {
                try self.unsupported(e.span, "calling a stream before stream execution is supported");
            }
            return .poison;
        }
        if (contract) |entry| {
            info.params = entry.params;
            info.ret = entry.ret;
        }
        if (info.signature == .pending and info.module == self.module and self.forward_depth < 64) {
            const declaration = for (self.module_statements, 0..) |stmt, position| {
                if (stmt.kind == .func and stmt.kind.func == info.decl) break position;
            } else self.module_statements.len;
            if (declaration >= self.statement_index and declaration < self.module_statements.len) {
                var missing = false;
                const saved_missing = self.forward_missing;
                self.forward_missing = &missing;
                self.forward_depth += 1;
                try self.checkFunc(info.decl);
                self.forward_depth -= 1;
                self.forward_missing = saved_missing;
                if (missing) try self.unsupported(e.span, "forward inference with an unavailable declaration-scope name");
                info = self.facts.funcs[index];
            }
        }
        if (info.signature == .pending or info.signature == .active) {
            if (info.signature == .active and self.ctx.in_default and contract == null) {
                if (try self.checkRecursiveDefaultCall(e, index, args, named)) |ty| return ty;
            }
            if (info.signature == .active and !self.ctx.in_default and contract == null and
                self.ctx.func != null and self.ctx.func.? == index and info.decl.ret != null and !self.facts.table.isOpen(info.ret) and
                args.len + named.len == info.params.len and named.len != 0)
            {
                const grounded = for (info.params, info.decl.params) |parameter, declaration| {
                    if (self.facts.table.isOpen(parameter) or declaration.rest) break false;
                } else true;
                const simple = for (args) |arg| {
                    if (arg.kind == .spread or arg.kind == .named_spread) break false;
                } else true;
                if (grounded and simple) {
                    if (info.decl.kind == .proc) try self.noteProcCall(e, index, info.ret);
                    _ = try self.checkNamedCall(e, info, info.decl.params, args, named);
                    self.facts.calls[e.id] = index;
                    try self.facts.funcs[index].self_calls.append(self.arena, e.id);
                    return info.ret;
                }
            }
            if (info.signature == .active and !self.ctx.in_default and contract == null and named.len == 0 and
                args.len == info.params.len and !self.facts.expanded_calls.contains(e.id))
            {
                if (self.ctx.func) |caller| {
                    if (self.canCheckRecursiveCall(caller, index, args)) return self.checkRecursiveCall(e, caller, index, args);
                }
            }
            for (args) |arg| _ = try self.checkExpr(arg);
            for (named) |arg| _ = try self.checkExpr(arg.value);
            try self.unsupported(e.span, if (info.signature == .active) "recursion with an inferred signature" else "a call before an inferred signature declaration");
            return .poison;
        }
        if (info.scheme != null) {
            for (args) |arg| if (self.mutableNonemptyArgument(arg)) {
                try self.unsupported(arg.span, "a mutable NonEmpty value passed to an inferred callable");
                return .poison;
            };
            for (named) |arg| if (self.mutableNonemptyArgument(arg.value)) {
                try self.unsupported(arg.value.span, "a mutable NonEmpty value passed to an inferred callable");
                return .poison;
            };
        }
        self.facts.calls[e.id] = index;
        const specialization = try self.instantiateCallable(e, index, info, info.ret);
        info.params = specialization.params;
        info.ret = specialization.ret;
        if (self.ctx.kind == .entry and info.decl.kind == .proc and std.mem.eql(u8, info.name, "main") and args.len == 1 and named.len == 0 and args[0].kind == .spread) {
            const item = try self.checkCallSpread(args[0]);
            const rest_only = info.params.len == 1 and info.decl.params[0].rest;
            if (rest_only and self.isList(info.params[0]) and item != self.itemOf(info.params[0]) and item != .poison) {
                try self.err("check.type-mismatch", "splice item type does not match rest parameter", args[0].span, "splice item type does not match rest parameter");
                return .poison;
            }
            for (info.params, info.decl.params) |ty, param| {
                if ((param.rest and self.isList(ty) and (self.itemOf(ty) == .str or self.itemOf(ty) == item)) or (!param.rest and self.mainTextParameter(ty, param.default != null))) continue;
                try self.unsupported(args[0].span, "this main argument spread");
                return .poison;
            }
            const source = args[0].kind.spread;
            const script_args = source.kind == .name and std.mem.eql(u8, source.kind.name, "args");
            const terminal = terminalMainCall(self.module_statements);
            try self.facts.main_spreads.put(self.arena, e.id, script_args and terminal == e);
            return info.ret;
        }
        if (info.decl.cli) {
            try self.unsupported(e.span, "calling a cli entry");
            return .poison;
        }
        const call = .{ .args = args };
        if (info.decl.kind == .@"test") {
            for (call.args) |arg| _ = try self.checkExpr(arg);
            try self.unsupported(e.span, "calling a test");
            return .poison;
        }
        if (info.decl.kind == .proc) {
            try self.noteProcCall(e, index, info.ret);
            if (self.ctx.kind == .pure) try self.diags.add(.{
                .phase = phase_purity,
                .code = "check.pure-effect",
                .message = "effectful proc is not allowed in pure functions",
                .span = e.span,
                .label = "effectful proc is not allowed in pure functions",
            });
        }
        const signature = if (contract) |entry| entry.syntax.params else info.decl.params;
        if (signature.len != 0 and signature[signature.len - 1].rest) {
            const fixed = info.params.len - 1;
            const rest_ty = info.params[fixed];
            if (!self.isList(rest_ty)) return .poison;
            const plan = try self.arena.alloc(ArgSource, info.params.len);
            const filled = try self.arena.alloc(bool, fixed);
            @memset(filled, false);
            var pi: usize = 0;
            var ni: usize = 0;
            var rest_start = args.len;
            var invalid_named = false;
            while (pi < args.len or ni < named.len) {
                if (ni == named.len or (pi < args.len and args[pi].span.start < named[ni].span.start)) {
                    const slot: ?usize = for (filled, 0..) |done, i| {
                        if (!done) break i;
                    } else null;
                    if (slot) |i| {
                        if (args[pi].kind == .spread) {
                            const item = try self.checkCallSpread(args[pi]);
                            if (item != .poison) {
                                const message = "a positional splice of unknown length fills only the final rest parameter";
                                try self.err("check.splice-target", message, args[pi].span, message);
                            }
                            invalid_named = true;
                            pi += 1;
                            continue;
                        }
                        plan[i] = .{ .positional = @intCast(pi) };
                        filled[i] = true;
                        try self.checkParameterArgAs(args[pi], info.params[i]);
                    } else {
                        rest_start = @min(rest_start, pi);
                        if (args[pi].kind == .spread) {
                            const item = try self.checkCallSpread(args[pi]);
                            try self.mismatch(args[pi].span, self.itemOf(rest_ty), item);
                        } else try self.checkArgAs(args[pi], self.itemOf(rest_ty));
                    }
                    pi += 1;
                    continue;
                }
                const arg = named[ni];
                const slot = for (signature[0..fixed], 0..) |param, j| {
                    if (std.mem.eql(u8, param.name, arg.name)) break j;
                } else {
                    _ = try self.checkExpr(arg.value);
                    const message = try self.diags.fmt("unknown named parameter `{s}`", .{arg.name});
                    try self.err("check.named-arg", message, arg.span, message);
                    invalid_named = true;
                    ni += 1;
                    continue;
                };
                if (filled[slot]) {
                    _ = try self.checkExpr(arg.value);
                    const message = try self.diags.fmt("parameter `{s}` supplied more than once", .{arg.name});
                    try self.err("check.named-arg", message, arg.span, message);
                    invalid_named = true;
                    ni += 1;
                    continue;
                }
                try self.checkParameterArgAs(arg.value, info.params[slot]);
                plan[slot] = .{ .named = @intCast(ni) };
                filled[slot] = true;
                ni += 1;
            }
            if (invalid_named) return info.ret;
            for (signature[0..fixed], filled, 0..) |param, done, i| {
                if (done) continue;
                if (param.default != null) {
                    const default = info.decl.params[i].default orelse {
                        try self.unsupported(e.span, "a module contract default without an export default");
                        return .poison;
                    };
                    plan[i] = .{ .default = default };
                } else {
                    const message = try self.diags.fmt("missing required parameter `{s}`", .{param.name});
                    try self.err("check.named-arg", message, e.span, message);
                }
            }
            plan[fixed] = .{ .rest = .{ .start = @intCast(rest_start), .ty = rest_ty } };
            try self.facts.call_plans.put(self.arena, e.id, plan);
            return self.checkCallRequirements(e, info.ret, args, named);
        }
        for (args) |arg| if (arg.kind == .spread) {
            const item = try self.checkCallSpread(arg);
            if (item == .poison) return .poison;
            if (arg.kind.spread.kind == .list) {
                try self.unsupported(arg.span, "argument spreads");
            } else {
                const message = "a positional splice of unknown length fills only the final rest parameter";
                try self.err("check.splice-target", message, arg.span, message);
            }
            return .poison;
        };
        const has_named_spread = for (call.args) |arg| {
            if (arg.kind == .named_spread) break true;
        } else false;
        if (has_named_spread and (contract != null or info.scheme != null)) {
            for (call.args) |arg| if (arg.kind == .named_spread) return self.unsupportedTypeExpr(arg, "a named spread in this call");
        }
        const has_defaults = for (signature) |param| {
            if (param.default != null) break true;
        } else false;
        var poisoned = false;
        if (expected_result) |expected| {
            if (info.scheme != null and contract == null) try self.contextualizeForwardedError(info, args, named, expected);
        }
        try self.primeCopiedResultArguments(e, info, args, named);
        var inferred_literals: LiteralInference = .{};
        const literals = if (info.scheme != null) &inferred_literals else null;
        const call_diagnostics_start = self.diags.items.items.len;
        if (has_named_spread or named.len != 0 or (has_defaults and call.args.len < info.params.len)) {
            const result = try self.checkNamedCall(e, info, signature, call.args, named);
            if (result == .poison) return result;
        } else {
            if (call.args.len != info.params.len) {
                for (call.args) |arg| _ = try self.checkExpr(arg);
                const noun = if (info.params.len == 1) "argument" else "arguments";
                const message = try self.diags.fmt("incorrect function arity: expected {d} {s}, found {d}", .{ info.params.len, noun, call.args.len });
                try self.err("check.arity", message, e.span, message);
                return info.ret;
            }
            const optional_list_result = if (expected_result) |expected|
                if (self.isList(expected) and self.facts.table.view().isOptional(self.itemOf(expected))) expected else null
            else null;
            try self.primeCopiedArgumentOptionals(info, call.args);
            const copied_cycles = try self.copiedStorageCycles(info);
            for (call.args, info.params, 0..) |arg, want, position| {
                if (copied_cycles) |cycle| {
                    if (cycle.components[position] != null) {
                        if (try self.checkExpr(arg) == .poison) poisoned = true;
                        continue;
                    }
                }
                if (self.deferCopiedEmptyArgument(info, call.args, position)) continue;
                if (try self.checkCallbackArgument(arg, want, info, position)) continue;
                const collect_argument = try self.checkCollectArgument(arg, want, info, position, e.span);
                switch (collect_argument) {
                    .checked => continue,
                    .invalid => return .poison,
                    .regular, .delegated => {},
                }
                if (try self.checkPipelineStreamArgument(arg, want, info, position)) continue;
                const contextual_list = if (want == info.ret and self.facts.table.desc(self.solver.resolve(want)) == .variable)
                    optional_list_result
                else null;
                const argument_type = if (contextual_list != null and isNullList(arg)) contextual_list.? else want;
                const diagnostics_start = self.diags.items.items.len;
                const resolved = self.solver.resolve(argument_type);
                const effective = if (self.facts.table.view().isOptional(resolved) and self.isSharedCopiedParameter(info, position))
                    try self.solver.substitute(resolved, &.{}, &.{})
                else
                    argument_type;
                try self.checkCallParameter(arg, effective, literals);
                if (collect_argument == .delegated and self.diags.items.items.len != diagnostics_start) return .poison;
                if (argument_type != want) try self.unifyTypes(want, argument_type, arg.span);
                if (contextual_list) |expected| {
                    const inferred = self.solver.resolve(want);
                    if (self.isList(inferred) and self.itemOf(inferred) == .null) {
                        try self.reportInferenceConflict(.{ .origin = e.span, .established = arg.span, .expected = expected, .found = inferred }, e.span);
                        return .poison;
                    }
                }
                if (self.facts.types[arg.id] == .poison) poisoned = true;
                if (info.scheme == null) {
                    for (self.diags.items.items[diagnostics_start..]) |diagnostic| {
                        if (std.mem.eql(u8, diagnostic.code, "check.type-mismatch")) poisoned = true;
                    }
                }
            }
            for (call.args, info.params, 0..) |arg, want, position| {
                if (copied_cycles != null and copied_cycles.?.components[position] != null) continue;
                if (!self.deferCopiedEmptyArgument(info, call.args, position)) continue;
                const list = try self.solver.substitute(want, &.{}, &.{});
                try self.checkParameterArgAs(arg, list);
                if (self.facts.types[arg.id] == .poison) poisoned = true;
            }
            if (copied_cycles) |cycle| {
                if (poisoned or !try self.bindCopiedStorageCycles(info, cycle, call.args, e.span)) return .poison;
            }
        }
        if (literals != null) self.facts.generic_calls.getPtr(e.id).?.empty_literals = inferred_literals.empty.items;
        self.recordErrorProjectionAnchor(e.span, args, named);
        const result = try self.checkCallRequirements(e, info.ret, args, named);
        if (literals != null and (poisoned or result == .poison or self.diags.items.items.len != call_diagnostics_start)) {
            self.facts.generic_calls.getPtr(e.id).?.empty_literals = &.{};
        }
        if (poisoned and (info.scheme == null or self.depth_refused)) return .poison;
        return result;
    }

    fn recordErrorProjectionAnchor(self: *Checker, span: Span, args: []const *ast.Expr, named: []const ast.NamedArg) void {
        const owner = self.ctx.func orelse return;
        const info = &self.facts.funcs[owner];
        if (info.signature != .active) return;
        for (info.projection_requirements.items) |*requirement| {
            if (requirement.error_anchor != null or requirement.selection != .field or
                !std.mem.eql(u8, requirement.selection.field.name, "kind") or
                self.facts.table.desc(self.solver.resolve(requirement.types.receiver)) != .failure) continue;
            const receiver = requirement.types.receiver;
            for (args) |argument| {
                if (self.facts.types[unparen(argument).id] == receiver) requirement.error_anchor = span;
            }
            for (named) |argument| {
                if (self.facts.types[unparen(argument.value).id] == receiver) requirement.error_anchor = span;
            }
        }
    }

    fn registerTableStream(self: *Checker, stream: ForStream, item: Type) error{OutOfMemory}!bool {
        const list = (try self.listOf(item)) orelse return false;
        try self.facts.table_stream_types.put(self.arena, stream.cursor, .{ .list = list, .next = stream.next });
        return true;
    }

    fn collectParameter(self: *Checker, info: FuncInfo, position: usize) ?CollectYield {
        const scheme = info.scheme orelse return null;
        const parameter = self.solver.resolve(scheme.params[position]);
        var kind: ?CollectYield = null;
        for (info.callOperators()) |requirement| {
            if (requirement != .collect_item or self.solver.resolve(requirement.collect_item.item) != parameter) continue;
            if (requirement.collect_item.kind == .delegation) return .delegation;
            kind = .item;
        }
        return kind;
    }

    const CollectArgument = enum { regular, delegated, checked, invalid };

    fn checkCollectArgument(self: *Checker, argument: *const ast.Expr, want: Type, info: FuncInfo, position: usize, application: Span) error{OutOfMemory}!CollectArgument {
        const kind = self.collectParameter(info, position) orelse return .regular;
        const fallback: CollectArgument = if (kind == .delegation) .delegated else .regular;
        const source = unparen(argument);
        const actual = if (source.kind == .name) value: {
            const binding = self.lookup(source.kind.name) orelse return fallback;
            if (binding.ref == .module or binding.ref == .callable) return fallback;
            break :value try self.solver.substitute(self.narrowed(binding), &.{}, &.{});
        } else if (self.namedStreamProducer(argument)) |producer| value: {
            const stream = (try self.checkNamedStream(producer, argument, .value_pipeline)) orelse return .invalid;
            break :value stream.cursor;
        } else return fallback;
        if (kind == .item) {
            if (self.facts.table.desc(actual) != .stream) return fallback;
            // Record the cursor type for specialization, which rejects it before lowering.
            self.facts.types[argument.id] = actual;
            try self.unifyTypes(want, actual, argument.span);
            return .checked;
        }
        if (self.isList(actual) or self.facts.table.isOpen(actual) or actual == .poison) return fallback;
        if (actual == .any) {
            const message = "unchecked Any used as a generic function argument must be validated; validate with `.require(Type)` or use a checked type pattern";
            try self.err("check.dynamic-boundary", message, argument.span, message);
        } else {
            const label = try self.diags.fmt("expected {s}, found {s}", .{ try self.typeName(want), try self.typeName(actual) });
            try self.diags.add(.{
                .code = "check.type-mismatch",
                .message = "inferred types disagree",
                .span = argument.span,
                .label = label,
                .secondary = try self.arena.dupe(diag.Secondary, &.{.{ .span = application, .label = "type inference started here" }}),
            });
        }
        return .invalid;
    }

    fn checkPipelineStreamArgument(self: *Checker, argument: *const ast.Expr, want: Type, info: FuncInfo, position: usize) error{OutOfMemory}!bool {
        if (info.scheme == null or info.decl.params[position].ty != null) return false;
        const producer = self.namedStreamProducer(argument) orelse return false;
        const Consumer = enum { table, aggregate };
        var consumer: ?Consumer = null;
        for (info.expressions.items) |id| switch (self.facts.refs[id]) {
            .local => |slot| if (slot == position) {
                if (consumer != null) return false;
                consumer = if (self.facts.aggregate_sources.contains(id)) .aggregate else if (self.facts.table_sources.contains(id)) .table else return false;
            },
            else => {},
        };
        const use = consumer orelse return false;
        if (use == .table) {
            if (info.decl.kind != .proc) return false;
            const effects = self.facts.funcs[producer].decl.effects orelse return false;
            if (effects.len != 0) return false;
        }
        const stream = (try self.checkNamedStream(producer, argument, if (use == .table) .pipeline else .aggregate)) orelse {
            self.facts.types[argument.id] = .poison;
            return true;
        };
        const item = self.facts.table.desc(stream.cursor).stream;
        self.facts.types[argument.id] = stream.cursor;
        try self.unifyTypes(want, stream.cursor, argument.span);
        switch (use) {
            .table => if (!try self.registerTableStream(stream, item)) return true,
            .aggregate => try self.facts.aggregate_stream_next.put(self.arena, stream.cursor, stream.next),
        }
        try self.facts.pipeline_stream_arguments.put(self.arena, argument.id, stream);
        return true;
    }

    fn checkCallbackArgument(self: *Checker, arg: *const ast.Expr, want: Type, info: FuncInfo, position: usize) error{OutOfMemory}!bool {
        const scheme = info.scheme orelse return false;
        const source = unparen(arg);
        if (self.ctx.in_default or self.ctx.in_recovery or self.ctx.in_defer or source.kind != .name) return false;
        const callback = for (info.callProjections()) |requirement| {
            if (requirement.selection == .callback and self.solver.resolve(requirement.types.receiver) == self.solver.resolve(scheme.params[position])) break true;
        } else false;
        if (!callback) return false;
        if (self.ctx.func) |function| {
            const owner = &self.facts.funcs[function];
            if (owner.signature == .active) {
                if (self.lookup(source.kind.name)) |binding| {
                    if (binding.ref == .local and binding.ref.local < owner.params.len and
                        self.facts.table.desc(self.solver.resolve(binding.ty)) == .variable)
                    {
                        try self.checkParameterArgAs(arg, want);
                        try self.markCallbackParameterArgument(arg);
                        return true;
                    }
                }
            }
        }
        if (self.ctx.kind != .entry and self.ctx.kind != .proc) return false;
        const target = self.callableAliasTarget(source) orelse return false;
        const callee = &self.facts.funcs[target];
        if ((callee.signature != .declared and callee.signature != .inferred) or callee.decl.cli or
            (callee.decl.kind != .pure and callee.decl.kind != .proc))
            return false;
        if (callee.scheme != null) {
            if (callee.callProjections().len != 0) return false;
            for (callee.operator_requirements.items) |requirement| if (requirement != .display) return false;
        }
        const ty = try self.facts.table.functionRef(self.arena, target);
        try self.unifyTypes(want, ty, arg.span);
        self.facts.types[arg.id] = ty;
        try self.facts.function_values.put(self.arena, arg.id, {});
        return true;
    }

    fn markCallbackParameterArgument(self: *Checker, argument: *const ast.Expr) error{OutOfMemory}!void {
        try self.facts.callback_parameter_arguments.put(self.arena, argument.id, {});
        try self.facts.callback_parameter_arguments.put(self.arena, unparen(argument).id, {});
    }

    fn noteProcCall(self: *Checker, e: *const ast.Expr, index: u32, ret: Type) error{OutOfMemory}!void {
        self.invalidateMutableFacts(.globals);
        if (ret == .unit and self.ctx.in_pipeline and self.ctx.statement_expr == e.id) try self.requireEffect(.@"error", e.span, "statement failure propagation requires the `error` effect");
        var handles_error = if (self.ctx.direct_recovery) |propagation| propagation.kind.@"try" == e else false;
        if (self.ctx.retry_attempt != null) {
            const desc = self.facts.table.desc(ret);
            if (desc == .result or desc == .typed_result) {
                handles_error = true;
            } else {
                const declared = self.facts.funcs[index].declared;
                if (declared == null or allows(declared.?, .@"error")) {
                    return self.unsupported(e.span, "a call with an implicit error in a retry attempt");
                }
            }
        }
        if (self.ctx.kind == .proc) {
            try self.facts.funcs[self.ctx.func.?].sites.append(self.arena, .{ .call = .{
                .callee = index,
                .span = e.span,
                .expression = e.id,
                .source = e,
                .handles_error = handles_error,
            } });
        }
    }

    fn enterRecursiveDefault(self: *Checker, callee: u32) bool {
        const caller = self.ctx.func orelse return false;
        const owner = &self.facts.funcs[caller];
        const target = &self.facts.funcs[callee];
        if (owner.signature != .active or owner.module != target.module or owner.decl.cli or target.decl.cli) return false;
        owner.inference_root = @min(owner.inference_root, target.inference_root);
        owner.recursive_default_member = true;
        self.ctx.recursive_default_dependency = true;
        return true;
    }

    fn recoveringDefaultCycle(self: *const Checker, info: FuncInfo) bool {
        return info.signature == .active and info.inference_root < self.inference_stack.items.len and
            self.facts.funcs[self.inference_stack.items[info.inference_root]].recovering_default_cycle;
    }

    fn canRecoverDefaultCycle(self: *const Checker, callee: u32, args: []const *ast.Expr, named: []const ast.NamedArg) bool {
        const caller = self.ctx.func orelse return false;
        if (self.origins == null or args.len != 0 or named.len != 0) return false;
        const root = @min(self.facts.funcs[caller].inference_root, self.facts.funcs[callee].inference_root);
        for (self.inference_stack.items[root..]) |member| {
            const info = self.facts.funcs[member];
            const decl = info.decl;
            if (decl.kind != .pure or decl.ret != null or decl.cli) return false;
            const default = unparen(info.active_default orelse return false);
            if (default.kind != .call or default.kind.call.args.len != 0 or default.kind.call.named.len != 0) return false;
            for (decl.params) |param| {
                if (param.ty != null or param.default == null or param.rest) return false;
            }
        }
        return true;
    }

    fn rejectUnsettledDefaultCycle(self: *Checker, component: []const u32) error{OutOfMemory}!void {
        try self.origins.?.rejected_components.append(self.arena, try self.arena.dupe(u32, component));
        for (component) |member| {
            const info = &self.facts.funcs[member];
            info.ret = .poison;
            @memset(info.params, .poison);
            info.rejected_default_cycle = true;
            info.signature = .inferred;
        }
    }

    fn checkRecursiveDefaultCall(self: *Checker, e: *const ast.Expr, index: u32, args: []const *ast.Expr, named: []const ast.NamedArg) error{OutOfMemory}!?Type {
        const target = &self.facts.funcs[index];
        if (target.decl.kind != .pure and target.decl.kind != .proc) return null;
        if (self.ctx.kind == .pure and target.decl.kind == .proc) return null;
        var annotated = true;
        for (target.decl.params) |param| {
            if (param.rest) return null;
            if (param.ty == null) annotated = false;
        }
        const recover = !annotated and !target.recursive_default_member and
            self.canRecoverDefaultCycle(index, args, named);
        if (!annotated and !recover and (!target.recursive_default_member or args.len != 0 or named.len != 0)) return null;
        if (!self.enterRecursiveDefault(index)) return null;
        if (recover) {
            const caller = self.facts.funcs[self.ctx.func.?];
            self.facts.funcs[self.inference_stack.items[caller.inference_root]].recovering_default_cycle = true;
        }
        if (target.decl.ret == null and target.recursive_return == null) {
            const result = try self.solver.fresh(if (self.recoveringDefaultCycle(target.*)) target.decl.body.span else e.span);
            target.recursive_return = if (target.decl.kind == .proc) try self.facts.table.result(self.arena, result) else result;
        }
        const ret = if (target.decl.ret == null) target.recursive_return.? else target.ret;
        _ = try self.bindNamedArguments(e, target.decl.params, target.params, .{ .caller = .{ .params = target.decl.params } }, args, named);
        self.facts.calls[e.id] = index;
        if (self.recoveringDefaultCycle(target.*)) {
            try self.origins.?.unsettled_calls.put(self.arena, e.id, index);
        }
        if (target.decl.kind == .proc) try self.noteProcCall(e, index, ret);
        return ret;
    }

    fn canCheckRecursiveCall(self: *const Checker, caller: u32, callee: u32, args: []const *ast.Expr) bool {
        const owner = &self.facts.funcs[caller];
        if (owner.signature != .active) return false;
        const kind = owner.decl.kind;
        if (kind != .pure and kind != .proc) return false;
        for (args) |arg| if (arg.kind == .spread) return false;
        const first = @min(self.facts.funcs[callee].inference_root, owner.inference_root);
        for (self.inference_stack.items[first..]) |member| {
            const decl = self.facts.funcs[member].decl;
            if (decl.kind != kind or decl.cli) return false;
            for (decl.params) |parameter| if (parameter.rest or parameter.default != null) return false;
        }
        return true;
    }

    fn checkRecursiveCall(self: *Checker, e: *const ast.Expr, caller: u32, index: u32, args: []const *ast.Expr) error{OutOfMemory}!Type {
        const info = &self.facts.funcs[index];
        const owner = &self.facts.funcs[caller];
        owner.inference_root = @min(owner.inference_root, info.inference_root);
        if (info.decl.ret == null and info.recursive_return == null) {
            const result = try self.solver.fresh(e.span);
            info.recursive_return = if (info.decl.kind == .proc) try self.facts.table.result(self.arena, result) else result;
        }
        var ret = if (info.decl.ret == null) info.recursive_return.? else info.ret;
        if (info.decl.kind == .proc) {
            if (info.decl.ret == null and self.ctx.statement_expr == e.id and self.ctx.return_reachable) {
                const unit_result = try self.facts.table.result(self.arena, .unit);
                try self.unifyTypes(unit_result, ret, e.span);
                ret = unit_result;
            }
            try self.noteProcCall(e, index, ret);
        }
        for (args, info.params, 0..) |arg, parameter, position| {
            const expected = try self.solver.substitute(parameter, &.{}, &.{});
            const source = unparen(arg);
            if (caller == index and self.facts.table.desc(expected) == .variable and source.kind == .null) {
                _ = try self.checkExpr(arg);
                const payload = try self.solver.fresh(arg.span);
                const nullable = try self.facts.table.optional(self.arena, payload);
                try self.unifyTypes(expected, nullable, arg.span);
                continue;
            }
            const open = self.facts.table.isOpen(expected);
            try self.checkParameterArgAs(arg, expected);
            if (open and source.kind == .name) {
                if (self.lookup(source.kind.name)) |binding| {
                    if (binding.ref == .local and binding.ref.local == position) {
                        try self.markCallbackParameterArgument(arg);
                    }
                }
            }
            if (open and !self.facts.table.view().isOptional(expected) and self.facts.types[arg.id] == .null) {
                return self.unsupportedTypeExpr(arg, "a null argument to an inferred recursive parameter");
            }
        }
        self.facts.calls[e.id] = index;
        if (caller == index) {
            try owner.self_calls.append(self.arena, e.id);
        } else {
            try owner.recursive_peers.append(self.arena, e);
        }
        return ret;
    }

    fn checkCallRequirements(self: *Checker, expression: *const ast.Expr, result: Type, args: []const *ast.Expr, named: []const ast.NamedArg) error{OutOfMemory}!Type {
        const call = self.facts.generic_calls.get(expression.id) orelse return result;
        const projected = try self.applyCallProjections(call, expression.id, result, args, named);
        if (projected == .poison) return projected;
        if (!try self.applyOperatorRequirements(call, expression.id, args, named)) {
            const inferring = if (call.owner) |owner| self.facts.funcs[owner].signature == .active else false;
            if (!inferring) {
                try self.unknown_expressions.put(self.arena, expression.id, {});
                return .poison;
            }
        }
        return projected;
    }

    fn inferField(self: *Checker, receiver: Type, field: []const u8, span: Span, access: ProjectionAccess) error{OutOfMemory}!?Type {
        return self.inferProjection(receiver, span, .{ .field = .{ .name = field, .access = access } });
    }

    fn inferProjection(self: *Checker, receiver: Type, span: Span, selection: @FieldType(ProjectionRequirement, "selection")) error{OutOfMemory}!?Type {
        const function = self.ctx.func orelse return null;
        const info = &self.facts.funcs[function];
        if (info.signature != .active) return null;
        for (info.projection_requirements.items) |requirement| {
            const same_slice = selection == .slice and requirement.selection == .text_slice;
            if (requirement.types.receiver != receiver or (std.meta.activeTag(requirement.selection) != std.meta.activeTag(selection) and !same_slice)) continue;
            switch (selection) {
                .present_payload, .guarded_optional, .list_index, .slice, .text_slice, .loop_item, .extrema_source, .shape_source, .map_key_list => return requirement.types.field_type,
                .fallback_constructor => |item| if (requirement.selection.fallback_constructor == item) return requirement.types.field_type,
                .result_part => |part| if (requirement.selection.result_part == part) return requirement.types.field_type,
                .map_lookup => |key| if (requirement.selection.map_lookup == key) return requirement.types.field_type,
                .copied_storage => {},
                .callback => {},
                .integer_arithmetic => |arithmetic| {
                    if (std.meta.eql(requirement.selection.integer_arithmetic, arithmetic)) return requirement.types.field_type;
                },
                .field => |field| {
                    const prior = requirement.selection.field;
                    if (std.mem.eql(u8, prior.name, field.name) and std.meta.eql(prior.access, field.access)) return requirement.types.field_type;
                },
            }
        }
        const field_type = if (selection == .callback) switch (selection.callback.use) {
            .value, .proc_tail => try self.solver.fresh(span),
            .pure_statement => .unit,
            .proc_statement => if (self.ctx.inferred_proc) blk: {
                const failure = self.ctx.callback_failure orelse try self.solver.fresh(span);
                self.ctx.callback_failure = failure;
                break :blk try self.facts.table.typedResult(self.arena, .unit, failure);
            } else try self.facts.table.result(self.arena, .unit),
            .propagation => try self.facts.table.result(self.arena, try self.solver.fresh(span)),
        } else try self.solver.fresh(span);
        try info.projection_requirements.append(self.arena, .{
            .types = .{ .receiver = receiver, .field_type = field_type },
            .span = span,
            .selection = selection,
        });
        return field_type;
    }

    fn pathOperandFromSlice(self: *Checker, info: FuncInfo, operand: Type) bool {
        for (info.callProjections()) |iteration| {
            if (iteration.selection != .loop_item or self.solver.resolve(iteration.types.field_type) != self.solver.resolve(operand)) continue;
            for (info.callProjections()) |slice| {
                if ((slice.selection == .slice or slice.selection == .text_slice) and self.solver.resolve(slice.types.field_type) == self.solver.resolve(iteration.types.receiver)) return true;
            }
        }
        return false;
    }

    fn sliceHasPathOperand(self: *Checker, info: FuncInfo, slice_result: Type) bool {
        for (info.callProjections()) |iteration| {
            if (iteration.selection != .loop_item or self.solver.resolve(iteration.types.receiver) != self.solver.resolve(slice_result)) continue;
            for (info.callOperators()) |operator| {
                if (operator == .path_operand and self.solver.resolve(operator.path_operand.value) == self.solver.resolve(iteration.types.field_type)) return true;
            }
        }
        return false;
    }

    fn rejectSlicePathOperand(self: *Checker, item: Type, at: Span) error{OutOfMemory}!void {
        const message = try self.diags.fmt("callable application requirement failed: operation requires <type needs an annotation>, found {s}", .{try self.typeName(item)});
        try self.err("check.operator-type", message, at, message);
    }

    fn validateEmptyCallArguments(self: *Checker) error{OutOfMemory}!void {
        var calls: std.ArrayList(GenericCallEntry) = .empty;
        defer calls.deinit(self.arena);
        var iterator = self.facts.generic_calls.iterator();
        while (iterator.next()) |entry| {
            if (entry.value_ptr.empty_literals.len != 0) {
                try calls.append(self.arena, .{ .id = entry.key_ptr.*, .call = entry.value_ptr.* });
            }
        }
        std.mem.sort(GenericCallEntry, calls.items, {}, GenericCallEntry.lessThan);
        var variables: std.ArrayList(Type) = .empty;
        defer variables.deinit(self.arena);
        for (calls.items) |entry| {
            const call = entry.call;
            for (call.empty_literals) |empty| {
                variables.clearRetainingCapacity();
                try self.solver.collect(self.facts.types[empty.expression.id], &variables);
                if (variables.items.len == 0) continue;
                const owner = call.owner orelse {
                    try self.unresolvedCallType(call.span, .deferred_argument);
                    break;
                };
                const info = self.facts.funcs[owner];
                const unbound = for (variables.items) |variable| {
                    const inputs = if (info.scheme) |scheme| scheme.variables else &.{};
                    const anchored = for (inputs) |input| {
                        if (self.solver.resolve(input) == variable) break true;
                    } else false;
                    if (!anchored) break variable;
                } else continue;
                const argument = unparen(empty.argument.?);
                if (empty.expression.kind == .method) {
                    const message = "callable generalization failed: Build(UnresolvedType)";
                    try self.err("check.local-inference", message, info.decl.body.span, message);
                } else if (argument != empty.expression) {
                    if (argument.kind == .record) {
                        try self.err("check.local-inference", "local type needs an annotation", argument.span, "no unique concrete type or input relationship is established for this initializer");
                    } else {
                        const message = "callable generalization failed: Build(RecoveryType)";
                        try self.err("check.local-inference", message, info.decl.body.span, message);
                    }
                } else if (self.solver.occurs(unbound, self.facts.types[entry.id])) {
                    const message = "function body retains a type variable outside its callable signature";
                    try self.err("check.local-inference", message, info.decl.body.span, message);
                } else {
                    try self.diags.add(.{
                        .code = "check.local-inference",
                        .message = "argument type needs an annotation",
                        .span = empty.expression.span,
                        .label = "the item type of this empty list is not determined by anything in this function",
                        .note = "annotate the value, for example `let words: List[Str] = []`, or the parameter it is passed to",
                    });
                }
                break;
            }
        }
    }

    fn unresolvedCallType(self: *Checker, at: Span, context: enum { argument, deferred_argument, projection }) error{OutOfMemory}!void {
        const message = switch (context) {
            .argument, .deferred_argument => "generic call instantiation failed: type argument remains unresolved",
            .projection => "generic call instantiation failed: sealed arithmetic operation remains unresolved",
        };
        var diagnostic: diag.Diagnostic = .{ .code = "check.local-inference", .message = message, .span = at, .label = message };
        if (context == .deferred_argument) diagnostic.phase = phase_deferred_call;
        try self.diags.add(diagnostic);
    }

    fn openCollectionDomain(self: *Checker, call: GenericCall, ty: Type, variables: []const Type, arguments: []const Type) error{OutOfMemory}!bool {
        var domains: std.ArrayList(Type) = .empty;
        defer domains.deinit(self.arena);
        for (call.empty_literals) |empty| {
            const shape = try self.solver.substitute(self.facts.types[empty.expression.id], variables, arguments);
            try self.solver.collect(shape, &domains);
        }
        for (domains.items) |domain| {
            if (self.solver.occurs(domain, ty)) return true;
        }
        return false;
    }

    fn applyCallProjections(self: *Checker, call: GenericCall, expression: u32, result: Type, args: []const *ast.Expr, named: []const ast.NamedArg) error{OutOfMemory}!Type {
        const info = self.facts.funcs[call.callee];
        const projections = info.callProjections();
        if (projections.len == 0) return result;
        if (info.refused_inferred_field_write or info.rejected_callback_permission) return .poison;
        const scheme = info.scheme.?;
        var callbacks: CallbackInstantiations = .empty;
        var effect_targets: std.ArrayList(u32) = .empty;
        var rejected_permission = false;
        for (projections) |template| {
            var requirement = template;
            if (requirement.selection == .callback) {
                switch (try self.forwardCallbackRequirement(call, requirement)) {
                    .direct => if (!try self.resolveCallbackRequirement(call, requirement, &callbacks, &effect_targets)) return .poison,
                    .forwarded => {},
                    .effect_outside_scheme => rejected_permission = true,
                    .refused => return .poison,
                }
                continue;
            }
            const receiver_argument = try self.solver.substitute(requirement.types.receiver, scheme.variables, call.arguments);
            const field_argument = try self.solver.substitute(requirement.types.field_type, scheme.variables, call.arguments);
            const receiver = try self.solver.substitute(receiver_argument, &.{}, &.{});
            const field_type = try self.solver.substitute(field_argument, &.{}, &.{});
            if (call.owner == null and requirement.selection == .field and
                self.facts.table.view().isRecord(receiver) and try self.openCollectionDomain(call, receiver, &.{}, &.{}))
            {
                try self.unresolvedCallType(call.span, .projection);
                return .poison;
            }
            if (requirement.selection == .map_lookup) {
                requirement.selection.map_lookup = try self.solver.substitute(requirement.selection.map_lookup, scheme.variables, call.arguments);
            }
            var open_replacement = false;
            if (requirement.selection == .copied_storage) {
                const copied = &requirement.selection.copied_storage;
                if (copied.when_present) |guard| {
                    copied.when_present = try self.applicationType(guard, scheme.variables, call.arguments);
                    if (copied.when_present.? == .null and !self.facts.table.isOpen(receiver)) {
                        try self.unifyTypes(field_type, receiver, call.span);
                        continue;
                    }
                    open_replacement = self.facts.table.isOpen(copied.when_present.?);
                }
                const replacements = copied.writes.items;
                const resolved = try self.arena.alloc(Type, replacements.len);
                for (replacements, resolved) |replacement, *ty| {
                    ty.* = try self.applicationType(replacement, scheme.variables, call.arguments);
                    open_replacement = open_replacement or self.facts.table.isOpen(ty.*);
                }
                copied.writes = std.ArrayList(Type).fromOwnedSlice(resolved);
                if (copied.deferred_ok_item == null) {
                    if (self.copiedParameterPosition(scheme.params, requirement.types.receiver)) |position| {
                        if (copiedResultArgument(info, args, named, position)) |source| {
                            if (self.deferred_copied_oks.get(unparen(source).id)) |pending| copied.deferred_ok_item = pending.item;
                        }
                    }
                }
                if (copied.deferred_ok_item) |item_type| {
                    const item = try self.applicationType(item_type, scheme.variables, call.arguments);
                    copied.deferred_ok_item = item;
                    const replacement = resolved[0];
                    if (!self.facts.table.isOpen(replacement)) {
                        const result_item: Type = switch (self.facts.table.desc(replacement)) {
                            .result => |payload| payload,
                            .typed_result => |wrapper| wrapper.item,
                            else => {
                                const ordinary = try self.facts.table.result(self.arena, item);
                                _ = try self.rejectCopiedStorage(ordinary, replacement, call.span);
                                return .poison;
                            },
                        };
                        try self.unifyTypes(item, result_item, call.span);
                        try self.unifyTypes(receiver, replacement, call.span);
                        try self.unifyTypes(field_type, replacement, call.span);
                        continue;
                    }
                }
                const view = self.facts.table.view();
                if (copied.when_present == null and resolved.len == 1 and
                    (self.facts.table.isOpen(receiver) or self.facts.table.isOpen(resolved[0])))
                {
                    const source_result = view.desc(receiver);
                    const replacement_result = view.desc(resolved[0]);
                    if (source_result == .typed_result and replacement_result == .typed_result and
                        source_result.typed_result.failure == replacement_result.typed_result.failure)
                    {
                        try self.unifyTypes(receiver, resolved[0], call.span);
                        try self.unifyTypes(field_type, receiver, call.span);
                        continue;
                    }
                }
                if (receiver == .null or self.facts.table.isOpen(receiver)) for (info.callOperators()) |operator| {
                    if (operator != .store or operator.store.kind != .nullable_parameter or operator.store.when_present != null or
                        self.solver.resolve(operator.store.value) != self.solver.resolve(requirement.types.receiver)) continue;
                    const bound = view.present(operator.store.destination);
                    if (bound == .uint) copied.null_requires_uint = true;
                    if (!view.isRecord(bound) and !copiedCollection(view, bound)) continue;
                    if (copied.nullable_storage_bound) |previous| {
                        if (previous != bound) {
                            try self.unsupported(call.span, "copied storage with different nullable bounds");
                            return .poison;
                        }
                    }
                    copied.nullable_storage_bound = bound;
                };
            }
            if (self.facts.table.desc(receiver) == .variable or open_replacement) {
                const owner = call.owner orelse {
                    try self.unsupported(call.span, switch (requirement.selection) {
                        .field => "a field projection with an unbound receiver",
                        .present_payload => "a presence pattern with an unbound subject",
                        .guarded_optional => "a null guard with an unbound subject",
                        .fallback_constructor => "a fallback with an unbound subject",
                        .result_part => "a Result match with an unbound subject",
                        .map_lookup => "a map lookup with an unbound receiver",
                        .map_key_list => "map keys with an unbound receiver",
                        .copied_storage => "copied record storage with an unbound input",
                        .list_index => "an index with an unbound receiver",
                        .slice, .text_slice => "a slice with an unbound receiver",
                        .loop_item => "iteration over an inferred type",
                        .extrema_source => "an extrema stage with an unbound source",
                        .shape_source => "a shape stage with an unbound source",
                        .integer_arithmetic => |arithmetic| switch (arithmetic.operation) {
                            .multiply => "multiplication with an unbound operand",
                            .divide => "division with an unbound operand",
                            .remainder => "remainder with an unbound operand",
                        },
                        .callback => unreachable,
                    });
                    return .poison;
                };
                var forwarded = requirement;
                forwarded.types = .{ .receiver = receiver, .field_type = field_type };
                forwarded.span = call.span;
                if (forwarded.selection == .field) {
                    forwarded.selection.field.access = switch (forwarded.selection.field.access) {
                        .read => |root| .{ .read = if (root) |ty| try self.solver.substitute(ty, scheme.variables, call.arguments) else null },
                        .write => |write| .{ .write = .{
                            .root = try self.solver.substitute(write.root, scheme.variables, call.arguments),
                            .nested = write.nested,
                        } },
                    };
                }
                try self.facts.funcs[owner].projection_requirements.append(self.arena, forwarded);
                continue;
            }
            if (requirement.selection == .result_part and receiver != .poison) {
                const descriptor = self.facts.table.desc(receiver);
                if (descriptor != .result and descriptor != .typed_result) {
                    const at = self.requirementArgumentSpan(requirement.types.receiver, scheme.params, expression, args, named) orelse call.span;
                    const label = try self.diags.fmt("expected Result[<type needs an annotation>, <type needs an annotation>], found {s}", .{try self.typeName(receiver)});
                    const secondary = try self.arena.dupe(diag.Secondary, &.{.{ .span = call.span, .label = "type inference started here" }});
                    try self.diags.add(.{ .code = "check.type-mismatch", .message = "inferred types disagree", .span = at, .label = label, .secondary = secondary });
                    return .poison;
                }
            }
            const site: ProjectionSite = switch (requirement.selection) {
                .field => |field| switch (field.access) {
                    .read => |root| .{ .application = if (root) |ty|
                        self.requirementArgumentSpan(ty, scheme.params, expression, args, named) orelse call.span
                    else
                        call.span },
                    .write => |write| .{ .write_argument = self.requirementArgumentSpan(write.root, scheme.params, expression, args, named) orelse call.span },
                },
                .present_payload => if (self.requirementArgumentSpan(requirement.types.receiver, scheme.params, expression, args, named)) |at|
                    .{ .payload_argument = at }
                else
                    .{ .application = call.span },
                .fallback_constructor => blk: {
                    const view = self.facts.table.view();
                    if (view.fallbackPayload(receiver)) |payload| {
                        const shape = view.desc(payload);
                        if (shape == .result or shape == .typed_result) {
                            if (self.requirementArgumentSpan(requirement.types.receiver, scheme.params, expression, args, named)) |at| {
                                break :blk .{ .payload_argument = at };
                            }
                        }
                    }
                    break :blk .{ .application = call.span };
                },
                .guarded_optional, .copied_storage, .list_index, .slice, .text_slice, .loop_item, .extrema_source, .shape_source, .integer_arithmetic, .result_part, .map_lookup, .map_key_list => .{ .application = call.span },
                .callback => unreachable,
            };
            if (requirement.selection == .field and requirement.selection.field.access == .read and
                try self.provenCallField(receiver, field_type, requirement, scheme.params, expression, args, named)) continue;
            if (requirement.selection == .present_payload and receiver == .null and
                self.facts.table.desc(field_type) == .variable and self.canCloseNullPresencePayload(info, requirement.types.receiver, requirement.types.field_type))
            {
                try self.unifyTypes(field_type, .null, call.span);
                continue;
            }
            if ((requirement.selection == .slice or requirement.selection == .text_slice) and receiver == .bytes and self.sliceHasPathOperand(info, requirement.types.field_type)) {
                try self.rejectSlicePathOperand(.int, call.span);
                return .poison;
            }
            if (!try self.resolveProjection(requirement, receiver, field_type, site)) return .poison;
        }
        if (rejected_permission) {
            self.facts.funcs[call.owner.?].rejected_callback_permission = true;
            const message = "callable effect permission is outside its checked scheme";
            try self.err("check.local-inference", message, call.span, message);
            return .poison;
        }
        if (effect_targets.items.len != 0) {
            try self.callback_effects.put(self.arena, expression, .{
                .wrapper = call.callee,
                .span = call.span,
                .targets = effect_targets.items,
            });
        }
        return self.solver.substitute(result, &.{}, &.{});
    }

    fn applicationType(self: *Checker, template: Type, variables: []const Type, arguments: []const Type) error{OutOfMemory}!Type {
        const applied = try self.solver.substitute(template, variables, arguments);
        return self.solver.substitute(applied, &.{}, &.{});
    }

    fn rejectCopiedStorage(self: *Checker, source: Type, replacement: Type, at: Span) error{OutOfMemory}!bool {
        const message = try self.diags.fmt("callable application requirement failed: storage requires {s}, found {s}", .{
            try self.typeName(source), try self.typeName(replacement),
        });
        try self.err("check.type-mismatch", message, at, message);
        return false;
    }

    fn forwardCallbackRequirement(self: *Checker, call: GenericCall, requirement: ProjectionRequirement) error{OutOfMemory}!CallbackForwarding {
        const owner = &self.facts.funcs[call.owner orelse return .direct];
        if (owner.signature != .active) return .direct;
        const callee = &self.facts.funcs[call.callee];
        const variables = callee.scheme.?.variables;
        const receiver = try self.applicationType(requirement.types.receiver, variables, call.arguments);
        if (self.facts.table.desc(receiver) != .variable) return .direct;
        const forwarded_parameter = for (owner.params) |parameter| {
            if (self.solver.resolve(parameter) == receiver) break true;
        } else false;
        if (!forwarded_parameter) return .direct;
        if (callee.decl.kind == .proc and callee.declared != null) {
            try self.unsupported(call.span, "forwarding a callback through an explicit callee effect contract");
            return .refused;
        }
        const callback = requirement.selection.callback;
        var forwarded = requirement;
        forwarded.span = call.span;
        forwarded.types = .{
            .receiver = receiver,
            .field_type = try self.applicationType(requirement.types.field_type, variables, call.arguments),
        };
        if (callback.argument) |argument| {
            forwarded.selection.callback.argument = try self.applicationType(argument, variables, call.arguments);
        }
        if (callback.use == .proc_tail) {
            forwarded.selection.callback.use = .{ .proc_tail = try self.applicationType(callback.use.proc_tail, variables, call.arguments) };
        }
        try owner.projection_requirements.append(self.arena, forwarded);
        return if (callee.decl.kind == .proc and owner.declared != null) .effect_outside_scheme else .forwarded;
    }

    fn callbackArguments(self: *Checker, instantiations: *CallbackInstantiations, receiver: Type, callback: *const FuncInfo, span: Span) error{OutOfMemory}![]const Type {
        const scheme = callback.scheme orelse return &.{};
        const entry = try instantiations.getOrPut(self.arena, self.solver.resolve(receiver));
        if (!entry.found_existing) {
            const arguments = try self.arena.alloc(Type, scheme.variables.len);
            for (arguments) |*argument| argument.* = try self.solver.fresh(span);
            entry.value_ptr.* = arguments;
        }
        return entry.value_ptr.*;
    }

    fn callbackArgumentMismatch(self: *Checker, callback: *const FuncInfo, arguments: []const Type, actual: Type, at: Span) error{OutOfMemory}!?Type {
        const variables = if (callback.scheme) |scheme| scheme.variables else &.{};
        const template = try self.solver.substitute(callback.params[0], variables, arguments);
        const expected = try self.solver.substitute(template, &.{}, &.{});
        if (self.facts.table.isOpen(expected)) {
            const outcome = try self.solver.unify(expected, actual, at);
            return if (outcome == .conflict) outcome.conflict.expected else null;
        }
        return if (self.facts.table.assignable(actual, expected)) null else expected;
    }

    fn callbackTypeMismatch(self: *Checker, span: Span, expected: []const u8, actual: Type) error{OutOfMemory}!void {
        const message = try self.diags.fmt("callable application requirement failed: expected `{s}`, found `{s}`", .{ expected, try self.typeName(actual) });
        try self.err("check.callable-mismatch", message, span, message);
    }

    fn resolveCallbackRequirement(self: *Checker, call: GenericCall, requirement: ProjectionRequirement, instantiations: *CallbackInstantiations, effect_targets: *std.ArrayList(u32)) error{OutOfMemory}!bool {
        const variables = self.facts.funcs[call.callee].scheme.?.variables;
        const argument = if (requirement.selection.callback.argument) |input|
            try self.applicationType(input, variables, call.arguments)
        else
            null;
        const receiver = try self.applicationType(requirement.types.receiver, variables, call.arguments);
        if (receiver == .poison or argument == .poison) return false;
        const descriptor = self.facts.table.desc(receiver);
        if (descriptor != .function_ref) {
            try self.unsupported(call.span, "an argument whose callable target is not statically known");
            return false;
        }
        const callback = &self.facts.funcs[descriptor.function_ref];
        const argument_count: usize = @intFromBool(argument != null);
        const named = requirement.selection.callback.expression.kind.call.named;
        const filled = if (named.len == 0) 0 else for (callback.decl.params, 0..) |param, index| {
            if (std.mem.eql(u8, param.name, named[0].name)) break index;
        } else {
            const message = try self.diags.fmt("callable application requirement failed: unknown named parameter `{s}`", .{named[0].name});
            try self.err("check.callable-mismatch", message, call.span, message);
            return false;
        };
        if (callback.decl.params.len > argument_count) {
            const missing = callback.decl.params[if (argument_count == 1 and filled == 0) 1 else 0];
            if (missing.default != null or missing.rest) {
                try self.unsupported(call.span, "an omitted callback default or rest argument");
                return false;
            }
            const message = try self.diags.fmt("callable application requirement failed: missing required parameter `{s}`", .{missing.name});
            try self.err("check.callable-mismatch", message, call.span, message);
            return false;
        }
        if (argument_count > callback.decl.params.len) {
            const message = "callable application requirement failed: too many positional arguments";
            try self.err("check.callable-mismatch", message, call.span, message);
            return false;
        }
        if (argument != null and (callback.decl.params[0].rest or self.facts.table.isOpen(argument.?))) {
            try self.unsupported(call.span, "this inferred callback signature");
            return false;
        }
        const arguments = try self.callbackArguments(instantiations, requirement.types.receiver, callback, call.span);
        if (argument) |actual| {
            if (try self.callbackArgumentMismatch(callback, arguments, actual, call.span)) |parameter| {
                try self.callbackTypeMismatch(call.span, try self.typeName(parameter), actual);
                return false;
            }
        }
        if (callback.decl.kind == .proc) {
            const wrapper = self.facts.funcs[call.callee];
            if (wrapper.decl.kind == .pure) {
                const message = "callable application requirement failed: requires a pure callable, found a proc callable";
                try self.err("check.callable-mismatch", message, call.span, message);
                return false;
            }
            if (wrapper.callbackEffectBound()) |allowed| {
                if (callback.declared) |effects| {
                    if (!effects.subsetOf(allowed)) {
                        try self.callbackEffectViolation(call.span);
                        return false;
                    }
                }
            }
        }
        const callback_variables = if (callback.scheme) |scheme| scheme.variables else &.{};
        if (callback.scheme != null) for (callback.operator_requirements.items) |template| {
            const applied = try self.substituteOperatorRequirement(template, callback_variables, arguments);
            const operation = try self.substituteOperatorRequirement(applied, &.{}, &.{});
            if (operation.status(self.facts.table) == .open) {
                try self.unsupported(call.span, "an operation left open by a generic callback");
                return false;
            }
            const display = operation.display;
            if (display.value != .poison and !self.displayFits(display.value, display.guarded)) {
                try self.callbackTypeMismatch(call.span, "<type needs an annotation>", display.value);
                return false;
            }
        };
        const callback_result = try self.solver.substitute(callback.ret, callback_variables, arguments);
        const resolved_result = if (callback.has_checked_unit_completion)
            try self.facts.table.result(self.arena, .unit)
        else
            try self.solver.substitute(callback_result, &.{}, &.{});
        const use = requirement.selection.callback.use;
        const result_desc = self.facts.table.desc(resolved_result);
        if (use == .proc_statement) {
            const wrapper = self.facts.table.desc(self.facts.funcs[call.callee].ret);
            if (result_desc == .typed_result and wrapper == .result and
                (self.facts.funcs[call.callee].decl.ret != null or
                    (result_desc.typed_result.failure != .str and self.facts.table.desc(result_desc.typed_result.failure) != .error_family)))
            {
                try self.unsupported(call.span, "inferred mixed Result failure types");
                return false;
            }
            if (wrapper == .typed_result and self.facts.funcs[call.callee].inferred_failure == .ordinary) {
                try self.unsupported(call.span, "inferred mixed Result failure types");
                return false;
            }
            if (wrapper == .typed_result and !self.facts.table.isOpen(self.facts.funcs[call.callee].ret) and
                (result_desc == .result or (result_desc == .typed_result and result_desc.typed_result.failure != wrapper.typed_result.failure)))
            {
                try self.unsupported(call.span, "inferred mixed Result failure types");
                return false;
            }
            if (self.facts.funcs[call.callee].inferred_failure == .string and result_desc == .result) {
                try self.unsupported(call.span, "inferred mixed Result failure types");
                return false;
            }
        }
        if ((use == .value and (result_desc == .result or result_desc == .typed_result)) or
            ((use == .propagation or use == .proc_tail) and result_desc == .typed_result))
        {
            try self.unsupported(call.span, "a Result-returning inferred callback");
            return false;
        }
        if (self.facts.table.isOpen(resolved_result)) {
            try self.unsupported(call.span, "a callback result left unbound by a concrete call");
            return false;
        }
        if (use == .proc_statement and (result_desc == .result or result_desc == .typed_result) and (if (result_desc == .result) result_desc.result else result_desc.typed_result.item) != .unit) {
            try self.callbackTypeMismatch(call.span, "Unit", if (result_desc == .result) result_desc.result else result_desc.typed_result.item);
            return false;
        }
        const expected: ?[]const u8 = switch (use) {
            .value, .proc_tail => null,
            .pure_statement => if (resolved_result == .unit) null else "Unit",
            .proc_statement => if (result_desc == .result or result_desc == .typed_result) null else "Result[Unit, <type needs an annotation>]",
            .propagation => if (result_desc == .result) null else "Result[<type needs an annotation>, <type needs an annotation>]",
        };
        if (expected) |expected_type| {
            try self.callbackTypeMismatch(call.span, expected_type, resolved_result);
            return false;
        }
        const result = try self.solver.substitute(requirement.types.field_type, variables, call.arguments);
        try self.unifyTypes(result, resolved_result, call.span);
        if (use == .proc_tail) {
            const success = try self.solver.substitute(use.proc_tail, variables, call.arguments);
            try self.unifyTypes(success, if (result_desc == .result) result_desc.result else resolved_result, call.span);
        }
        if (callback.decl.kind == .proc and std.mem.indexOfScalar(u32, effect_targets.items, descriptor.function_ref) == null) {
            try effect_targets.append(self.arena, descriptor.function_ref);
        }
        return true;
    }

    fn ordinaryErrorField(self: *Checker, name: []const u8) error{OutOfMemory}!?Type {
        if (std.mem.eql(u8, name, "message")) return .str;
        if (!std.mem.eql(u8, name, "errno")) return null;
        const field_type = try self.facts.table.optional(self.arena, .int);
        return field_type;
    }

    fn resolveProjection(self: *Checker, requirement: ProjectionRequirement, receiver: Type, expected: Type, site: ProjectionSite) error{OutOfMemory}!bool {
        if (receiver == .poison or expected == .poison) return true;
        const at = switch (site) { .declaration, .application, .write_argument, .payload_argument => |span| span };
        if (requirement.selection == .present_payload) return self.resolvePresentPayload(receiver, expected, at, site);
        if (requirement.selection == .result_part) {
            const part = requirement.selection.result_part;
            const item = switch (self.facts.table.desc(receiver)) {
                .result => |value| if (part == .success) value else try self.facts.table.errorValue(self.arena),
                .typed_result => |result| if (part == .success) result.item else result.failure,
                else => {
                    try self.unsupported(at, "an inferred match subject without a Result type");
                    return false;
                },
            };
            try self.unifyTypes(expected, item, at);
            return true;
        }
        if (requirement.selection == .map_lookup) {
            const key = try self.solver.substitute(requirement.selection.map_lookup, &.{}, &.{});
            if (key == .poison) return true;
            const descriptor = self.facts.table.desc(receiver);
            if (descriptor == .map) {
                const map = descriptor.map;
                if (self.facts.table.desc(key) == .variable or self.mapKeyFits(map.key, key)) {
                    if (self.facts.table.desc(key) == .variable) try self.unifyTypes(map.key, key, at);
                    if (!self.facts.table.isOpen(expected) and !self.facts.table.assignable(map.value, expected)) {
                        const message = try self.diags.fmt("callable application requirement failed: wrapper requires {s}, found {s}", .{
                            try self.typeName(expected), try self.typeName(map.value),
                        });
                        try self.err("check.type-mismatch", message, at, message);
                        return false;
                    }
                    try self.unifyTypes(expected, map.value, at);
                    return true;
                }
                if (map.key == .uint) {
                    const message = try self.diags.fmt("callable application requirement failed: indexing is not defined for {s} with key Some({s})", .{
                        try self.typeName(receiver), try self.typeName(key),
                    });
                    try self.err("check.index-type", message, at, message);
                    return false;
                }
            } else if (descriptor == .list and key == .int) {
                try self.unsupported(at, "an inferred List get used as a Result value");
                return false;
            }
            const message = try self.diags.fmt("callable application requirement failed: get has no canonical result for {s}", .{try self.typeName(receiver)});
            try self.err("check.callable-mismatch", message, at, message);
            return false;
        }
        if (requirement.selection == .map_key_list) {
            if (self.facts.table.view().keysItem(receiver)) |item| {
                try self.unifyTypes(expected, item, at);
                return true;
            }
            const message = try self.diags.fmt("callable application requirement failed: keys has no canonical result for {s}", .{try self.typeName(receiver)});
            try self.err("check.callable-mismatch", message, at, message);
            return false;
        }
        if (requirement.selection == .guarded_optional) {
            try self.unifyTypes(expected, receiver, at);
            return true;
        }
        if (requirement.selection == .fallback_constructor) {
            const view = self.facts.table.view();
            if (view.fallbackPayload(receiver)) |payload| {
                const result = view.desc(payload);
                const item: ?Type = switch (result) {
                    .result => |value| value,
                    .typed_result => |typed| typed.item,
                    else => null,
                };
                if (item) |success| {
                    const fallback = requirement.selection.fallback_constructor;
                    if (view.assignable(fallback, success)) {
                        try self.unifyTypes(expected, payload, at);
                        return true;
                    }
                    const found = if (result == .result)
                        try self.facts.table.result(self.arena, fallback)
                    else
                        try self.facts.table.typedResult(self.arena, fallback, result.typed_result.failure);
                    const prefix = if (site == .payload_argument) "wrapper argument relationship failed: " else "callable application requirement failed: ";
                    const message = try self.diags.fmt("{s}fallback requires {s}, found {s}", .{ prefix, try self.typeName(payload), try self.typeName(found) });
                    try self.err("check.result-fallback", message, at, message);
                    return false;
                }
            }
            const message = "generic call instantiation failed: wrapper relationship has no complete call evidence";
            try self.err("check.local-inference", message, at, message);
            return false;
        }
        if (requirement.selection == .copied_storage) {
            const copied = requirement.selection.copied_storage;
            const replacements = copied.writes.items;
            const first = replacements[0];
            const view = self.facts.table.view();
            const write_payload = for (replacements) |replacement| {
                if (replacement != .null) break view.present(replacement);
            } else .null;
            if (write_payload == .null) {
                if (!view.assignable(.null, receiver)) return self.rejectCopiedStorage(receiver, .null, at);
                try self.unifyTypes(expected, receiver, at);
                return true;
            }
            const source = view.desc(view.present(receiver));
            if (source == .result or source == .typed_result) {
                for (replacements) |replacement| {
                    if (!view.assignable(replacement, receiver)) return self.rejectCopiedStorage(receiver, replacement, at);
                }
                try self.unifyTypes(expected, receiver, at);
                return true;
            }
            if (copiedCollection(view, write_payload) or view.isRecord(write_payload)) {
                const shared_type = for (replacements) |replacement| {
                    if (replacement != .null and view.present(replacement) != write_payload) break false;
                } else true;
                const compatible_record = view.present(receiver) == write_payload or
                    (receiver == .null and (copied.nullable_storage_bound orelse write_payload) == write_payload);
                if (shared_type and (copiedCollection(view, write_payload) or compatible_record)) {
                    const storage = if (receiver == .null) try self.facts.table.optional(self.arena, copied.nullable_storage_bound orelse write_payload) else receiver;
                    for (replacements) |replacement| {
                        if (!self.facts.table.assignable(replacement, storage)) return self.rejectCopiedStorage(receiver, replacement, at);
                    }
                    try self.unifyTypes(expected, storage, at);
                    return true;
                }
            }
            var signed = false;
            const integers = for (replacements) |replacement| {
                if (replacement == .null and view.assignable(.null, receiver)) continue;
                const present = view.present(replacement);
                if (present != .int and present != .uint) break false;
                if (view.isOptional(replacement) and replacement != receiver and receiver != .null) break false;
                signed = signed or present == .int;
            } else true;
            if (integers) {
                const input = view.present(receiver);
                const storage = if (receiver == .null)
                    try self.facts.table.optional(self.arena, if (copied.null_requires_uint or !signed) .uint else .int)
                else if (input == .int or input == .uint)
                    receiver
                else
                    return self.rejectCopiedStorage(receiver, first, at);
                try self.unifyTypes(expected, storage, at);
                return true;
            }
            const record = first;
            for (replacements[1..]) |replacement| {
                if (replacement == record) continue;
                const incompatible_lists = view.isList(record) and view.isList(replacement) and
                    !view.assignable(record, replacement) and !view.assignable(replacement, record);
                const incompatible_records = view.isRecord(record) and view.isRecord(replacement) and
                    sameFieldNames(view, record, replacement) and !view.recordNumericEquality(record, replacement);
                if (incompatible_lists or incompatible_records) {
                    const conflict = if (view.present(receiver) == record) replacement else record;
                    return self.rejectCopiedStorage(receiver, conflict, at);
                }
                try self.unsupported(at, "copied storage with different replacement types");
                return false;
            }
            if (!view.isRecord(record)) {
                try self.unsupported(at, "copied storage with a nonrecord replacement");
                return false;
            }
            const input = view.present(receiver);
            if (receiver == .null or input == record) {
                const payload = if (receiver == .null) copied.nullable_storage_bound orelse record else record;
                if (record != payload and !view.recordWidthFits(record, payload)) return self.rejectCopiedStorage(receiver, first, at);
                const storage = if (receiver == .null) try self.facts.table.optional(self.arena, payload) else receiver;
                try self.unifyTypes(expected, storage, at);
                return true;
            }
            if (view.isRecord(input)) {
                if (sameFieldNames(view, input, record) and !view.recordNumericEquality(input, record)) {
                    return self.rejectCopiedStorage(receiver, record, at);
                }
                try self.unsupported(at, "copied storage with different record shapes");
                return false;
            }
            return self.rejectCopiedStorage(receiver, first, at);
        }
        if (requirement.selection == .integer_arithmetic) {
            const arithmetic = requirement.selection.integer_arithmetic;
            const result: ?Type = switch (receiver) {
                .int, .uint => .int,
                .duration => if (arithmetic.operation == .multiply or
                    (arithmetic.operation == .divide and arithmetic.inferred_operand == .left)) .duration else null,
                else => null,
            };
            if (result) |ty| {
                try self.unifyTypes(expected, ty, at);
                return true;
            }
            const operand = try self.typeName(receiver);
            const sides: [2][]const u8 = if (arithmetic.inferred_operand == .left) .{ operand, "Int" } else .{ "Int", operand };
            const operation = switch (arithmetic.operation) { .multiply => "Multiply", .divide => "Divide", .remainder => "Remainder" };
            const message = try self.diags.fmt("callable application requirement failed: {s} is not defined for {s} and {s}", .{ operation, sides[0], sides[1] });
            try self.err("check.operator-type", message, at, message);
            return false;
        }
        if (requirement.selection == .shape_source) {
            const item = self.sumSourceItem(receiver) orelse {
                try self.unsupported(at, "this shape stage input");
                return false;
            };
            _ = try self.facts.table.list(self.arena, item);
            try self.unifyTypes(expected, item, at);
            return true;
        }
        if (requirement.selection == .loop_item and receiver == .bytes) {
            try self.unifyTypes(expected, .int, at);
            return true;
        }
        if (requirement.selection == .loop_item or requirement.selection == .extrema_source) {
            const descriptor = self.facts.table.desc(receiver);
            if (descriptor == .list) {
                try self.unifyTypes(expected, descriptor.list, at);
                return true;
            }
            if (requirement.selection == .extrema_source and descriptor == .stream) {
                try self.unifyTypes(expected, descriptor.stream, at);
                return true;
            }
            const reason = if (requirement.selection == .loop_item) "iteration over an inferred type" else "the `|>` operator";
            try self.unsupported(at, reason);
            return false;
        }
        if (requirement.selection == .slice or requirement.selection == .text_slice) {
            if (requirement.selection == .text_slice and receiver != .bytes) {
                if (site == .declaration) {
                    const message = try self.diags.fmt("no conversion from {s} to Str", .{try self.typeName(receiver)});
                    try self.err("check.conversion", message, at, message);
                } else {
                    const message = try self.diags.fmt("callable application requirement failed: operation requires Bytes, found {s}", .{try self.typeName(receiver)});
                    try self.err("check.operator-type", message, at, message);
                }
                return false;
            }
            if (try self.sliceResult(receiver)) |result| {
                try self.unifyTypes(expected, result, at);
                return true;
            }
            const message = try self.diags.fmt("callable application requirement failed: slicing is not defined for {s} with key None", .{try self.typeName(receiver)});
            try self.err("check.slice-type", message, at, message);
            return false;
        }
        if (requirement.selection == .list_index) {
            if (self.isList(receiver)) {
                try self.unifyTypes(expected, self.itemOf(receiver), at);
                return true;
            }
            if (self.facts.table.desc(receiver) == .map) {
                const key = self.facts.table.desc(receiver).map.key;
                if (self.mapKeyFits(key, .int)) {
                    try self.unsupported(at, "indexing an inferred Map");
                } else {
                    const message = try self.diags.fmt("callable application requirement failed: operation requires {s}, found Int", .{try self.typeName(key)});
                    try self.err("check.operator-type", message, at, message);
                }
                return false;
            }
            const message = try self.diags.fmt("callable application requirement failed: indexing is not defined for {s} with key Some(Int)", .{try self.typeName(receiver)});
            try self.err("check.index-type", message, at, message);
            return false;
        }
        const member = requirement.selection.field;
        const prefix = if (site == .application) "callable application requirement failed: " else "";
        const view = self.facts.table.view();
        const record = view.isRecord(receiver);
        const index = if (record) view.field(receiver, member.name) else null;
        const receiver_desc = view.desc(receiver);
        const fieldless_error = receiver_desc == .error_family and receiver_desc.error_family.variants.len == 1 and receiver_desc.error_family.variants[0].implicit_message;
        const error_field = if ((receiver_desc == .failure or fieldless_error) and member.access == .read) try self.ordinaryErrorField(member.name) else null;
        const actual: Type = if (error_field) |field| field else if (receiver == .erased_record and member.access == .read) .any else if (index) |field|
            view.desc(receiver).record[field].ty
        else {
            if (site == .write_argument and member.access == .write) {
                if (record and !member.access.write.nested) {
                    const message = try self.diags.fmt("unknown field `{s}` on known record type", .{member.name});
                    try self.err("check.unknown-field", message, at, "unknown field on known record type");
                } else {
                    const label = try self.diags.fmt("expected a record with field `{s}`, found {s}", .{ member.name, try self.typeName(receiver) });
                    try self.err("check.type-mismatch", "inferred types disagree", at, label);
                }
                return false;
            }
            const message = if (record)
                try self.diags.fmt("{s}unknown field `{s}` on Record", .{ prefix, member.name })
            else
                try self.diags.fmt("{s}field `{s}` is not defined for {s}", .{ prefix, member.name, try self.typeName(receiver) });
            try self.err(if (record) "check.unknown-field" else "check.field-access", message, at, message);
            return false;
        };
        if (!self.facts.table.isOpen(expected) and view.assignable(actual, expected)) return true;
        const outcome = try self.solver.unify(expected, actual, at);
        if (outcome == .conflict) {
            const conflict = outcome.conflict;
            const message = try self.diags.fmt("{s}field projection requires {s}, found {s}", .{ prefix, try self.typeName(conflict.expected), try self.typeName(conflict.found) });
            try self.err("check.type-mismatch", message, at, message);
            return false;
        }
        return true;
    }

    fn canCloseNullPresencePayload(self: *Checker, info: FuncInfo, subject: Type, payload: Type) bool {
        const root = self.solver.resolve(payload);
        if (self.solver.occurs(root, info.ret)) return false;
        var constrained = false;
        for (info.callProjections()) |requirement| {
            if (self.solver.occurs(root, requirement.types.receiver)) return false;
            if (requirement.selection != .copied_storage) continue;
            const guard = requirement.selection.copied_storage.when_present orelse continue;
            constrained = constrained or self.solver.resolve(guard) == self.solver.resolve(subject);
        }
        for (info.callOperators()) |requirement| {
            const value = switch (requirement) {
                .display => |display| display.value,
                .store => |store| if (store.kind == .nullable_local) store.value else return false,
                else => return false,
            };
            if (!self.isPresencePayload(&info, value)) return false;
            if (self.solver.resolve(value) == root) constrained = true;
        }
        return constrained;
    }

    fn resolvePresentPayload(self: *Checker, subject: Type, expected: Type, at: Span, site: ProjectionSite) error{OutOfMemory}!bool {
        if (subject == .null) {
            if (!self.facts.table.isOpen(expected)) return true;
            try self.unsupported(at, "a presence pattern with no inferred payload type");
            return false;
        }
        const actual = self.facts.table.view().present(subject);
        const prefix = if (site == .payload_argument) "wrapper argument relationship failed: " else "callable application requirement failed: ";
        if (actual == .any) {
            const message = try self.diags.fmt("{s}non-null guard source is invalid: DynamicType", .{prefix});
            try self.err("check.callable-mismatch", message, at, message);
            return false;
        }
        if (!self.facts.table.isOpen(expected) and self.facts.table.assignable(actual, expected)) return true;
        const outcome = try self.solver.unify(expected, actual, at);
        if (outcome != .conflict) return true;
        const conflict = outcome.conflict;
        const message = try self.diags.fmt("{s}wrapper requires {s}, found {s}", .{ prefix, try self.typeName(conflict.expected), try self.typeName(conflict.found) });
        try self.err("check.callable-mismatch", message, at, message);
        return false;
    }

    fn substituteOperatorRequirement(self: *Checker, requirement: OperatorRequirement, variables: []const Type, replacements: []const Type) error{OutOfMemory}!OperatorRequirement {
        return switch (requirement) {
            .binary => |binary| .{ .binary = .{
                .kind = binary.kind,
                .left = try self.solver.substitute(binary.left, variables, replacements),
                .right = try self.solver.substitute(binary.right, variables, replacements),
            } },
            .negation => |negation| .{ .negation = .{
                .operand = try self.solver.substitute(negation.operand, variables, replacements),
                .source = negation.source,
            } },
            .map_key => |key_check| .{ .map_key = .{
                .map = try self.solver.substitute(key_check.map, variables, replacements),
                .key = try self.solver.substitute(key_check.key, variables, replacements),
                .span = key_check.span,
            } },
            .display => |display| .{ .display = .{
                .value = try self.solver.substitute(display.value, variables, replacements),
                .span = display.span,
                .form = display.form,
                .guarded = display.guarded,
            } },
            .store => |store| .{ .store = .{
                .destination = try self.solver.substitute(store.destination, variables, replacements),
                .value = try self.solver.substitute(store.value, variables, replacements),
                .span = store.span,
                .kind = store.kind,
                .when_present = if (store.when_present) |guard| try self.solver.substitute(guard, variables, replacements) else null,
            } },
            .guarded_field => |field| .{ .guarded_field = .{
                .field_type = try self.solver.substitute(field.field_type, variables, replacements),
                .declared = field.declared,
                .span = field.span,
            } },
            .fallback => |fallback| .{ .fallback = .{
                .value = try self.solver.substitute(fallback.value, variables, replacements),
                .default_type = fallback.default_type,
                .span = fallback.span,
                .projected = fallback.projected,
                .guarded_sibling = fallback.guarded_sibling,
                .declared_result = fallback.declared_result,
                .unsigned_return = fallback.unsigned_return,
            } },
            .path_operand => |value| .{ .path_operand = .{
                .value = try self.solver.substitute(value.value, variables, replacements),
                .span = value.span,
            } },
            .receiver_method => |method| .{ .receiver_method = .{
                .receiver = try self.solver.substitute(method.receiver, variables, replacements),
                .method = method.method,
                .span = method.span,
                .guarded = method.guarded,
            } },
            .extrema_item => |value| .{ .extrema_item = .{
                .item = try self.solver.substitute(value.item, variables, replacements),
                .stage = value.stage,
                .inferred_literal_operands = value.inferred_literal_operands,
            } },
            .reduce_value => |value| .{ .reduce_value = .{
                .item = try self.solver.substitute(value.item, variables, replacements),
                .stage = value.stage,
                .mode = value.mode,
            } },
            .collect_item => |value| .{ .collect_item = .{
                .item = try self.solver.substitute(value.item, variables, replacements),
                .span = value.span,
                .kind = value.kind,
            } },
            .sum => |sum| .{ .sum = .{
                .value = try self.solver.substitute(sum.value, variables, replacements),
                .shape = sum.shape,
                .stage = sum.stage,
            } },
            .table_rows => |rows| .{ .table_rows = .{
                .value = try self.solver.substitute(rows.value, variables, replacements),
                .shape = rows.shape,
                .stage = rows.stage,
            } },
            .pipeline_key => |key| .{ .pipeline_key = .{
                .item = try self.solver.substitute(key.item, variables, replacements),
                .span = key.span,
                .domain = key.domain,
            } },
            .byte_at => |byte| .{ .byte_at = .{
                .receiver = try self.solver.substitute(byte.receiver, variables, replacements),
                .index = try self.solver.substitute(byte.index, variables, replacements),
                .span = byte.span,
            } },
        };
    }

    fn checkOperatorRequirement(self: *Checker, requirement: OperatorRequirement, at: Span) error{OutOfMemory}!bool {
        return switch (requirement) {
            .binary => |binary| self.checkBinaryRequirement(binary, at),
            .negation => |negation| self.checkNegationRequirement(negation.operand, at, .application),
            .map_key => |key_check| self.checkMapKeyRequirement(key_check.map, key_check.key, at),
            .display => |display| self.checkDisplayRequirement(display, .{ .application = at }),
            .store => |store| self.checkStoreRequirement(store, at),
            .guarded_field => |field| self.checkGuardedFieldRequirement(field.field_type, field.declared, at),
            .fallback => |fallback| self.checkFallbackRequirement(fallback, .{ .application = at }),
            .path_operand => |value| self.checkPathOperand(value.value, at),
            .receiver_method => |method| self.checkReceiverMethod(method.receiver, method.method, at, method.guarded),
            .byte_at => |byte| self.checkByteAtRequirement(byte.receiver, byte.index, at),
            .pipeline_key => |key| self.checkPipelineKey(key.domain, key.item, at, .application),
            .table_rows => |rows| self.checkTableRows(rows, .{ .application = .{ .call = at } }),
            .sum => |sum| self.checkSum(sum, .{ .application = .{ .call = at } }),
            .collect_item => |value| if (value.kind == .delegation) true else self.checkCollectItem(value.item, at, .application),
            .extrema_item => |value| self.checkExtremaItem(value.item, at, .application, value.inferred_literal_operands),
            .reduce_value => |value| self.checkReduceValue(value.item, value.mode, at, .application),
        };
    }

    fn checkPathOperand(self: *Checker, value: Type, at: Span) error{OutOfMemory}!bool {
        if (value == .str or value == .bytes or value == .poison) return true;
        const message = try self.diags.fmt("{s} cannot be used here: the generic parameter it is bound to is used as a Path operand, which must be Str or Bytes", .{try self.typeName(value)});
        try self.err("check.type-mismatch", message, at, message);
        return false;
    }

    fn recordNullableStore(self: *Checker, store: StoreRequirement) error{OutOfMemory}!bool {
        const function = self.ctx.func orelse return false;
        const info = &self.facts.funcs[function];
        if (info.signature != .active or self.facts.table.desc(store.value) != .variable or self.facts.table.isOpen(store.destination) or
            (store.kind != .nullable_parameter and self.facts.table.view().present(store.destination) == .uint))
        {
            return false;
        }
        const guard = if ((store.kind == .nullable_parameter or store.kind == .nullable_branch) and self.scoped_null_guard != null and self.scoped_null_guard.?.function == function)
            self.scoped_null_guard
        else
            null;
        for (self.narrowings.items) |fact| {
            if (fact.state != .inferred_present) continue;
            if (guard == null or self.solver.resolve(guard.?.source) != self.solver.resolve(fact.declared)) return false;
        }
        var requirement = store;
        if (guard) |scope| {
            requirement.when_present = scope.source;
            try self.facts.null_guard_tests.put(self.arena, scope.condition, scope.comparison);
        }
        try info.operator_requirements.append(self.arena, .{ .store = requirement });
        return true;
    }

    fn recordUnsignedStore(self: *Checker, value: Type, at: Span) error{OutOfMemory}!bool {
        const function = self.ctx.func orelse return false;
        const info = &self.facts.funcs[function];
        if (info.signature != .active) return false;
        for (info.projection_requirements.items) |requirement| {
            if (requirement.selection != .integer_arithmetic or requirement.selection.integer_arithmetic.operation == .multiply or
                self.solver.resolve(requirement.types.field_type) != self.solver.resolve(value)) continue;
            try info.operator_requirements.append(self.arena, .{ .store = .{
                .destination = .uint, .value = value, .span = at, .kind = .unsigned_local,
            } });
            return true;
        }
        return false;
    }

    fn checkStoreRequirement(self: *Checker, store: StoreRequirement, at: Span) error{OutOfMemory}!bool {
        if (store.when_present == .null and store.kind != .unsigned_local) return true;
        const view = self.facts.table.view();
        if (view.assignable(store.value, store.destination)) return true;
        switch (store.kind) {
            .unsigned_local => {
                if (store.value == .int) return true;
                const message = try self.diags.fmt("callable application requirement failed: operation requires Int, found {s}", .{try self.typeName(store.value)});
                try self.err("check.operator-type", message, at, message);
            },
            .field => {
                if (view.recordUintConvertible(store.value, store.destination) or (store.destination == .uint and store.value == .int)) return true;
                const message = try self.diags.fmt("callable application requirement failed: storage requires {s}, found {s}", .{ try self.typeName(store.destination), try self.typeName(store.value) });
                try self.err("check.type-mismatch", message, at, message);
            },
            .nullable_local, .nullable_parameter, .nullable_branch => {
                const expected = view.present(store.destination);
                const found = view.present(store.value);
                if (store.kind == .nullable_parameter and expected == .uint and store.value == .int) return true;
                if ((expected == .int and found == .uint) or (expected == .uint and found == .int)) {
                    try self.unsupported(at, "numeric conversion of an inferred value in nullable storage");
                    return false;
                }
                const message = try self.diags.fmt("callable application requirement failed: expected `{s}`, found `{s}`", .{ try self.typeName(expected), try self.typeName(found) });
                try self.err("check.callable-mismatch", message, at, message);
            },
        }
        return false;
    }

    fn refineGuardedField(self: *Checker, expression: *const ast.Expr, field_type: Type, expected: Type) error{OutOfMemory}!bool {
        const field = unparen(expression);
        if (field.kind != .field or !try self.inferredPresence(expression)) return false;
        const function = self.ctx.func.?;
        try self.facts.funcs[function].operator_requirements.append(self.arena, .{ .guarded_field = .{
            .field_type = field_type,
            .declared = expected,
            .span = expression.span,
        } });
        self.facts.types[field.id] = expected;
        self.facts.types[expression.id] = expected;
        return true;
    }

    fn checkGuardedFieldRequirement(self: *Checker, field_type: Type, declared: Type, at: Span) error{OutOfMemory}!bool {
        if (field_type == .poison or declared == .poison) return true;
        if (field_type == .null) {
            try self.unsupported(at, "an inferred field with no payload type");
            return false;
        }
        const view = self.facts.table.view();
        const payload = view.present(field_type);
        if (view.assignable(payload, declared)) {
            if (view.isOptional(field_type) and payload != declared) {
                try self.unsupported(at, "a guarded field payload with a different binding type");
                return false;
            }
            return true;
        }
        try self.mismatch(at, declared, payload);
        return false;
    }

    fn fallbackOnGuardedSibling(self: *Checker, expr: *const ast.Expr) error{OutOfMemory}!bool {
        const field = unparen(expr);
        if (field.kind != .field or try self.inferredPresence(field)) return false;
        const place = (try self.projection(field)) orelse return false;
        for (self.narrowings.items) |fact| {
            if (fact.state == .inferred_present and fact.path.len != 0 and
                std.meta.eql(fact.ref, place.ref) and !samePath(fact.path, place.path)) return true;
        }
        return false;
    }

    fn checkFallbackRequirement(self: *Checker, fallback: FallbackRequirement, site: FallbackSite) error{OutOfMemory}!bool {
        if (fallback.value == .poison) return true;
        const at = switch (site) { .argument, .application, .declaration => |span| span };
        if (site == .declaration and fallback.value == fallback.default_type) {
            try self.unsupported(at, "an inferred fallback source fixed by another requirement");
            return false;
        }
        if (fallback.value == .null) {
            if (!fallback.projected) return true;
            try self.unsupported(at, "an inferred fallback on a field with no payload type");
            return false;
        }
        const view = self.facts.table.view();
        const wrapped = view.fallbackPayload(fallback.value);
        const payload = wrapped orelse fallback.value;
        if (fallback.unsigned_return and payload == .uint and (wrapped != null or !fallback.guarded_sibling)) return true;
        const unsupported_source = (fallback.guarded_sibling or fallback.unsigned_return) and wrapped == null;
        if (!unsupported_source and payload == fallback.default_type) return true;
        if (!unsupported_source and view.assignable(payload, fallback.default_type)) {
            try self.unsupported(at, "an inferred fallback with a different payload type");
            return false;
        }
        if (!unsupported_source and fallback.declared_result and payload != .any) {
            const label = try self.diags.fmt("expected {s}, found {s}", .{ try self.typeName(fallback.default_type), try self.typeName(payload) });
            try self.err("check.type-mismatch", "inferred types disagree", at, label);
            return false;
        }
        const reason = if (unsupported_source or payload == .any)
            try self.diags.fmt("fallback source is invalid: UnsupportedSource({s})", .{try self.typeName(payload)})
        else
            try self.diags.fmt("fallback requires {s}, found {s}", .{ try self.typeName(payload), try self.typeName(fallback.default_type) });
        const message = try self.diags.fmt("{s}{s}", .{
            switch (site) {
                .argument => "wrapper argument relationship failed: ",
                .application => "callable application requirement failed: ",
                .declaration => "",
            },
            reason,
        });
        try self.err("check.result-fallback", message, at, message);
        return false;
    }

    fn checkReceiverMethod(self: *Checker, receiver: Type, method: ReceiverMethod, at: Span, guarded: bool) error{OutOfMemory}!bool {
        const view = self.facts.table.view();
        const present = if (guarded) view.present(receiver) else receiver;
        if ((guarded and receiver == .null) or method.accepts(present, view) or receiver == .poison) return true;
        const message = try self.diags.fmt("callable application requirement failed: {s} has no canonical result for {s}", .{ method.schemeName(), try self.typeName(receiver) });
        try self.err("check.callable-mismatch", message, at, message);
        return false;
    }

    fn inferredMethodResult(self: *Checker, expression: *const ast.Expr) bool {
        const value = unparen(expression);
        if (value.kind == .name) {
            if (self.lookup(value.kind.name)) |binding| return binding.inferred_method_result;
            return false;
        }
        const call = self.facts.generic_calls.get(value.id) orelse return false;
        const info = self.facts.funcs[call.callee];
        const result = self.solver.resolve(info.scheme.?.result);
        if (self.facts.table.desc(result) != .variable) return false;
        for (info.operator_requirements.items) |requirement| {
            if (requirement != .receiver_method) continue;
            const operation = requirement.receiver_method;
            if (operation.method.preservesReceiver() and self.solver.resolve(operation.receiver) == result) return true;
        }
        return false;
    }

    fn checkByteAtRequirement(self: *Checker, receiver: Type, index: Type, at: Span) error{OutOfMemory}!bool {
        if (receiver == .poison or index == .poison or ((receiver == .str or receiver == .bytes) and index == .int)) return true;
        const message = try self.diags.fmt("callable application requirement failed: byte_at has no canonical result for {s}", .{try self.typeName(receiver)});
        try self.err("check.callable-mismatch", message, at, message);
        return false;
    }

    const DisplaySite = union(enum) { argument: Span, application: Span };

    fn recordDisplayRequirement(self: *Checker, expression: *const ast.Expr, value: Type, form: @FieldType(DisplayRequirement, "form")) error{OutOfMemory}!void {
        const info = &self.facts.funcs[self.ctx.func.?];
        const guarded = self.isPresencePayload(info, value) or try self.inferredPresence(expression);
        if (guarded) try self.facts.guarded_displays.put(self.arena, expression.id, {});
        try info.operator_requirements.append(self.arena, .{
            .display = .{ .value = value, .span = expression.span, .form = form, .guarded = guarded },
        });
    }

    fn isPresencePayload(self: *const Checker, info: *const FuncInfo, value: Type) bool {
        const root = self.solver.resolve(value);
        for (info.callProjections()) |requirement| {
            if (requirement.selection == .present_payload and self.solver.resolve(requirement.types.field_type) == root) return true;
        }
        return false;
    }

    fn displayFits(self: *Checker, value: Type, guarded: bool) bool {
        if (!guarded) return value.isDisplayable();
        return value == .null or self.facts.table.view().present(value).isDisplayable();
    }

    fn checkDisplayRequirement(self: *Checker, display: DisplayRequirement, site: DisplaySite) error{OutOfMemory}!bool {
        if (display.value == .poison or self.displayFits(display.value, display.guarded)) return true;
        const name = try self.typeName(display.value);
        const message = switch (site) {
            .argument => try self.diags.fmt("{s} cannot be used here: the generic parameter it is bound to is used as displayed text", .{name}),
            .application => try self.diags.fmt("callable application requirement failed: field projection requires <type needs an annotation>, found {s}", .{name}),
        };
        const at = switch (site) { .argument, .application => |span| span };
        try self.err("check.type-mismatch", message, at, message);
        return false;
    }

    fn provenCallField(self: *Checker, receiver: Type, expected: Type, requirement: ProjectionRequirement, parameters: []const Type, expression: u32, args: []const *ast.Expr, named: []const ast.NamedArg) error{OutOfMemory}!bool {
        const field = requirement.selection.field.name;
        const view = self.facts.table.view();
        if (!view.isRecord(receiver)) return false;
        const index = view.field(receiver, field) orelse return false;
        const declared = view.desc(receiver).record[index].ty;
        if (!view.isOptional(declared) or view.present(declared) != expected) return false;
        const source = self.requirementArgumentSource(requirement.types.receiver, parameters, expression, args.len) orelse return false;
        const argument = switch (source) {
            .positional => |i| args[i],
            .named => |i| named[i].value,
            else => return false,
        };
        const place = (try self.projection(unparen(argument))) orelse return false;
        if (place.mutable) return false;
        var i = self.narrowings.items.len;
        while (i > 0) {
            i -= 1;
            const fact = self.narrowings.items[i];
            if (std.meta.eql(fact.ref, place.ref) and fact.path.len == place.path.len + 1 and
                std.mem.eql(u8, fact.path[place.path.len], field) and samePath(fact.path[0..place.path.len], place.path))
            {
                return fact.state == .typed and fact.state.typed == expected;
            }
        }
        return false;
    }

    fn requirementArgumentSource(self: *Checker, value: Type, parameters: []const Type, expression: u32, positional_count: usize) ?ArgSource {
        const parameter = for (parameters, 0..) |param, index| {
            if (self.solver.resolve(param) == self.solver.resolve(value)) break index;
        } else return null;
        if (self.facts.call_plans.get(expression)) |plan| return plan[parameter];
        return if (parameter < positional_count) .{ .positional = @intCast(parameter) } else null;
    }

    fn requirementArgumentSpan(self: *Checker, value: Type, parameters: []const Type, expression: u32, args: []const *ast.Expr, named: []const ast.NamedArg) ?Span {
        return switch (self.requirementArgumentSource(value, parameters, expression, args.len) orelse return null) {
            .positional => |index| args[index].span,
            .named => |index| named[index].span,
            .spread_field => |field| args[field.argument].span,
            .default, .callee_default, .empty_collection, .rest => null,
        };
    }

    fn mapKeyFits(self: *Checker, expected: Type, key: Type) bool {
        return (expected == .uint and key == .int) or self.facts.table.assignable(key, expected);
    }

    fn checkMapKeyRequirement(self: *Checker, map: Type, key: Type, at: Span) error{OutOfMemory}!bool {
        if (map == .poison or key == .poison) return true;
        if (self.mapKeyFits(self.facts.table.desc(map).map.key, key)) return true;
        const message = try self.diags.fmt("callable application requirement failed: indexing is not defined for {s} with key Some({s})", .{ try self.typeName(map), try self.typeName(key) });
        try self.err("check.index-type", message, at, message);
        return false;
    }

    fn checkNegationRequirement(self: *Checker, operand: Type, at: Span, site: enum { local, application, forwarded }) error{OutOfMemory}!bool {
        if (operand == .int or operand == .float) return true;
        const message = try self.diags.fmt("{s}NegationOperand does not support {s}", .{
            if (site == .local) "" else "callable application requirement failed: ",
            try self.typeName(operand),
        });
        try self.err(if (site == .forwarded) "check.callable-mismatch" else "check.operator-type", message, at, message);
        return false;
    }

    fn checkBinaryRequirement(self: *Checker, requirement: BinaryRequirement, at: Span) error{OutOfMemory}!bool {
        const left = requirement.left;
        const right = requirement.right;
        const valid = switch (requirement.kind) {
            .integer_add => (left == .int or left == .uint) and (right == .int or right == .uint),
            .uint_div => ((left == .int or left == .uint) and (right == .int or right == .uint)) or
                (left == .duration and right == .duration),
            .recursive_add => left == right and (left == .int or left == .float),
            .subtract => if (subtractionResult(left)) |domain| domain == subtractionResult(right) else false,
            .equality => equalitySelection(self.facts.table, left, right),
            .ordering => left == right and orderingOperand(left),
        };
        if (valid) return true;
        const message = switch (requirement.kind) {
            .ordering => try self.diags.fmt("callable application requirement failed: OrderingOperand does not support {s}", .{try self.typeName(left)}),
            .uint_div => if (left == .duration)
                try self.diags.fmt("callable application requirement failed: operation requires Int, found {s}", .{try self.typeName(left)})
            else
                try self.diags.fmt("callable application requirement failed: Divide is not defined for {s} and {s}", .{ try self.typeName(left), try self.typeName(right) }),
            .integer_add, .recursive_add, .subtract, .equality => try self.diags.fmt("callable application requirement failed: {s} is not defined for {s} and {s}", .{
                switch (requirement.kind) { .integer_add, .recursive_add => "Add", .subtract => "Subtract", else => "equality" }, try self.typeName(left), try self.typeName(right),
            }),
        };
        try self.err(if (requirement.kind == .equality) "check.type-mismatch" else "check.operator-type", message, at, message);
        return false;
    }

    fn fallbackOperand(self: *Checker, requirements: []const OperatorRequirement, operand: Type, actual: Type) error{OutOfMemory}!Type {
        if (actual != .int and actual != .str and actual != .null) return actual;
        const variable = self.solver.resolve(operand);
        if (self.facts.table.desc(variable) != .variable) return actual;
        for (requirements) |requirement| {
            if (requirement != .fallback or self.solver.resolve(requirement.fallback.value) != variable) continue;
            const fallback = requirement.fallback;
            if (actual == fallback.default_type or (actual == .null and !fallback.projected)) {
                return self.facts.table.optional(self.arena, fallback.default_type);
            }
        }
        return actual;
    }

    fn callOperatorRequirement(self: *Checker, requirements: []const OperatorRequirement, template: OperatorRequirement, variables: []const Type, arguments: []const Type) error{OutOfMemory}!OperatorRequirement {
        var requirement = try self.substituteOperatorRequirement(template, variables, arguments);
        if (requirement.status(self.facts.table) != .concrete) return requirement;
        switch (requirement) {
            .binary => |*binary| {
                binary.left = try self.fallbackOperand(requirements, template.binary.left, binary.left);
                binary.right = try self.fallbackOperand(requirements, template.binary.right, binary.right);
            },
            .negation => |*negation| {
                negation.operand = try self.fallbackOperand(requirements, template.negation.operand, negation.operand);
            },
            .byte_at => |*byte| {
                byte.receiver = try self.fallbackOperand(requirements, template.byte_at.receiver, byte.receiver);
                byte.index = try self.fallbackOperand(requirements, template.byte_at.index, byte.index);
            },
            .receiver_method => |*method| {
                method.receiver = try self.fallbackOperand(requirements, template.receiver_method.receiver, method.receiver);
            },
            else => {},
        }
        return requirement;
    }

    fn applyOperatorRequirements(self: *Checker, call: GenericCall, expression: u32, args: []const *ast.Expr, named: []const ast.NamedArg) error{OutOfMemory}!bool {
        const info = self.facts.funcs[call.callee];
        const requirements = info.callOperators();
        if (requirements.len == 0) return true;
        const scheme = info.scheme.?;
        const arguments = try self.arena.alloc(Type, call.arguments.len);
        for (call.arguments, arguments) |replacement, *argument| argument.* = try self.solver.substitute(replacement, &.{}, &.{});
        for (requirements) |template| {
            var requirement = try self.callOperatorRequirement(requirements, template, scheme.variables, arguments);
            switch (requirement.status(self.facts.table)) {
                .open => if (call.owner) |owner| {
                    if (requirement == .negation) requirement.negation.source = .forwarded;
                    try self.facts.funcs[owner].operator_requirements.append(self.arena, requirement);
                },
                .poisoned => continue,
                .concrete => {
                    if (requirement == .path_operand and self.pathOperandFromSlice(info, template.path_operand.value)) {
                        const value = requirement.path_operand.value;
                        if (value != .str and value != .bytes and value != .poison) {
                            try self.rejectSlicePathOperand(value, call.span);
                            return false;
                        }
                    }
                    const argument = switch (template) {
                        .display => |display| self.requirementArgumentSpan(display.value, scheme.params, expression, args, named) orelse projected: {
                            for (info.callProjections()) |part| {
                                if (part.selection != .result_part or self.solver.resolve(part.types.field_type) != self.solver.resolve(display.value)) continue;
                                break :projected self.requirementArgumentSpan(part.types.receiver, scheme.params, expression, args, named);
                            }
                            break :projected null;
                        },
                        .path_operand => |value| self.requirementArgumentSpan(value.value, scheme.params, expression, args, named) orelse projected: {
                            for (info.callProjections()) |part| {
                                if (part.selection != .loop_item or self.solver.resolve(part.types.field_type) != self.solver.resolve(value.value)) continue;
                                break :projected self.requirementArgumentSpan(part.types.receiver, scheme.params, expression, args, named);
                            }
                            break :projected null;
                        },
                        .fallback => |fallback| self.requirementArgumentSpan(fallback.value, scheme.params, expression, args, named),
                        .table_rows => |rows| self.requirementArgumentSpan(rows.value, scheme.params, expression, args, named),
                        .sum => |sum| self.requirementArgumentSpan(sum.value, scheme.params, expression, args, named),
                        else => null,
                    };
                    const accepted = if (argument) |at| switch (requirement) {
                        .display => |display| try self.checkDisplayRequirement(display, .{ .argument = at }),
                        .path_operand => |value| try self.checkPathOperand(value.value, at),
                        .fallback => |fallback| try self.checkFallbackRequirement(fallback, .{ .argument = at }),
                        .table_rows => |rows| try self.checkTableRows(rows, .{ .application = .{ .call = call.span, .argument = at } }),
                        .sum => |sum| try self.checkSum(sum, .{ .application = .{ .call = call.span, .argument = at } }),
                        else => unreachable,
                    }
                    else
                        try self.checkOperatorRequirement(requirement, call.span);
                    if (accepted) continue;
                    if (info.rejected_operator_application) try self.unsupported(call.span, "an invalid generic application inside an already rejected declaration");
                    if (call.owner) |owner| self.facts.funcs[owner].rejected_operator_application = true;
                    return false;
                },
            }
        }
        return true;
    }

    fn checkCallSpread(self: *Checker, arg: *const ast.Expr) error{OutOfMemory}!Type {
        const ty = try self.checkExpr(arg.kind.spread);
        if (ty == .poison) return .poison;
        if (!self.isList(ty)) {
            const message = "`@` splices require List values";
            try self.err("check.splice-target", message, arg.span, message);
            return .poison;
        }
        return self.itemOf(ty);
    }

    /// A call with named arguments or omitted defaulted ones: positional
    /// arguments fill parameters in order, named ones by name, defaults the
    /// rest.
    fn checkNamedCall(self: *Checker, e: *const ast.Expr, info: FuncInfo, signature: []const ast.Param, args: []const *ast.Expr, named: []const ast.NamedArg) error{OutOfMemory}!Type {
        const binding = try self.bindNamedArguments(e, signature, info.params, .{ .caller = .{ .params = info.decl.params, .inference = info } }, args, named);
        if (binding == .invalid) return .poison;
        if (info.scheme != null and self.depth_refused) {
            for (args) |arg| if (self.facts.types[arg.id] == .poison) return .poison;
            for (named) |arg| if (self.facts.types[arg.value.id] == .poison) return .poison;
        }
        return info.ret;
    }

    fn spanNamedArgumentMismatch(self: *Checker, diagnostics_start: usize, argument: ast.NamedArg) void {
        for (self.diags.items.items[diagnostics_start..]) |*diagnostic| {
            if (std.mem.eql(u8, diagnostic.code, "check.type-mismatch") and
                diagnostic.span.start == argument.value.span.start and diagnostic.span.end == argument.value.span.end)
            {
                diagnostic.span = argument.span;
            }
        }
    }

    fn bindNamedArguments(
        self: *Checker,
        e: *const ast.Expr,
        params: []const ast.Param,
        types_wanted: []const Type,
        defaults: union(enum) { caller: struct { params: []const ast.Param, inference: ?FuncInfo = null }, runtime, stream },
        args: []const *ast.Expr,
        named: []const ast.NamedArg,
    ) error{OutOfMemory}!enum { checked, invalid } {
        const has_spread = for (args) |arg| {
            if (arg.kind == .named_spread) break true;
        } else false;
        if (args.len > params.len and !has_spread) {
            for (args) |arg| _ = try self.checkExpr(arg);
            for (named) |arg| _ = try self.checkExpr(arg.value);
            const noun = if (params.len == 1) "argument" else "arguments";
            const message = try self.diags.fmt("incorrect function arity: expected {d} {s}, found {d}", .{ params.len, noun, args.len });
            try self.err("check.arity", message, e.span, message);
            return .checked;
        }
        const plan = try self.arena.alloc(ArgSource, params.len);
        const filled = try self.arena.alloc(bool, params.len);
        @memset(filled, false);
        const inference = if (defaults == .caller) defaults.caller.inference else null;
        var invalid_named = false;
        var pi: usize = 0;
        var ni: usize = 0;
        while (pi < args.len or ni < named.len) {
            if (ni == named.len or (pi < args.len and args[pi].span.start < named[ni].span.start)) {
                if (args[pi].kind == .named_spread) {
                    if (defaults == .runtime) {
                        try self.unsupported(args[pi].span, "a named spread in this call");
                        return .checked;
                    }
                    const actual = try self.checkExpr(args[pi].kind.named_spread);
                    if (actual == .poison) return .checked;
                    if (self.facts.table.isOpen(actual)) {
                        try self.unsupported(args[pi].span, "a named spread of an inferred record");
                        return .checked;
                    }
                    const view = self.facts.table.view();
                    if (!view.isRecord(actual)) {
                        try self.unsupported(args[pi].span, "a named spread of a non-record");
                        return .checked;
                    }
                    if (view.desc(actual).record.len == 0) {
                        const message = "open Record has no statically visible fields to spread";
                        try self.err("check.named-spread", message, args[pi].span, message);
                        return .checked;
                    }
                    fields: for (view.desc(actual).record, 0..) |field, source_index| {
                        const index = for (params, 0..) |param, i| {
                            if (std.mem.eql(u8, param.name, field.name)) break i;
                        } else {
                            const message = try self.diags.fmt("unknown named parameter `{s}`", .{field.name});
                            try self.err("check.named-arg", message, args[pi].span, message);
                            invalid_named = true;
                            break :fields;
                        };
                        if (filled[index]) {
                            const message = try self.diags.fmt("parameter `{s}` supplied more than once", .{field.name});
                            try self.err("check.named-arg", message, args[pi].span, message);
                            invalid_named = true;
                            break :fields;
                        }
                        const wanted = types_wanted[index];
                        if (!(view.present(wanted) == .uint and field.ty == .int) and !view.recordUintConvertible(field.ty, wanted)) {
                            try self.mismatch(args[pi].span, wanted, field.ty);
                        }
                        plan[index] = .{ .spread_field = .{ .argument = @intCast(pi), .field = @intCast(source_index), .ty = field.ty } };
                        filled[index] = true;
                    }
                    if (invalid_named) {
                        for (args[pi + 1 ..]) |arg| {
                            _ = try self.checkExpr(if (arg.kind == .named_spread) arg.kind.named_spread else arg);
                        }
                        for (named[ni..]) |arg| _ = try self.checkExpr(arg.value);
                        return .checked;
                    }
                    pi += 1;
                    continue;
                }
                const index = for (filled, 0..) |done, i| {
                    if (!done) break i;
                } else {
                    _ = try self.checkExpr(args[pi]);
                    try self.unsupported(args[pi].span, "this positional argument");
                    invalid_named = true;
                    pi += 1;
                    continue;
                };
                plan[index] = .{ .positional = @intCast(pi) };
                filled[index] = true;
                if (defaults == .runtime) {
                    try self.checkUintArgAs(args[pi], types_wanted[index]);
                } else if (!try self.checkBoundParameter(args[pi], types_wanted[index], inference, index, e.span)) {
                    return .invalid;
                }
                pi += 1;
                continue;
            }
            const arg = named[ni];
            const index = for (params, 0..) |param, i| {
                if (std.mem.eql(u8, param.name, arg.name)) break i;
            } else {
                _ = try self.checkExpr(arg.value);
                const message = try self.diags.fmt("unknown named parameter `{s}`", .{arg.name});
                try self.err("check.named-arg", message, arg.span, message);
                invalid_named = true;
                ni += 1;
                continue;
            };
            if (filled[index]) {
                _ = try self.checkExpr(arg.value);
                const message = try self.diags.fmt("parameter `{s}` supplied more than once", .{arg.name});
                try self.err("check.named-arg", message, arg.span, message);
                invalid_named = true;
                ni += 1;
                continue;
            }
            plan[index] = .{ .named = @intCast(ni) };
            filled[index] = true;
            const diagnostics_start = self.diags.items.items.len;
            if (defaults == .runtime) {
                try self.checkUintArgAs(arg.value, types_wanted[index]);
            } else {
                if (!try self.checkBoundParameter(arg.value, types_wanted[index], inference, index, e.span)) return .invalid;
                const declaration = if (defaults == .caller) defaults.caller.params[index] else params[index];
                if (declaration.ty == null and declaration.default != null) self.spanNamedArgumentMismatch(diagnostics_start, arg);
            }
            ni += 1;
        }
        if (invalid_named) return .checked;
        for (params, filled, plan, 0..) |param, done, *source, position| {
            if (done) continue;
            if (param.default != null) {
                if (defaults != .caller) {
                    source.* = .callee_default;
                    continue;
                }
                const default = defaults.caller.params[position].default orelse {
                    try self.unsupported(e.span, "a module contract default without an export default");
                    return .invalid;
                };
                source.* = .{ .default = default };
                continue;
            }
            // XSH locates it at the arguments written.
            var at = e.span;
            if (args.len != 0) at = args[0].span.join(if (named.len != 0) named[named.len - 1].span else args[args.len - 1].span) else if (named.len != 0) at = named[0].span.join(named[named.len - 1].span);
            const message = try self.diags.fmt("missing required parameter `{s}`", .{param.name});
            try self.err("check.named-arg", message, at, message);
            invalid_named = true;
        }
        if (!invalid_named) try self.facts.call_plans.put(self.arena, e.id, plan);
        return .checked;
    }

    fn checkBoundParameter(self: *Checker, argument: *const ast.Expr, want: Type, info: ?FuncInfo, position: usize, application: Span) error{OutOfMemory}!bool {
        const kind = if (info) |inferred| try self.checkCollectArgument(argument, want, inferred, position, application) else .regular;
        switch (kind) {
            .invalid => return false,
            .checked => return true,
            .regular, .delegated => {},
        }
        const diagnostics_start = self.diags.items.items.len;
        try self.checkParameterArgAs(argument, want);
        return kind != .delegated or self.diags.items.items.len == diagnostics_start;
    }

    const Position = union(enum) {
        none,
        unary,
        lhs: ast.BinaryOp,
        rhs: ast.BinaryOp,
    };

    /// Parentheses are an error unless removing them would change the parse
    /// or break a grouping rule.
    fn redundantParens(self: *Checker, e: *const ast.Expr, position: Position) error{OutOfMemory}!void {
        const inner = switch (e.kind) {
            .paren => |inner| inner,
            else => return,
        };
        if (parensRequired(inner, position)) return;
        try self.diags.add(.{
            .phase = phase_grouping,
            .code = "check.redundant-parens",
            .message = "parentheses do not change how this expression parses",
            .span = e.span,
            .label = "remove these parentheses",
            .help = try self.diags.fmt("remove the parentheses -> {s}", .{self.source.slice(inner.span)}),
        });
    }
};

fn deferredBlockContainsAssertion(block: *const ast.Block) bool {
    for (block.stmts) |stmt| if (stmt.kind == .assert) return true;
    return false;
}

fn simpleCliOptionName(name: []const u8) bool {
    if (name.len == 0 or !std.ascii.isLower(name[0])) return false;
    if (std.mem.eql(u8, name, "help") or std.mem.eql(u8, name, "gnu")) return false;
    for (name[1..]) |byte| if (!std.ascii.isLower(byte) and !std.ascii.isDigit(byte) and byte != '_') return false;
    return true;
}

fn isNonpositiveIntLiteral(expression: *const ast.Expr) bool {
    const value = unparen(expression);
    return (value.kind == .int and value.kind.int <= 0) or
        (value.kind == .unary and value.kind.unary.op == .neg and value.kind.unary.operand.kind == .int);
}

fn parallelValueCallback(body: *const ast.Block) bool {
    const stmts = body.stmts;
    if (stmts.len == 0 or stmts[stmts.len - 1].kind != .expr) return false;
    for (stmts[0 .. stmts.len - 1]) |stmt| switch (stmt.kind) {
        .let, .assign, .expr, .command, .@"if", .@"return" => {},
        else => return false,
    };
    return true;
}

fn plainValueCallback(body: *const ast.Block) bool {
    const stmts = body.stmts;
    if (stmts.len == 0 or (stmts[stmts.len - 1].kind != .expr and !isValueIf(stmts[stmts.len - 1]))) return false;
    for (stmts[0 .. stmts.len - 1]) |stmt| switch (stmt.kind) {
        .let, .assign, .expr, .command => {},
        else => return false,
    };
    return true;
}

fn isAssertionFamily(view: types.View, ty: Type) bool {
    const desc = view.desc(ty);
    return desc == .error_family and desc.error_family.module == null and std.mem.eql(u8, desc.error_family.name, "AssertionError");
}

fn directRecoveryPropagation(body: *const ast.Block) ?*const ast.Expr {
    if (body.stmts.len != 1 or body.stmts[0].kind != .expr) return null;
    const propagation = body.stmts[0].kind.expr;
    if (propagation.kind != .@"try" or propagation.kind.@"try".kind != .call) return null;
    const call = propagation.kind.@"try".kind.call;
    if (call.named.len != 0) return null;
    for (call.args) |argument| switch (argument.kind) {
        .int, .uint, .float, .duration, .string, .path, .bytes, .name, .boolean, .null => {},
        else => return null,
    };
    return propagation;
}

fn constantBoolean(e: *const ast.Expr, depth: u16) ?bool {
    if (depth == 256) return null;
    return switch (e.kind) {
        .boolean => |value| value,
        .paren => |inner| constantBoolean(inner, depth + 1),
        .unary => |unary| if (unary.op == .not) !(constantBoolean(unary.operand, depth + 1) orelse return null) else null,
        .binary => |binary| if (binary.op == .@"and" or binary.op == .@"or") blk: {
            const left = constantBoolean(binary.lhs, depth + 1) orelse break :blk null;
            const right = constantBoolean(binary.rhs, depth + 1) orelse break :blk null;
            break :blk if (binary.op == .@"and") left and right else left or right;
        } else null,
        else => null,
    };
}

/// Whether a declared clause allows `effect`; `io` implies the host
/// effects below it.
fn allows(declared: EffectSet, effect: ast.Effect) bool {
    if (declared.contains(effect)) return true;
    return switch (effect) {
        .fs, .net, .process, .env => declared.contains(.io),
        .time, .io, .@"error" => false,
    };
}

fn mapKeyType(t: Type) bool {
    return switch (t) {
        .str, .int, .uint, .bool, .bytes, .path, .duration => true,
        else => false,
    };
}

fn scalarNamed(t: *const ast.TypeExpr) ?Type {
    if (t.optional or t.args.len != 0) return null;
    const simple = [_]struct { []const u8, Type }{ .{ "Int", .int }, .{ "UInt", .uint }, .{ "Duration", .duration }, .{ "Regex", .regex }, .{ "Bool", .bool }, .{ "Str", .str }, .{ "Bytes", .bytes }, .{ "Float", .float } };
    for (simple) |entry| if (std.mem.eql(u8, t.name, entry[0])) return entry[1];
    return null;
}

/// Whether a module's top-level statement only declares.
/// Whether a default is constant data zxsh can evaluate at each use:
/// literals and lists and records of them.
fn constantShaped(e: *const ast.Expr) bool {
    return switch (e.kind) {
        .int, .float, .uint, .duration, .regex, .string, .path, .boolean, .null => true,
        .unary => |u| constantShaped(u.operand),
        .list => |items| for (items) |item| {
            if (!constantShaped(item)) break false;
        } else true,
        .record => |fields| for (fields) |f| {
            if (!constantShaped(f.value)) break false;
        } else true,
        .map => |entries| for (entries) |entry| {
            if (!constantShaped(entry.key) or !constantShaped(entry.value)) break false;
        } else true,
        else => false,
    };
}

fn declarative(stmt: *const ast.Stmt) bool {
    return switch (stmt.kind) {
        .let, .use, .type_decl => true,
        .func => !stmt.kind.func.cli,
        else => false,
    };
}

/// Whether the line above the one `offset` starts on is a `##` doc comment.
fn docAbove(text: []const u8, offset: u32, file_start: u32) bool {
    var line_start = offset;
    while (line_start > file_start and text[line_start - 1] != '\n') line_start -= 1;
    if (line_start == file_start) return false;
    const above_end = line_start - 1;
    var above_start = above_end;
    while (above_start > file_start and text[above_start - 1] != '\n') above_start -= 1;
    const above = std.mem.trim(u8, text[above_start..above_end], " \t\r");
    return std.mem.startsWith(u8, above, "##") and !std.mem.startsWith(u8, above, "##!");
}

/// Whether one value could fill fields of both types, which makes passing
/// them by position ambiguous: equal types, `T` and `T?`, two lists, two
/// records.
fn shareable(view: types.View, a: Type, b: Type) bool {
    if (view.present(a) == view.present(b)) return true;
    if (view.isList(a) and view.isList(b)) return true;
    return view.isRecord(a) and view.isRecord(b);
}

fn equalitySelection(table: types.Table, left: Type, right: Type) bool {
    const view = table.view();
    if (table.isOpen(left) or table.isOpen(right) or left == .poison or right == .poison or containsAny(table, left, 0) or containsAny(table, right, 0)) return false;
    if (!view.supportsTypedErrorEquality(left) or !view.supportsTypedErrorEquality(right)) return false;
    if (left == .regex or right == .regex) return false;
    return table.assignable(left, right) or table.assignable(right, left) or view.recordNumericEquality(left, right) or view.resultPathEquality(left, right);
}

fn orderingOperand(ty: Type) bool {
    return switch (ty) {
        .int, .uint, .float, .duration, .str => true,
        else => false,
    };
}

fn subtractionResult(operand: Type) ?Type {
    return switch (operand) {
        .int, .uint => .int,
        .float, .duration => operand,
        else => null,
    };
}

fn containsAny(table: types.Table, ty: Type, depth: usize) bool {
    if (ty == .any) return true;
    if (depth >= types.max_type_depth) return true;
    return switch (table.view().desc(ty)) {
        .list, .result, .optional => |inner| containsAny(table, inner, depth + 1),
        .typed_result => |result| containsAny(table, result.item, depth + 1) or containsAny(table, result.failure, depth + 1),
        .map => |map| containsAny(table, map.key, depth + 1) or containsAny(table, map.value, depth + 1),
        .record => |fields| for (fields) |field| {
            if (containsAny(table, field.ty, depth + 1)) break true;
        } else false,
        .@"union" => |members| for (members) |member| {
            if (containsAny(table, member, depth + 1)) break true;
        } else false,
        else => false,
    };
}

fn sameFieldNames(view: types.View, a: Type, b: Type) bool {
    const x = view.desc(a).record;
    const y = view.desc(b).record;
    if (x.len != y.len) return false;
    for (x, y) |f, g| if (!std.mem.eql(u8, f.name, g.name)) return false;
    return true;
}

fn unparen(e: *const ast.Expr) *const ast.Expr {
    return switch (e.kind) {
        .paren => |inner| unparen(inner),
        else => e,
    };
}

fn isValueCallPipeline(expr: *const ast.Expr) bool {
    if (expr.kind != .block or expr.kind.block.stmts.len != 2) return false;
    const binding = expr.kind.block.stmts[0];
    return binding.kind == .let and binding.kind.let.pipeline_input;
}

fn parensRequired(inner: *const ast.Expr, position: Checker.Position) bool {
    if (inner.kind == .method and inner.kind.method.pipeline_count) return position != .none;
    if (isValueCallPipeline(inner) or inner.kind == .collect_stream) return position != .none;
    if (inner.kind == .if_expr or inner.kind == .if_let_expr or inner.kind == .aggregate_pipeline or
        inner.kind == .sort_pipeline or inner.kind == .count_pipeline or inner.kind == .key_pipeline or
        inner.kind == .parallel_pipeline or inner.kind == .fold_pipeline or inner.kind == .buffer_adapter or inner.kind == .shape_pipeline) return position != .none;
    if (inner.kind == .pipeline and inner.kind.pipeline.stage != .each) return position != .none;
    if (inner.kind == .@"try" and inner.kind.@"try".kind == .aggregate_pipeline) return position != .none;
    if (inner.kind == .paren) return false;
    // `is` binds like equality.
    if (inner.kind == .is_type or inner.kind == .is_result) return switch (position) {
        .none => false,
        .unary => true,
        .lhs => |op| op.isOrdering() or ast.BinaryOp.eq.level() < op.level(),
        .rhs => |op| op.isOrdering() or ast.BinaryOp.eq.level() <= op.level(),
    };
    const b = switch (inner.kind) {
        .binary => |b| b,
        else => return false,
    };
    switch (position) {
        .none => return false,
        .unary => return true,
        .lhs, .rhs => |op| {
            if (op.isOrdering() and b.op.isOrdering()) return true;
            if ((op.isEquality() and b.op.isOrdering()) or (op.isOrdering() and b.op.isEquality())) return true;
            if (op.isLogical() and b.op.isLogical() and op != b.op) return true;
            return switch (position) {
                .lhs => b.op.level() < op.level(),
                .rhs => b.op.level() <= op.level(),
                else => unreachable,
            };
        },
    }
}

/// An `if` with an `else` on every branch and a value at the end of each,
/// which therefore produces a value.
fn independentCopiedInitializer(expression: *const ast.Expr, storage_name: []const u8) bool {
    const initializer = unparen(expression);
    if (initializer.kind != .call) return independentCopiedOperand(initializer, storage_name);
    const call = initializer.kind.call;
    if (std.mem.eql(u8, call.callee, storage_name)) return false;
    for (call.args) |argument| {
        if (!independentCopiedOperand(argument, storage_name)) return false;
    }
    for (call.named) |argument| {
        if (!independentCopiedOperand(argument.value, storage_name)) return false;
    }
    return true;
}

fn independentCopiedOperand(expression: *const ast.Expr, storage_name: []const u8) bool {
    return switch (unparen(expression).kind) {
        .name => |name| !std.mem.eql(u8, name, storage_name),
        .int, .uint, .float, .duration, .boolean, .null, .string, .path, .bytes, .regex => true,
        else => false,
    };
}

fn conjunctionLeaves(expression: *const ast.Expr) bool {
    const leaf = unparen(expression);
    if (leaf.kind != .binary or !leaf.kind.binary.op.isBoolean()) return true;
    const binary = leaf.kind.binary;
    return binary.op == .@"and" and conjunctionLeaves(binary.lhs) and conjunctionLeaves(binary.rhs);
}

fn isValueIf(stmt: *const ast.Stmt) bool {
    if (stmt.kind == .if_let) {
        const branch = stmt.kind.if_let;
        if (branch.continuation) return false;
        return endsInValue(branch.then) and endsInValue(branch.otherwise orelse return false);
    }
    const i = switch (stmt.kind) {
        .@"if" => |i| i,
        else => return false,
    };
    if (!endsInValue(i.then)) return false;
    const otherwise = i.otherwise orelse return false;
    return switch (otherwise) {
        .block => |b| endsInValue(b),
        .@"if" => |nested| isValueIf(nested),
    };
}

fn mixedValueIf(stmt: *const ast.Stmt) bool {
    if (stmt.kind == .if_let) {
        const branch = stmt.kind.if_let;
        if (branch.continuation) return false;
        const other = branch.otherwise orelse return false;
        return (diverges(branch.then) and endsInValue(other)) or (endsInValue(branch.then) and diverges(other));
    }
    if (stmt.kind != .@"if") return false;
    const branch = stmt.kind.@"if";
    const otherwise = branch.otherwise orelse return false;
    return switch (otherwise) {
        .block => |b| (diverges(branch.then) and endsInValue(b)) or (endsInValue(branch.then) and diverges(b)),
        .@"if" => false,
    };
}

fn literalBlockTail(block: *const ast.Block) bool {
    if (block.stmts.len == 0) return false;
    const tail = block.stmts[block.stmts.len - 1];
    if (tail.kind != .expr) return false;
    return switch (unparen(tail.kind.expr).kind) {
        .int, .uint, .float, .duration, .boolean, .string, .path, .bytes, .regex, .null, .record, .list, .map => true,
        else => false,
    };
}

fn hasUnitAlternative(stmt: *const ast.Stmt) bool {
    if (stmt.kind != .@"if") return false;
    const branch = stmt.kind.@"if";
    const alternative = branch.otherwise orelse return false;
    if (alternative != .block) return false;
    return endsInValue(branch.then) != endsInValue(alternative.block) and
        !diverges(branch.then) and !diverges(alternative.block);
}

fn resultArmHasValue(arm: *const ast.Stmt) bool {
    if (arm.kind != .expr) return false;
    const expression = unparen(arm.kind.expr);
    return expression.kind != .block or endsInValue(expression.kind.block);
}

fn endsInValue(block: *const ast.Block) bool {
    if (block.stmts.len == 0) return false;
    const tail = block.stmts[block.stmts.len - 1];
    return tail.kind == .expr or (tail.kind == .result_match and tail.kind.result_match.value_form != null) or isValueIf(tail);
}

fn containsFail(block: *const ast.Block) bool {
    for (block.stmts) |stmt| {
        switch (stmt.kind) {
            .@"fail" => return true,
            .@"if" => |branch| {
                if (containsFail(branch.then)) return true;
                if (branch.otherwise) |otherwise| switch (otherwise) {
                    .block => |body| if (containsFail(body)) return true,
                    .@"if" => |nested| if (containsFailStatement(nested)) return true,
                };
            },
            .if_let => |branch| if (containsFail(branch.then) or if (branch.otherwise) |body| containsFail(body) else false) return true,
            .@"while" => |loop| if (containsFail(loop.body)) return true,
            .@"for" => |loop| if (containsFail(loop.body)) return true,
            .@"with" => |scope| if (containsFail(scope.body)) return true,
            .guard => |guard| if (containsFail(guard.otherwise)) return true,
            else => {},
        }
    }
    return false;
}

fn containsFailStatement(stmt: *const ast.Stmt) bool {
    return switch (stmt.kind) {
        .@"if" => |branch| containsFail(branch.then) or if (branch.otherwise) |otherwise| switch (otherwise) {
            .block => |body| containsFail(body),
            .@"if" => |nested| containsFailStatement(nested),
        } else false,
        .if_let => |branch| containsFail(branch.then) or if (branch.otherwise) |body| containsFail(body) else false,
        else => false,
    };
}

fn alwaysReturns(stmt: *const ast.Stmt) bool {
    return switch (stmt.kind) {
        .@"return", .@"fail", .exit => true,
        .@"while" => |loop| loop.neverFallsThrough(),
        .expr => |e| switch (e.kind) {
            .block => |b| diverges(b),
            .error_context => |scope| diverges(scope.body),
            else => false,
        },
        .result_match => |m| alwaysReturns(m.success) and alwaysReturns(m.failure),
        .@"with" => |scope| diverges(scope.body),
        .guard => |guard| if (ast.literalBool(guard.cond)) |value| !value and diverges(guard.otherwise) else false,
        .@"if" => |i| {
            if (ast.literalBool(i.cond)) |value| {
                if (value) return diverges(i.then);
                const otherwise = i.otherwise orelse return false;
                return switch (otherwise) {
                    .block => |b| diverges(b),
                    .@"if" => |nested| alwaysReturns(nested),
                };
            }
            const otherwise = i.otherwise orelse return false;
            if (!diverges(i.then)) return false;
            return switch (otherwise) {
                .block => |b| diverges(b),
                .@"if" => |nested| alwaysReturns(nested),
            };
        },
        .if_let => |i| if (i.otherwise) |otherwise| diverges(i.then) and diverges(otherwise) else false,
        else => false,
    };
}

fn diverges(block: *const ast.Block) bool {
    for (block.stmts) |stmt| {
        if (alwaysReturns(stmt)) return true;
        if (stmt.kind == .@"break" or stmt.kind == .@"continue") return true;
    }
    return false;
}

/// Names XSH's registry defines at the compatibility target, one per line.
/// A call to one is unsupported rather than unresolved.
const xsh_names = @embedFile("xsh_names.txt");

fn isXshName(name: []const u8) bool {
    var lines = std.mem.tokenizeScalar(u8, xsh_names, '\n');
    while (lines.next()) |line| {
        if (line[0] != '#' and std.mem.eql(u8, line, name)) return true;
    }
    return false;
}

const standard_modules = @embedFile("xsh_modules.txt");

fn isStandardModule(name: []const u8) bool {
    var lines = std.mem.tokenizeScalar(u8, standard_modules, '\n');
    while (lines.next()) |line| {
        if (line[0] != '#' and std.mem.eql(u8, line, name)) return true;
    }
    return false;
}

fn isNullList(expression: *const ast.Expr) bool {
    const value = unparen(expression);
    if (value.kind != .list or value.kind.list.len == 0) return false;
    for (value.kind.list) |item| if (unparen(item).kind != .null) return false;
    return true;
}

const SetConstructor = enum { empty, from };

fn setConstructor(expression: *const ast.Expr) ?SetConstructor {
    const e = unparen(expression);
    if (e.kind != .method) return null;
    const method = e.kind.method;
    if (method.receiver.kind != .name or !std.mem.eql(u8, method.receiver.kind.name, "set") or method.named.len != 0) return null;
    if (std.mem.eql(u8, method.name, "empty") and method.args.len == 0) return .empty;
    if (std.mem.eql(u8, method.name, "from") and method.args.len == 1) return .from;
    return null;
}

fn setFromEmptyList(e: *const ast.Expr) bool {
    const value = unparen(e);
    if (setConstructor(value) != .from) return false;
    const input = unparen(value.kind.method.args[0]);
    return input.kind == .list and input.kind.list.len == 0;
}

fn setExpression(e: *const ast.Expr) bool {
    const value = unparen(e);
    return setConstructor(value) != null or (value.kind == .binary and (value.kind.binary.op.isSetSymbol() or value.kind.binary.op == .sub));
}

fn freshTextErr(expression: *const ast.Expr) bool {
    const value = unparen(expression);
    if (value.kind != .call) return false;
    const call = value.kind.call;
    return call.named.len == 0 and call.args.len == 1 and std.mem.eql(u8, call.callee, "Err") and
        (unparen(call.args[0]).kind == .string or unparen(call.args[0]).kind == .fstring);
}

fn resultTail(block: *const ast.Block, callee: []const u8) ?*const ast.Expr {
    if (block.stmts.len == 0) return null;
    const tail = block.stmts[block.stmts.len - 1];
    if (tail.kind != .expr) return null;
    const value = unparen(tail.kind.expr);
    if (value.kind != .call or value.kind.call.named.len != 0 or !std.mem.eql(u8, value.kind.call.callee, callee)) return null;
    return value;
}

fn namedErrorConstructor(e: *const ast.Expr) bool {
    const value = unparen(e);
    if (value.kind != .call or value.kind.call.args.len != 1 or value.kind.call.named.len != 0 or
        !std.mem.eql(u8, value.kind.call.callee, "Err")) return false;
    const payload = unparen(value.kind.call.args[0]);
    return payload.kind == .method or payload.kind == .field or payload.kind == .name;
}

fn contextualResultConstructor(e: *const ast.Expr) bool {
    var value = unparen(e);
    while (value.kind == .method and std.mem.eql(u8, value.kind.method.name, "context")) {
        value = unparen(value.kind.method.receiver);
    }
    return resultConstructor(value);
}

fn resultConstructor(e: *const ast.Expr) bool {
    const value = unparen(e);
    if (value.kind != .call) return false;
    const callee = value.kind.call.callee;
    return std.mem.eql(u8, callee, "Ok") or std.mem.eql(u8, callee, "Err");
}

fn isBroadResult(t: *const ast.TypeExpr) bool {
    if (!std.mem.eql(u8, t.name, "Result")) return false;
    if (t.args.len == 1) return true;
    if (t.args.len != 2) return false;
    const failure = t.args[1];
    return failure.module == null and !failure.optional and failure.args.len == 0 and std.mem.eql(u8, failure.name, "Error");
}

/// Names XSH defines that zxsh still refuses as unsupported.
fn isXshTypeName(name: []const u8) bool {
    const names = [_][]const u8{
        "Any",    "Bytes",   "Command",       "Digest", "Duration", "Err",    "Error",  "Float",
        "List",   "Map",     "Module",        "Null",   "Ok",       "Path",   "ProcessError",
        "ProcessHandle",     "Proc",          "Pure",   "Record",   "Regex",  "Result", "Status",
        "Stream", "UInt",    "Union",         "Set",    "AssertionError",
    };
    for (names) |n| if (std.mem.eql(u8, name, n)) return true;
    return name.len != 0 and std.ascii.isUpper(name[0]) and isXshName(name);
}

fn reservedTypeParameter(name: []const u8) bool {
    if (std.mem.eql(u8, name, "Err") or std.mem.eql(u8, name, "Ok")) return false;
    return isXshTypeName(name) or std.mem.eql(u8, name, "Int") or std.mem.eql(u8, name, "Str") or std.mem.eql(u8, name, "Bool") or std.mem.eql(u8, name, "Unit") or std.mem.eql(u8, name, "Optional") or std.mem.eql(u8, name, "Unknown") or std.mem.eql(u8, name, "NonEmpty");
}
