//! Interned types. A `Type` indexes a `Table`, so two types are equal
//! exactly when their indexes are. The first indexes are the scalar types;
//! only types an enum's own payloads build from that enum may follow it.

const std = @import("std");
const Effect = @import("ast.zig").Effect;

pub const Type = enum(u32) {
    unit,
    int,
    bool,
    str,
    /// The type of `null`.
    null,
    /// Assigned after a reported error so one mistake is reported once.
    /// Never reaches the indexed program.
    poison,
    bytes,
    path,
    sqlite_db,
    fs_root,
    fs_lock,
    fs_file,
    command,
    process_status,
    float,
    uint,
    duration,
    regex,
    any,
    erased_record,
    rel_path,
    pure_handle,
    proc_handle,
    env_path_list,
    process_handle,
    ssh_session,
    net_job,
    tcp_listener,
    tcp_connection,
    udp_socket,
    http_stream,
    digest,
    fs_tree,
    _,

    pub const builtin_count = @typeInfo(Type).@"enum".field_names.len;

    pub fn isScalar(t: Type) bool {
        return t == .int or t == .uint or t == .duration or t == .bool or t == .str or t == .bytes or t == .path or t == .rel_path or t == .float or t == .regex or t == .digest or t == .fs_tree;
    }

    pub fn isOwnedHandle(t: Type) bool {
        return t == .process_handle or t == .fs_root or t == .fs_lock or t == .fs_file or t == .net_job or t == .tcp_listener or t == .tcp_connection or t == .udp_socket or t == .http_stream;
    }

    pub fn isSetItem(t: Type) bool {
        return t == .int or t == .uint or t == .str or t == .bool or t == .bytes or t == .path or t == .duration;
    }

    pub fn isScalarSortKey(t: Type) bool {
        return t == .int or t == .float or t == .str or t == .bool or t == .path or t == .rel_path;
    }

    pub fn isDisplayable(t: Type) bool {
        return t == .int or t == .uint or t == .duration or t == .bool or t == .str or t == .path or t == .rel_path or t == .float;
    }
};

pub fn sameFieldNames(left: []const Field, right: []const Field) bool {
    if (left.len != right.len) return false;
    for (left, right) |a, b| if (!std.mem.eql(u8, a.name, b.name)) return false;
    return true;
}

pub fn isFilesystemAuthorityUnion(members: []const Type) bool {
    if (members.len != 2) return false;
    return std.mem.indexOfScalar(Type, members, .path) != null and
        std.mem.indexOfScalar(Type, members, .fs_root) != null;
}

pub const RelativePathProblem = enum { empty, absolute, escapes_start };

pub fn relativePathProblem(path: []const u8) ?RelativePathProblem {
    if (path.len == 0) return .empty;
    if (path[0] == '/') return .absolute;
    var depth: usize = 0;
    var components = std.mem.splitScalar(u8, path, '/');
    while (components.next()) |component| {
        if (component.len == 0 or std.mem.eql(u8, component, ".")) continue;
        if (std.mem.eql(u8, component, "..")) {
            if (depth == 0) return .escapes_start;
            depth -= 1;
        } else {
            depth += 1;
        }
    }
    return null;
}

pub const argv_word_types = [_]Type{ .str, .path };

pub const Field = struct {
    name: []const u8,
    ty: Type,
};

pub fn matchesHostEnum(desc: anytype, name: []const u8, variants: []const []const u8) bool {
    if (desc != .enumeration) return false;
    const e = desc.enumeration;
    if (e.module != std.math.maxInt(u32) or e.payloads != null or e.wire_values != null or
        !std.mem.eql(u8, e.name, name) or e.variants.len != variants.len) return false;
    for (e.variants, variants) |actual, expected| if (!std.mem.eql(u8, actual, expected)) return false;
    return true;
}

pub const ErrorFamily = struct {
    module: ?u32,
    name: []const u8,
    variants: []const ErrorVariant,
};

pub const ErrorVariant = struct { name: []const u8, fields: []const Field, facets: []const []const u8 = &.{}, implicit_message: bool = false };

const process_error_variants = [_]struct { name: []const u8, facets: []const []const u8, kinds: []const []const u8 }{
    .{ .name = "NotFound", .facets = &.{"NotFound"}, .kinds = &.{"not-found"} },
    .{ .name = "PermissionDenied", .facets = &.{"PermissionDenied"}, .kinds = &.{ "permission-denied", "not-executable" } },
    .{ .name = "NonzeroExit", .facets = &.{"NonzeroExit"}, .kinds = &.{"nonzero-exit"} },
    .{ .name = "UnexpectedExit", .facets = &.{"ProcessFailure"}, .kinds = &.{"unexpected-exit"} },
    .{ .name = "Signal", .facets = &.{"Signal"}, .kinds = &.{"signal"} },
    .{ .name = "Timeout", .facets = &.{"Timeout"}, .kinds = &.{"timeout"} },
    .{ .name = "Canceled", .facets = &.{"Canceled"}, .kinds = &.{"canceled"} },
    .{ .name = "CaptureLimit", .facets = &.{"CaptureLimit"}, .kinds = &.{"capture-limit"} },
    .{ .name = "InvalidUtf8", .facets = &.{"InvalidData"}, .kinds = &.{"invalid-utf8"} },
    .{ .name = "PipelineFailure", .facets = &.{"ProcessFailure"}, .kinds = &.{"pipeline-failure"} },
    .{ .name = "ExecFailure", .facets = &.{"ProcessFailure"}, .kinds = &.{ "exec-failure", "exec-format" } },
    .{ .name = "Spawn", .facets = &.{"ProcessFailure"}, .kinds = &.{ "spawn", "credentials" , "confinement"} },
    .{ .name = "Io", .facets = &.{"HostIo"}, .kinds = &.{"io"} },
    .{ .name = "Redirection", .facets = &.{"HostIo"}, .kinds = &.{"redirection"} },
    .{ .name = "InvalidTarget", .facets = &.{"InvalidData"}, .kinds = &.{ "nul-target", "empty-command" } },
    .{ .name = "Unknown", .facets = &.{}, .kinds = &.{} },
};

const builtin_error_facets = blk: {
    var names: [@typeInfo(ErrorFacet).@"enum".field_names.len][]const u8 = undefined;
    for (std.enums.values(ErrorFacet), 0..) |facet, index| names[index] = facet.name();
    break :blk names;
};

pub fn builtinErrorFacetNames() []const []const u8 {
    return &builtin_error_facets;
}

pub fn isProcessErrorFamily(family: ErrorFamily) bool {
    return family.module == null and std.mem.eql(u8, family.name, "ProcessError");
}

pub fn processErrorVariant(kind: []const u8) u32 {
    for (process_error_variants, 0..) |variant, index| {
        for (variant.kinds) |name| if (std.mem.eql(u8, kind, name)) return @intCast(index);
    }
    return process_error_variants.len - 1;
}

pub fn processErrorFacet(kind: []const u8) ?ErrorFacet {
    for (process_error_variants) |variant| {
        for (variant.kinds) |name| if (std.mem.eql(u8, kind, name)) {
            if (variant.facets.len == 0) return null;
            return ErrorFacet.fromName(variant.facets[0]);
        };
    }
    return null;
}

pub fn hostErrorFacet(code: std.posix.E) ErrorFacet {
    return hostErrorFacetFromErrno(@intFromEnum(code));
}

pub fn hostErrorFacetFromErrno(errno: i64) ErrorFacet {
    if (errno == @intFromEnum(std.posix.E.NOENT)) return .not_found;
    if (errno == @intFromEnum(std.posix.E.ACCES) or errno == @intFromEnum(std.posix.E.PERM)) return .permission_denied;
    if (errno == @intFromEnum(std.posix.E.TIMEDOUT)) return .timeout;
    return .host_io;
}

pub fn isAssertionErrorFamily(family: ErrorFamily) bool {
    if (family.module != null or !std.mem.eql(u8, family.name, "AssertionError") or family.variants.len != 1) return false;
    const variant = family.variants[0];
    return std.mem.eql(u8, variant.name, "Failed") and variant.fields.len == 1 and
        variant.fields[0].ty == .str and std.mem.eql(u8, variant.fields[0].name, "message");
}

pub fn streamErrorMessageField(variant: ErrorVariant) ?usize {
    for (variant.fields, 0..) |field, index| {
        if (field.ty == .str and std.mem.eql(u8, field.name, "message")) return index;
    }
    return null;
}

pub const TypedResult = struct { item: Type, failure: Type };
pub const NominalRecord = struct { module: u32, name: []const u8, base: Type };
pub const ModuleMethod = struct { contract: u32, index: u32 };
pub const ErrorFacet = enum {
    not_found,
    permission_denied,
    nonzero_exit,
    signal,
    timeout,
    canceled,
    capture_limit,
    invalid_data,
    host_io,
    process_failure,
    missing_export,
    mismatched_export,
    unexpected_export,
    would_block,

    pub fn name(self: ErrorFacet) []const u8 {
        return switch (self) {
            .not_found => "NotFound",
            .permission_denied => "PermissionDenied",
            .nonzero_exit => "NonzeroExit",
            .signal => "Signal",
            .timeout => "Timeout",
            .canceled => "Canceled",
            .capture_limit => "CaptureLimit",
            .invalid_data => "InvalidData",
            .host_io => "HostIo",
            .process_failure => "ProcessFailure",
            .missing_export => "MissingExport",
            .mismatched_export => "MismatchedExport",
            .unexpected_export => "UnexpectedExport",
            .would_block => "WouldBlock",
        };
    }

    pub fn fromName(facet_name: []const u8) ?ErrorFacet {
        inline for (std.enums.values(ErrorFacet)) |facet| {
            if (std.mem.eql(u8, facet_name, facet.name())) return facet;
        }
        return null;
    }
};

pub const Callable = struct {
    params: []const Field,
    ret: Type,
    effects: ?u8,
    pure: bool,
};

pub const CliResetList = struct {
    members: *const [2]Type,

    pub fn list(self: CliResetList) Type {
        return self.members[0];
    }

    fn storage(self: CliResetList, comptime Descriptor: type) Descriptor {
        return if (self.members[1] == .null) .{ .optional = self.list() } else .{ .@"union" = self.members };
    }
};

pub const IntegerRange = struct {
    base: Type,
    low: i64,
    high: i64,

    pub fn contains(self: IntegerRange, n: i64) bool {
        return self.low <= n and n <= self.high;
    }
};

pub const Desc = union(enum) {
    bounded: IntegerRange,
    scalar,
    variable: u32,
    /// An opaque child handle carrying its parent program's contract index.
    module_handle: u32,
    loaded_module,
    module_callable: ModuleMethod,
    function_ref: u32,
    callable: Callable,
    list: Type,
    nonempty: Type,
    stream: Type,
    map: struct { key: Type, value: Type },
    result: Type,
    typed_result: TypedResult,
    error_family: ErrorFamily,
    enumeration: struct { module: u32, name: []const u8, variants: []const []const u8, wire_values: ?[]const []const u8 = null, payloads: ?[]const []const Type = null },
    /// `T?`, whose `T` is not `Null`. `T` is optional only where a type
    /// argument bound to an optional fills a `T?` (see `nestedOptional`).
    optional: Type,
    /// GNU conflicts reset lists of values to Null and lists of flags to false.
    cli_reset_list: CliResetList,
    nominal_record: NominalRecord,
    /// An anonymous record; fields sorted by name, names unique.
    record: []const Field,
    /// `Union[...]` of two or more distinct scalar members, in written
    /// order. Unions with the same members are assignable to each other.
    @"union": []const Type,
    set: Type,
    failure,
};

pub const RuntimeDesc = union(enum) {
    bounded: IntegerRange,
    cli_reset_list: CliResetList,
    scalar,
    module_handle: u32,
    loaded_module,
    module_callable: ModuleMethod,
    list: Type,
    nonempty: Type,
    stream: Type,
    map: struct { key: Type, value: Type },
    result: Type,
    typed_result: TypedResult,
    error_family: ErrorFamily,
    enumeration: struct { module: u32, origin: ?[]const u8 = null, name: []const u8, variants: []const []const u8, wire_values: ?[]const []const u8 = null, payloads: ?[]const []const Type = null },
    optional: Type,
    nominal_record: NominalRecord,
    record: []const Field,
    @"union": []const Type,
    function_ref: u32,
    callable: Callable,
    set: Type,
    failure,
};

/// The descriptor of each predefined type, by index.
const predefined: [Type.builtin_count]Desc = @splat(.scalar);
/// The index of the first compound type in every table.
pub const first_compound: usize = predefined.len;

