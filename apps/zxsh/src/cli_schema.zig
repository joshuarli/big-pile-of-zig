const std = @import("std");
const cli = @import("cli.zig");
const host_stat = @import("host_stat.zig");

pub const Datum = union(enum) {
    null,
    boolean: bool,
    int: i64,
    duration: u64,
    str: []const u8,
    path: []const u8,
    list: []const Datum,
    record: []const Pair,
    other: []const u8,

    fn typeName(datum: Datum) []const u8 {
        return switch (datum) {
            .null => "Null",
            .boolean => "Bool",
            .int => "Int",
            .duration => "Duration",
            .str => "Str",
            .path => "Path",
            .list => "List",
            .record => "Record",
            .other => |name| name,
        };
    }
};

pub const Pair = struct {
    name: []const u8,
    value: Datum,

    pub fn find(pairs: []const Pair, name: []const u8) ?Datum {
        for (pairs) |pair| if (std.mem.eql(u8, pair.name, name)) return pair.value;
        return null;
    }

    pub fn less(_: void, a: Pair, b: Pair) bool {
        return std.mem.lessThan(u8, a.name, b.name);
    }
};

pub const Scalar = enum {
    str,
    int,
    uint,
    boolean,
    path,
    duration,

    fn parse(text: []const u8) ?Scalar {
        const names = [_]struct { []const u8, Scalar }{ .{ "Str", .str }, .{ "Int", .int }, .{ "UInt", .uint }, .{ "Bool", .boolean }, .{ "Path", .path }, .{ "Duration", .duration } };
        const trimmed = std.mem.trim(u8, text, " \t\r\n");
        for (names) |entry| if (std.mem.eql(u8, trimmed, entry[0])) return entry[1];
        return null;
    }

    fn label(scalar: Scalar) []const u8 {
        return switch (scalar) {
            .str => "Str",
            .int => "Int",
            .uint => "UInt",
            .boolean => "Bool",
            .path => "Path",
            .duration => "Duration",
        };
    }
};

pub const Policy = enum { strict, applet };

pub const Schema = struct {
    specs: []const Spec,
    gnu: ?GnuConfig = null,

    pub fn mayOmit(self: Schema, name: []const u8) bool {
        if (self.gnu == null) return false;
        const at = byName(self.specs, name) orelse return false;
        const spec = self.specs[at];
        if (!spec.required or spec.flag or spec.repeated or spec.default != null) return false;
        for (self.specs) |option| if (option.stop) return true;
        return false;
    }

    pub fn mayResetWithoutDefault(self: Schema, arena: std.mem.Allocator, spec: Spec) error{OutOfMemory}!bool {
        if (self.gnu == null or spec.default != null or (!spec.repeated and !self.mayOmit(spec.name))) return false;
        for (self.specs) |option| for (option.conflicts) |conflict| {
            const name = try replaced(arena, std.mem.trimStart(u8, conflict, "-"), '-', '_');
            if (std.mem.eql(u8, name, spec.name)) return true;
        };
        return false;
    }
};

pub const Parameter = struct {
    name: []const u8,
    kind: enum { argv, record, text },
    required: bool,
    operand: u2,
};

pub const Operation = enum(u2) {
    parse,
    applet,
    parse_full,
    commands,

    pub const max_parameters = 4;
    const argv: Parameter = .{ .name = "argv", .kind = .argv, .required = true, .operand = 0 };
    const schema: Parameter = .{ .name = "schema", .kind = .record, .required = true, .operand = 1 };
    const simple = [_]Parameter{ argv, schema, .{ .name = "command", .kind = .text, .required = false, .operand = 2 } };
    const full = [_]Parameter{ argv, schema, .{ .name = "env", .kind = .record, .required = false, .operand = 2 }, .{ .name = "command", .kind = .text, .required = false, .operand = 3 } };
    const dispatch = [_]Parameter{ argv, .{ .name = "commands", .kind = .record, .required = true, .operand = 1 } };
    const rootless_dispatch = [_]Parameter{ argv, .{ .name = "rootless_default", .kind = .text, .required = true, .operand = 2 }, .{ .name = "commands", .kind = .record, .required = true, .operand = 1 }, .{ .name = "fallback_command", .kind = .record, .required = false, .operand = 3 } };

    pub fn named(name: []const u8) ?Operation {
        return std.meta.stringToEnum(Operation, name);
    }

    pub fn parameters(operation: Operation, rootless: bool) []const Parameter {
        return switch (operation) {
            .parse, .applet => &simple,
            .parse_full => &full,
            .commands => if (rootless) &rootless_dispatch else &dispatch,
        };
    }

    pub fn policy(operation: Operation) Policy {
        return if (operation == .applet) .applet else .strict;
    }
};

pub const Spec = struct {
    name: []const u8,
    scalar: Scalar,
    repeated: bool = false,
    required: bool = false,
    flag: bool = false,
    positional: bool = false,
    long: []const []const u8 = &.{},
    short: []const []const u8 = &.{},
    form: ?[]const u8 = null,
    help: ?[]const u8 = null,
    numeric: bool = false,
    stop: bool = false,
    hidden: bool = false,
    deprecated: ?[]const u8 = null,
    optional_value: bool = false,
    optional_default: ?Datum = null,
    choices: []const []const u8 = &.{},
    conflicts: []const []const u8 = &.{},
    requires: []const []const u8 = &.{},
    required_group: ?[]const u8 = null,
    env: ?[]const u8 = null,
    min: ?i64 = null,
    max: ?i64 = null,
    positive: bool = false,
    nonzero: bool = false,
    exists: bool = false,
    file: bool = false,
    dir: bool = false,
    default: ?Datum = null,

    pub const Shape = enum { plain, list, optional };

    pub fn shape(spec: Spec) Shape {
        if (spec.repeated) return .list;
        return if (spec.flag or spec.required or spec.default != null) .plain else .optional;
    }

    pub fn holdsEitherBoolOrScalar(spec: Spec) bool {
        return spec.flag and spec.scalar != .boolean;
    }
};

pub const Typed = struct { name: []const u8, scalar: Scalar };

pub const Command = struct {
    key: []const u8,
    canonical: []const u8,
    positionals: []const []const u8,
    types: []const Typed,
    options: []const Spec,
    rest: ?[]const u8,
    min_rest: u64,
    command_like: bool,

    pub fn positionalType(command: Command, name: []const u8) Scalar {
        for (command.types) |typed| if (std.mem.eql(u8, typed.name, name)) return typed.scalar;
        return .str;
    }
};

pub const Commands = struct {
    entries: []const Command,
    fallback: ?Command,

    fn lookup(commands: Commands, arena: std.mem.Allocator, word: []const u8) !?Command {
        const key = try replaced(arena, word, '-', '_');
        for (commands.entries) |command| if (std.mem.eql(u8, command.key, key)) return command;
        return null;
    }
};

pub const Kind = enum {
    parse,
    commands,
    path,
    help,

    pub fn label(kind: Kind) []const u8 {
        return switch (kind) {
            .parse => "cli-parse",
            .commands => "cli-commands",
            .path => "nul-path",
            .help => "cli-help",
        };
    }
};

pub const Problem = struct {
    kind: Kind = .parse,
    message: []const u8 = "",
    field: ?[]const u8 = null,
    fallback: bool = false,
    usage_status: ?u8 = null,
};

pub const Error = error{ OutOfMemory, Rejected, Unsupported };

