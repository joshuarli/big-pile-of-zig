//! Native source coverage for files with a verified one-to-one mapping
//! between AST statements and interpreter checkpoints. Refuse other programs
//! before running, so missing instrumentation cannot appear as uncovered code.
const std = @import("std");
const zxsh = @import("zxsh.zig");
const Discovery = @import("xsht_discovery.zig").Discovery;
const test_select = @import("test_select.zig");
const coverage_report = @import("coverage_report.zig");
const Coverage = @This();
const Allocator = std.mem.Allocator;
const Id = []const u8;

pub const unsupported = "coverage requires source statements with unambiguous checkpoints and no unmeasured branches or modules";

arena: Allocator,
path: ?Id = null,
show_text: bool = false,
files: std.StringArrayHashMapUnmanaged(File) = .empty,
collection: std.json.ArrayHashMap(enum { missing, complete }) = .{},
remaining_bytes: usize = 16 * 1024 * 1024,
remaining_id_bytes: usize = 16 * 1024 * 1024,
remaining_hits: usize = 256 * 1024,
incomplete: bool = false,

const Procedure = struct {
    lines: []const u32,
    tail_expr: bool,
    span: [2]u32,
    hit: bool = false,
};

const Site = struct {
    pc: u32,
    target: union(enum) { entry: *Procedure, statement: u32 },
};

const File = struct {
    text: []const u8,
    procedures: std.StringHashMapUnmanaged(Procedure) = .empty,
    executable: std.AutoArrayHashMapUnmanaged(u32, void) = .empty,
    sites: std.ArrayList(Site) = .empty,
    lines: std.AutoArrayHashMapUnmanaged(u32, std.ArrayList(Id)) = .empty,
    bytes: usize = 0,

    fn counts(file: *const File) coverage_report.Counts {
        var result: coverage_report.Counts = .{
            .executable_lines = file.executable.count(),
            .total_procs = file.procedures.count(),
        };
        var procedures = file.procedures.valueIterator();
        while (procedures.next()) |proc| result.covered_procs += @intFromBool(proc.hit);
        for (file.lines.keys()) |line| result.covered_lines += @intFromBool(file.executable.contains(line));
        return result;
    }
};

fn relative(path: Id) Id {
    return if (std.mem.startsWith(u8, path, "./")) path[2..] else path;
}

fn simple(expr: *const zxsh.ast.Expr) bool {
    return simpleAt(expr, zxsh.parser.max_depth);
}

fn simpleAt(expr: *const zxsh.ast.Expr, remaining: usize) bool {
    if (remaining == 0) return false;
    const child_depth = remaining - 1;
    switch (expr.kind) {
        .name, .int, .uint, .float, .duration, .string, .boolean, .path, .bytes, .null, .variant => return true,
        .binary => |b| return !b.op.isLogical() and simpleAt(b.lhs, child_depth) and simpleAt(b.rhs, child_depth),
        .unary => |u| return simpleAt(u.operand, child_depth),
        inline .call, .method => |call| {
            if (expr.kind == .method and !simpleAt(expr.kind.method.receiver, child_depth)) return false;
            for (call.args) |arg| if (!simpleAt(arg, child_depth)) return false;
            for (call.named) |arg| if (!simpleAt(arg.value, child_depth)) return false;
            return true;
        },
        else => return false,
    }
}

fn register(arena: Allocator, path: Id, text: Id) !File {
    var file: File = .{ .text = text };
    const source = try zxsh.Source.init(arena, path, text);
    var diagnostics: zxsh.diag.List = .{ .arena = arena };
    const ast = try zxsh.parser.parseFile(arena, source, source.files[0], 0, &diagnostics);
    if (diagnostics.has()) return error.UnsupportedCoverage;
    for (ast.stmts) |decl| {
        if (decl.kind != .func) return error.UnsupportedCoverage;
        const func = decl.kind.func;
        if (func.signal != null or func.kind == .stream or func.cli) return error.UnsupportedCoverage;
        for (func.params) |param| if (param.default != null) return error.UnsupportedCoverage;
        const lines = try arena.alloc(u32, func.body.stmts.len);
        for (func.body.stmts, lines) |stmt, *line| {
            const supported = switch (stmt.kind) {
                .assert => |a| simple(a.cond) and (a.message == null or simple(a.message.?)),
                .let => |binding| simple(binding.value),
                .assign => |a| a.target == null and simple(a.value),
                .expr, .@"fail" => |value| simple(value),
                .@"return" => |value| value == null or simple(value.?),
                else => false,
            };
            line.* = source.position(stmt.span.start).line;
            if (!supported or source.position(stmt.span.end).line != line.*) return error.UnsupportedCoverage;
            try file.executable.put(arena, line.*, {});
            // XSH statement spans include a terminating newline. Assertions
            // instead contribute the condition and message expression spans.
            const rest = std.mem.trimStart(u8, text[stmt.span.end..], " \t\r");
            if (stmt.kind != .assert and rest.len != 0 and rest[0] == '\n')
                try file.executable.put(arena, line.* + 1, {});
        }
        if (file.procedures.contains(func.name)) return error.UnsupportedCoverage;
        try file.procedures.put(arena, func.name, .{
            .lines = lines,
            .tail_expr = lines.len == 1 and func.body.stmts[0].kind == .expr,
            .span = .{ source.position(decl.span.start).line, source.position(decl.span.end).line },
        });
    }
    return file;
}