/// Every allocation a table makes, descriptors and the field and member
/// slices inside them, comes from the arena passed to its methods; the
/// table owns none of it and is never deinitialized. Types stay valid as
/// long as that arena.
pub const max_type_depth: usize = 256;
/// XSH's bound on a type's size expanded as a tree, counted in nodes.
pub const max_type_size: u32 = 65_536;

const open_bit: u32 = 1 << 31;

pub const Table = struct {
    descs: std.ArrayList(Desc) = .empty,
    open_descs: std.ArrayList(Desc) = .empty,
    depths: std.ArrayList(u16) = .empty,
    open_depths: std.ArrayList(u16) = .empty,
    sizes: std.ArrayList(u32) = .empty,
    open_sizes: std.ArrayList(u32) = .empty,
    field_comparisons: u64 = 0,
    typed_errors: std.ArrayList(bool) = .empty,
    unit_data: std.ArrayList(bool) = .empty,
    open_typed_errors: std.ArrayList(bool) = .empty,
    depth_exceeded: bool = false,
    /// The descriptors `intern` added to `descs` and to `open_descs`, by content.
    index: DescIndex = .{},
    open_index: DescIndex = .{},

    pub fn init(arena: std.mem.Allocator) error{OutOfMemory}!Table {
        var table: Table = .{};
        try table.descs.appendSlice(arena, &predefined);
        try table.depths.appendNTimes(arena, 0, predefined.len);
        try table.sizes.appendNTimes(arena, 1, predefined.len);
        table.sizes.items[@intFromEnum(Type.rel_path)] = 2;
        try table.typed_errors.appendNTimes(arena, false, predefined.len);
        try table.unit_data.appendNTimes(arena, false, predefined.len);
        return table;
    }

    pub fn desc(self: Table, t: Type) Desc {
        return self.view().desc(t);
    }

    pub fn containsUnitData(self: Table, t: Type) bool {
        std.debug.assert(!self.isOpen(t));
        return self.unit_data.items[@intFromEnum(t)];
    }

    fn descriptorUsesUnitData(self: Table, d: Desc) bool {
        return switch (d) {
            .nominal_record => |nominal_type| self.containsUnitData(nominal_type.base),
            .cli_reset_list => |option| self.containsUnitData(option.list()),
            .list, .nonempty, .optional => |child| self.containsUnitData(child),
            .result => |child| self.containsUnitData(child),
            .typed_result => |pair| self.containsUnitData(pair.item),
            .map => |pair| pair.key == .unit or pair.value == .unit or self.containsUnitData(pair.key) or self.containsUnitData(pair.value),
            .record => |fields| for (fields) |field| {
                if (field.ty == .unit or self.containsUnitData(field.ty)) break true;
            } else false,
            .enumeration => |enum_type| payloads: {
                if (enum_type.payloads) |variants| for (variants) |fields| for (fields) |payload_type| {
                    if (payload_type == .unit or self.containsUnitData(payload_type)) break :payloads true;
                };
                break :payloads false;
            },
            .@"union" => |members| for (members) |member| {
                if (member == .unit or self.containsUnitData(member)) break true;
            } else false,
            else => false,
        };
    }

    fn depthOf(self: Table, t: Type) usize {
        const index = @intFromEnum(t);
        return if (index & open_bit != 0) self.open_depths.items[index & ~open_bit] else self.depths.items[index];
    }

    fn sizeOf(self: Table, t: Type) u32 {
        const index = @intFromEnum(t);
        return if (index & open_bit != 0) self.open_sizes.items[index & ~open_bit] else self.sizes.items[index];
    }

    pub fn exceedsTypeSize(self: Table, t: Type) bool {
        if (t == .poison) return false;
        return self.sizeOf(t) > max_type_size;
    }

    pub fn callableExceedsTypeSize(self: Table, params: []const Type, ret: Type) bool {
        var size: u32 = 1 +| self.sizeOf(ret);
        for (params) |param| size +|= self.sizeOf(param);
        return size > max_type_size;
    }

    fn descriptorSize(self: Table, d: Desc) u32 {
        var size: u32 = 1;
        switch (d) {
            .cli_reset_list => |option| size +|= self.sizeOf(option.list()),
            .list, .set, .stream, .optional => |t| size +|= self.sizeOf(t),
            .nonempty => |t| size +|= self.sizeOf(t) +| 1,
            .result => |t| size +|= self.sizeOf(t) +| 1,
            .nominal_record => |nominal_type| size = self.sizeOf(nominal_type.base),
            .map => |m| size +|= self.sizeOf(m.key) +| self.sizeOf(m.value),
            .callable => |callable| {
                size +|= self.sizeOf(callable.ret);
                for (callable.params) |param| size +|= self.sizeOf(param.ty);
            },
            .typed_result => |r| size +|= self.sizeOf(r.item) +| self.sizeOf(r.failure),
            .record => |fields| for (fields) |f| {
                size +|= self.sizeOf(f.ty);
            },
            .@"union" => |members| for (members) |t| {
                size +|= self.sizeOf(t);
            },
            else => {},
        }
        return size;
    }

    pub fn bounded(self: *Table, arena: std.mem.Allocator, r: IntegerRange) error{OutOfMemory}!Type {
        return self.intern(arena, .{ .bounded = r });
    }

    fn intern(self: *Table, arena: std.mem.Allocator, d: Desc) error{OutOfMemory}!Type {
        var depth: usize = 0;
        switch (d) {
            .cli_reset_list => |option| depth = self.depthOf(option.list()) + 1,
            .list, .nonempty, .set, .stream, .result, .optional => |t| {
                if (t == .poison) return .poison;
                depth = self.depthOf(t) + 1;
            },
            .nominal_record => |nominal_type| {
                if (nominal_type.base == .poison) return .poison;
                depth = self.depthOf(nominal_type.base) + 1;
            },
            .map => |m| {
                if (m.key == .poison or m.value == .poison) return .poison;
                depth = @max(self.depthOf(m.key), self.depthOf(m.value)) + 1;
            },
            .enumeration => |enum_type| {
                if (enum_type.payloads) |variants| for (variants) |fields| for (fields) |payload_type| {
                    if (payload_type == .poison) return .poison;
                    depth = @max(depth, self.depthOf(payload_type) + 1);
                };
            },
            .callable => |callable| {
                if (callable.ret == .poison) return .poison;
                depth = self.depthOf(callable.ret) + 1;
                for (callable.params) |param| {
                    if (param.ty == .poison) return .poison;
                    depth = @max(depth, self.depthOf(param.ty) + 1);
                }
            },
            .typed_result => |r| {
                if (r.item == .poison or r.failure == .poison) return .poison;
                depth = @max(self.depthOf(r.item), self.depthOf(r.failure)) + 1;
            },
            .error_family => |family| {
                depth = 1;
                for (family.variants) |variant| for (variant.fields) |field| {
                    if (field.ty == .poison) return .poison;
                    depth = @max(depth, self.depthOf(field.ty) + 1);
                };
            },
            .record => |fields| {
                depth = 1;
                for (fields) |f| {
                    if (f.ty == .poison) return .poison;
                    depth = @max(depth, self.depthOf(f.ty) + 1);
                }
            },
            .@"union" => |members| {
                depth = 1;
                for (members) |t| {
                    if (t == .poison) return .poison;
                    depth = @max(depth, self.depthOf(t) + 1);
                }
            },
            else => {},
        }
        if (depth > max_type_depth) {
            self.depth_exceeded = true;
            return .poison;
        }
        const open = switch (d) {
            .variable => true,
            .list, .nonempty, .set, .stream, .result, .optional => |t| self.isOpen(t),
            .map => |m| self.isOpen(m.key) or self.isOpen(m.value),
            .typed_result => |r| self.isOpen(r.item) or self.isOpen(r.failure),
            .record => |fields| for (fields) |f| {
                if (self.isOpen(f.ty)) break true;
            } else false,
            .@"union" => |members| for (members) |t| {
                if (self.isOpen(t)) break true;
            } else false,
            else => false,
        };
        const typed_error = self.view().descriptorContainsTypedError(d);
        if (open) {
            if (self.open_index.find(self.open_descs.items, d)) |i| return @enumFromInt(open_bit | i);
            const index: u32 = @intCast(self.open_descs.items.len);
            std.debug.assert(index < open_bit);
            try appendViewed(Desc, &self.open_descs, arena, d);
            try self.open_depths.append(arena, @intCast(depth));
            try self.open_sizes.append(arena, self.descriptorSize(d));
            try appendViewed(bool, &self.open_typed_errors, arena, typed_error);
            try self.open_index.add(arena, self.open_descs.items, index);
            return @enumFromInt(open_bit | index);
        }
        if (self.index.find(self.descs.items, d)) |i| return @enumFromInt(i);
        const index: u32 = @intCast(self.descs.items.len);
        std.debug.assert(index < open_bit);
        try appendViewed(Desc, &self.descs, arena, d);
        try self.depths.append(arena, @intCast(depth));
        try self.sizes.append(arena, self.descriptorSize(d));
        try appendViewed(bool, &self.typed_errors, arena, typed_error);
        try self.unit_data.append(arena, self.descriptorUsesUnitData(d));
        try self.index.add(arena, self.descs.items, index);
        return @enumFromInt(index);
    }

    fn appendViewed(comptime T: type, items: *std.ArrayList(T), arena: std.mem.Allocator, value: T) error{OutOfMemory}!void {
        if (items.items.len == items.capacity) {
            var grown: std.ArrayList(T) = try .initCapacity(arena, @max(8, items.capacity * 2));
            grown.appendSliceAssumeCapacity(items.items);
            items.* = grown;
        }
        items.appendAssumeCapacity(value);
    }

    pub fn isOpen(self: Table, t: Type) bool {
        _ = self;
        return @intFromEnum(t) & open_bit != 0;
    }

    pub fn variable(self: *Table, arena: std.mem.Allocator, id: u32) error{OutOfMemory}!Type {
        return self.intern(arena, .{ .variable = id });
    }

    pub fn moduleHandle(self: *Table, arena: std.mem.Allocator, contract: u32) error{OutOfMemory}!Type {
        return self.intern(arena, .{ .module_handle = contract });
    }

    pub fn loadedModule(self: *Table, arena: std.mem.Allocator) error{OutOfMemory}!Type {
        return self.intern(arena, .loaded_module);
    }

    pub fn moduleCallable(self: *Table, arena: std.mem.Allocator, method: ModuleMethod) error{OutOfMemory}!Type {
        return self.intern(arena, .{ .module_callable = method });
    }

    pub fn closedCallable(self: *Table, arena: std.mem.Allocator, signature: Callable) error{OutOfMemory}!Type {
        return self.intern(arena, .{ .callable = signature });
    }

    pub fn functionRef(self: *Table, arena: std.mem.Allocator, declaration: u32) error{OutOfMemory}!Type {
        return self.intern(arena, .{ .function_ref = declaration });
    }

    pub fn enumeration(self: *Table, arena: std.mem.Allocator, module: u32, enum_name: []const u8, variants: []const []const u8, wire_values: ?[]const []const u8) error{OutOfMemory}!Type {
        return self.intern(arena, .{ .enumeration = .{ .module = module, .name = enum_name, .variants = variants, .wire_values = wire_values } });
    }

    pub fn payloadEnumeration(self: *Table, arena: std.mem.Allocator, module: u32, enum_name: []const u8, variants: []const []const u8, payloads: []const []const Type) error{OutOfMemory}!Type {
        return self.intern(arena, .{ .enumeration = .{ .module = module, .name = enum_name, .variants = variants, .payloads = payloads } });
    }

    pub fn result(self: *Table, arena: std.mem.Allocator, of: Type) error{OutOfMemory}!Type {
        return self.intern(arena, .{ .result = of });
    }

    pub fn typedResult(self: *Table, arena: std.mem.Allocator, success: Type, failure: Type) error{OutOfMemory}!Type {
        if (self.desc(failure) == .failure) return self.result(arena, success);
        return self.intern(arena, .{ .typed_result = .{ .item = success, .failure = failure } });
    }

    pub fn errorValue(self: *Table, arena: std.mem.Allocator) error{OutOfMemory}!Type {
        return self.intern(arena, .failure);
    }

    pub fn assertionError(self: *Table, arena: std.mem.Allocator) error{OutOfMemory}!Type {
        return self.errorFamily(arena, .{ .module = null, .name = "AssertionError", .variants = &.{.{ .name = "Failed", .fields = &.{.{ .name = "message", .ty = .str }} }} });
    }

    pub fn processError(self: *Table, arena: std.mem.Allocator) error{OutOfMemory}!Type {
        const variants = try arena.alloc(ErrorVariant, process_error_variants.len);
        const fields = try arena.dupe(Field, &.{
            .{ .name = "message", .ty = .str },
            .{ .name = "status", .ty = try self.optional(arena, .process_status) },
        });
        for (variants, process_error_variants) |*variant, entry| variant.* = .{ .name = entry.name, .fields = fields, .facets = entry.facets };
        return self.errorFamily(arena, .{ .module = null, .name = "ProcessError", .variants = variants });
    }

    pub fn errorFamily(self: *Table, arena: std.mem.Allocator, family: ErrorFamily) error{OutOfMemory}!Type {
        return self.intern(arena, .{ .error_family = family });
    }

    pub fn nonempty(self: *Table, arena: std.mem.Allocator, of: Type) error{OutOfMemory}!Type {
        return self.intern(arena, .{ .nonempty = of });
    }

    pub fn list(self: *Table, arena: std.mem.Allocator, of: Type) error{OutOfMemory}!Type {
        return self.intern(arena, .{ .list = of });
    }

    pub fn set(self: *Table, arena: std.mem.Allocator, of: Type) error{OutOfMemory}!Type {
        return self.intern(arena, .{ .set = of });
    }

    pub fn stream(self: *Table, arena: std.mem.Allocator, of: Type) error{OutOfMemory}!Type {
        return self.intern(arena, .{ .stream = of });
    }

    pub fn map(self: *Table, arena: std.mem.Allocator, key: Type, value: Type) error{OutOfMemory}!Type {
        return self.intern(arena, .{ .map = .{ .key = key, .value = value } });
    }

    /// `t?`. Optionality is idempotent, and `Null?` is `Null`.
    pub fn cliResetList(self: *Table, arena: std.mem.Allocator, list_type: Type, reset_type: Type) error{OutOfMemory}!Type {
        std.debug.assert(!self.isOpen(list_type) and self.desc(list_type) == .list);
        std.debug.assert(reset_type == .bool or reset_type == .null);
        const members = try arena.create([2]Type);
        members.* = .{ list_type, reset_type };
        return self.intern(arena, .{ .cli_reset_list = .{ .members = members } });
    }

    pub fn optional(self: *Table, arena: std.mem.Allocator, t: Type) error{OutOfMemory}!Type {
        if (t == .null or t == .poison or self.desc(t) == .optional) return t;
        return self.intern(arena, .{ .optional = t });
    }

    /// `t?` for a type argument filling a `T?`: Rust keeps a `T` bound to
    /// `U?` as the nested `U??`, whose values are those of `U?`.
    pub fn nestedOptional(self: *Table, arena: std.mem.Allocator, t: Type) error{OutOfMemory}!Type {
        if (t == .null or t == .poison) return t;
        return self.intern(arena, .{ .optional = t });
    }

    pub fn nominalRecord(self: *Table, arena: std.mem.Allocator, module: u32, type_name: []const u8, base: Type) error{OutOfMemory}!Type {
        std.debug.assert(!self.isOpen(base));
        std.debug.assert(self.view().isRecord(base));
        std.debug.assert(self.view().nominal(base) == null);
        return self.intern(arena, .{ .nominal_record = .{ .module = module, .name = type_name, .base = base } });
    }

    /// A record of `fields`, which need not be sorted. Returns null when two
    /// fields share a name.
    pub fn record(self: *Table, arena: std.mem.Allocator, fields: []const Field) error{OutOfMemory}!?Type {
        const sorted = try arena.dupe(Field, fields);
        std.mem.sort(Field, sorted, self, struct {
            fn lessThan(table: *Table, a: Field, b: Field) bool {
                table.field_comparisons += 1;
                return std.mem.order(u8, a.name, b.name) == .lt;
            }
        }.lessThan);
        if (sorted.len > 1) for (sorted[1..], 0..) |f, i| {
            if (std.mem.eql(u8, f.name, sorted[i].name)) return null;
        };
        const interned = try self.intern(arena, .{ .record = sorted });
        return interned;
    }

    pub fn @"union"(self: *Table, arena: std.mem.Allocator, members: []const Type) error{OutOfMemory}!Type {
        return self.intern(arena, .{ .@"union" = try arena.dupe(Type, members) });
    }

    /// A view of the types interned so far. It stays valid for those types
    /// while later ones are interned, and does not cover the later ones.
    pub fn view(self: Table) View {
        return .{ .descs = self.descs.items, .open_descs = self.open_descs.items, .typed_errors = self.typed_errors.items, .open_typed_errors = self.open_typed_errors.items };
    }

    pub fn isList(self: Table, t: Type) bool {
        return self.view().isList(t);
    }

    pub fn item(self: Table, t: Type) Type {
        return self.view().item(t);
    }

    pub fn assignable(self: Table, from: Type, to: Type) bool {
        return self.view().assignable(from, to);
    }

    pub fn name(self: Table, arena: std.mem.Allocator, t: Type) error{OutOfMemory}![]const u8 {
        return self.view().name(arena, t);
    }
};