/// Results and `problem` are allocated from `arena` and may borrow the text of
/// the descriptor, `env` and `argv` passed in. Keep those and the arena alive
/// while reading them. A failed call leaves partial allocations in the arena.
pub const Reader = struct {
    arena: std.mem.Allocator,
    problem: Problem = .{},
    cwd: ?[]const u8 = null,

    fn reject(self: *Reader, kind: Kind, comptime format: []const u8, args: anytype) Error {
        self.problem.kind = kind;
        self.problem.message = try std.fmt.allocPrint(self.arena, format, args);
        return error.Rejected;
    }

    fn unsupported(self: *Reader, what: []const u8) Error {
        self.problem.message = what;
        return error.Unsupported;
    }

    pub fn schema(self: *Reader, record: []const Pair, policy: Policy) Error!Schema {
        if (Pair.find(record, "gnu")) |value| {
            self.problem.field = "gnu";
            const config = try GnuConfig.read(self, value);
            var options: std.ArrayList(Pair) = .empty;
            for (record) |pair| if (!std.mem.eql(u8, pair.name, "gnu")) try options.append(self.arena, pair);
            return .{ .specs = try self.specList(options.items), .gnu = config };
        }
        return .{ .specs = try self.checkedSpecs(record, policy) };
    }

    fn checkedSpecs(self: *Reader, record: []const Pair, policy: Policy) Error![]const Spec {
        const specs = try self.specList(record);
        for (specs) |spec| {
            const long_help = for (spec.long) |long| {
                if (std.mem.eql(u8, long, "help")) break true;
            } else false;
            self.problem.field = spec.name;
            if (long_help or std.mem.eql(u8, try self.argName(spec.name), "help")) return self.reject(.parse, "`--help` is reserved by cli.parse", .{});
            if (policy == .strict) for (spec.short) |short| if (std.mem.eql(u8, short, "h")) return self.reject(.parse, "`-h` is reserved by cli.parse", .{});
        }
        self.problem.field = null;
        return specs;
    }

    fn specList(self: *Reader, record: []const Pair) Error![]const Spec {
        const sorted = try self.arena.dupe(Pair, record);
        std.mem.sort(Pair, sorted, {}, Pair.less);
        const specs = try self.arena.alloc(Spec, sorted.len);
        for (sorted, specs) |pair, *spec| {
            self.problem.field = pair.name;
            spec.* = try self.descriptor(pair.name, pair.value);
        }
        self.problem.field = null;
        return specs;
    }

    fn descriptor(self: *Reader, name: []const u8, datum: Datum) Error!Spec {
        switch (datum) {
            .str => |text| {
                const parsed = try self.typeName(text);
                return .{ .name = name, .scalar = parsed.scalar, .repeated = parsed.repeated, .flag = parsed.scalar == .boolean };
            },
            .record => |fields| return self.recordDescriptor(name, fields),
            else => return self.reject(.parse, "option `{s}` descriptor must be Str or Record, found {s}", .{ name, datum.typeName() }),
        }
    }

    const TypeName = struct { scalar: Scalar, repeated: bool };

    fn typeName(self: *Reader, text: []const u8) Error!TypeName {
        var trimmed = std.mem.trim(u8, text, " \t\r\n");
        var repeated = false;
        if (std.mem.startsWith(u8, trimmed, "List[") and std.mem.endsWith(u8, trimmed, "]")) {
            trimmed = std.mem.trim(u8, trimmed["List[".len .. trimmed.len - 1], " \t\r\n");
            if (std.mem.startsWith(u8, trimmed, "List[") and std.mem.endsWith(u8, trimmed, "]")) return self.reject(.parse, "nested List option types are not supported", .{});
            repeated = true;
        }
        const scalar = Scalar.parse(trimmed) orelse return self.reject(.parse, "unsupported option type `{s}`", .{trimmed});
        return .{ .scalar = scalar, .repeated = repeated };
    }

    const Form = struct {
        raw: ?[]const u8 = null,
        positional: bool = false,
        repeated: bool = false,
        optional_value: bool = false,
        long: std.ArrayList([]const u8) = .empty,
        short: std.ArrayList([]const u8) = .empty,
    };

    fn form(self: *Reader, name: []const u8, fields: []const Pair) Error!Form {
        const value = Pair.find(fields, "form") orelse Pair.find(fields, "use") orelse return .{};
        if (value != .str) return self.reject(.parse, "option `{s}` descriptor field `form` must be Str, found {s}", .{ name, value.typeName() });
        var parsed: Form = .{ .raw = value.str };
        var has_option = false;
        var words = std.mem.tokenizeAny(u8, value.str, " \t\r\n");
        while (words.next()) |token| {
            if (std.mem.startsWith(u8, token, "--")) {
                var long = token[2..];
                var optional_value = false;
                if (std.mem.endsWith(u8, long, "]")) if (std.mem.indexOf(u8, long, "[=")) |at| {
                    long = long[0..at];
                    optional_value = true;
                };
                if (!optional_value) if (std.mem.indexOfScalar(u8, long, '=')) |at| {
                    long = long[0..at];
                };
                if (long.len == 0) return self.reject(.parse, "empty long option in cli form", .{});
                try parsed.long.append(self.arena, try self.argName(long));
                parsed.optional_value = parsed.optional_value or optional_value;
                has_option = true;
            } else if (std.mem.startsWith(u8, token, "-")) {
                if (token.len == 1) return self.reject(.parse, "empty short option in cli form", .{});
                var scalars: std.unicode.Utf8Iterator = .{ .bytes = token[1..], .i = 0 };
                while (scalars.nextCodepointSlice()) |one| try parsed.short.append(self.arena, one);
                has_option = true;
            } else if (!has_option) {
                parsed.positional = true;
                parsed.repeated = std.mem.startsWith(u8, token, "...");
            }
        }
        return parsed;
    }

    fn argName(self: *Reader, name: []const u8) Error![]const u8 {
        return replaced(self.arena, std.mem.trimStart(u8, name, "-"), '-', '_');
    }

    fn argNames(self: *Reader, option: []const u8, fields: []const Pair, key: []const u8, forms: *std.ArrayList([]const u8)) Error![]const []const u8 {
        const value = Pair.find(fields, key) orelse return forms.items;
        const words: []const Datum = switch (value) {
            .str => &.{value},
            .list => |items| items,
            else => return self.reject(.parse, "option `{s}` descriptor field `{s}` must be Str or List[Str], found {s}", .{ option, key, value.typeName() }),
        };
        add: for (words) |entry| {
            if (entry != .str) return self.reject(.parse, "option `{s}` descriptor field `{s}` must be Str or List[Str]", .{ option, key });
            const normalized = try self.argName(entry.str);
            for (forms.items) |existing| if (std.mem.eql(u8, existing, normalized)) continue :add;
            try forms.append(self.arena, normalized);
        }
        return forms.items;
    }

    fn flagField(self: *Reader, option: []const u8, fields: []const Pair, key: []const u8, default: bool) Error!bool {
        const value = Pair.find(fields, key) orelse return default;
        if (value != .boolean) return self.reject(.parse, "option `{s}` descriptor field `{s}` must be Bool, found {s}", .{ option, key, value.typeName() });
        return value.boolean;
    }

    fn textField(self: *Reader, option: []const u8, fields: []const Pair, key: []const u8) Error!?[]const u8 {
        const value = Pair.find(fields, key) orelse return null;
        if (value != .str) return self.reject(.parse, "option `{s}` descriptor field `{s}` must be Str, found {s}", .{ option, key, value.typeName() });
        return value.str;
    }

    fn textListField(self: *Reader, option: []const u8, fields: []const Pair, key: []const u8) Error![]const []const u8 {
        const value = Pair.find(fields, key) orelse return &.{};
        const items: []const Datum = switch (value) {
            .str => &.{value},
            .list => |items| items,
            else => return self.reject(.parse, "option `{s}` descriptor field `{s}` must be Str or List[Str], found {s}", .{ option, key, value.typeName() }),
        };
        const out = try self.arena.alloc([]const u8, items.len);
        for (items, out) |item, *text| {
            if (item != .str) return self.reject(.parse, "option `{s}` descriptor field `{s}` must be Str or List[Str]", .{ option, key });
            text.* = item.str;
        }
        return out;
    }

    fn intField(self: *Reader, option: []const u8, fields: []const Pair, key: []const u8) Error!?i64 {
        const value = Pair.find(fields, key) orelse return null;
        if (value != .int) return self.reject(.parse, "option `{s}` descriptor field `{s}` must be Int, found {s}", .{ option, key, value.typeName() });
        return value.int;
    }

    fn inferredType(self: *Reader, name: []const u8, default: ?Datum) Error!TypeName {
        const value = default orelse return .{ .scalar = .str, .repeated = false };
        if (value == .list) {
            if (value.list.len == 0) return .{ .scalar = .str, .repeated = true };
            const first = scalarOf(value.list[0]) orelse return self.reject(.parse, "option `{s}` default list contains unsupported values", .{name});
            for (value.list[1..]) |item| {
                const next = scalarOf(item) orelse return self.reject(.parse, "option `{s}` default list contains unsupported values", .{name});
                if (next != first) return self.reject(.parse, "option `{s}` default list must contain one scalar type", .{name});
            }
            return .{ .scalar = first, .repeated = true };
        }
        const scalar = scalarOf(value) orelse return self.reject(.parse, "option `{s}` default cannot infer type from {s}", .{ name, value.typeName() });
        return .{ .scalar = scalar, .repeated = false };
    }

    fn scalarOf(datum: Datum) ?Scalar {
        return switch (datum) {
            .str => .str,
            .int => .int,
            .boolean => .boolean,
            .path => .path,
            .duration => .duration,
            else => null,
        };
    }

    fn defaultValue(self: *Reader, name: []const u8, default: ?Datum, scalar: Scalar, repeated: bool) Error!?Datum {
        const value = default orelse return null;
        if (!repeated) {
            const converted = try self.defaultScalar(name, value, scalar);
            return converted;
        }
        if (value != .list) return self.reject(.parse, "option `{s}` default must be List for repeated options", .{name});
        const items = try self.arena.alloc(Datum, value.list.len);
        for (value.list, items) |item, *out| out.* = try self.defaultScalar(name, item, scalar);
        return .{ .list = items };
    }

    fn defaultScalar(self: *Reader, name: []const u8, value: Datum, scalar: Scalar) Error!Datum {
        switch (scalar) {
            .str => if (value == .str) return value,
            .int => if (value == .int) return value,
            .uint => if (value == .int) {
                if (value.int >= 0) return value;
                return self.reject(.parse, "option `{s}` default does not match declared type UInt", .{name});
            },
            .boolean => if (value == .boolean) return value,
            .path => {
                if (value == .path) return value;
                if (value == .str) return self.pathValue(value.str);
            },
            .duration => {
                if (value == .duration) return value;
                if (value == .str) return .{ .duration = cli.parseDuration(value.str) orelse return self.reject(.parse, "option `{s}` default does not parse as Duration", .{name}) };
            },
        }
        return self.reject(.parse, "option `{s}` default does not match declared type, found {s}", .{ name, value.typeName() });
    }

    fn pathValue(self: *Reader, text: []const u8) Error!Datum {
        if (std.mem.indexOfScalar(u8, text, 0) != null) return self.reject(.path, "paths cannot contain NUL bytes", .{});
        return .{ .path = text };
    }

    fn recordDescriptor(self: *Reader, name: []const u8, fields: []const Pair) Error!Spec {
        var shape = try self.form(name, fields);
        const explicit = Pair.find(fields, "kind") orelse Pair.find(fields, "type");
        if (explicit) |value| if (value != .str) return self.reject(.parse, "option `{s}` kind must be Str, found {s}", .{ name, value.typeName() });
        const kind = if (explicit) |value| value.str else "";
        const written = Pair.find(fields, "default");
        const declared = if (kind.len == 0) try self.inferredType(name, written) else try self.typeName(kind);
        const repeated = try self.flagField(name, fields, "repeated", false) or declared.repeated or shape.repeated;
        const positional = try self.flagField(name, fields, "positional", false) or shape.positional;
        const flag = try self.flagField(name, fields, "flag", declared.scalar == .boolean and !repeated and !positional);
        const default = try self.defaultValue(name, written, declared.scalar, repeated);
        const required = if (Pair.find(fields, "required") != null) try self.flagField(name, fields, "required", false) else positional and !repeated and default == null;
        const deprecated: ?[]const u8 = if (Pair.find(fields, "deprecated")) |value| switch (value) {
            .boolean => |enabled| if (enabled) try std.fmt.allocPrint(self.arena, "option `{s}` is deprecated", .{name}) else null,
            .str => |text| text,
            else => return self.reject(.parse, "option `{s}` descriptor field `deprecated` must be Bool or Str, found {s}", .{ name, value.typeName() }),
        } else null;
        const spec: Spec = .{
            .name = name,
            .scalar = declared.scalar,
            .repeated = repeated,
            .required = required,
            .positional = positional,
            .flag = flag,
            .long = try self.argNames(name, fields, "long", &shape.long),
            .short = try self.argNames(name, fields, "short", &shape.short),
            .form = shape.raw,
            .help = try self.textField(name, fields, "help"),
            .numeric = try self.flagField(name, fields, "numeric", false),
            .stop = try self.flagField(name, fields, "stop", false),
            .hidden = try self.flagField(name, fields, "hidden", false),
            .deprecated = deprecated,
            .optional_value = try self.flagField(name, fields, "optional_value", shape.optional_value),
            .choices = try self.textListField(name, fields, "choices"),
            .conflicts = try self.textListField(name, fields, "conflicts"),
            .requires = try self.textListField(name, fields, "requires"),
            .required_group = try self.textField(name, fields, "required_group"),
            .env = try self.textField(name, fields, "env"),
            .min = try self.intField(name, fields, "min"),
            .max = try self.intField(name, fields, "max"),
            .positive = try self.flagField(name, fields, "positive", false),
            .nonzero = try self.flagField(name, fields, "nonzero", false),
            .exists = try self.flagField(name, fields, "exists", false),
            .file = try self.flagField(name, fields, "file", false),
            .dir = try self.flagField(name, fields, "dir", false),
            .default = default,
            .optional_default = try self.defaultValue(name, Pair.find(fields, "optional_default"), declared.scalar, false),
        };
        return spec;
    }

    pub fn renderUsage(self: *Reader, record: []const Pair, command_name: []const u8) Error![]const u8 {
        const parsed = try self.schema(record, .strict);
        return usage(self.arena, parsed.specs, command_name, .strict);
    }

    pub fn commands(self: *Reader, record: []const Pair, fallback: ?[]const Pair) Error!Commands {
        const sorted = try self.arena.dupe(Pair, record);
        std.mem.sort(Pair, sorted, {}, Pair.less);
        var entries: std.ArrayList(Command) = .empty;
        for (sorted) |pair| {
            self.problem.field = pair.name;
            var parsed = try self.command(pair.name, pair.value);
            const aliases = try self.commandStrings(pair.name, pair.value.record, "aliases");
            for (aliases) |alias| {
                parsed.key = try replaced(self.arena, alias, '-', '_');
                if (try put(self.arena, &entries, parsed)) {
                    self.problem.field = null;
                    return self.reject(.commands, "duplicate command alias `{s}`", .{alias});
                }
            }
            parsed.key = pair.name;
            _ = try put(self.arena, &entries, parsed);
        }
        self.problem.field = null;
        self.problem.fallback = true;
        const rootless = if (fallback) |fields| try self.command("fallback_command", .{ .record = fields }) else null;
        self.problem.fallback = false;
        return .{ .entries = entries.items, .fallback = rootless };
    }

    fn put(arena: std.mem.Allocator, entries: *std.ArrayList(Command), command_value: Command) !bool {
        for (entries.items) |*existing| if (std.mem.eql(u8, existing.key, command_value.key)) {
            existing.* = command_value;
            return true;
        };
        try entries.append(arena, command_value);
        return false;
    }

    fn command(self: *Reader, name: []const u8, datum: Datum) Error!Command {
        if (datum != .record) return self.reject(.commands, "command `{s}` descriptor must be Record", .{name});
        const fields = datum.record;
        var positionals: std.ArrayList([]const u8) = .empty;
        try positionals.appendSlice(self.arena, try self.commandStrings(name, fields, "positionals"));
        var rest = try self.commandText(name, fields, "rest");
        if (try self.commandText(name, fields, "form")) |text| {
            var words = std.mem.tokenizeAny(u8, text, " \t\r\n");
            _ = words.next();
            while (words.next()) |token| {
                if (std.mem.startsWith(u8, token, "-")) continue;
                if (std.mem.startsWith(u8, token, "...")) {
                    rest = try std.ascii.allocLowerString(self.arena, token[3..]);
                } else try positionals.append(self.arena, try std.ascii.allocLowerString(self.arena, token));
            }
        }
        var min_rest: u64 = 0;
        if (Pair.find(fields, "min_rest")) |value| {
            if (value != .int) return self.reject(.commands, "command `{s}` descriptor field `min_rest` must be Int, found {s}", .{ name, value.typeName() });
            if (value.int < 0) return self.reject(.commands, "command `{s}` descriptor field `min_rest` cannot be negative", .{name});
            min_rest = @intCast(value.int);
        }
        var command_like = false;
        if (Pair.find(fields, "command_like")) |value| {
            if (value != .boolean) return self.reject(.commands, "command `{s}` descriptor field `command_like` must be Bool, found {s}", .{ name, value.typeName() });
            command_like = value.boolean;
        }
        _ = try self.commandStrings(name, fields, "aliases");
        var types: std.ArrayList(Typed) = .empty;
        if (Pair.find(fields, "types")) |value| {
            if (value != .record) return self.reject(.commands, "command `{s}` field `types` must be Record", .{name});
            const sorted = try self.arena.dupe(Pair, value.record);
            std.mem.sort(Pair, sorted, {}, Pair.less);
            for (sorted) |pair| {
                if (pair.value != .str) return self.reject(.commands, "command `{s}` type for `{s}` must be Str", .{ name, pair.name });
                const trimmed = std.mem.trim(u8, pair.value.str, " \t\r\n");
                if (std.mem.startsWith(u8, trimmed, "List[")) return self.reject(.commands, "command `{s}` type for `{s}` cannot be List", .{ name, pair.name });
                const scalar = Scalar.parse(trimmed) orelse return self.reject(.commands, "unsupported command positional type `{s}`", .{trimmed});
                try types.append(self.arena, .{ .name = pair.name, .scalar = scalar });
            }
        }
        var options: []const Spec = &.{};
        if (Pair.find(fields, "options")) |value| {
            if (value != .record) return self.reject(.commands, "command `{s}` descriptor field `options` must be Record, found {s}", .{ name, value.typeName() });
            const owner = self.problem.field;
            options = self.checkedSpecs(value.record, .strict) catch |err| {
                self.problem.field = owner;
                return err;
            };
            self.problem.field = owner;
        }
        return .{ .key = name, .canonical = name, .positionals = positionals.items, .types = types.items, .options = options, .rest = rest, .min_rest = min_rest, .command_like = command_like };
    }

    fn commandText(self: *Reader, owner: []const u8, fields: []const Pair, key: []const u8) Error!?[]const u8 {
        const value = Pair.find(fields, key) orelse return null;
        if (value != .str) return self.reject(.commands, "command `{s}` descriptor field `{s}` must be Str, found {s}", .{ owner, key, value.typeName() });
        return value.str;
    }

    fn commandStrings(self: *Reader, owner: []const u8, fields: []const Pair, key: []const u8) Error![]const []const u8 {
        const value = Pair.find(fields, key) orelse return &.{};
        if (value != .list) return self.reject(.commands, "command `{s}` descriptor field `{s}` must be List[Str]", .{ owner, key });
        const out = try self.arena.alloc([]const u8, value.list.len);
        for (value.list, out) |item, *text| {
            if (item != .str) return self.reject(.commands, "command `{s}` descriptor field `{s}` must be List[Str]", .{ owner, key });
            text.* = item.str;
        }
        return out;
    }

    pub const Parsed = struct {
        values: []const Pair,
        sources: []const Pair,
        warnings: []const []const u8,
    };

    pub fn parse(self: *Reader, argv: []const []const u8, layout: Schema, env: []const Pair, policy: Policy, name: []const u8, process_env: *const std.process.Environ.Map) Error!Parsed {
        const specs = layout.specs;
        if (layout.gnu) |config| {
            const scan = try GnuScan.init(self, specs, config, name, process_env);
            return self.values(argv, specs, env, .applet, scan);
        }
        if (requestsHelp(argv, specs, policy)) {
            self.problem = .{ .kind = .help, .message = try usage(self.arena, specs, name, policy) };
            return error.Rejected;
        }
        return self.values(argv, specs, env, policy, null) catch |err| {
            if (err == error.Rejected and self.problem.kind == .parse) {
                self.problem.message = try std.fmt.allocPrint(self.arena, "{s}\n\n{s}", .{ self.problem.message, try usage(self.arena, specs, name, policy) });
                self.problem.usage_status = 2;
            }
            return err;
        };
    }

    const Matches = struct {
        reader: *Reader,
        specs: []const Spec,
        policy: Policy,
        output: []?Datum,
        sources: []?[]const u8,
        present: []bool,
        lists: []std.ArrayList(Datum),
        warnings: std.ArrayList([]const u8) = .empty,
        gnu: bool,

        fn store(matches: *Matches, at: usize, value: Datum) Error!void {
            const spec = matches.specs[at];
            if (spec.repeated) {
                const list = &matches.lists[at];
                if (list.items.len == 0) if (matches.output[at]) |current| {
                    if (current == .list) try list.appendSlice(matches.reader.arena, current.list);
                };
                try list.append(matches.reader.arena, value);
                matches.output[at] = .{ .list = list.items };
            } else matches.output[at] = value;
            matches.sources[at] = "argv";
            matches.present[at] = true;
        }

        fn option(matches: *Matches, at: usize, value: Datum, index: usize) Error!void {
            const spec = matches.specs[at];
            if (matches.policy == .applet) for (spec.conflicts) |conflict| {
                const other = byName(matches.specs, try matches.reader.argName(conflict)) orelse continue;
                if (!matches.present[other]) continue;
                const reset = matches.specs[other];
                matches.output[other] = reset.default orelse if (reset.repeated) Datum{ .list = &.{} } else if (reset.flag) Datum{ .boolean = false } else .null;
                matches.sources[other] = if (reset.default != null or (reset.flag and !reset.repeated)) "default" else "absent";
                matches.lists[other] = .empty;
                matches.present[other] = false;
            };
            if (matches.policy != .applet and !spec.repeated and matches.present[at]) return matches.reader.reject(.parse, "duplicate argument at argv[{d}]: --{s}", .{ index, spec.name });
            try matches.reader.validate(spec, value, index);
            try matches.store(at, value);
            if (!matches.gnu) if (spec.deprecated) |message| try matches.warnings.append(matches.reader.arena, message);
        }

        fn operand(matches: *Matches, positionals: []const usize, next: *usize, raw: []const u8, index: usize) Error!void {
            if (next.* >= positionals.len) return matches.reader.reject(.parse, "unexpected positional argument at argv[{d}]: {s}", .{ index, raw });
            const at = positionals[next.*];
            const spec = matches.specs[at];
            if (!matches.gnu and !spec.repeated and matches.present[at]) return matches.reader.reject(.parse, "duplicate positional argument at argv[{d}]: {s}", .{ index, raw });
            const value = try matches.reader.convert(spec.name, raw, spec.scalar, index);
            try matches.reader.validate(spec, value, index);
            try matches.store(at, value);
            if (!spec.repeated) next.* += 1;
        }
    };

    fn values(self: *Reader, argv: []const []const u8, specs: []const Spec, env: []const Pair, policy: Policy, gnu: ?GnuScan) Error!Parsed {
        var positionals: std.ArrayList(usize) = .empty;
        for (specs, 0..) |spec, at| if (spec.positional) try positionals.append(self.arena, at);
        if (gnu != null) {
            try self.distinctShorts(specs);
            try self.distinctLongs(specs);
        } else try self.distinctAliases(specs);
        var matches: Matches = .{
            .reader = self,
            .specs = specs,
            .policy = policy,
            .gnu = gnu != null,
            .output = try self.arena.alloc(?Datum, specs.len),
            .sources = try self.arena.alloc(?[]const u8, specs.len),
            .present = try self.arena.alloc(bool, specs.len),
            .lists = try self.arena.alloc(std.ArrayList(Datum), specs.len),
        };
        @memset(matches.output, null);
        @memset(matches.sources, null);
        @memset(matches.present, false);
        @memset(matches.lists, .empty);
        for (specs, 0..) |spec, at| try self.initial(spec, env, &matches.output[at], &matches.sources[at]);
        if (gnu) |scan| {
            try scan.run(&matches, argv, positionals.items);
        } else try self.scanValues(&matches, argv, positionals.items);
        var parsed: std.ArrayList(Pair) = .empty;
        var sources: std.ArrayList(Pair) = .empty;
        for (specs, matches.output, matches.sources) |spec, value, source| {
            if (value) |known| try parsed.append(self.arena, .{ .name = spec.name, .value = known });
            if (source) |known| try sources.append(self.arena, .{ .name = spec.name, .value = .{ .str = known } });
        }
        return .{ .values = parsed.items, .sources = sources.items, .warnings = matches.warnings.items };
    }

    fn scanValues(self: *Reader, matches: *Matches, argv: []const []const u8, positionals: []const usize) Error!void {
        const specs = matches.specs;
        const policy = matches.policy;
        var next: usize = 0;
        var index: usize = 0;
        while (index < argv.len) {
            const token = argv[index];
            if (std.mem.eql(u8, token, "--")) {
                for (argv[index + 1 ..], index + 1..) |raw, where| try matches.operand(positionals, &next, raw, where);
                break;
            }
            if (std.mem.startsWith(u8, token, "--")) {
                const text = token[2..];
                const eq = std.mem.indexOfScalar(u8, text, '=');
                const raw_name = if (eq) |at| text[0..at] else text;
                const key = try self.argName(raw_name);
                const at = byLong(specs, key) orelse byName(specs, key) orelse return self.reject(.parse, "unknown argument at argv[{d}]: --{s}", .{ index, raw_name });
                const spec = specs[at];
                if (policy != .applet and !spec.repeated and matches.present[at]) return self.reject(.parse, "duplicate argument at argv[{d}]: --{s}", .{ index, raw_name });
                var consumed: usize = 0;
                const value: Datum = if (spec.flag and eq == null)
                    .{ .boolean = true }
                else if (eq) |split|
                    try self.convert(spec.name, text[split + 1 ..], spec.scalar, index)
                else if (spec.optional_value and (index + 1 >= argv.len or std.mem.startsWith(u8, argv[index + 1], "-")))
                    try self.omittedValue(spec)
                else value: {
                    if (index + 1 >= argv.len or std.mem.startsWith(u8, argv[index + 1], "--")) return self.reject(.parse, "missing value for --{s} at argv[{d}]", .{ raw_name, index });
                    consumed = 1;
                    break :value try self.convert(spec.name, argv[index + 1], spec.scalar, index + 1);
                };
                try matches.option(at, value, index);
                index += consumed + 1;
                continue;
            }
            if (isShortCluster(token)) {
                const cluster = std.mem.trimStart(u8, token, "-");
                var scalars: std.unicode.Utf8Iterator = .{ .bytes = cluster, .i = 0 };
                var consumed: usize = 0;
                while (scalars.nextCodepointSlice()) |short| {
                    const at = byShort(specs, short) orelse return self.reject(.parse, "unknown argument at argv[{d}]: -{s}", .{ index, short });
                    const spec = specs[at];
                    if (policy != .applet and !spec.repeated and matches.present[at]) return self.reject(.parse, "duplicate argument at argv[{d}]: -{s}", .{ index, short });
                    if (spec.flag) {
                        try matches.option(at, .{ .boolean = true }, index);
                        continue;
                    }
                    var raw = cluster[scalars.i..];
                    var where = index;
                    if (raw.len == 0) {
                        if (index + 1 >= argv.len or std.mem.startsWith(u8, argv[index + 1], "--")) return self.reject(.parse, "missing value for -{s} at argv[{d}]", .{ short, index });
                        raw = argv[index + 1];
                        where = index + 1;
                        consumed = 1;
                    }
                    try matches.option(at, try self.convert(spec.name, raw, spec.scalar, where), index);
                    break;
                }
                index += consumed + 1;
                continue;
            }
            try matches.operand(positionals, &next, token, index);
            index += 1;
        }
        for (specs, matches.present) |spec, present| if (spec.required and !present) return self.reject(.parse, "missing required argument {s}", .{try self.optionLabel(spec)});
        try self.relationships(specs, matches.present);
    }

    fn initial(self: *Reader, spec: Spec, env: []const Pair, value: *?Datum, source: *?[]const u8) Error!void {
        if (spec.repeated) {
            value.* = spec.default orelse Datum{ .list = &.{} };
            source.* = if (spec.default != null) "default" else "absent";
            return;
        }
        if (spec.env) |name| if (Pair.find(env, name)) |found| {
            const converted = try self.convert(spec.name, try self.envText(spec.name, found), spec.scalar, 0);
            try self.validate(spec, converted, 0);
            value.* = converted;
            source.* = "env";
            return;
        };
        if (spec.default) |default| {
            try self.validate(spec, default, 0);
            value.* = default;
            source.* = "default";
        } else if (spec.flag) {
            value.* = .{ .boolean = false };
            source.* = "default";
        } else if (!spec.required) {
            value.* = .null;
            source.* = "absent";
        }
    }

    fn envText(self: *Reader, name: []const u8, value: Datum) Error![]const u8 {
        return switch (value) {
            .str, .path => |text| text,
            .int => |number| std.fmt.allocPrint(self.arena, "{d}", .{number}),
            .boolean => |enabled| if (enabled) "true" else "false",
            .duration => |millis| std.fmt.allocPrint(self.arena, "{d}ms", .{millis}),
            else => self.reject(.parse, "env fallback for option `{s}` must be scalar, found {s}", .{ name, value.typeName() }),
        };
    }

    fn omittedValue(self: *Reader, spec: Spec) Error!Datum {
        if (spec.optional_default) |value| return value;
        if (spec.scalar == .boolean) return .{ .boolean = true };
        if (spec.default) |value| return value;
        return self.reject(.parse, "option {s} expects a value", .{try self.optionLabel(spec)});
    }

    fn word(self: *Reader, raw: []const u8, scalar: Scalar) Error!?Datum {
        switch (scalar) {
            .str => return .{ .str = raw },
            .path => return try self.pathValue(raw),
            .int, .uint => {
                if (std.mem.indexOfScalar(u8, raw, '_') != null) return null;
                const number = std.fmt.parseInt(i64, raw, 10) catch return null;
                return if (scalar == .uint and number < 0) null else .{ .int = number };
            },
            .boolean => {
                for ([_][]const u8{ "1", "true", "yes", "on" }) |spelling| if (std.mem.eql(u8, raw, spelling)) return .{ .boolean = true };
                for ([_][]const u8{ "0", "false", "no", "off" }) |spelling| if (std.mem.eql(u8, raw, spelling)) return .{ .boolean = false };
                return null;
            },
            .duration => return if (cli.parseDuration(raw)) |millis| .{ .duration = millis } else null,
        }
    }

    fn convert(self: *Reader, name: []const u8, raw: []const u8, scalar: Scalar, index: usize) Error!Datum {
        return try self.word(raw, scalar) orelse self.reject(.parse, "option --{s} expects {s} at argv[{d}], got `{s}`", .{ name, scalar.label(), index, raw });
    }

    fn optionLabel(self: *Reader, spec: Spec) Error![]const u8 {
        if (spec.positional) return if (spec.form) |text| std.mem.trimStart(u8, text, ".") else spec.name;
        if (spec.long.len != 0) return std.fmt.allocPrint(self.arena, "--{s}", .{try replaced(self.arena, spec.long[0], '_', '-')});
        if (spec.short.len != 0) return std.fmt.allocPrint(self.arena, "-{s}", .{spec.short[0]});
        return std.fmt.allocPrint(self.arena, "--{s}", .{try replaced(self.arena, spec.name, '_', '-')});
    }

    fn validate(self: *Reader, spec: Spec, value: Datum, index: usize) Error!void {
        if (spec.choices.len != 0) {
            const text = switch (value) {
                .str, .int, .boolean, .path, .duration => try self.envText(spec.name, value),
                else => return self.reject(.parse, "option {s} cannot use `choices` with {s}", .{ try self.optionLabel(spec), value.typeName() }),
            };
            const allowed = for (spec.choices) |choice| {
                if (std.mem.eql(u8, choice, text)) break true;
            } else false;
            if (!allowed) return self.reject(.parse, "option {s} expects one of {s}, got `{s}` at argv[{d}]", .{ try self.optionLabel(spec), try std.mem.join(self.arena, "|", spec.choices), text, index });
        }
        if (value == .int) {
            if (spec.positive and value.int <= 0) return self.reject(.parse, "option {s} expects a positive integer", .{try self.optionLabel(spec)});
            if (spec.nonzero and value.int == 0) return self.reject(.parse, "option {s} expects a non-zero integer", .{try self.optionLabel(spec)});
            if (spec.min) |min| if (value.int < min) return self.reject(.parse, "option {s} expects value >= {d}", .{ try self.optionLabel(spec), min });
            if (spec.max) |max| if (value.int > max) return self.reject(.parse, "option {s} expects value <= {d}", .{ try self.optionLabel(spec), max });
        }
        if (value == .duration and spec.positive and value.duration == 0) return self.reject(.parse, "option {s} expects a positive duration", .{try self.optionLabel(spec)});
        if (value == .path and (spec.exists or spec.file or spec.dir)) {
            const path = value.path;
            const mode: ?u32 = if (path.len == 0) null else blk: {
                const absolute = if (std.fs.path.isAbsolute(path))
                    try self.arena.dupeSentinel(u8, path, 0)
                else
                    try std.mem.concatWithSentinel(self.arena, u8, &.{ self.cwd.?, "/", path }, 0);
                break :blk switch (host_stat.at(std.c.AT.FDCWD, absolute, true)) {
                    .stat => |stat| stat.mode,
                    .errno => null,
                };
            };
            const expected: []const u8 = if (spec.exists and mode == null)
                "an existing path"
            else if (spec.file and (mode == null or !std.posix.S.ISREG(mode.?)))
                "a file path"
            else if (spec.dir and (mode == null or !std.posix.S.ISDIR(mode.?)))
                "a directory path"
            else
                return;
            return self.reject(.parse, "option {s} expects {s}: {s}", .{ try self.optionLabel(spec), expected, path });
        }
    }

    fn distinctAliases(self: *Reader, specs: []const Spec) Error!void {
        try self.distinctLongs(specs);
        try self.distinctShorts(specs);
    }

    fn distinctLongs(self: *Reader, specs: []const Spec) Error!void {
        for (specs, 0..) |spec, at| for (spec.long, 0..) |long, position| {
            if (long.len == 0) return self.reject(.parse, "option `{s}` has an empty long name", .{spec.name});
            if (byLong(specs[0..at], long) != null or contains(spec.long[0..position], long)) return self.reject(.parse, "duplicate long option `--{s}`", .{long});
        };
    }

    fn distinctShorts(self: *Reader, specs: []const Spec) Error!void {
        for (specs, 0..) |spec, at| for (spec.short, 0..) |short, position| {
            if (short.len == 0) return self.reject(.parse, "option `{s}` has an empty short name", .{spec.name});
            if (byShort(specs[0..at], short) != null or contains(spec.short[0..position], short)) return self.reject(.parse, "duplicate short option `-{s}`", .{short});
        };
    }

    fn relationships(self: *Reader, specs: []const Spec, present: []const bool) Error!void {
        for (specs, present) |spec, given| {
            if (!given) continue;
            for (spec.conflicts) |conflict| {
                const other = byName(specs, try self.argName(conflict)) orelse continue;
                if (present[other]) return self.reject(.parse, "{s} conflicts with {s}", .{ try self.optionLabel(spec), try self.optionLabel(specs[other]) });
            }
            for (spec.requires) |required| {
                const name = try self.argName(required);
                const other = byName(specs, name);
                if (other == null or !present[other.?]) return self.reject(.parse, "{s} requires {s}", .{ try self.optionLabel(spec), try self.optionLabel(if (other) |at| specs[at] else spec) });
            }
        }
        var groups: std.ArrayList([]const u8) = .empty;
        for (specs) |spec| if (spec.required_group) |group| if (!contains(groups.items, group)) try groups.append(self.arena, group);
        std.mem.sort([]const u8, groups.items, {}, struct {
            fn less(_: void, a: []const u8, b: []const u8) bool {
                return std.mem.lessThan(u8, a, b);
            }
        }.less);
        for (groups.items) |group| {
            var labels: std.ArrayList([]const u8) = .empty;
            var satisfied = false;
            for (specs, present) |spec, given| {
                if (spec.required_group == null or !std.mem.eql(u8, spec.required_group.?, group)) continue;
                satisfied = satisfied or given;
                try labels.append(self.arena, try self.optionLabel(spec));
            }
            if (!satisfied) return self.reject(.parse, "one of required group `{s}` is required: {s}", .{ group, try std.mem.join(self.arena, ", ", labels.items) });
        }
    }

    pub fn dispatch(self: *Reader, argv: []const []const u8, rootless: []const u8, available: Commands) Error![]const Pair {
        if (argv.len != 0) {
            if (try available.lookup(self.arena, argv[0])) |found| return self.commandRecord(argv[0], argv[1..], found);
            if (available.fallback) |fallback| if (!fallback.command_like or looksLikeCommand(argv[0])) return self.commandRecord(argv[0], argv, fallback);
        }
        if (rootless.len != 0) {
            const found = try available.lookup(self.arena, rootless) orelse return self.reject(.commands, "unknown rootless default command `{s}`", .{rootless});
            return self.commandRecord(rootless, argv, found);
        }
        if (argv.len != 0) return self.reject(.commands, "unknown command `{s}`", .{argv[0]});
        return self.reject(.commands, "missing command", .{});
    }

    fn commandRecord(self: *Reader, action: []const u8, argv: []const []const u8, spec: Command) Error![]const Pair {
        var output: std.ArrayList(Pair) = .empty;
        try putPair(self.arena, &output, "command", .{ .str = if (std.mem.eql(u8, spec.canonical, "fallback_command")) action else spec.canonical });
        try putPair(self.arena, &output, "action", .{ .str = action });
        var option_words: std.ArrayList([]const u8) = .empty;
        var operands: std.ArrayList([]const u8) = .empty;
        try self.splitOptions(argv, spec.options, &option_words, &operands);
        if (spec.options.len != 0) {
            const parsed = try self.values(option_words.items, spec.options, &.{}, .strict, null);
            for (parsed.values) |pair| try putPair(self.arena, &output, pair.name, pair.value);
        }
        var index: usize = 0;
        for (spec.positionals) |name| {
            if (index >= operands.items.len) return self.reject(.commands, "missing positional `{s}` for command `{s}`", .{ name, action });
            const raw = operands.items[index];
            const scalar = spec.positionalType(name);
            const value = try self.word(raw, scalar) orelse return self.reject(.commands, "positional `{s}` expects {s} at argv[{d}], got `{s}`", .{ name, scalar.label(), index, raw });
            try putPair(self.arena, &output, name, value);
            index += 1;
        }
        const remaining = operands.items[index..];
        if (remaining.len < spec.min_rest) return self.reject(.commands, "command `{s}` expects at least {d} rest arguments", .{ action, spec.min_rest });
        if (spec.rest) |name| {
            const items = try self.arena.alloc(Datum, remaining.len);
            for (remaining, items) |raw, *item| item.* = .{ .str = raw };
            try putPair(self.arena, &output, name, .{ .list = items });
        } else if (remaining.len != 0) return self.reject(.commands, "unexpected positional argument for command `{s}`: {s}", .{ action, remaining[0] });
        std.mem.sort(Pair, output.items, {}, Pair.less);
        return output.items;
    }

    fn splitOptions(self: *Reader, argv: []const []const u8, specs: []const Spec, options: *std.ArrayList([]const u8), operands: *std.ArrayList([]const u8)) Error!void {
        if (specs.len == 0) return operands.appendSlice(self.arena, argv);
        try self.distinctAliases(specs);
        var index: usize = 0;
        while (index < argv.len) : (index += 1) {
            const token = argv[index];
            if (std.mem.eql(u8, token, "--")) return operands.appendSlice(self.arena, argv[index + 1 ..]);
            if (std.mem.startsWith(u8, token, "--")) {
                const text = token[2..];
                const eq = std.mem.indexOfScalar(u8, text, '=');
                const key = try self.argName(if (eq) |at| text[0..at] else text);
                if (byLong(specs, key) orelse byName(specs, key)) |at| {
                    try options.append(self.arena, token);
                    const spec = specs[at];
                    if (!spec.flag and eq == null and !spec.optional_value and index + 1 < argv.len) {
                        index += 1;
                        try options.append(self.arena, argv[index]);
                    }
                    continue;
                }
            } else if (isShortCluster(token)) {
                var scalars: std.unicode.Utf8Iterator = .{ .bytes = std.mem.trimStart(u8, token, "-"), .i = 0 };
                const known = while (scalars.nextCodepointSlice()) |short| {
                    if (byShort(specs, short) != null) break true;
                } else false;
                if (known) {
                    try options.append(self.arena, token);
                    continue;
                }
            }
            try operands.append(self.arena, token);
        }
    }
};

