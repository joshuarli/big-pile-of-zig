//! Terminal source coverage for the measured AST basis. Match XSH's
//! `dev/tooling/coverage_report.xsh` native policy without inferring hits.
const std = @import("std");

pub const Counts = struct {
    executable_lines: usize = 0,
    covered_lines: usize = 0,
    total_procs: usize = 0,
    covered_procs: usize = 0,

    fn add(self: *Counts, other: Counts) void {
        self.executable_lines += other.executable_lines;
        self.covered_lines += other.covered_lines;
        self.total_procs += other.total_procs;
        self.covered_procs += other.covered_procs;
    }
};

pub const Row = struct {
    /// Valid UTF-8, relative to the discovered project root.
    file: []const u8,
    counts: Counts,
    observed: bool,

    fn rank(self: Row) u128 {
        return @as(u128, self.counts.covered_lines) * 10000 / self.counts.executable_lines;
    }

    fn before(self: Row, other: Row) bool {
        const a = self.rank();
        const b = other.rank();
        if (a != b) return a < b;
        if (self.counts.executable_lines != other.counts.executable_lines)
            return self.counts.executable_lines > other.counts.executable_lines;
        return std.mem.lessThan(u8, self.file, other.file);
    }
};

pub const Report = struct {
    totals: Counts = .{},
    files: usize = 0,
    observed: usize = 0,
    ranked: [20]Row = undefined,
    ranked_len: usize = 0,

    pub fn add(self: *Report, row: Row) void {
        self.totals.add(row.counts);
        self.files += 1;
        self.observed += @intFromBool(row.observed);
        if (row.counts.executable_lines == 0) return;

        var at: usize = 0;
        while (at < self.ranked_len and !row.before(self.ranked[at])) : (at += 1) {}
        if (at == self.ranked.len) return;
        if (self.ranked_len < self.ranked.len) self.ranked_len += 1;
        var destination = self.ranked_len - 1;
        while (destination > at) : (destination -= 1) self.ranked[destination] = self.ranked[destination - 1];
        self.ranked[at] = row;
    }

    /// Only AST denominators are currently admitted. The caller must reject a
    /// failed collection instead of rendering it as a complete snapshot.
    pub fn write(self: *const Report, out: *std.Io.Writer, complete: usize, missing: usize) std.Io.Writer.Error!void {
        try out.print(
            "coverage report\ncoverage traces complete: {d}\ncoverage traces incomplete: 0\n" ++
                "coverage traces missing: {d}\nSource coverage\nscope: {d} source files ({d} observed)\n",
            .{ complete, missing, self.files, self.observed },
        );
        try writeTotals(out, " (ast)", self.totals);
        try writeTotals(out, " (lines)", .{});
        try writeTotals(out, "", self.totals);
        try out.writeAll("\nleast covered source files\n");
        if (self.ranked_len == 0) try out.writeAll("  none\n");
        for (self.ranked[0..self.ranked_len]) |row| {
            try out.writeAll("  ");
            try writeLabel(out, row.file);
            try out.writeAll(" lines ");
            try writePercent(out, row.counts.covered_lines, row.counts.executable_lines);
            try out.writeAll(" procs ");
            try writePercent(out, row.counts.covered_procs, row.counts.total_procs);
            try out.writeByte('\n');
        }
        try out.writeAll("\nunavailable source files\n  none\n");
    }
};

fn percent(buffer: *[32]u8, covered: usize, total: usize) []const u8 {
    if (total == 0) return "n/a";
    const tenths = @as(u128, covered) * 1000 / total;
    return std.fmt.bufPrint(buffer, "{d}.{d}%", .{ tenths / 10, tenths % 10 }) catch unreachable;
}

fn writeTotals(out: *std.Io.Writer, basis: []const u8, counts: Counts) std.Io.Writer.Error!void {
    var lines: [32]u8 = undefined;
    var procs: [32]u8 = undefined;
    try out.print(
        "source lines{s}: {d}/{d} ({s})\nproc entries{s}: {d}/{d} ({s})\n",
        .{
            basis,                                                          counts.covered_lines,                                      counts.executable_lines,
            percent(&lines, counts.covered_lines, counts.executable_lines), basis,                                                     counts.covered_procs,
            counts.total_procs,                                             percent(&procs, counts.covered_procs, counts.total_procs),
        },
    );
}