const ModuleCallType = enum { data, any, root, data_result, unit_result };

/// Type queries over a table's descriptors, which the indexed program
/// carries. A view borrows the descriptors: results that are slices, such as
/// a record's fields, point into them and live as long as they do.
fn ViewFor(comptime Descriptor: type) type {
    return struct {
    const Self = @This();
    descs: []const Descriptor,
    open_descs: []const Descriptor = &.{},
    typed_errors: []const bool = &.{},
    open_typed_errors: []const bool = &.{},

    pub fn integerBase(self: Self, t: Type) Type {
        return switch (self.desc(t)) {
            .bounded => |r| r.base,
            else => t,
        };
    }

    fn asDesc(d: Descriptor) Desc {
        if (Descriptor == Desc) return d;
        return switch (d) {
            .cli_reset_list => |option| .{ .cli_reset_list = option },
            .bounded => |r| .{ .bounded = r },
            .scalar => .scalar,
            .failure => .failure,
            .module_handle => |contract| .{ .module_handle = contract },
            .loaded_module => .loaded_module,
            .module_callable => |method| .{ .module_callable = method },
            .function_ref => |declaration| .{ .function_ref = declaration },
            .callable => |value| .{ .callable = value },
            .list => |t| .{ .list = t },
            .nonempty => |t| .{ .nonempty = t },
            .set => |t| .{ .set = t },
            .stream => |t| .{ .stream = t },
            .result => |t| .{ .result = t },
            .typed_result => |r| .{ .typed_result = r },
            .error_family => |e| .{ .error_family = e },
            .optional => |t| .{ .optional = t },
            .map => |m| .{ .map = .{ .key = m.key, .value = m.value } },
            .record => |fields| .{ .record = fields },
            .nominal_record => |record| .{ .nominal_record = record },
            .@"union" => |members| .{ .@"union" = members },
            .enumeration => |e| .{ .enumeration = .{ .module = e.module, .name = e.name, .variants = e.variants, .wire_values = e.wire_values, .payloads = e.payloads } },
        };
    }

    pub fn isErrorField(self: Self, ty: Type) bool {
        return ty.isOwnedHandle() or ty == .any or self.isErrorFieldData(ty);
    }

    /// Data an error field holds, at any depth.
    fn isErrorFieldData(self: Self, ty: Type) bool {
        if (self.integerBase(ty).isScalar() or ty == .process_status) return true;
        return switch (self.desc(ty)) {
            // Payloads that nest further belong to declarations checked on their own.
            .enumeration, .error_family, .failure => true,
            .optional, .list, .nonempty => |inner| self.isErrorFieldData(inner),
            .map => |map| map.key == .str and (map.value == .any or self.isErrorFieldData(map.value)),
            .record => |fields| for (fields) |part| {
                if (!self.isErrorFieldData(part.ty)) break false;
            } else true,
            else => false,
        };
    }

    pub fn isErrorData(self: Self, ty: Type) bool {
        if (self.integerBase(ty).isScalar() or ty == .process_status) return true;
        return switch (self.desc(ty)) {
            .optional, .list, .nonempty => |inner| self.isErrorData(inner),
            .record => |fields| for (fields) |part| {
                if (!self.isErrorData(part.ty)) break false;
            } else true,
            else => false,
        };
    }

    pub fn isOpaqueReference(self: Self, ty: Type) bool {
        var current = ty;
        var depth: usize = 0;
        while (depth < self.descs.len) : (depth += 1) {
            switch (self.desc(current)) {
                .callable => return true,
                .module_handle, .loaded_module, .function_ref, .failure => return depth == 0,
                .optional, .list, .nonempty, .result => |inner| current = inner,
                .map => |m| current = m.value,
                else => return false,
            }
        }
        return true;
    }

    /// Why the descriptors are not a table interning could have built, or
    /// null: the predefined entries first, optionals not nested, record
    /// fields sorted and unique. Components precede their owners except
    /// for enum payloads that lead back to the owning enum.
    pub fn malformed(self: Self) ?[]const u8 {
        if (self.descs.len < predefined.len) return "the type table lacks the predefined types";
        for (self.descs[0..predefined.len]) |d| if (d != .scalar) return "a predefined type is not scalar";
        return self.malformedFrom(predefined.len);
    }

    /// An enum's own type, or lists, maps and optionals that lead back to it.
    fn leadsToOwner(self: Self, ty: Type, owner: usize) bool {
        var index: usize = @intFromEnum(ty);
        if (index == owner) return true;
        for (0..max_type_depth) |_| {
            if (index <= owner or index >= self.descs.len) return false;
            const inner = switch (self.descs[index]) {
                .list, .optional => |element| @intFromEnum(element),
                .map => |map| @intFromEnum(map.value),
                else => return false,
            };
            if (inner == owner) return true;
            if (inner >= index) return false;
            index = inner;
        }
        return false;
    }

    /// The first problem `malformed` reports among the compound types from
    /// index `start` on; assert `start` is past the predefined types.
    pub fn malformedFrom(self: Self, start: usize) ?[]const u8 {
        std.debug.assert(start >= predefined.len);
        for (self.descs[start..], start..) |d, i| {
            const earlier = struct {
                fn check(t: Type, at: usize) bool {
                    return @intFromEnum(t) < at and t != .poison;
                }
            }.check;
            switch (asDesc(d)) {
                .bounded => |r| if ((r.base != .int and r.base != .uint) or r.low > r.high or (r.base == .uint and r.low < 0)) return "invalid integer bounds",
                .scalar => return "a compound type is marked scalar",
                .variable => return "an unresolved inference type",
                .module_handle, .loaded_module, .module_callable, .function_ref => {},
                .callable => |callable| {
                    if (callable.pure and callable.effects != 0) return "a pure callable with effects";
                    if (callable.effects) |effects| if (effects & 128 != 0) return "a callable with unknown effects";
                    if (!earlier(callable.ret, i)) return "a callable result of an invalid type";
                    for (callable.params, 0..) |param, pi| {
                        if (param.name.len == 0 or !earlier(param.ty, i)) return "a callable parameter of an invalid type";
                        for (callable.params[0..pi]) |prior| if (std.mem.eql(u8, prior.name, param.name)) return "a repeated callable parameter";
                    }
                },
                .enumeration => |e| {
                    if (e.payloads) |payloads| {
                        if (payloads.len != e.variants.len or e.wire_values != null) return "an enum with invalid payloads";
                        for (payloads) |payload| for (payload) |ty| {
                            if (self.leadsToOwner(ty, i)) continue;
                            if (!earlier(ty, i) or ty == .unit or self.isOpaqueReference(ty)) return "an enum with an invalid payload type";
                        };
                    }
                    if (e.variants.len == 0) return "an enum without variants";
                    if (e.wire_values) |values| {
                        if (values.len != e.variants.len) return "an enum with mismatched wire values";
                        for (values, 0..) |value, index| {
                            if (!std.unicode.utf8ValidateSlice(value)) return "an enum with invalid UTF-8 wire values";
                            for (values[0..index]) |prior| if (std.mem.eql(u8, value, prior)) return "an enum with repeated wire values";
                        }
                    }
                    for (e.variants, 0..) |variant, vi| {
                        if (variant.len == 0) return "an enum variant without a name";
                        for (e.variants[0..vi]) |prior| if (std.mem.eql(u8, variant, prior)) return "a repeated enum variant";
                    }
                },
                .result => |t| if (!earlier(t, i) or (self.desc(t) == .optional and self.desc(self.desc(t).optional) == .callable)) return "a result of an invalid type",
                .typed_result => |r| {
                    if (!earlier(r.item, i) or !earlier(r.failure, i)) return "a typed result of invalid types";
                    const failure = self.desc(r.failure);
                    const supported_failure = switch (failure) {
                        .error_family, .result, .typed_result, .callable => true,
                        .record => self.isErrorData(r.failure),
                        .optional => |inner| inner == .str,
                        else => r.failure == .str or r.failure == .null,
                    };
                    if (!supported_failure) return "a typed result of invalid types";
                    if (self.isOpaqueReference(r.item) and self.desc(r.item) != .callable) return "a typed result of invalid types";
                },
                .error_family => |family| {
                    if (family.name.len == 0 or family.variants.len == 0) return "an unnamed error family or empty variant set";
                    for (family.variants, 0..) |variant, vi| {
                        if (variant.name.len == 0) return "an unnamed error variant";
                        for (family.variants[0..vi]) |previous| if (std.mem.eql(u8, previous.name, variant.name)) return "a repeated error variant";
                        for (variant.fields, 0..) |entry, fi| {
                            if (!earlier(entry.ty, i)) return "an error field of an invalid type";
                            if (!self.isErrorField(entry.ty)) return "an error field of an invalid type";
                            for (variant.fields[0..fi]) |previous| if (std.mem.eql(u8, previous.name, entry.name)) return "a repeated error field";
                        }
                    }
                    // Process operations construct payloads by variant and field index.
                    if (isProcessErrorFamily(family)) {
                        if (family.variants.len != process_error_variants.len) return "invalid ProcessError variants";
                        for (family.variants, process_error_variants) |variant, expected| {
                            if (!std.mem.eql(u8, variant.name, expected.name) or variant.implicit_message or
                                variant.facets.len != expected.facets.len) return "invalid ProcessError variant";
                            for (variant.facets, expected.facets) |facet, expected_name| {
                                if (!std.mem.eql(u8, facet, expected_name)) return "invalid ProcessError facet";
                            }
                            const fields = variant.fields;
                            if (fields.len != 2 or !std.mem.eql(u8, fields[0].name, "message") or fields[0].ty != .str or
                                !std.mem.eql(u8, fields[1].name, "status") or self.desc(fields[1].ty) != .optional or
                                self.desc(fields[1].ty).optional != .process_status) return "invalid ProcessError fields";
                        }
                    }
                },
                .failure => {},
                .list, .nonempty => |t| {
                    if (!earlier(t, i)) return "a list of an invalid item type";
                    switch (self.desc(t)) {
                        .callable, .list, .nonempty, .failure => {},
                        else => if (self.isOpaqueReference(t)) return "a list of an invalid item type",
                    }
                },
                .set => |t| if (!t.isSetItem() or !earlier(t, i)) return "a set of an invalid item type",
                .stream => |t| if (!earlier(t, i) or t == .unit or self.isOpaqueReference(t)) return "a stream of an invalid item type",
                .map => |m| if (!earlier(m.key, i) or !earlier(m.value, i) or m.key == .unit or m.value == .unit or self.isOpaqueReference(m.key) or
                    (self.isOpaqueReference(m.value) and self.desc(m.value) != .failure and
                        !(self.desc(m.value) == .callable and self.desc(m.value).callable.pure))) return "a map of invalid types",
                .cli_reset_list => |option| if (!earlier(option.list(), i) or self.desc(option.list()) != .list or
                    (option.members[1] != .null and option.members[1] != .bool)) return "invalid resettable CLI list",
                .optional => |t| {
                    if (!earlier(t, i) or t == .null) return "an optional of an invalid type";
                    if (self.descs[@intFromEnum(t)] == .module_handle or self.descs[@intFromEnum(t)] == .loaded_module) return "an optional module handle";
                    if (self.descs[@intFromEnum(t)] == .function_ref) return "an optional function reference";
                },
                .nominal_record => |record| {
                    if (record.name.len == 0 or !earlier(record.base, i) or !self.isRecord(record.base) or self.nominal(record.base) != null) return "an invalid nominal record";
                    for (self.descs[predefined.len..i]) |prior| {
                        const earlier_type = asDesc(prior);
                        if (earlier_type == .nominal_record and earlier_type.nominal_record.module == record.module and std.mem.eql(u8, earlier_type.nominal_record.name, record.name)) return "a repeated nominal record identity";
                    }
                },
                .record => |fields| for (fields, 0..) |f, fi| {
                    if (!earlier(f.ty, i) or f.ty == .unit) return "a record field of an invalid type";
                    switch (self.desc(f.ty)) {
                        .function_ref, .callable, .list, .nonempty => {},
                        .optional => |inner| if (self.desc(inner) != .callable and self.isOpaqueReference(f.ty)) return "a record field of an invalid type",
                        else => if (self.isOpaqueReference(f.ty)) return "a record field of an invalid type",
                    }
                    if (fi != 0 and std.mem.order(u8, fields[fi - 1].name, f.name) != .lt) return "record fields are not sorted and unique";
                },
                .@"union" => |members| {
                    if (members.len < 2) return "a union of fewer than two members";
                    for (members, 0..) |m, mi| {
                        if (!earlier(m, i)) return "invalid union member";
                        if (!self.supportsUnionMember(members, mi)) return "invalid non-scalar union member";
                        if (std.mem.indexOfScalar(Type, members[0..mi], m) != null) return "a union lists a member twice";
                    }
                },
            }
        }
        return null;
    }

    /// Whether `t` names an entry of the table that may hold a value.
    pub fn valid(self: Self, t: Type) bool {
        const index = @intFromEnum(t);
        if (index & open_bit != 0) return index & ~open_bit < self.open_descs.len;
        return index < self.descs.len and t != .poison;
    }

    pub fn rawDesc(self: Self, t: Type) Descriptor {
        const index = @intFromEnum(t);
        return if (index & open_bit != 0) self.open_descs[index & ~open_bit] else self.descs[index];
    }

    pub fn methodReceiver(self: Self, t: Type) Type {
        const raw = self.rawDesc(t);
        return if (raw == .cli_reset_list) raw.cli_reset_list.list() else t;
    }

    pub fn nominal(self: Self, t: Type) ?NominalRecord {
        const raw = self.rawDesc(t);
        return if (raw == .nominal_record) raw.nominal_record else null;
    }

    pub fn desc(self: Self, t: Type) Descriptor {
        const raw = self.rawDesc(t);
        if (raw == .cli_reset_list) return raw.cli_reset_list.storage(Descriptor);
        return if (raw == .nominal_record) self.rawDesc(raw.nominal_record.base) else raw;
    }

    pub fn isList(self: Self, t: Type) bool {
        return self.desc(t) == .list or self.desc(t) == .nonempty;
    }

    pub fn isOptional(self: Self, t: Type) bool {
        return self.desc(t) == .optional;
    }

    pub fn observesFailure(self: Self, t: Type) bool {
        return self.observesAssertionFailure(t) or self.isProcessResult(t);
    }

    pub fn observesAssertionFailure(self: Self, t: Type) bool {
        const result = self.desc(t);
        if (result == .result) return true;
        if (result != .typed_result) return false;
        const failure = self.desc(result.typed_result.failure);
        return failure == .error_family and isAssertionErrorFamily(failure.error_family);
    }

    /// A nominal failure can widen to Error before an assignment wraps the
    /// Result in an optional. Each copy still has to verify independently.
    pub fn resultStoreIntermediate(self: Self, from: Type, to: Type) ?Type {
        if (self.desc(from) != .typed_result or !self.isOptional(to)) return null;
        const inner = self.present(to);
        if (self.desc(inner) != .result or !self.assignable(from, inner)) return null;
        return inner;
    }

    pub fn isProcessResult(self: Self, t: Type) bool {
        const result = self.desc(t);
        if (result != .typed_result) return false;
        return self.isProcessError(result.typed_result.failure);
    }

    pub fn isProcessError(self: Self, t: Type) bool {
        const failure = self.desc(t);
        return failure == .error_family and isProcessErrorFamily(failure.error_family);
    }

    pub fn isJsonCompatible(self: Self, ty: Type) bool {
        return switch (self.integerBase(ty)) {
            .any, .null, .bool, .int, .uint, .float, .str, .erased_record, .poison => true,
            else => switch (self.desc(ty)) {
                .list, .nonempty, .stream, .set, .optional => |element| self.isJsonCompatible(element),
                .map => |map| map.key == .str and self.isJsonCompatible(map.value),
                .record => |fields| for (fields) |part| {
                    if (!self.isJsonCompatible(part.ty)) break false;
                } else true,
                .@"union" => |members| for (members) |member| {
                    if (!self.isJsonCompatible(member)) break false;
                } else true,
                .enumeration => |tag| tag.wire_values != null,
                else => false,
            },
        };
    }

    pub fn isExtremaItem(self: Self, ty: Type) bool {
        if (ty == .int or ty == .uint or ty == .float or ty == .duration or ty == .str or ty == .bool or ty == .path) return true;
        return switch (self.desc(ty)) {
            .record => self.isRecordExtremaItem(ty),
            else => false,
        };
    }

    pub fn isSortKey(self: Self, ty: Type) bool {
        if (self.integerBase(ty).isScalarSortKey()) return true;
        return switch (self.desc(ty)) {
            .record => |fields| for (fields) |field_value| {
                if (!self.isSortKey(field_value.ty)) break false;
            } else true,
            else => false,
        };
    }

    fn isRecordExtremaItem(self: Self, ty: Type) bool {
        if (ty == .int or ty == .uint or ty == .float or ty == .duration or ty == .str or ty == .bool or ty == .path) return true;
        return switch (self.desc(ty)) {
            .record => |fields| for (fields) |entry| {
                if (!self.isRecordExtremaItem(entry.ty)) break false;
            } else true,
            else => false,
        };
    }

    pub fn sumItem(self: Self, input: Type) ?Type {
        const descriptor = self.desc(input);
        if (descriptor == .list) return descriptor.list;
        if (descriptor == .set) return descriptor.set;
        if (descriptor != .typed_result or descriptor.typed_result.failure != .str) return null;
        const success = self.desc(descriptor.typed_result.item);
        return if (success == .list) success.list else null;
    }

    pub fn isReduceSumItem(self: Self, ty: Type) bool {
        if (ty == .int or ty == .float or ty == .str or ty == .bool) return true;
        return switch (self.desc(ty)) {
            .record => |fields| for (fields) |field_value| {
                if (!self.isList(field_value.ty) and !self.isReduceSumItem(field_value.ty)) break false;
            } else true,
            else => false,
        };
    }

    pub fn isStreamItem(self: Self, ty: Type) bool {
        if (ty.isScalar() or ty.isOwnedHandle() or ty == .erased_record) return true;
        return switch (self.desc(ty)) {
            .list, .record, .result, .typed_result => true,
            else => false,
        };
    }

    /// What a queue from `List.to_queue()` may hold: anything a stream may
    /// yield that a worker can also be given.
    pub fn isQueueItem(self: Self, ty: Type) bool {
        return self.isStreamItem(ty) and !ty.isOwnedHandle();
    }

    pub fn isStreamError(self: Self, ty: Type) bool {
        const descriptor = self.desc(ty);
        if (descriptor != .error_family) return false;
        return for (descriptor.error_family.variants) |variant| {
            if (streamErrorMessageField(variant) == null) break false;
        } else true;
    }

    pub fn keysItem(self: Self, receiver: Type) ?Type {
        if (self.isRecord(receiver) or receiver == .erased_record) return .str;
        return switch (self.desc(receiver)) {
            .map => |map| map.key,
            else => null,
        };
    }

    pub fn isRecord(self: Self, t: Type) bool {
        return self.desc(t) == .record;
    }

    pub fn supportsPureHandleArgument(self: Self, ty: Type) bool {
        return self.pureHandleArgumentFits(ty, 0);
    }

    pub fn supportsProcHandleArgument(self: Self, ty: Type) bool {
        return self.desc(ty) == .stream or self.supportsPureHandleArgument(ty);
    }

    pub fn supportsPureErasure(self: Self, signature: Callable) bool {
        if (!signature.pure or !self.assignable(signature.ret, .any)) return false;
        for (signature.params) |param| if (!self.supportsPureHandleArgument(param.ty)) return false;
        return true;
    }

    fn supportsProcErasure(self: Self, signature: Callable) bool {
        if (signature.pure) return false;
        const payload = switch (self.desc(signature.ret)) {
            .result => |success| success,
            .typed_result => |result| result.item,
            else => signature.ret,
        };
        if (!self.assignable(payload, .any)) return false;
        for (signature.params) |param| if (!self.supportsPureHandleArgument(param.ty)) return false;
        return true;
    }

    pub fn isArgvItem(self: Self, ty: Type) bool {
        if (self.desc(ty) == .bounded) return true;
        return switch (ty) {
            .str, .path, .rel_path, .int, .uint, .bool, .duration => true,
            else => switch (self.desc(ty)) {
                .@"union" => |members| for (members) |member| {
                    if (!self.isArgvItem(member)) break false;
                } else true,
                else => false,
            },
        };
    }

    pub fn isDisplayable(self: Self, ty: Type) bool {
        if (self.integerBase(ty).isDisplayable()) return true;
        const descriptor = self.desc(ty);
        return descriptor == .enumeration and descriptor.enumeration.wire_values != null;
    }

    fn pureHandleArgumentFits(self: Self, ty: Type, depth: usize) bool {
        if (depth > max_type_depth) return false;
        if (self.integerBase(ty).isScalar() or ty == .null or ty == .pure_handle or ty == .any or ty == .erased_record) return true;
        return switch (self.desc(ty)) {
            .list, .nonempty, .optional => |child| self.pureHandleArgumentFits(child, depth + 1),
            .record => |fields| for (fields) |member| {
                if (!self.pureHandleArgumentFits(member.ty, depth + 1)) break false;
            } else true,
            .@"union" => |members| for (members) |member| {
                if (!member.isScalar() and member != .null) break false;
            } else true,
            .enumeration => true,
            else => false,
        };
    }

    // Maps and sets cross a module boundary only when every contained
    // value is detached by copyModuleData. In particular, neither a nested
    // erased value nor a child-local handle is an admissible collection item.
    fn closedModuleCollectionData(self: Self, t: Type) bool {
        if (!self.valid(t)) return false;
        switch (t) {
            .int, .uint, .duration, .bool, .str, .bytes, .path, .rel_path, .float, .regex, .digest => return true,
            else => {},
        }
        return switch (self.rawDesc(t)) {
            .optional, .list => |inner| self.closedModuleCollectionData(inner),
            .map => |m| m.key.isSetItem() and self.closedModuleCollectionData(m.value),
            .set => |inner| inner.isSetItem(),
            .record => |fields| for (fields) |member| {
                if (!self.closedModuleCollectionData(member.ty)) break false;
            } else true,
            else => false,
        };
    }

    // Container contracts are invariant: neither a different integer domain
    // nor a differently shaped record can occupy a nested collection slot.
    // Descriptor indices are local to each independently prepared module.
    fn sameModuleCollectionData(self: Self, wanted: Type, child: Self, got: Type) bool {
        if (!self.closedModuleCollectionData(wanted) or !child.closedModuleCollectionData(got)) return false;
        return self.sameModuleCollectionShape(wanted, child, got);
    }

    fn sameModuleCollectionShape(self: Self, wanted: Type, child: Self, got: Type) bool {
        if (@intFromEnum(wanted) < Type.builtin_count or @intFromEnum(got) < Type.builtin_count) return wanted == got;
        const left = self.rawDesc(wanted);
        const right = child.rawDesc(got);
        return switch (left) {
            .optional => |inner| right == .optional and self.sameModuleCollectionShape(inner, child, right.optional),
            .list => |inner| right == .list and self.sameModuleCollectionShape(inner, child, right.list),
            .map => |m| right == .map and m.key == right.map.key and self.sameModuleCollectionShape(m.value, child, right.map.value),
            .set => |inner| right == .set and inner == right.set,
            .record => |fields| right == .record and fields.len == right.record.len and for (fields) |member| {
                const index = child.field(got, member.name) orelse break false;
                if (!self.sameModuleCollectionShape(member.ty, child, right.record[index].ty)) break false;
            } else true,
            else => false,
        };
    }

    fn moduleData(self: Self, t: Type) bool {
        if (t.isScalar() or t == .erased_record) return true;
        return switch (self.desc(t)) {
            .optional, .list => |inner| self.moduleData(inner),
            .map, .set => self.closedModuleCollectionData(t),
            .enumeration => |e| e.wire_values != null,
            .record => |fields| for (fields) |member| {
                if (!self.moduleData(member.ty)) break false;
            } else true,
            else => false,
        };
    }

    /// The sole return shape admitted for comparison-only module contracts.
    /// This is intentionally not a moduleCallType: no such value can cross
    /// an evaluator boundary merely because its signature is comparable.
    pub fn moduleComparisonFamily(self: Self, t: Type) ?ErrorFamily {
        if (!self.valid(t)) return null;
        const result = self.rawDesc(t);
        if (result != .typed_result or result.typed_result.item != .int or !self.valid(result.typed_result.failure)) return null;
        const failure = self.rawDesc(result.typed_result.failure);
        if (failure != .error_family or failure.error_family.module == null) return null;
        return failure.error_family;
    }

    pub fn moduleCallType(self: Self, t: Type, position: enum { parameter, result }) ?ModuleCallType {
        if (!self.valid(t)) return null;
        if (t == .any) return .any;
        if (t == .fs_root and position == .parameter) return .root;
        if (position == .result and self.rawDesc(t) == .result) {
            const inner = self.rawDesc(t).result;
            if (inner == .unit) return .unit_result;
            return if (self.moduleData(inner)) .data_result else null;
        }
        return if (self.moduleData(t)) .data else null;
    }

    pub fn moduleTypeFits(self: Self, wanted: Type, child: Self, got: Type) bool {
        if (@intFromEnum(wanted) < Type.builtin_count or @intFromEnum(got) < Type.builtin_count) return wanted == got;
        const left = self.desc(wanted);
        const right = child.desc(got);
        return switch (left) {
            .optional => |inner| right == .optional and self.moduleTypeFits(inner, child, right.optional),
            .list => |inner| right == .list and self.moduleTypeFits(inner, child, right.list),
            .map, .set => self.sameModuleCollectionData(wanted, child, got),
            .result => |inner| right == .result and self.moduleTypeFits(inner, child, right.result),
            .enumeration => |a| blk: {
                if (right != .enumeration or a.wire_values == null) break :blk false;
                const b = right.enumeration;
                if (b.wire_values == null or a.variants.len != b.variants.len or !std.mem.eql(u8, a.name, b.name)) break :blk false;
                if (Descriptor == RuntimeDesc) {
                    if (!std.mem.eql(u8, a.origin orelse break :blk false, b.origin orelse break :blk false)) break :blk false;
                } else if (a.module != b.module) break :blk false;
                for (a.variants, b.variants, a.wire_values.?, b.wire_values.?) |x, y, u, v| {
                    if (!std.mem.eql(u8, x, y) or !std.mem.eql(u8, u, v)) break :blk false;
                }
                break :blk true;
            },
            .record => |fields| right == .record and for (fields) |part| {
                const index = child.field(got, part.name) orelse break false;
                if (!self.moduleTypeFits(part.ty, child, right.record[index].ty)) break false;
            } else true,
            else => false,
        };
    }

    pub fn moduleParameterFits(self: Self, wanted: Type, child: Self, got: Type) bool {
        if (!self.valid(wanted) or !child.valid(got)) return false;
        if (child.desc(got) == .optional and !self.isOptional(wanted)) return self.moduleParameterFits(wanted, child, child.desc(got).optional);
        if (child.desc(got) == .@"union") {
            for (child.desc(got).@"union") |member| if (self.moduleParameterFits(wanted, child, member)) return true;
            return false;
        }
        const left = self.moduleCallType(wanted, .parameter);
        const right = child.moduleCallType(got, .parameter);
        if (left != null and right != null) {
            if (left == .root or right == .root) return left == right;
            return left == .any or right == .any or child.moduleTypeFits(got, self, wanted);
        }
        // Only compare descriptors whose children are builtins. Other type
        // indices are local to each module, even when the numbers agree.
        return self.comparableModuleParameter(wanted) and child.comparableModuleParameter(got) and
            equalDesc(asDesc(self.rawDesc(wanted)), asDesc(child.rawDesc(got)));
    }

    fn moduleScalar(t: Type) bool {
        return t == .int or t == .str or t == .bool or t == .any;
    }

    // A contract may inspect these signatures without transporting their
    // values. Calling the method still requires moduleCallType.
    pub fn comparableModuleParameter(self: Self, t: Type) bool {
        if (!self.valid(t)) return false;
        if (self.moduleCallType(t, .parameter) != null) return true;
        return switch (self.rawDesc(t)) {
            .list => |element| moduleScalar(element),
            .record => |members| for (members) |member| {
                if (!moduleScalar(member.ty)) break false;
            } else true,
            .callable => |sig| sig.pure and moduleScalar(sig.ret) and for (sig.params) |argument| {
                if (!moduleScalar(argument.ty)) break false;
            } else true,
            else => false,
        };
    }

    pub fn supportsModuleValue(self: Self, t: Type) bool {
        return switch (self.present(t)) {
            .int, .str, .bool, .path => true,
            else => false,
        };
    }

    pub fn isCommandEnvValue(self: Self, ty: Type) bool {
        return switch (ty) {
            .str, .path, .rel_path, .int, .uint, .bool, .duration => true,
            else => self.isList(ty),
        };
    }

    pub fn isArgvWordList(self: Self, t: Type) bool {
        return self.isList(t) and self.isArgvWord(self.item(t));
    }

    pub fn isArgvWord(self: Self, ty: Type) bool {
        if (!self.isUnion(ty)) return std.mem.indexOfScalar(Type, &argv_word_types, ty) != null;
        const members = self.desc(ty).@"union";
        if (members.len != argv_word_types.len) return false;
        for (argv_word_types) |word| {
            if (std.mem.indexOfScalar(Type, members, word) == null) return false;
        }
        return true;
    }

    /// A list's item type.
    pub fn item(self: Self, t: Type) Type {
        return switch (self.desc(t)) { .list => |element| element, .nonempty => |element| element, else => unreachable };
    }

    /// `t` without optionality.
    pub fn present(self: Self, t: Type) Type {
        return switch (self.desc(t)) {
            .optional => |inner| inner,
            else => t,
        };
    }

    pub fn supportsUnionMember(self: Self, members: []const Type, index: usize) bool {
        const member = members[index];
        if (self.integerBase(member).isScalar() or isFilesystemAuthorityUnion(members)) return true;
        switch (self.desc(member)) {
            .enumeration => return true,
            .record => |fields| for (members[0..index]) |previous| {
                if (self.isRecord(previous) and sameFieldNames(fields, self.desc(previous).record)) return false;
            },
            .map => for (members[0..index]) |previous| {
                if (self.desc(previous) == .map) return false;
            },
            .list, .nonempty => |element| {
                if (!element.isScalar()) return false;
                for (members[0..index]) |previous| if (self.isList(previous)) return false;
            },
            else => return false,
        }
        return true;
    }

    pub fn isUnion(self: Self, t: Type) bool {
        return self.desc(t) == .@"union";
    }

    pub fn fallbackPayload(self: Self, ty: Type) ?Type {
        return switch (self.desc(ty)) {
            .optional, .result => |payload| payload,
            .typed_result => |result| result.item,
            else => null,
        };
    }

    /// Whether `t` is `u` or one of its members.
    pub fn within(self: Self, t: Type, u: Type) bool {
        if (self.fitsValidatedBase(t, u)) return true;
        if (u == .any or (u == .erased_record and self.isRecord(t))) return true;
        if (self.isUnion(t)) {
            for (self.desc(t).@"union") |m| {
                if (m == u) continue;
                if (!self.isUnion(u) or std.mem.indexOfScalar(Type, self.desc(u).@"union", m) == null) return false;
            }
            return true;
        }
        if (!self.isUnion(u)) return false;
        if (t == .uint and std.mem.indexOfScalar(Type, self.desc(u).@"union", .int) != null) return true;
        return std.mem.indexOfScalar(Type, self.desc(u).@"union", t) != null;
    }

    pub fn callableReturnFits(self: Self, from: Type, to: Type) bool {
        const source = self.desc(from);
        const target = self.desc(to);
        if (source == .typed_result and target == .result and self.desc(source.typed_result.failure) == .error_family)
            return self.fitsValidatedBase(source.typed_result.item, target.result);
        return self.fitsValidatedBase(from, to);
    }

    fn callableFits(self: Self, actual: Callable, expected: Callable) bool {
        if (actual.pure != expected.pure or actual.params.len != expected.params.len) return false;
        if (expected.effects) |allowed| if (actual.effects == null or uncoveredEffects(actual.effects.?, allowed) != 0) return false;
        for (actual.params, expected.params) |left, right| {
            if (left.ty != right.ty or !std.mem.eql(u8, left.name, right.name)) return false;
        }
        return self.callableReturnFits(actual.ret, expected.ret);
    }

    fn fitsValidatedBase(self: Self, from: Type, to: Type) bool {
        if (from == to or (from == .rel_path and to == .path)) return true;
        if (self.nominal(to) != null) return false;
        const source = self.desc(from);
        const target = self.desc(to);
        return switch (source) {
            .bounded => |r| r.base == to or (r.base == .uint and to == .int),
            .callable => |signature| target == .callable and self.callableFits(signature, target.callable),
            .list => |element| target == .list and self.fitsValidatedBase(element, target.list),
            .nonempty => |element| switch (target) {
                .list, .nonempty => |base| self.fitsValidatedBase(element, base),
                else => false,
            },
            .optional => |element| target == .optional and self.fitsValidatedBase(element, target.optional),
            .result => |element| target == .result and self.fitsValidatedBase(element, target.result),
            .typed_result => |result| target == .typed_result and self.fitsValidatedBase(result.item, target.typed_result.item) and self.fitsValidatedBase(result.failure, target.typed_result.failure),
            .stream => |element| target == .stream and self.fitsValidatedBase(element, target.stream),
            .map => |map| target == .map and map.key == target.map.key and self.fitsValidatedBase(map.value, target.map.value),
            .record => |fields| blk: {
                if (target != .record or target.record.len != fields.len) break :blk false;
                for (fields, target.record) |entry, base| {
                    if (!std.mem.eql(u8, entry.name, base.name) or !self.fitsValidatedBase(entry.ty, base.ty)) break :blk false;
                }
                break :blk true;
            },
            .@"union" => |members| blk: {
                if (target != .@"union" or target.@"union".len != members.len) break :blk false;
                for (members) |member| {
                    for (target.@"union") |base| {
                        if (self.fitsValidatedBase(member, base)) break;
                    } else break :blk false;
                }
                for (target.@"union") |base| {
                    for (members) |member| {
                        if (self.fitsValidatedBase(member, base)) break;
                    } else break :blk false;
                }
                break :blk true;
            },
            else => false,
        };
    }

    /// Whether a value of type `from` may be used where `to` is expected:
    /// equal types, optional widening (including a Result's success type
    /// when its failure type is unchanged), and members of a union.
    pub fn assignable(self: Self, from: Type, to: Type) bool {
        return self.assignableAt(from, to, true);
    }

    pub fn widenFits(self: Self, from: Type, to: Type) bool {
        return self.widenFitsAt(from, to, 0);
    }

    fn widenFitsAt(self: Self, from: Type, to: Type, depth: usize) bool {
        std.debug.assert(depth <= max_type_depth + 1);
        if (depth > max_type_depth) return false;
        if (self.assignable(from, to)) return true;
        const source = self.desc(from);
        const target = self.desc(to);
        if (target == .optional) return self.widenFitsAt(from, target.optional, depth + 1);
        if (source == .list and target == .list) return self.widenFitsAt(source.list, target.list, depth + 1);
        if (source == .record and target == .record and self.nominal(to) == null) {
            if (source.record.len != target.record.len) return false;
            for (target.record) |field_entry| {
                const index = self.field(from, field_entry.name) orelse return false;
                if (!self.widenFitsAt(source.record[index].ty, field_entry.ty, depth + 1)) return false;
            }
            return true;
        }
        return false;
    }

    fn assignableAt(self: Self, from: Type, to: Type, structural_records: bool) bool {
        if (from == to or from == .poison or to == .poison) return true;
        const source = self.desc(from);
        const target = self.desc(to);
        const wanted = if (target == .optional) self.desc(target.optional) else target;
        if (from == .null and target == .optional) return true;
        if (source == .result and target == .result) {
            if (source.result == .uint and target.result == .int) return true;
            if (target.result == .any and self.assignableAt(source.result, .any, structural_records)) return true;
            if (self.desc(target.result) == .optional and self.desc(target.result).optional == source.result) return true;
            if (target.result == .erased_record and self.isRecord(source.result) and !self.containsTypedError(source.result)) return true;
        }
        if (source == .typed_result and target == .result and
            source.typed_result.item == target.result and self.desc(source.typed_result.failure) == .error_family) return true;
        if (source == .typed_result and target == .typed_result and source.typed_result.failure == target.typed_result.failure and
            self.desc(target.typed_result.item) == .optional and self.desc(target.typed_result.item).optional == source.typed_result.item) return true;
        if (source == .callable and self.present(to) == .pure_handle) return self.supportsPureErasure(source.callable);
        if (source == .callable and self.present(to) == .proc_handle) return self.supportsProcErasure(source.callable);
        if (source == .callable and wanted == .callable) return self.callableFits(source.callable, wanted.callable);
        if ((source == .list or source == .nonempty) and (target == .list or target == .nonempty) and self.fitsValidatedBase(from, to)) return true;
        if (source == .error_family and wanted == .failure) return true;
        if (source == .failure and target == .optional and wanted == .failure) return true;
        if (to == .any and self.desc(from) == .loaded_module) return true;
        if (self.isOpaqueReference(from) or self.isOpaqueReference(to)) return false;
        if (self.desc(from) == .module_callable or self.desc(to) == .module_callable) return false;
        if ((from == .uint and self.present(to) == .int) or self.fitsValidatedBase(from, to)) return true;
        if (to == .erased_record and self.isRecord(from)) return true;
        const structural_target = self.isRecord(self.present(to)) and self.nominal(self.present(to)) == null;
        if (structural_records and structural_target and source == .optional and target == .optional and
            self.desc(source.optional) == .record and self.nominal(source.optional) == null and
            self.desc(target.optional) == .record and self.desc(source.optional).record.len == self.desc(target.optional).record.len)
        {
            return self.assignableAt(source.optional, target.optional, true);
        }
        if (structural_records and structural_target and self.isRecord(from) and self.nominal(from) == null and self.desc(self.present(to)) == .record) {
            const source_fields = self.desc(from).record;
            var fits = true;
            for (self.desc(self.present(to)).record) |target_field| {
                const source_field = for (source_fields) |candidate| {
                    if (std.mem.eql(u8, candidate.name, target_field.name)) break candidate;
                } else {
                    fits = false;
                    break;
                };
                if (!self.assignableAt(source_field.ty, target_field.ty, structural_records)) {
                    fits = false;
                    break;
                }
            }
            if (fits) return true;
        }
        if (structural_records and self.isRecord(from) and structural_target and self.nominal(from) == null and self.containsNullField(from, 0))
            return self.nullFieldsFit(from, self.present(to));
        if (to == .any) return !self.containsTypedError(from);
        if (self.isUnion(to)) return self.assignableUnionMember(from, to);
        const optional_item = switch (self.desc(to)) {
            .optional => |inner| inner,
            else => return false,
        };
        if (self.desc(optional_item) == .optional and self.assignableAt(from, optional_item, structural_records)) return true;
        if (self.isUnion(optional_item)) return from == .null or self.assignableUnionMember(from, optional_item);
        return from == .null or self.within(from, optional_item);
    }

    /// An assignment may first forget a validation and then place the
    /// base representation into one disjoint union member. Do not use
    /// this relation for `within`: narrowing/type-test membership must
    /// keep the written union contract, not infer a stronger validation.
    fn assignableUnionMember(self: Self, from: Type, to: Type) bool {
        if (self.within(from, to)) return true;
        if (self.isUnion(from)) return false;
        for (self.desc(to).@"union") |member| {
            if (self.fitsValidatedBase(from, member)) return true;
        }
        return false;
    }

    fn containsNullField(self: Self, ty: Type, depth: usize) bool {
        std.debug.assert(depth <= max_type_depth + 1);
        if (depth > max_type_depth or !self.isRecord(ty)) return false;
        for (self.desc(ty).record) |field_value| {
            if (field_value.ty == .null or self.containsNullField(field_value.ty, depth + 1)) return true;
        }
        return false;
    }

    fn nullFieldsFit(self: Self, from: Type, to: Type) bool {
        const source = self.desc(from).record;
        const target = self.desc(to).record;
        if (source.len != target.len) return false;
        for (target) |field_value| {
            const index = self.field(from, field_value.name) orelse return false;
            if (!self.assignable(source[index].ty, field_value.ty)) return false;
        }
        return true;
    }

    pub fn supportsTypedErrorEquality(self: Self, ty: Type) bool {
        if (!self.containsTypedError(ty)) return true;
        return switch (self.desc(ty)) {
            .list, .nonempty, .result => |payload| self.supportsTypedErrorEquality(payload),
            .typed_result => |result| self.supportsTypedErrorEquality(result.failure) and self.supportsTypedErrorEquality(result.item),
            .error_family => |family| blk: {
                for (family.variants) |variant| {
                    for (variant.fields) |field_value| {
                        if (field_value.ty == .regex) break :blk false;
                    }
                }
                break :blk true;
            },
            .record => |fields| for (fields) |field_value| {
                if (!self.supportsTypedErrorEquality(field_value.ty)) break false;
            } else true,
            else => false,
        };
    }

    pub fn equalityCompatible(self: Self, left: Type, right: Type) bool {
        if (self.desc(left) == .bounded or self.desc(right) == .bounded) return self.equalityCompatible(self.integerBase(left), self.integerBase(right));
        if (self.isRecord(left) and self.isRecord(right)) return true;
        if (((left == .any and self.containsTypedError(right)) or (right == .any and self.containsTypedError(left))) and self.supportsTypedErrorEquality(left) and self.supportsTypedErrorEquality(right)) return true;
        return self.assignable(left, right) or self.assignable(right, left) or self.recordNumericEquality(left, right) or self.optionalIntegerEquality(left, right) or self.resultPathEquality(left, right) or self.resultOptionalTextEquality(left, right) or self.moduleCallableEquality(left, right);
    }

    pub fn moduleCallableEquality(self: Self, left: Type, right: Type) bool {
        return self.desc(left) == .module_callable and self.desc(right) == .module_callable;
    }

    pub fn containsTypedError(self: Self, ty: Type) bool {
        const index = @intFromEnum(ty);
        const flags = if (index & open_bit != 0) self.open_typed_errors else self.typed_errors;
        const offset = index & ~open_bit;
        std.debug.assert(offset < flags.len);
        return flags[offset];
    }

    pub fn descriptorContainsTypedError(self: Self, descriptor: Descriptor) bool {
        return switch (asDesc(descriptor)) {
            .cli_reset_list => |option| self.containsTypedError(option.list()),
            .nominal_record => |nominal_type| self.containsTypedError(nominal_type.base),
            .error_family, .typed_result, .failure => true,
            .list, .nonempty, .set, .stream, .result, .optional => |child| self.containsTypedError(child),
            .map => |m| self.containsTypedError(m.key) or self.containsTypedError(m.value),
            .record => |fields| for (fields) |entry| {
                if (self.containsTypedError(entry.ty)) break true;
            } else false,
            .enumeration => |enum_type| payloads: {
                if (enum_type.payloads) |variants| for (variants) |fields| for (fields) |payload_type| {
                    if (self.containsTypedError(payload_type)) break :payloads true;
                };
                break :payloads false;
            },
            .@"union" => |members| for (members) |member| {
                if (self.containsTypedError(member)) break true;
            } else false,
            else => false,
        };
    }

    pub fn recordUintConvertible(self: Self, from: Type, to: Type) bool {
        return self.recordUintConvertibleAt(from, to, 0);
    }

    pub fn setMembershipFits(self: Self, needle: Type, element: Type) bool {
        return self.assignable(needle, element) or (needle == .int and element == .uint);
    }

    pub fn recordWidthFits(self: Self, from: Type, to: Type) bool {
        if (self.nominal(to) != null) return false;
        if (!self.isRecord(from) or !self.isRecord(to)) return false;
        const source = self.desc(from).record;
        const target = self.desc(to).record;
        if (source.len <= target.len) return false;
        for (target) |field_value| {
            const index = self.field(from, field_value.name) orelse return false;
            if (source[index].ty != field_value.ty) return false;
        }
        return true;
    }

    /// A structural record can enter a list with a narrower concrete record shape.
    /// Its runtime fields are preserved, including extra fields in nested records.
    pub fn recordListItemFits(self: Self, from: Type, to: Type) bool {
        return self.isRecord(from) and self.isRecord(to) and self.recordListItemFitsAt(from, to, 0);
    }

    fn recordListItemFitsAt(self: Self, from: Type, to: Type, depth: usize) bool {
        if (from == to) return true;
        std.debug.assert(depth <= max_type_depth + 1);
        if (depth > max_type_depth or !self.isRecord(from) or !self.isRecord(to)) return false;
        if (self.nominal(to) != null) return false;
        const source = self.desc(from).record;
        const target = self.desc(to).record;
        for (target) |field_value| {
            const index = self.field(from, field_value.name) orelse return false;
            if (!self.recordListItemFitsAt(source[index].ty, field_value.ty, depth + 1)) return false;
        }
        return true;
    }

    /// An optional Int or UInt compared with a plain Int or UInt, in either
    /// order: each integer type matches the other.
    pub fn optionalIntegerEquality(self: Self, left: Type, right: Type) bool {
        const pair = [2][2]Type{ .{ left, right }, .{ right, left } };
        for (pair) |sides| {
            if (!self.isOptional(sides[0]) or (sides[1] != .int and sides[1] != .uint)) continue;
            const inner = self.integerBase(self.present(sides[0]));
            if (inner == .int or inner == .uint) return true;
        }
        return false;
    }

    pub fn recordNumericEquality(self: Self, left: Type, right: Type) bool {
        return self.recordUintConvertible(left, right) or self.recordUintConvertible(right, left);
    }

    pub fn resultPathEquality(self: Self, left: Type, right: Type) bool {
        const lhs = self.desc(left);
        const rhs = self.desc(right);
        if (lhs != .result or rhs != .result) return false;
        return (lhs.result == .rel_path and rhs.result == .path) or (lhs.result == .path and rhs.result == .rel_path);
    }

    pub fn resultOptionalTextEquality(self: Self, left: Type, right: Type) bool {
        const a = self.desc(left);
        const b = self.desc(right);
        if (a != .typed_result or b != .typed_result) return false;
        if (self.present(a.typed_result.failure) != .str or self.present(b.typed_result.failure) != .str) return false;
        return self.assignable(a.typed_result.item, b.typed_result.item) or self.assignable(b.typed_result.item, a.typed_result.item);
    }

    fn recordUintConvertibleAt(self: Self, from: Type, to: Type, depth: usize) bool {
        std.debug.assert(depth <= max_type_depth + 1);
        if (depth > max_type_depth) return false;
        if (self.nominal(to) != null) return false;
        if (!self.isRecord(from) or !self.isRecord(to)) return false;
        const source = self.desc(from).record;
        const target = self.desc(to).record;
        if (source.len != target.len) return false;
        for (source, target) |a, b| {
            if (!std.mem.eql(u8, a.name, b.name)) return false;
            if (self.assignableAt(a.ty, b.ty, false)) continue;
            if (a.ty == .int and self.present(b.ty) == .uint) continue;
            if (a.ty == .uint and self.present(b.ty) == .int) continue;
            if (self.recordUintConvertibleAt(a.ty, b.ty, depth + 1)) continue;
            return false;
        }
        return true;
    }

    /// The field of record type `t` named `name`, by position.
    pub fn field(self: Self, t: Type, wanted: []const u8) ?u32 {
        for (self.desc(t).record, 0..) |f, i| {
            if (std.mem.eql(u8, f.name, wanted)) return @intCast(i);
        }
        return null;
    }

    /// XSH's spelling of a type, as diagnostics show it.
    pub fn format(self: Self, w: *std.Io.Writer, t: Type) std.Io.Writer.Error!void {
        return self.formatWithFamilyNames(w, t, null);
    }

    pub fn formatWithFamilyNames(self: Self, w: *std.Io.Writer, t: Type, names: ?struct { current: u32, modules: []const []const u8, paths: []const []const u8 = &.{}, summarize_records: bool = false }) std.Io.Writer.Error!void {
        const Part = union(enum) { ty: Type, text: []const u8, byte: u8, effects: u8 };
        var nodes: usize = 1;
        for ([_][]const Descriptor{ self.descs, self.open_descs }) |descs| {
            for (descs) |desc_item| {
                nodes = std.math.add(usize, nodes, 1) catch return error.WriteFailed;
                const children = switch (asDesc(desc_item)) {
                    .record => |fields| fields.len,
                    .@"union" => |members| members.len,
                    .callable => |signature| signature.params.len + 1,
                    else => 0,
                };
                nodes = std.math.add(usize, nodes, children) catch return error.WriteFailed;
            }
        }
        const limit = std.math.mul(usize, nodes, 4) catch return error.WriteFailed;
        const allocator = std.heap.page_allocator;
        var pending: std.ArrayList(Part) = .empty;
        defer pending.deinit(allocator);
        pending.append(allocator, .{ .ty = t }) catch return error.WriteFailed;
        while (pending.items.len != 0) {
            if (pending.items.len > limit) return error.WriteFailed;
            const part = pending.pop().?;
            switch (part) {
                .text => |text| try w.writeAll(text),
                .byte => |byte| try w.writeByte(byte),
                .effects => |effects| {
                    try w.writeByte(' ');
                    try writeEffects(w, effects);
                },
                .ty => |ty| {
                    const scalar: ?[]const u8 = switch (ty) {
                        .unit => "Unit", .int => "Int", .bool => "Bool", .str => "Str",
                        .null => "Null", .poison => "<error>", .bytes => "Bytes",
                        .path => "Path", .rel_path => "RelPath", .sqlite_db => "SqliteDb", .fs_root => "FsRoot", .fs_lock => "FsLock", .fs_file => "FsFile", .command => "Command", .process_status => "Status", .process_handle => "ProcessHandle", .ssh_session => "SshSession", .net_job => "NetJob", .tcp_listener => "TcpListener", .tcp_connection => "TcpConnection", .udp_socket => "UdpSocket", .http_stream => "HttpStream", .digest => "Digest", .fs_tree => "FsTree", .float => "Float",
                        .regex => "Regex", .uint => "UInt", .duration => "Duration",
                        .any => "Any", .erased_record => "Record", .pure_handle => "Pure", .proc_handle => "Proc", .env_path_list => "EnvPathList", _ => null,
                    };
                    if (scalar) |name_text| {
                        try w.writeAll(name_text);
                        continue;
                    }
                    if (self.nominal(ty)) |nominal_type| {
                        if (names) |context| if (nominal_type.module != context.current and nominal_type.module < context.paths.len) {
                            try w.writeAll(context.paths[nominal_type.module]);
                            try w.writeByte('.');
                        };
                        try w.writeAll(nominal_type.name);
                        continue;
                    }
                    const descriptor = asDesc(self.desc(ty));
                    switch (descriptor) {
                        .scalar, .nominal_record, .cli_reset_list => unreachable,
                        .failure => try w.writeAll("Error"),
                        .variable => try w.writeAll("<type needs an annotation>"),
                        .module_handle, .loaded_module => try w.writeAll("Module"),
                        .function_ref, .module_callable => try w.writeAll("callable"),
                        .callable => |signature| {
                            try w.writeAll(if (signature.pure) "pure(" else "proc(");
                            pending.append(allocator, .{ .ty = signature.ret }) catch return error.WriteFailed;
                            pending.append(allocator, .{ .text = " -> " }) catch return error.WriteFailed;
                            if (signature.pure) {
                                pending.append(allocator, .{ .effects = 0 }) catch return error.WriteFailed;
                            } else if (signature.effects) |effects| pending.append(allocator, .{ .effects = effects }) catch return error.WriteFailed;
                            pending.append(allocator, .{ .byte = ')' }) catch return error.WriteFailed;
                            var i = signature.params.len;
                            while (i > 0) {
                                i -= 1;
                                pending.append(allocator, .{ .ty = signature.params[i].ty }) catch return error.WriteFailed;
                                pending.append(allocator, .{ .text = ": " }) catch return error.WriteFailed;
                                pending.append(allocator, .{ .text = signature.params[i].name }) catch return error.WriteFailed;
                                if (i != 0) pending.append(allocator, .{ .text = ", " }) catch return error.WriteFailed;
                            }
                        },
                        .enumeration => |e| try w.writeAll(e.name),
                        .bounded => |r| try w.print("{s} range {d}..={d}", .{ if (r.base == .uint) "UInt" else "Int", r.low, r.high }),
                        .error_family => |e| {
                            if (names) |context| if (e.module) |module| if (module != context.current) {
                                try w.writeAll(context.modules[module]);
                                try w.writeByte('.');
                            };
                            try w.writeAll(e.name);
                        },
                        .typed_result => |r| {
                            try w.writeAll("Result[");
                            pending.append(allocator, .{ .byte = ']' }) catch return error.WriteFailed;
                            pending.append(allocator, .{ .ty = r.failure }) catch return error.WriteFailed;
                            pending.append(allocator, .{ .text = ", " }) catch return error.WriteFailed;
                            pending.append(allocator, .{ .ty = r.item }) catch return error.WriteFailed;
                        },
                        .result => |inner| {
                            try w.writeAll("Result[");
                            pending.append(allocator, .{ .text = ", Error]" }) catch return error.WriteFailed;
                            pending.append(allocator, .{ .ty = inner }) catch return error.WriteFailed;
                        },
                        .list, .nonempty, .set => |inner| {
                            try w.writeAll(if (descriptor == .list) "List[" else if (descriptor == .nonempty) "NonEmpty[" else "Set[");
                            pending.append(allocator, .{ .byte = ']' }) catch return error.WriteFailed;
                            pending.append(allocator, .{ .ty = inner }) catch return error.WriteFailed;
                        },
                        .stream => |inner| {
                            try w.writeAll("Stream[");
                            pending.append(allocator, .{ .byte = ']' }) catch return error.WriteFailed;
                            pending.append(allocator, .{ .ty = inner }) catch return error.WriteFailed;
                        },
                        .map => |m| {
                            try w.writeAll("Map[");
                            pending.append(allocator, .{ .byte = ']' }) catch return error.WriteFailed;
                            pending.append(allocator, .{ .ty = m.value }) catch return error.WriteFailed;
                            pending.append(allocator, .{ .text = ", " }) catch return error.WriteFailed;
                            pending.append(allocator, .{ .ty = m.key }) catch return error.WriteFailed;
                        },
                        .optional => |inner| {
                            pending.append(allocator, .{ .byte = '?' }) catch return error.WriteFailed;
                            pending.append(allocator, .{ .ty = inner }) catch return error.WriteFailed;
                        },
                        .record => |fields| {
                            if (names != null and names.?.summarize_records) {
                                try w.writeAll("Record");
                                continue;
                            }
                            try w.writeByte('{');
                            pending.append(allocator, .{ .byte = '}' }) catch return error.WriteFailed;
                            var i = fields.len;
                            while (i > 0) {
                                i -= 1;
                                pending.append(allocator, .{ .ty = fields[i].ty }) catch return error.WriteFailed;
                                pending.append(allocator, .{ .text = ": " }) catch return error.WriteFailed;
                                pending.append(allocator, .{ .text = fields[i].name }) catch return error.WriteFailed;
                                if (i != 0) pending.append(allocator, .{ .text = ", " }) catch return error.WriteFailed;
                            }
                        },
                        .@"union" => |members| {
                            try w.writeAll("Union[");
                            pending.append(allocator, .{ .byte = ']' }) catch return error.WriteFailed;
                            var i = members.len;
                            while (i > 0) {
                                i -= 1;
                                pending.append(allocator, .{ .ty = members[i] }) catch return error.WriteFailed;
                                if (i != 0) pending.append(allocator, .{ .text = ", " }) catch return error.WriteFailed;
                            }
                        },
                    }
                },
            }
        }
    }

    /// `format` into a new slice of `arena`, owned by the caller.
    pub fn name(self: Self, arena: std.mem.Allocator, t: Type) error{OutOfMemory}![]const u8 {
        var out: std.Io.Writer.Allocating = .init(arena);
        self.format(&out.writer, t) catch return error.OutOfMemory;
        return out.written();
    }
    };
}

