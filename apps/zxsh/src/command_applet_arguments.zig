//! Passive argument checking for a verified scalar CLI entry. Reuse the
//! native parser, not an interpreter invocation or a second flag parser.
const std = @import("std");
const cli = @import("cli.zig");
const cli_form = @import("cli_form.zig");
const ir = @import("ir.zig");

const Allocator = std.mem.Allocator;
const Text = []const u8;

pub const Result = union(enum) {
    /// At least one argument was not one statically written literal word.
    skipped,
    accepted,
    rejected: Text,
    /// Outside the admitted parser domain. Never report this as accepted.
    unsupported,
};

pub const Contract = struct {
    source_name: Text,
    name: ?Text,
    explicit_help: bool,
    params: []const ir.CliParam,

    /// Copy only verified parser metadata. Defaults are presence bits: the
    /// argument checker must never retain, evaluate, or validate their
    /// expressions. Unsupported parser domains stay an explicit refusal.
    pub fn fromVerified(arena: Allocator, source_name: Text, name: ?Text, explicit_help: bool, params: []const ir.CliParam) error{ OutOfMemory, UnsupportedContract }!Contract {
        for (params) |param| {
            // These scalar domains use the actual native parser and have
            // direct Linux parity witnesses. List/rest contracts are a later
            // surface; do not pretend that parser behavior is qualified.
            if (param.item != null or param.rest) return error.UnsupportedContract;
            switch (param.ty) {
                .str, .path, .int, .uint, .duration, .bool => {},
                else => return error.UnsupportedContract,
            }
            if (param.minimum != null and param.ty != .int and param.ty != .uint)
                return error.UnsupportedContract;
            switch (param.form) {
                .implicit => {},
                .positional => |form| {
                    if (!cli_form.valid(form) or std.mem.startsWith(u8, form, "-") or std.mem.startsWith(u8, form, "..."))
                        return error.UnsupportedContract;
                },
                .option => |form| {
                    if (!cli_form.valid(form) or !std.mem.startsWith(u8, form, "-") or
                        cli_form.hasMetavar(form) == (param.ty == .bool))
                        return error.UnsupportedContract;
                },
            }
        }
        const copied = try arena.alloc(ir.CliParam, params.len);
        for (params, copied) |param, *target| {
            target.* = param;
            target.name = try arena.dupe(u8, param.name);
            // Native cli.parse treats this only as optionality/usage text;
            // an omitted argument is still .missing, not the default value.
            target.default_text = if (param.default_text != null) "" else null;
            target.form = switch (param.form) {
                .implicit => .implicit,
                .positional => |form| .{ .positional = try arena.dupe(u8, form) },
                .option => |form| .{ .option = try arena.dupe(u8, form) },
            };
        }
        return .{
            .source_name = try arena.dupe(u8, source_name),
            .name = if (name) |written| try arena.dupe(u8, written) else null,
            .explicit_help = explicit_help,
            .params = copied,
        };
    }

    /// This is a parser call only. The native parser returns missing slots
    /// for defaults and does not schedule evaluation. Its usage/help text is
    /// discarded just as CheckedCliEntryContract::argument_error does.
    pub fn argumentError(self: Contract, arena: Allocator, arguments: []const ?Text) !Result {
        for (arguments) |argument| if (argument == null) return .skipped;
        var state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer state.deinit();
        const temporary = state.allocator();
        const words = try temporary.alloc(Text, arguments.len);
        for (arguments, words) |argument, *word| {
            const literal = argument.?;
            if (!std.unicode.utf8ValidateSlice(literal) or std.mem.indexOfScalar(u8, literal, 0) != null)
                return .unsupported;
            word.* = literal;
        }
        var output: std.Io.Writer.Discarding = .init(&.{});
        var diagnostics: std.Io.Writer.Allocating = .init(temporary);
        defer diagnostics.deinit();
        const parsed = try cli.parse(
            temporary,
            self.params,
            "",
            self.name,
            if (self.explicit_help) "" else null,
            self.source_name,
            words,
            &output.writer,
            &diagnostics.writer,
        );
        switch (parsed) {
            .values => return if (diagnostics.written().len == 0) .accepted else .unsupported,
            .status => |status| {
                if (status == 0) return if (diagnostics.written().len == 0) .accepted else .unsupported;
                if (status != 2) return .unsupported;
                const bytes = diagnostics.written();
                const separator = std.mem.indexOf(u8, bytes, "\n\n") orelse return .unsupported;
                const message = bytes[0..separator];
                // The native CLI's short-option parser works in bytes. Do
                // not emit a malformed Unicode error as a Rust diagnostic.
                if (message.len == 0 or !std.unicode.utf8ValidateSlice(message)) return .unsupported;
                return .{ .rejected = try arena.dupe(u8, message) };
            },
        }
    }
};