pub fn discover(self: *Coverage, io: std.Io, err: *std.Io.Writer) !void {
    var discovery = try Discovery.init(self.arena, io, err);
    const paths = try discovery.scripts(&.{}, .scripts);
    var configs = discovery.configs.valueIterator();
    while (configs.next()) |doc| if (doc.*) |config| {
        if (config.section("coverage") != null) return error.UnsupportedCoverage;
    };
    var source_budget: usize = zxsh.max_source_bytes;
    for (paths) |path| {
        const text = std.Io.Dir.cwd().readFileAlloc(io, path, self.arena, .limited(source_budget)) catch |failure| switch (failure) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.UnsupportedCoverage,
        };
        if (!std.unicode.utf8ValidateSlice(text)) return error.UnsupportedCoverage;
        source_budget -= text.len;
        const key = relative(path);
        if (!std.unicode.utf8ValidateSlice(key)) return error.UnsupportedCoverage;
        try self.files.put(self.arena, key, try register(self.arena, key, text));
    }
}

pub fn bind(self: *Coverage, path: Id, source: zxsh.Source, program: zxsh.ir.Program, selected: anytype) !bool {
    const file = self.files.getPtr(relative(path)) orelse return false;
    if (file.bytes != 0 or source.files.len != 1 or !std.mem.eql(u8, file.text, source.text[0..source.files[0].end])) return false;
    file.bytes = zxsh.eval.TestCoverage.size(program.code);
    if (file.bytes > self.remaining_bytes / selected.len) return false;
    self.remaining_bytes -= file.bytes * selected.len;
    for (selected) |selection| try self.collection.map.put(self.arena, selection.id, .missing);
    for (program.functions) |function| {
        if (function.kind == .entry) continue;
        const proc = file.procedures.getPtr(function.name) orelse return false;
        try file.sites.append(self.arena, .{ .pc = function.code.start, .target = .{ .entry = proc } });
        var index: usize = 0;
        for (program.code[function.code.start..function.code.end()], function.code.start..) |inst, pc| {
            if (!inst.checkpoint) continue;
            if (index >= proc.lines.len) return false;
            try file.sites.append(self.arena, .{ .pc = @intCast(pc), .target = .{ .statement = proc.lines[index] } });
            index += 1;
        }
        // A single tail expression is lowered directly at procedure entry.
        if (index == 0 and proc.tail_expr) {
            try file.sites.append(self.arena, .{ .pc = function.code.start, .target = .{ .statement = proc.lines[0] } });
        } else if (index != proc.lines.len) return false;
    }
    return true;
}

/// The decimal digest lives in the supervisor arena. A worker checks it
/// before running any test against a separately loaded copy.
pub fn sourceHash(self: *Coverage, path: Id) !Id {
    const text = self.files.getPtr(relative(path)).?.text;
    return std.fmt.allocPrint(self.arena, "{d}", .{std.hash.Wyhash.hash(0, text)});
}

pub fn traceSize(self: *Coverage, path: Id) usize {
    return self.files.getPtr(relative(path)).?.bytes;
}

fn hit(self: *Coverage, file: *File, line: u32, id: Id) !void {
    if (self.incomplete) return;
    const entry = try file.lines.getOrPut(self.arena, line);
    if (!entry.found_existing) entry.value_ptr.* = .empty;
    const tests = entry.value_ptr;
    if (tests.getLastOrNull()) |last| if (std.mem.eql(u8, last, id)) return;
    if (self.remaining_hits == 0 or id.len > self.remaining_id_bytes) {
        self.incomplete = true;
        return;
    }
    self.remaining_hits -= 1;
    self.remaining_id_bytes -= id.len;
    try tests.append(self.arena, id);
}

pub fn observe(self: *Coverage, id: Id, bits: []const u8) !void {
    const file = self.files.getPtr(relative(test_select.split(id).?.file)).?;
    if (bits.len != file.bytes) {
        self.incomplete = true;
        return;
    }
    for (file.sites.items) |site| {
        if (bits[site.pc / 8] & (@as(u8, 1) << @as(u3, @truncate(site.pc))) == 0) continue;
        switch (site.target) {
            .statement => |line| try self.hit(file, line, id),
            .entry => |proc| {
                proc.hit = true;
                if (proc.lines.len == 0) {
                    for (proc.span[0]..proc.span[1] + 1) |line| try self.hit(file, @intCast(line), id);
                }
            },
        }
    }
    self.collection.map.getPtr(id).?.* = .complete;
}