pub fn uncoveredEffects(required: u8, allowed: u8) u8 {
    var covered = allowed;
    if (allowed & (@as(u8, 1) << @intFromEnum(Effect.io)) != 0) {
        for ([_]Effect{ .fs, .net, .process, .env }) |effect| covered |= @as(u8, 1) << @intFromEnum(effect);
    }
    return required & ~covered;
}

/// XSH's spelling of a callable effect set, such as `[env, time]`.
pub fn writeEffects(w: *std.Io.Writer, effects: u8) std.Io.Writer.Error!void {
    try w.writeByte('[');
    var first = true;
    for (std.meta.tags(Effect)) |effect| {
        if ((effects & (@as(u8, 1) << @intFromEnum(effect))) == 0) continue;
        if (!first) try w.writeAll(", ");
        first = false;
        try w.writeAll(@tagName(effect));
    }
    try w.writeByte(']');
}

pub const View = ViewFor(Desc);
pub const RuntimeView = ViewFor(RuntimeDesc);

const DescIndex = struct {
    set: std.HashMapUnmanaged(u32, void, Stored, std.hash_map.default_max_load_percentage) = .empty,

    const Stored = struct {
        descs: []const Desc,

        pub fn hash(self: Stored, i: u32) u64 {
            return hashDesc(self.descs[i]);
        }

        pub fn eql(_: Stored, a: u32, b: u32) bool {
            return a == b;
        }
    };

    const Sought = struct {
        descs: []const Desc,

        pub fn hash(_: Sought, d: Desc) u64 {
            return hashDesc(d);
        }

        pub fn eql(self: Sought, d: Desc, i: u32) bool {
            return equalDesc(self.descs[i], d);
        }
    };

    fn find(self: *const DescIndex, descs: []const Desc, d: Desc) ?u32 {
        return self.set.getKeyAdapted(d, Sought{ .descs = descs });
    }

    fn add(self: *DescIndex, arena: std.mem.Allocator, descs: []const Desc, i: u32) error{OutOfMemory}!void {
        try self.set.putNoClobberContext(arena, i, {}, .{ .descs = descs });
    }
};