fn putPair(arena: std.mem.Allocator, pairs: *std.ArrayList(Pair), name: []const u8, value: Datum) !void {
    for (pairs.items) |*pair| if (std.mem.eql(u8, pair.name, name)) {
        pair.value = value;
        return;
    };
    try pairs.append(arena, .{ .name = name, .value = value });
}

fn replaced(arena: std.mem.Allocator, text: []const u8, from: u8, to: u8) error{OutOfMemory}![]const u8 {
    const out = try arena.dupe(u8, text);
    std.mem.replaceScalar(u8, out, from, to);
    return out;
}

fn contains(words: []const []const u8, word: []const u8) bool {
    for (words) |candidate| if (std.mem.eql(u8, candidate, word)) return true;
    return false;
}

fn byName(specs: []const Spec, name: []const u8) ?usize {
    for (specs, 0..) |spec, at| if (std.mem.eql(u8, spec.name, name)) return at;
    return null;
}

fn byLong(specs: []const Spec, name: []const u8) ?usize {
    for (specs, 0..) |spec, at| if (contains(spec.long, name)) return at;
    return null;
}

fn byShort(specs: []const Spec, name: []const u8) ?usize {
    for (specs, 0..) |spec, at| if (contains(spec.short, name)) return at;
    return null;
}