test "scalar argument parser returns exact pinned first rejection, not usage or execution" {
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const contract = try Contract.fromVerified(arena, "applet.xsh", null, false, &.{
        .{ .name = "interface", .ty = .str, .default_text = null },
        .{ .name = "once", .ty = .bool, .default_text = "false" },
        .{ .name = "seconds", .ty = .uint, .default_text = "10" },
        .{ .name = "metric", .ty = .uint, .default_text = "100" },
    });
    const cases = [_]struct { argv: []const ?Text, error_text: ?Text }{
        .{ .argv = &.{"eth0"}, .error_text = null },
        .{ .argv = &.{ "--once", "--seconds", "5", "eth0" }, .error_text = null },
        .{ .argv = &.{ "eth0", "--metric=200" }, .error_text = null },
        .{ .argv = &.{"--help"}, .error_text = null },
        .{ .argv = &.{ "--onse", "--help" }, .error_text = null },
        .{ .argv = &.{ "--", "eth0" }, .error_text = null },
        .{ .argv = &.{ "--onse", "eth0" }, .error_text = "unknown argument at argv[0]: --onse" },
        .{ .argv = &.{}, .error_text = "missing required argument interface" },
        .{ .argv = &.{ "eth0", "eth1" }, .error_text = "unexpected positional argument at argv[1]: eth1" },
        .{ .argv = &.{ "--seconds", "soon", "eth0" }, .error_text = "option --seconds expects UInt at argv[1], got `soon`" },
        .{ .argv = &.{ "--seconds", "-1", "eth0" }, .error_text = "option --seconds expects UInt at argv[1], got `-1`" },
        .{ .argv = &.{"--metric"}, .error_text = "missing value for --metric at argv[0]" },
        .{ .argv = &.{ "--once", "--once", "eth0" }, .error_text = "duplicate argument at argv[1]: --once" },
        .{ .argv = &.{ "--once=maybe", "eth0" }, .error_text = "option --once expects Bool at argv[0], got `maybe`" },
        .{ .argv = &.{ "--seconds", "9223372036854775807", "eth0" }, .error_text = null },
        .{ .argv = &.{ "--seconds", "9223372036854775808", "eth0" }, .error_text = "option --seconds expects UInt at argv[1], got `9223372036854775808`" },
    };
    for (cases) |case| {
        const result = try contract.argumentError(arena, case.argv);
        if (case.error_text) |wanted| {
            try std.testing.expect(result == .rejected);
            try std.testing.expectEqualStrings(wanted, result.rejected);
        } else try std.testing.expect(result == .accepted);
    }
    try std.testing.expect((try contract.argumentError(arena, &.{ "--onse", null })) == .skipped);
    try std.testing.expect((try contract.argumentError(arena, &.{ "eth0\x00" })) == .unsupported);
}

test "alias minimum and scalar duration/path preserve actual parser outcomes" {
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const aliased = try Contract.fromVerified(arena, "applet.xsh", null, false, &.{
        .{ .name = "input", .ty = .str, .default_text = null },
        .{ .name = "count", .ty = .int, .default_text = "4", .form = .{ .option = "-n --count N" }, .minimum = 1 },
        .{ .name = "once", .ty = .bool, .default_text = "false", .form = .{ .option = "-o --once" } },
    });
    try std.testing.expect((try aliased.argumentError(arena, &.{ "-o", "-n2", "data" })) == .accepted);
    const below = try aliased.argumentError(arena, &.{ "--count", "0", "data" });
    try std.testing.expectEqualStrings("option --count expects value >= 1", below.rejected);
    const missing = try aliased.argumentError(arena, &.{"-n"});
    try std.testing.expectEqualStrings("missing value for -n at argv[0]", missing.rejected);
    const duration = try Contract.fromVerified(arena, "applet.xsh", null, false, &.{
        .{ .name = "delay", .ty = .duration, .default_text = "1s" },
        .{ .name = "path", .ty = .path, .default_text = "p\".\"" },
    });
    try std.testing.expect((try duration.argumentError(arena, &.{ "--delay", "2h", "--path", "folder" })) == .accepted);
    const fraction = try duration.argumentError(arena, &.{ "--delay", "1.5s" });
    try std.testing.expectEqualStrings("option --delay expects Duration at argv[1], got `1.5s`", fraction.rejected);
}

test "computed defaults remain absent and unsupported list contracts refuse" {
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const contract = try Contract.fromVerified(arena, "applet.xsh", null, false, &.{
        .{ .name = "count", .ty = .int, .default_text = "unavailable_default()" },
    });
    try std.testing.expectEqualStrings("", contract.params[0].default_text.?);
    try std.testing.expect((try contract.argumentError(arena, &.{})) == .accepted);
    try std.testing.expect((try contract.argumentError(arena, &.{ "--count", "2" })) == .accepted);
    try std.testing.expectError(error.UnsupportedContract, Contract.fromVerified(arena, "applet.xsh", null, false, &.{
        .{ .name = "files", .ty = .str, .default_text = null, .item = .str, .rest = true },
    }));
}

test "checked positional name and required option stay distinct" {
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const contract = try Contract.fromVerified(arena, "applet.xsh", null, false, &.{
        .{ .name = "path", .ty = .path, .default_text = null, .form = .{ .positional = "FILE" } },
        .{ .name = "count", .ty = .int, .default_text = null, .form = .{ .option = "--count N" } },
    });
    try std.testing.expect((try contract.argumentError(arena, &.{ "file", "--count", "2" })) == .accepted);
    const no_file = try contract.argumentError(arena, &.{ "--count", "2" });
    try std.testing.expectEqualStrings("missing required argument FILE", no_file.rejected);
    const no_option = try contract.argumentError(arena, &.{"file"});
    try std.testing.expectEqualStrings("missing required argument --count", no_option.rejected);
    const bad_option = try contract.argumentError(arena, &.{ "file", "--count", "bad" });
    try std.testing.expectEqualStrings("option --count expects Int at argv[2], got `bad`", bad_option.rejected);
}