/// Equal for descriptors that `equalDesc` calls equal: what it compares, and nothing else.
fn hashDesc(d: Desc) u64 {
    var h: std.hash.Wyhash = .init(@intFromEnum(std.meta.activeTag(d)));
    const add = std.hash.autoHash;
    switch (d) {
        .bounded => |r| add(&h, r),
        .scalar, .failure, .loaded_module => {},
        .variable, .module_handle, .function_ref => |id| add(&h, id),
        .module_callable => |method| {
            add(&h, method.contract);
            add(&h, method.index);
        },
        .callable => |callable| {
            add(&h, callable.ret);
            add(&h, callable.pure);
            add(&h, callable.effects);
            hashFields(&h, callable.params);
        },
        .list, .nonempty, .set, .stream, .result, .optional => |t| add(&h, t),
        .map => |m| {
            add(&h, m.key);
            add(&h, m.value);
        },
        .typed_result => |r| {
            add(&h, r.item);
            add(&h, r.failure);
        },
        .error_family => |e| {
            add(&h, e.module);
            h.update(e.name);
        },
        .enumeration => |e| {
            add(&h, e.module);
            h.update(e.name);
        },
        .nominal_record => |record| {
            add(&h, record.module);
            h.update(record.name);
        },
        .cli_reset_list => |option| h.update(std.mem.sliceAsBytes(option.members)),
        .record => |fields| hashFields(&h, fields),
        .@"union" => |members| h.update(std.mem.sliceAsBytes(members)),
    }
    return h.final();
}