fn looksNegativeNumber(token: []const u8) bool {
    return token.len > 1 and token[0] == '-' and std.ascii.isDigit(token[1]);
}

fn isShortCluster(token: []const u8) bool {
    return token.len > 1 and token[0] == '-' and !looksNegativeNumber(token);
}

fn looksLikeCommand(word: []const u8) bool {
    return !std.mem.startsWith(u8, word, ".") and std.mem.indexOfScalar(u8, word, '/') == null;
}

fn requestsHelp(argv: []const []const u8, specs: []const Spec, policy: Policy) bool {
    const reserved = policy == .strict or byShort(specs, "h") == null;
    for (argv) |arg| {
        if (std.mem.eql(u8, arg, "--")) return false;
        if (std.mem.eql(u8, arg, "--help")) return true;
        if (!isShortCluster(arg) or arg[1] == '-') continue;
        const cluster = arg[1..];
        if (reserved and std.mem.eql(u8, cluster, "h")) return true;
        if (cluster.len <= 1) continue;
        var scalars: std.unicode.Utf8Iterator = .{ .bytes = cluster, .i = 0 };
        while (scalars.nextCodepointSlice()) |short| {
            if (reserved and std.mem.eql(u8, short, "h")) return true;
            const at = byShort(specs, short) orelse break;
            if (!specs[at].flag) break;
        }
    }
    return false;
}