const Totals = struct {
    covered_lines: usize = 0,
    covered_procs: usize = 0,
    executable_lines: usize = 0,
    fused_branch_points: usize = 0,
    total_procs: usize = 0,
};

const FileReport = struct {
    branches: [0]std.json.Value = .{},
    category: []const u8 = "root",
    covered_branch_arms: usize = 0,
    covered_lines: usize = 0,
    covered_procs: usize = 0,
    denominator_basis: []const u8 = "ast",
    executable_line_numbers: []const u32,
    executable_lines: usize,
    file: Id,
    fused_branch_points: usize = 0,
    line_tests: std.json.ArrayHashMap([]const Id) = .{},
    total_branch_arms: usize = 0,
    total_procs: usize,
};

const Order = struct {
    keys: []const Id,

    pub fn lessThan(order: Order, a: usize, b: usize) bool {
        return std.mem.lessThan(u8, order.keys[a], order.keys[b]);
    }
};

fn render(self: *Coverage) ![]const u8 {
    self.files.sort(Order{ .keys = self.files.keys() });
    self.collection.map.sort(Order{ .keys = self.collection.map.keys() });
    var observed: usize = 0;
    var totals: Totals = .{};
    const reports = try self.arena.alloc(FileReport, self.files.count());
    for (self.files.keys(), self.files.values(), reports) |path, *file, *report| {
        const counts = file.counts();
        report.* = .{
            .file = path,
            .executable_line_numbers = file.executable.keys(),
            .executable_lines = counts.executable_lines,
            .covered_lines = counts.covered_lines,
            .total_procs = counts.total_procs,
            .covered_procs = counts.covered_procs,
        };
        for (file.lines.keys(), file.lines.values()) |line, tests| {
            try report.line_tests.map.put(self.arena, try std.fmt.allocPrint(self.arena, "{d}", .{line}), tests.items);
        }
        report.line_tests.map.sort(Order{ .keys = report.line_tests.map.keys() });
        observed += @intFromBool(file.lines.count() != 0);
        totals.covered_lines += report.covered_lines;
        totals.covered_procs += report.covered_procs;
        totals.total_procs += report.total_procs;
        totals.executable_lines += report.executable_lines;
    }
    return std.json.Stringify.valueAlloc(self.arena, .{
        .source_coverage = reports,
        .source_scope = .{ .files = reports.len, .observed_files = observed },
        .source_totals_by_basis = .{ .ast = totals, .lines = Totals{} },
        .test_collection = self.collection,
        .unavailable_sources = [0]std.json.Value{},
        .unobserved_children_possible = true,
    }, .{ .whitespace = .indent_2 });
}

/// Text and JSON derive their totals from the same verified collection.
pub fn writeText(self: *Coverage, out: *std.Io.Writer) !?Id {
    if (self.incomplete) return "coverage trace missing or too large";
    var report: coverage_report.Report = .{};
    for (self.files.keys(), self.files.values()) |path, *file| report.add(.{
        .file = path,
        .counts = file.counts(),
        .observed = file.lines.count() != 0,
    });
    var complete: usize = 0;
    for (self.collection.map.values()) |status| complete += @intFromBool(status == .complete);
    try report.write(out, complete, self.collection.map.count() - complete);
    return null;
}

extern "c" fn strerror(c_int) [*:0]const u8;

fn writeFailure(self: Coverage, path: Id, code: std.posix.E) !?[]const u8 {
    const number = @intFromEnum(code);
    const message = try std.fmt.allocPrint(self.arena, "failed to write coverage JSON '{s}': {s} (os error {d})", .{ path, std.mem.span(strerror(@intCast(number))), number });
    return message;
}

/// A report failure belongs to the run. Its message lives in the supervisor
/// arena or static storage, with no change to the recorded case outcomes.
pub fn write(self: *Coverage, io: std.Io) !?[]const u8 {
    const path = self.path orelse return null;
    if (self.incomplete) return "coverage trace missing or too large";
    const report = try self.render();
    if (std.fs.path.dirname(path)) |parent| {
        std.Io.Dir.cwd().createDirPath(io, parent) catch |err| {
            const message = try std.fmt.allocPrint(self.arena, "failed to create coverage JSON directory '{s}': {s}", .{ parent, @errorName(err) });
            return message;
        };
    }
    const target = try self.arena.dupeSentinel(u8, path, 0);
    const fd = std.c.open(target, .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true, .CLOEXEC = true, .NONBLOCK = true }, @as(std.c.mode_t, 0o666));
    if (fd < 0) return self.writeFailure(path, std.posix.errno(fd));
    defer _ = std.c.close(fd);
    for ([_][]const u8{ report, "\n" }) |part| {
        var rest = part;
        while (rest.len != 0) {
            const n = std.c.write(fd, rest.ptr, rest.len);
            switch (std.posix.errno(n)) {
                .SUCCESS => if (n == 0) return self.writeFailure(path, .IO) else {
                    rest = rest[@intCast(n)..];
                },
                .INTR => continue,
                else => |code| return self.writeFailure(path, code),
            }
        }
    }
    return null;
}