fn hashFields(h: *std.hash.Wyhash, fields: []const Field) void {
    for (fields) |field| {
        std.hash.autoHash(h, field.ty);
        std.hash.autoHash(h, field.name.len);
        h.update(field.name);
    }
}

fn equalDesc(a: Desc, b: Desc) bool {
    if (std.meta.activeTag(a) != std.meta.activeTag(b)) return false;
    return switch (a) {
        .bounded => |r| std.meta.eql(r, b.bounded),
        .scalar => false,
        .failure, .loaded_module => true,
        .variable => |v| v == b.variable,
        .module_handle => |contract| contract == b.module_handle,
        .module_callable => |method| method.contract == b.module_callable.contract and method.index == b.module_callable.index,
        .function_ref => |declaration| declaration == b.function_ref,
        .callable => |callable| callable.ret == b.callable.ret and callable.pure == b.callable.pure and callable.effects == b.callable.effects and callable.params.len == b.callable.params.len and for (callable.params, b.callable.params) |left, right| {
            if (left.ty != right.ty or !std.mem.eql(u8, left.name, right.name)) break false;
        } else true,
        .list => |t| t == b.list,
        .nonempty => |t| t == b.nonempty,
        .set => |t| t == b.set,
        .stream => |t| t == b.stream,
        .map => |m| m.key == b.map.key and m.value == b.map.value,
        .result => |t| t == b.result,
        .typed_result => |r| r.item == b.typed_result.item and r.failure == b.typed_result.failure,
        .error_family => |e| e.module == b.error_family.module and std.mem.eql(u8, e.name, b.error_family.name),
        .enumeration => |e| e.module == b.enumeration.module and std.mem.eql(u8, e.name, b.enumeration.name),
        .optional => |t| t == b.optional,
        .cli_reset_list => |option| std.mem.eql(Type, option.members, b.cli_reset_list.members),
        .nominal_record => |record| record.module == b.nominal_record.module and std.mem.eql(u8, record.name, b.nominal_record.name),
        .record => |fields| fields.len == b.record.len and for (fields, b.record) |x, y| {
            if (x.ty != y.ty or !std.mem.eql(u8, x.name, y.name)) break false;
        } else true,
        .@"union" => |members| std.mem.eql(Type, members, b.@"union"),
    };
}