fn metavar(arena: std.mem.Allocator, spec: Spec) error{OutOfMemory}![]const u8 {
    if (spec.form) |text| {
        var words = std.mem.splitBackwardsAny(u8, text, " \t\r\n");
        while (words.next()) |token| {
            if (token.len == 0) continue;
            if (token[0] != '-') return std.mem.trimStart(u8, token, ".");
            if (std.mem.indexOf(u8, token, "[=")) |at| return std.mem.trimEnd(u8, token[at + 2 ..], "]");
            if (std.mem.indexOfScalar(u8, token, '=')) |at| return token[at + 1 ..];
        }
    }
    return std.ascii.allocUpperString(arena, spec.name);
}

fn usage(arena: std.mem.Allocator, specs: []const Spec, name: []const u8, policy: Policy) error{OutOfMemory}![]const u8 {
    var out: std.Io.Writer.Allocating = .init(arena);
    writeUsage(arena, &out.writer, specs, name, policy) catch return error.OutOfMemory;
    return out.written();
}

fn writeUsage(arena: std.mem.Allocator, w: *std.Io.Writer, specs: []const Spec, name: []const u8, policy: Policy) (std.Io.Writer.Error || error{OutOfMemory})!void {
    try w.print("usage: {s}", .{name});
    for (specs) |spec| {
        if (spec.hidden or !spec.positional) continue;
        const label = spec.form orelse try std.ascii.allocUpperString(arena, spec.name);
        if (spec.required) try w.print(" {s}", .{label}) else try w.print(" [{s}]", .{label});
    }
    try w.writeAll(" [OPTIONS]");
    var headed = false;
    for (specs) |spec| {
        if (spec.hidden or !spec.positional) continue;
        const help = spec.help orelse continue;
        if (!headed) try w.writeAll("\n\narguments:");
        headed = true;
        try w.print("\n  {s}  {s}", .{ try metavar(arena, spec), help });
    }
    try w.writeAll("\n\noptions:");
    for (specs) |spec| {
        if (spec.hidden or spec.positional) continue;
        try w.writeAll("\n  ");
        var written = false;
        for (spec.short) |short| {
            try w.print("{s}-{s}", .{ if (written) ", " else "", short });
            written = true;
        }
        const declared: []const []const u8 = if (spec.long.len == 0) &.{spec.name} else spec.long;
        for (declared) |long| {
            try w.print("{s}--{s}", .{ if (written) ", " else "", try replaced(arena, long, '_', '-') });
            written = true;
        }
        if (!spec.flag) {
            const value = try metavar(arena, spec);
            if (spec.optional_value) try w.print("[={s}]", .{value}) else try w.print(" {s}", .{value});
        }
        if (spec.help) |help| try w.print("  {s}", .{help});
        if (spec.deprecated) |message| {
            try w.writeAll("  deprecated");
            const generic = try std.fmt.allocPrint(arena, "option `{s}` is deprecated", .{spec.name});
            if (!std.mem.eql(u8, message, generic)) try w.print(": {s}", .{message});
        }
    }
    try w.writeByte('\n');
    try w.writeAll(if (policy == .applet and byShort(specs, "h") != null) "  --help  show this help" else "  -h, --help  show this help");
}

