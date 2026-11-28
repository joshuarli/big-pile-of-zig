//! The script pipeline: load, parse, check, lower, verify, execute. Nothing
//! runs unless every earlier stage accepted the whole program.

const std = @import("std");
pub const ast = @import("ast.zig");
pub const check = @import("check.zig");
pub const diag = @import("diag.zig");
pub const eval = @import("eval.zig");
pub const ir = @import("ir.zig");
pub const lower = @import("lower.zig");
pub const parser = @import("parser.zig");
pub const verify = @import("verify.zig");
pub const Source = @import("source.zig").Source;

pub const max_source_bytes = 64 * 1024 * 1024;

pub const Options = struct {
    gpa: std.mem.Allocator,
    arena: std.mem.Allocator,
    io: std.Io,
    out: *std.Io.Writer,
    err: *std.Io.Writer,
    path: []const u8,
    args: []const []const u8,
    env: *const std.process.Environ.Map,
};

pub const Prepared = union(enum) {
    program: struct { source: Source, ir: ir.Program },
    rejected: struct { source: Source, diagnostics: []const diag.Diagnostic },
};

/// Parses, checks, lowers and verifies `text`. A verification failure is
/// an internal error: lowering produced a program the verifier refuses.
pub fn prepare(arena: std.mem.Allocator, path: []const u8, text: []const u8) error{ OutOfMemory, SourceTooLarge, VerificationFailed }!Prepared {
    const source = try Source.init(arena, path, text);
    var diags: diag.List = .{ .arena = arena };
    const program = try parser.parse(arena, source, &diags);
    if (diags.has()) return .{ .rejected = .{ .source = source, .diagnostics = diags.ordered() } };
    const facts = try check.check(arena, source, program, &diags);
    if (diags.has()) return .{ .rejected = .{ .source = source, .diagnostics = diags.ordered() } };
    const lowered = try lower.lower(arena, source, program, &facts);
    switch (try verify.verify(arena, lowered)) {
        .ok => {},
        .failed => |f| {
            std.log.err("indexed program failed verification: function {d}, instruction {d}: {s}", .{ f.function, f.inst, f.reason });
            return error.VerificationFailed;
        },
    }
    return .{ .program = .{ .source = source, .ir = lowered } };
}

pub fn runScript(options: Options) !u8 {
    const w = options.err;
    const text = std.Io.Dir.cwd().readFileAlloc(options.io, options.path, options.arena, .limited(max_source_bytes)) catch |err| {
        try w.print("err: cannot read script {s}: {s}\n", .{ options.path, @errorName(err) });
        try w.flush();
        return 2;
    };
    if (!std.unicode.utf8ValidateSlice(text)) {
        try w.print("err: script {s} is not valid UTF-8\n", .{options.path});
        try w.flush();
        return 2;
    }
    const prepared = prepare(options.arena, options.path, text) catch |err| switch (err) {
        error.VerificationFailed => {
            try w.writeAll("err: zxsh internal error: the indexed program failed verification\n");
            try w.flush();
            return 70;
        },
        else => |e| return e,
    };
    switch (prepared) {
        .rejected => |r| {
            try diag.renderAll(w, r.source, r.diagnostics);
            try w.flush();
            return 2;
        },
        .program => |p| {
            const executable = std.process.executablePathAlloc(options.io, options.arena) catch "zxsh";
            return eval.run(options.arena, .{
                .gpa = options.gpa,
                .io = options.io,
                .out = options.out,
                .err = options.err,
                .executable = executable,
                .args = options.args,
                .env = options.env,
                .source = p.source,
            }, p.ir);
        },
    }
}