test "interning finds the descriptor a scan would" {
    const testing = std.testing;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var table: Table = try .init(arena);
    var prng: std.Random.DefaultPrng = .init(1);
    const r = prng.random();
    for (0..4000) |_| {
        const open = table.open_descs.items.len != 0 and r.uintLessThan(u8, 4) == 0;
        const t: Type = @enumFromInt(if (open)
            open_bit | r.uintLessThan(u32, @intCast(table.open_descs.items.len))
        else
            1 + r.uintLessThan(u32, @min(60, @as(u32, @intCast(table.descs.items.len)) - 1)));
        // Every name is a new copy, so only its bytes can match.
        const name = try arena.dupe(u8, &.{'a' + r.uintLessThan(u8, 4)});
        const fields = try arena.dupe(Field, &.{ .{ .name = name, .ty = t }, .{ .name = "z", .ty = .int } });
        const d: Desc = switch (r.uintLessThan(u8, 13)) {
            0 => .{ .variable = r.uintLessThan(u32, 20) },
            1 => .{ .list = t },
            2 => .{ .set = t },
            3 => .{ .stream = t },
            4 => .{ .result = t },
            5 => .{ .map = .{ .key = .str, .value = t } },
            6 => .{ .typed_result = .{ .item = t, .failure = .int } },
            7 => .{ .record = fields[0..r.intRangeAtMost(usize, 1, 2)] },
            8 => .{ .@"union" = try arena.dupe(Type, &.{ .int, t }) },
            9 => .{ .function_ref = r.uintLessThan(u32, 20) },
            10 => .{ .bounded = .{ .base = .int, .low = r.uintLessThan(u8, 3), .high = 9 } },
            11 => .{ .enumeration = .{ .module = r.uintLessThan(u32, 2), .name = name, .variants = &.{} } },
            else => .{ .error_family = .{ .module = if (r.boolean()) null else 1, .name = name, .variants = &.{} } },
        };
        const before = [_]usize{ table.descs.items.len, table.open_descs.items.len };
        const scanned: ?u32 = for (table.descs.items[predefined.len..], predefined.len..) |existing, i| {
            if (equalDesc(existing, d)) break @intCast(i);
        } else for (table.open_descs.items, 0..) |existing, i| {
            if (equalDesc(existing, d)) break open_bit | @as(u32, @intCast(i));
        } else null;
        const got = try table.intern(arena, d);
        if (got == .poison) continue;
        if (scanned) |want| {
            try testing.expectEqual(want, @intFromEnum(got));
            try testing.expectEqual(before, [_]usize{ table.descs.items.len, table.open_descs.items.len });
        } else try testing.expect(equalDesc(table.desc(got), d));
    }
    try testing.expect(table.descs.items.len > 100 and table.open_descs.items.len > 20);
}