const GnuConfig = struct {
    prog: ?[]const u8 = null,
    status: u8 = 1,
    permute: bool = true,
    unsupported: []const Pair = &.{},

    fn read(reader: *Reader, value: Datum) Error!GnuConfig {
        if (value != .record) return reader.reject(.parse, "`gnu` must be Record, found {s}", .{value.typeName()});
        var config: GnuConfig = .{};
        for (value.record) |pair| {
            const field = pair.value;
            if (std.mem.eql(u8, pair.name, "prog")) {
                if (field == .str) {
                    config.prog = field.str;
                    continue;
                }
            } else if (std.mem.eql(u8, pair.name, "status")) {
                if (field == .int and field.int >= 0 and field.int <= 255) {
                    config.status = @intCast(field.int);
                    continue;
                }
            } else if (std.mem.eql(u8, pair.name, "permute")) {
                if (field == .boolean) {
                    config.permute = field.boolean;
                    continue;
                }
            } else if (std.mem.eql(u8, pair.name, "unsupported")) {
                if (field == .record) {
                    for (field.record) |option| {
                        if (option.value != .str) return reader.reject(.parse, "`gnu` unsupported reason for `{s}` must be Str", .{option.name});
                        const key = option.name;
                        const valid = if (std.mem.startsWith(u8, key, "--"))
                            key.len > 2
                        else
                            std.mem.startsWith(u8, key, "-") and (std.unicode.utf8CountCodepoints(key[1..]) catch 0) == 1;
                        if (!valid) return reader.reject(.parse, "`gnu` unsupported key `{s}` must be `--long` or `-s`", .{key});
                    }
                    config.unsupported = field.record;
                    continue;
                }
            } else return reader.reject(.parse, "unknown `gnu` field `{s}`; expected prog, status, permute, or unsupported", .{pair.name});
            return reader.reject(.parse, "`gnu` field `{s}` has an invalid {s} value", .{ pair.name, field.typeName() });
        }
        return config;
    }
};