fn writePercent(out: *std.Io.Writer, covered: usize, total: usize) std.Io.Writer.Error!void {
    var buffer: [32]u8 = undefined;
    const value = percent(&buffer, covered, total);
    try out.splatByteAll(' ', 6 -| value.len);
    try out.writeAll(value);
}

fn writeLabel(out: *std.Io.Writer, file: []const u8) std.Io.Writer.Error!void {
    const count = std.unicode.utf8CountCodepoints(file) catch unreachable;
    if (count <= 32) {
        try out.writeAll(file);
        try out.splatByteAll(' ', 32 - count);
    } else {
        var cursor: std.unicode.Utf8Iterator = .{ .bytes = file, .i = 0 };
        for (0..15) |_| _ = cursor.nextCodepointSlice();
        try out.writeAll(file[0..cursor.i]);
        try out.writeAll("...");
        for (15..count - 16) |_| _ = cursor.nextCodepointSlice();
        try out.writeAll(file[cursor.i..]);
    }
}

test "source coverage text matches the pinned Rust policy" {
    var report: Report = .{};
    report.add(.{
        .file = "tests/covered.xsh",
        .counts = .{ .executable_lines = 3, .covered_lines = 1, .total_procs = 2, .covered_procs = 1 },
        .observed = true,
    });
    report.add(.{
        .file = "tests/中文中文中文中文中文中文中文中文中文中文𐍈-long-name-more.xsh",
        .counts = .{ .executable_lines = 3, .covered_lines = 1 },
        .observed = true,
    });
    report.add(.{
        .file = "tests/missed.xsh",
        .counts = .{ .executable_lines = 7, .total_procs = 2 },
        .observed = false,
    });
    report.add(.{ .file = "tests/empty.xsh", .counts = .{}, .observed = false });

    var buffer: [1024]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);
    try report.write(&out, 2, 1);
    // Actual XSH b2930301 dev/tooling/coverage_report.xsh render_native result.
    try std.testing.expectEqualStrings(
        \\coverage report
        \\coverage traces complete: 2
        \\coverage traces incomplete: 0
        \\coverage traces missing: 1
        \\Source coverage
        \\scope: 4 source files (2 observed)
        \\source lines (ast): 2/13 (15.3%)
        \\proc entries (ast): 1/4 (25.0%)
        \\source lines (lines): 0/0 (n/a)
        \\proc entries (lines): 0/0 (n/a)
        \\source lines: 2/13 (15.3%)
        \\proc entries: 1/4 (25.0%)
        \\
        \\least covered source files
        \\  tests/missed.xsh                 lines   0.0% procs   0.0%
        \\  tests/covered.xsh                lines  33.3% procs  50.0%
        \\  tests/中文中文中文中文中...ng-name-more.xsh lines  33.3% procs    n/a
        \\
        \\unavailable source files
        \\  none
        \\
    , out.buffered());
}

test "source coverage ranking retains only twenty rows and prefers larger ties" {
    const names = "zyxwvutsrqponmlkjihgfedcba";
    var report: Report = .{};
    for (0..names.len) |i| report.add(.{
        .file = names[i..][0..1],
        .counts = .{ .executable_lines = 1 },
        .observed = false,
    });
    try std.testing.expectEqual(@as(usize, 20), report.ranked_len);
    try std.testing.expectEqualStrings("a", report.ranked[0].file);
    try std.testing.expectEqualStrings("t", report.ranked[19].file);
    report.add(.{
        .file = "larger",
        .counts = .{ .executable_lines = 2 },
        .observed = false,
    });
    try std.testing.expectEqualStrings("larger", report.ranked[0].file);
    try std.testing.expectEqualStrings("s", report.ranked[19].file);
}