test "dynamic module collection contracts compare detached invariant shapes" {
    const testing = std.testing;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var caller: Table = try .init(arena);
    var callee: Table = try .init(arena);

    // Ensure equal raw indices do not imply equal collection types and
    // different indices do not prevent equivalent types from crossing.
    const wanted_set = try caller.set(arena, .int);
    const wrong_set = try callee.set(arena, .str);
    try testing.expectEqual(wanted_set, wrong_set);
    try testing.expect(!caller.view().moduleTypeFits(wanted_set, callee.view(), wrong_set));
    const actual_set = try callee.set(arena, .int);
    try testing.expect(wanted_set != actual_set);
    try testing.expect(caller.view().moduleTypeFits(wanted_set, callee.view(), actual_set));

    const row = (try caller.record(arena, &.{ .{ .name = "name", .ty = .str }, .{ .name = "nums", .ty = wanted_set } })).?;
    const same = (try callee.record(arena, &.{ .{ .name = "name", .ty = .str }, .{ .name = "nums", .ty = actual_set } })).?;
    const wide = (try callee.record(arena, &.{ .{ .name = "extra", .ty = .int }, .{ .name = "name", .ty = .str }, .{ .name = "nums", .ty = actual_set } })).?;
    const wanted = try caller.map(arena, .str, try caller.list(arena, row));
    const actual = try callee.map(arena, .str, try callee.list(arena, same));
    const wider = try callee.map(arena, .str, try callee.list(arena, wide));
    const wrong_key = try callee.map(arena, .int, try callee.list(arena, same));
    try testing.expectEqual(@as(?ModuleCallType, .data), caller.view().moduleCallType(wanted, .parameter));
    const result = try caller.result(arena, wanted);
    try testing.expectEqual(@as(?ModuleCallType, .data_result), caller.view().moduleCallType(result, .result));
    try testing.expect(caller.view().moduleTypeFits(wanted, callee.view(), actual));
    try testing.expect(caller.view().moduleParameterFits(wanted, callee.view(), actual));
    try testing.expect(!caller.view().moduleTypeFits(wanted, callee.view(), wider));
    try testing.expect(!callee.view().moduleTypeFits(wider, caller.view(), wanted));
    try testing.expect(!caller.view().moduleParameterFits(wanted, callee.view(), wider));
    try testing.expect(!caller.view().moduleTypeFits(wanted, callee.view(), wrong_key));

    const signed = try caller.map(arena, .str, .int);
    const unsigned = try callee.map(arena, .str, .uint);
    try testing.expect(!caller.view().moduleParameterFits(signed, callee.view(), unsigned));
    try testing.expect(!callee.view().moduleTypeFits(unsigned, caller.view(), signed));

    const erased = try caller.map(arena, .str, .any);
    const owned = try caller.map(arena, .str, .fs_tree);
    const nominal = try caller.nominalRecord(arena, 0, "Nominal", row);
    const nominal_map = try caller.map(arena, .str, nominal);
    try testing.expect(caller.view().moduleCallType(erased, .parameter) == null);
    try testing.expect(caller.view().moduleCallType(owned, .result) == null);
    try testing.expect(caller.view().moduleCallType(nominal_map, .result) == null);
}

test "validated base representations enter unions without narrowing authority" {
    const testing = std.testing;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var table: Table = try .init(arena);
    const rels = try table.list(arena, .rel_path);
    const paths = try table.list(arena, .path);
    const rel_list_union = try table.@"union"(arena, &.{ .str, rels });
    const path_list_union = try table.@"union"(arena, &.{ .str, paths });
    const optional_union = try table.optional(arena, path_list_union);
    const optional_rels = try table.optional(arena, rels);
    const ints = try table.list(arena, .int);
    const uints = try table.list(arena, .uint);
    const uint_list_union = try table.@"union"(arena, &.{ .str, uints });
    const path_union = try table.@"union"(arena, &.{ .int, .path });
    const rel_map = try table.map(arena, .str, .rel_path);
    const path_map = try table.map(arena, .str, .path);
    const path_map_union = try table.@"union"(arena, &.{ .str, path_map });
    const rel_record = (try table.record(arena, &.{.{ .name = "paths", .ty = rels }})).?;
    const path_record = (try table.record(arena, &.{.{ .name = "paths", .ty = paths }})).?;
    const path_record_union = try table.@"union"(arena, &.{ .str, path_record });
    const sort_record = (try table.record(arena, &.{ .{ .name = "path", .ty = .rel_path }, .{ .name = "rank", .ty = .int } })).?;
    const view = table.view();

    try testing.expect(view.assignable(.rel_path, path_union));
    try testing.expect(view.assignable(rels, path_list_union));
    try testing.expect(view.assignable(rels, optional_union));
    try testing.expect(view.assignable(rel_map, path_map_union));
    try testing.expect(view.assignable(rel_record, path_record_union));
    try testing.expect(!view.assignable(paths, rel_list_union));
    try testing.expect(!view.assignable(ints, uint_list_union));
    try testing.expect(!view.assignable(optional_rels, optional_union));
    try testing.expect(!view.within(.rel_path, path_union));
    try testing.expect(!view.within(rels, path_list_union));
    try testing.expect(view.isSortKey(.rel_path));
    try testing.expect(view.isSortKey(sort_record));
    try testing.expect(!view.isSortKey(rel_record));
}