const GnuScan = struct {
    reader: *Reader,
    prog: []const u8,
    phrase: []const u8,
    status: u8,
    permute: bool,
    longs: []const Long,
    unsupported: []const Pair,
    numeric: ?usize,

    const Long = struct {
        name: []const u8,
        target: union(enum) { option: usize, unsupported: []const u8 },

        fn less(_: void, a: Long, b: Long) bool {
            return std.mem.lessThan(u8, a.name, b.name);
        }
    };

    fn init(reader: *Reader, specs: []const Spec, config: GnuConfig, command: []const u8, env: *const std.process.Environ.Map) Error!GnuScan {
        var longs: std.ArrayList(Long) = .empty;
        var numeric: ?usize = null;
        for (specs, 0..) |spec, i| {
            for (spec.long) |name| try longs.append(reader.arena, .{ .name = try replaced(reader.arena, name, '_', '-'), .target = .{ .option = i } });
            if (spec.numeric and !spec.positional and numeric == null) numeric = i;
        }
        for (config.unsupported) |entry| {
            if (std.mem.startsWith(u8, entry.name, "--")) try longs.append(reader.arena, .{ .name = entry.name[2..], .target = .{ .unsupported = entry.value.str } });
        }
        std.mem.sort(Long, longs.items, {}, Long.less);
        var components = std.fs.path.componentIterator(command);
        var last = components.last();
        while (last) |component| {
            if (!std.mem.eql(u8, component.name, ".")) break;
            last = components.previous();
        }
        const prog = config.prog orelse if (last != null and !std.mem.eql(u8, last.?.name, "..")) last.?.name else command;
        const phrase = env.get("XSH_EXECUTION_PHRASE") orelse "";
        return .{
            .reader = reader,
            .prog = prog,
            .phrase = if (phrase.len > 0 and std.unicode.utf8ValidateSlice(phrase)) phrase else prog,
            .status = config.status,
            .permute = config.permute and env.get("POSIXLY_CORRECT") == null,
            .longs = longs.items,
            .unsupported = config.unsupported,
            .numeric = numeric,
        };
    }

    fn fail(scan: GnuScan, comptime detail: []const u8, args: anytype) Error {
        scan.reader.problem.usage_status = scan.status;
        return scan.reader.reject(.parse, "{s}: " ++ detail ++ "\nTry '{s} --help' for more information.", .{scan.prog} ++ args ++ .{scan.phrase});
    }

    fn resolve(scan: GnuScan, typed: []const u8, body: []const u8) Error!Long {
        var first: ?Long = null;
        var names: std.ArrayList([]const u8) = .empty;
        for (scan.longs) |entry| {
            if (typed.len == 0 or !std.mem.startsWith(u8, entry.name, typed)) continue;
            if (entry.name.len == typed.len) return entry;
            if (first) |seen| {
                if (seen.target == .option and entry.target == .option and seen.target.option == entry.target.option) continue;
            } else first = entry;
            try names.append(scan.reader.arena, entry.name);
        }
        if (names.items.len > 1) return scan.fail("option '--{s}' is ambiguous; possibilities: '--{s}'", .{ body, try std.mem.join(scan.reader.arena, "' '--", names.items) });
        return first orelse scan.fail("unrecognized option '--{s}'", .{body});
    }

    const Arity = enum { flag, flag_value, optional, required };

    fn arity(spec: Spec) Arity {
        if (spec.flag) return if (spec.scalar == .boolean and !spec.optional_value) .flag else .flag_value;
        return if (spec.optional_value) .optional else .required;
    }

    fn assign(scan: GnuScan, matches: *Reader.Matches, at: usize, raw: ?[]const u8, index: usize) Error!void {
        const r = scan.reader;
        const spec = matches.specs[at];
        const value: Datum = if (raw) |text|
            r.convert(spec.name, text, spec.scalar, index) catch |err| switch (err) {
                error.Rejected => return scan.fail("invalid argument '{s}' for '{s}'", .{ text, try r.optionLabel(spec) }),
                else => return err,
            }
        else if (arity(spec) == .optional)
            r.omittedValue(spec) catch |err| switch (err) {
                error.Rejected => return scan.fail("option '{s}' requires an argument", .{try r.optionLabel(spec)}),
                else => return err,
            }
        else
            .{ .boolean = true };
        matches.option(at, value, index) catch |err| switch (err) {
            error.Rejected => return scan.fail("invalid argument '{s}' for '{s}'", .{ raw orelse "", try r.optionLabel(spec) }),
            else => return err,
        };
    }

    fn long(scan: GnuScan, matches: *Reader.Matches, argv: []const []const u8, index: *usize, body: []const u8) Error!bool {
        const at = index.*;
        const eq = std.mem.indexOfScalar(u8, body, '=') orelse body.len;
        const entry = try scan.resolve(body[0..eq], body);
        const owner = switch (entry.target) {
            .option => |owner| owner,
            .unsupported => |why| return scan.fail("option '--{s}' is not supported: {s}", .{ entry.name, why }),
        };
        const spec = matches.specs[owner];
        var raw: ?[]const u8 = null;
        if (eq < body.len) {
            if (arity(spec) == .flag) return scan.fail("option '--{s}' doesn't allow an argument", .{entry.name});
            raw = body[eq + 1 ..];
        } else if (arity(spec) == .required) {
            index.* += 1;
            if (index.* == argv.len) return scan.fail("option '--{s}' requires an argument", .{entry.name});
            raw = argv[index.*];
        }
        try scan.assign(matches, owner, raw, at);
        return spec.stop;
    }

    fn short(scan: GnuScan, matches: *Reader.Matches, argv: []const []const u8, index: *usize, cluster: []const u8) Error!bool {
        const at = index.*;
        var stop = false;
        var chars: std.unicode.Utf8Iterator = .{ .bytes = cluster, .i = 0 };
        while (chars.nextCodepointSlice()) |ch| {
            const rest = cluster[chars.i..];
            if (ch[0] == 0) if (rawArgument(cluster[chars.i - 1 ..])) |marker| {
                if (marker.hex.len >= 2 and allHex(marker.hex[0..2])) return scan.fail("invalid option -- '" ++ raw_prefix ++ "{s}-{s}\x00'", .{ marker.index, marker.hex[0..2] });
            };
            if (byShort(matches.specs, ch)) |owner| {
                const spec = matches.specs[owner];
                const kind = arity(spec);
                var raw: ?[]const u8 = null;
                if (kind != .flag) {
                    if (rest.len > 0) {
                        raw = rest;
                    } else if (kind == .required) {
                        index.* += 1;
                        if (index.* == argv.len) return scan.fail("option requires an argument -- '{s}'", .{ch});
                        raw = argv[index.*];
                    }
                }
                try scan.assign(matches, owner, raw, at);
                if (spec.stop or kind != .flag) return spec.stop;
                continue;
            }
            for (scan.unsupported) |entry| {
                if (std.mem.eql(u8, entry.name[1..], ch)) return scan.fail("option '-{s}' is not supported: {s}", .{ ch, entry.value.str });
            }
            if (std.ascii.isDigit(ch[0])) if (scan.numeric) |owner| {
                const start = chars.i - 1;
                while (chars.i < cluster.len and std.ascii.isDigit(cluster[chars.i])) chars.i += 1;
                try scan.assign(matches, owner, cluster[start..chars.i], at);
                stop = stop or matches.specs[owner].stop;
                continue;
            };
            return scan.fail("invalid option -- '{s}'", .{ch});
        }
        return stop;
    }

    fn run(scan: GnuScan, matches: *Reader.Matches, argv: []const []const u8, positionals: []const usize) Error!void {
        var operands: std.ArrayList(usize) = .empty;
        var stopped = false;
        var index: usize = 0;
        while (index < argv.len) : (index += 1) {
            const token = argv[index];
            if (!stopped and std.mem.eql(u8, token, "--")) {
                stopped = true;
            } else if (!stopped and std.mem.startsWith(u8, token, "--")) {
                if (try scan.long(matches, argv, &index, token[2..])) return;
            } else if (!stopped and token.len > 1 and token[0] == '-') {
                if (try scan.short(matches, argv, &index, token[1..])) return;
            } else {
                try operands.append(scan.reader.arena, index);
                stopped = stopped or !scan.permute;
            }
        }
        var next: usize = 0;
        for (operands.items) |at| {
            const raw = argv[at];
            if (next == positionals.len) return scan.fail("extra operand '{s}'", .{raw});
            matches.operand(positionals, &next, raw, at) catch |err| switch (err) {
                error.Rejected => return scan.fail("invalid argument '{s}'", .{raw}),
                else => return err,
            };
        }
        for (matches.specs, matches.present) |spec, present| {
            if (!spec.required or present) continue;
            if (spec.positional) return scan.fail("missing operand", .{});
            return scan.fail("missing required argument {s}", .{try scan.reader.optionLabel(spec)});
        }
        scan.reader.relationships(matches.specs, matches.present) catch |err| switch (err) {
            error.Rejected => return scan.fail("{s}", .{scan.reader.problem.message}),
            else => return err,
        };
    }
};

const raw_prefix = "\x00gnu-raw-argument-";

fn rawArgument(marker: []const u8) ?struct { index: []const u8, hex: []const u8 } {
    if (!std.mem.startsWith(u8, marker, raw_prefix)) return null;
    const rest = marker[raw_prefix.len..];
    const end = std.mem.indexOfScalar(u8, rest, 0) orelse return null;
    const split = std.mem.indexOfScalar(u8, rest[0..end], '-') orelse return null;
    if (split == 0) return null;
    for (rest[0..split]) |byte| if (!std.ascii.isDigit(byte)) return null;
    return .{ .index = rest[0..split], .hex = rest[split + 1 .. end] };
}

fn allHex(text: []const u8) bool {
    for (text) |byte| if (!std.ascii.isHex(byte)) return false;
    return true;
}

pub fn writeUsageDiagnostic(writer: *std.Io.Writer, message: []const u8) std.Io.Writer.Error!void {
    var rest = message;
    while (std.mem.indexOf(u8, rest, raw_prefix)) |start| {
        try writer.writeAll(rest[0..start]);
        rest = rest[start..];
        const end = std.mem.indexOfScalarPos(u8, rest, raw_prefix.len, 0) orelse break;
        const marker = rest[0 .. end + 1];
        if (rawArgument(marker)) |arg| {
            if (arg.hex.len > 0 and arg.hex.len % 2 == 0 and allHex(arg.hex)) {
                var i: usize = 0;
                while (i < arg.hex.len) : (i += 2) try writer.writeByte(std.fmt.parseInt(u8, arg.hex[i..][0..2], 16) catch unreachable);
                rest = rest[marker.len..];
                continue;
            }
        }
        try writer.writeAll(marker);
        rest = rest[marker.len..];
    }
    try writer.writeAll(rest);
}
