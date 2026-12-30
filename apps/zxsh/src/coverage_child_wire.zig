//! Bounded child source-coverage JSONL events matching the pinned Rust
//! trace contract. This is a wire codec, not a child coverage collector.
//! Unmeasured branch/API events are refused, not discarded.
const std = @import("std");

pub const env_name = "XSH_COVERAGE_TRACE_DIR";
pub const counted_env_name = "XSH_COVERAGE_COUNTED_V1_DIR";
pub const max_trace_bytes = 16 * 1024 * 1024;
pub const max_row_bytes = 64 * 1024;
pub const max_rows = 256 * 1024;

pub const Kind = enum(u8) {
    @"script.enter" = 0,
    @"script.exit" = 1,
    @"proc.enter" = 2,
    @"proc.exit" = 3,
    @"pure.enter" = 4,
    @"pure.exit" = 5,
    @"core.call" = 6,
    @"core.result" = 7,
    @"module.call" = 8,
    @"module.result" = 9,
    @"method.call" = 10,
    @"method.result" = 11,
    @"run.start" = 12,
    @"run.end" = 13,
    @"spawn.start" = 14,
    @"spawn.ready" = 15,
    @"wait.start" = 16,
    @"wait.end" = 17,
    @"spawn.cancel" = 18,
    @"net.job.accepted" = 19,
    @"net.job.scheduled" = 20,
    @"net.transport.started" = 21,
    @"net.transport.completed" = 22,
    @"net.job.wait" = 23,
    @"net.job.cancel" = 24,
    @"net.job.cleanup" = 25,
    @"net.job.shutdown_cancel" = 26,
    @"net.runtime.failure" = 27,
    @"pipeline.enter" = 28,
    @"pipeline.exit" = 29,
    @"pipeline.segment.start" = 30,
    @"pipeline.segment.end" = 31,
    @"redirection.setup" = 32,
    @"stream.enter" = 33,
    @"stream.exit" = 34,
    @"stream.stage.enter" = 35,
    @"stream.stage.exit" = 36,
    @"stream.item.error" = 37,
    @"parallel.job.start" = 38,
    @"parallel.job.end" = 39,
    @"parallel.cancel" = 40,
    @"retry.attempt" = 41,
    @"cwd.enter" = 42,
    @"cwd.exit" = 43,
    @"signal.received" = 44,
    @"signal.hook.enter" = 45,
    @"signal.hook.exit" = 46,
    @"signal.forward" = 47,
    @"signal.escalate" = 48,
    @"result.propagate" = 49,
    @"runtime.error" = 50,
    @"coverage.statement" = 51,
    @"coverage.branch" = 52,
    @"source.file" = 255,
};

pub const Span = struct {
    end_line: u32,
    end_offset: u32,
    file: []const u8,
    start_line: u32,
    start_offset: u32,
};

/// Field order follows the lexical JSON map order of the Rust writer.
pub const Row = struct {
    api_id: ?[]const u8 = null,
    count: ?u64 = null,
    definition_span: ?Span = null,
    file: ?[]const u8 = null,
    kind: Kind,
    line_count: ?u32 = null,
    name: ?[]const u8 = null,
    outcome: ?[]const u8 = null,
    /// Native receipts bind hits to the loaded bytes. The pinned Rust wire
    /// lacks this optional extension; native parents must require it.
    source_digest: ?[]const u8 = null,
    source_span: ?Span = null,
};

// Keep the existing internal decoder's exact field and enum vocabulary.
// Parsing the broader output Row and inspecting values is insufficient:
// explicitly null unknown fields were rejected by the original decoder.
const V1Kind = enum {
    @"source.file",
    @"script.enter",
    @"script.exit",
    @"pure.enter",
    @"pure.exit",
    @"proc.enter",
    @"proc.exit",
    @"coverage.statement",
};

const V1Row = struct {
    count: ?u64 = null,
    definition_span: ?Span = null,
    file: ?[]const u8 = null,
    kind: V1Kind,
    line_count: ?u32 = null,
    name: ?[]const u8 = null,
    source_digest: ?[]const u8 = null,
    source_span: ?Span = null,

    fn toOutput(self: V1Row) Row {
        return .{
            .count = self.count,
            .definition_span = self.definition_span,
            .file = self.file,
            .kind = std.meta.stringToEnum(Kind, @tagName(self.kind)).?,
            .line_count = self.line_count,
            .name = self.name,
            .source_digest = self.source_digest,
            .source_span = self.source_span,
        };
    }
};

pub fn writeRow(out: *std.Io.Writer, row: Row) !void {
    try std.json.Stringify.value(row, .{ .emit_null_optional_fields = false }, out);
    try out.writeByte('\n');
}

fn validText(text: []const u8) bool {
    return text.len != 0 and std.unicode.utf8ValidateSlice(text) and std.mem.indexOfScalar(u8, text, 0) == null;
}

fn checkSpan(files: *const std.StringHashMapUnmanaged(u32), span: Span) !void {
    const lines = files.get(span.file) orelse return error.UnknownSource;
    if (span.start_line == 0 or span.end_line < span.start_line or span.end_line > lines or span.start_offset > span.end_offset)
        return error.InvalidSpan;
}

/// Decode a whole receipt before allowing any caller to consume it.
/// The caller still must establish source identity against the actual
/// invocation, verify completion, and enforce the aggregate per-test budget.
/// This leaf never opens a file or mutates a coverage report.
pub fn decode(arena: std.mem.Allocator, payload: []const u8) ![]const Row {
    if (payload.len == 0 or payload[payload.len - 1] != '\n') return error.TruncatedTrace;
    if (payload.len > max_trace_bytes) return error.TraceBudget;
    if (!std.unicode.utf8ValidateSlice(payload)) return error.InvalidTrace;
    var files: std.StringHashMapUnmanaged(u32) = .empty;
    var rows: std.ArrayList(Row) = .empty;
    var source_header = true;
    var lines = std.mem.splitScalar(u8, payload[0 .. payload.len - 1], '\n');
    while (lines.next()) |line| {
        if (rows.items.len == max_rows or line.len > max_row_bytes) return error.TraceBudget;
        if (line.len == 0) return error.InvalidTrace;
        const row = try std.json.parseFromSliceLeaky(V1Row, arena, line, .{ .allocate = .alloc_always });
        if (row.kind != .@"source.file" and row.source_digest != null) return error.InvalidTrace;
        switch (row.kind) {
            .@"source.file" => {
                if (!source_header or row.count != null or row.definition_span != null or row.name != null or row.source_span != null)
                    return error.InvalidTrace;
                const file = row.file orelse return error.InvalidTrace;
                const line_count = row.line_count orelse return error.InvalidTrace;
                if (!validText(file) or line_count == 0) return error.InvalidTrace;
                if (row.source_digest) |digest| {
                    if (digest.len != 64) return error.InvalidTrace;
                    for (digest) |byte| if (std.mem.indexOfScalar(u8, "0123456789abcdef", byte) == null) return error.InvalidTrace;
                }
                if (files.contains(file)) return error.DuplicateSource;
                try files.put(arena, file, line_count);
            },
            .@"coverage.statement" => {
                source_header = false;
                if (row.file != null or row.line_count != null or row.definition_span != null or row.name != null)
                    return error.InvalidTrace;
                if ((row.count orelse return error.InvalidTrace) == 0) return error.InvalidTrace;
                try checkSpan(&files, row.source_span orelse return error.InvalidTrace);
            },
            .@"pure.enter", .@"proc.enter" => {
                source_header = false;
                if (row.file != null or row.line_count != null or row.count != null) return error.InvalidTrace;
                if (!validText(row.name orelse return error.InvalidTrace)) return error.InvalidTrace;
                // A call-site span is not a definition observation. Require
                // the actual definition location in this admitted subset.
                try checkSpan(&files, row.definition_span orelse return error.InvalidTrace);
                if (row.source_span) |span| try checkSpan(&files, span);
            },
            .@"script.enter", .@"script.exit", .@"pure.exit", .@"proc.exit" => {
                source_header = false;
                if (row.file != null or row.line_count != null or row.count != null or row.definition_span != null)
                    return error.InvalidTrace;
                if (!validText(row.name orelse return error.InvalidTrace)) return error.InvalidTrace;
                try checkSpan(&files, row.source_span orelse return error.InvalidTrace);
            },
        }
        try rows.append(arena, row.toOutput());
    }
    if (files.count() == 0) return error.InvalidTrace;
    return rows.items;
}

test "decode and reproduce the actual pinned Rust child wire bytes" {
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    const actual =
        "{\"file\":\"child.xsh\",\"kind\":\"source.file\",\"line_count\":3}\n" ++
        "{\"kind\":\"script.enter\",\"name\":\"script\",\"source_span\":{\"end_line\":1,\"end_offset\":33,\"file\":\"child.xsh\",\"start_line\":1,\"start_offset\":0}}\n" ++
        "{\"definition_span\":{\"end_line\":1,\"end_offset\":33,\"file\":\"child.xsh\",\"start_line\":1,\"start_offset\":0},\"kind\":\"pure.enter\",\"name\":\"add\",\"source_span\":{\"end_line\":2,\"end_offset\":47,\"file\":\"child.xsh\",\"start_line\":2,\"start_offset\":41}}\n" ++
        "{\"kind\":\"pure.exit\",\"name\":\"add\",\"source_span\":{\"end_line\":2,\"end_offset\":47,\"file\":\"child.xsh\",\"start_line\":2,\"start_offset\":41}}\n" ++
        "{\"kind\":\"script.exit\",\"name\":\"script\",\"source_span\":{\"end_line\":1,\"end_offset\":33,\"file\":\"child.xsh\",\"start_line\":1,\"start_offset\":0}}\n" ++
        "{\"count\":1,\"kind\":\"coverage.statement\",\"source_span\":{\"end_line\":1,\"end_offset\":31,\"file\":\"child.xsh\",\"start_line\":1,\"start_offset\":26}}\n" ++
        "{\"count\":1,\"kind\":\"coverage.statement\",\"source_span\":{\"end_line\":3,\"end_offset\":53,\"file\":\"child.xsh\",\"start_line\":2,\"start_offset\":34}}\n";
    const rows = try decode(state.allocator(), actual);
    try std.testing.expectEqual(@as(usize, 7), rows.len);
    try std.testing.expectEqual(Kind.@"pure.enter", rows[2].kind);
    try std.testing.expectEqual(@as(u32, 1), rows[2].definition_span.?.start_line);
    try std.testing.expectEqual(@as(u32, 2), rows[2].source_span.?.start_line);
    try std.testing.expectEqual(@as(u32, 3), rows[6].source_span.?.end_line);
    var rendered: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer rendered.deinit();
    for (rows) |row| try writeRow(&rendered.writer, row);
    try std.testing.expectEqualStrings(actual, rendered.written());
}

test "truncated, duplicate, unknown and out-of-range child rows refuse" {
    const source = "{\"file\":\"child.xsh\",\"kind\":\"source.file\",\"line_count\":3}\n";
    const invalid = [_][]const u8{
        source[0 .. source.len - 1],
        source ++ source,
        source ++ "{\"count\":1,\"kind\":\"coverage.branch\",\"source_span\":{}}\n",
        source ++ "{\"count\":1,\"kind\":\"coverage.statement\",\"source_span\":{\"end_line\":4,\"end_offset\":7,\"file\":\"child.xsh\",\"start_line\":1,\"start_offset\":0}}\n",
        source ++ "{\"count\":1,\"kind\":\"coverage.statement\",\"source_span\":{\"end_line\":1,\"end_offset\":7,\"file\":\"unknown.xsh\",\"start_line\":1,\"start_offset\":0}}\n",
        source ++ "\n",
    };
    for (invalid) |payload| {
        var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer state.deinit();
        if (decode(state.allocator(), payload)) |_| {
            return error.TestUnexpectedResult;
        } else |_| {}
    }
}

test "strict v1 rejects rich unknown fields even when null" {
    const header = "{\"file\":\"child.xsh\",\"kind\":\"source.file\",\"line_count\":3";
    const statement = "{\"kind\":\"coverage.statement\",\"count\":1,\"source_span\":{\"end_line\":1,\"end_offset\":1,\"file\":\"child.xsh\",\"start_line\":1,\"start_offset\":0}";
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    try std.testing.expectEqual(@as(usize, 2), (try decode(arena, header ++ ",\"source_digest\":null}\n" ++ statement ++ "}\n")).len);
    for ([_][]const u8{
        header ++ ",\"api_id\":null}\n",
        header ++ ",\"outcome\":null}\n",
        header ++ "}\n" ++ statement ++ ",\"api_id\":null}\n",
        header ++ "}\n" ++ statement ++ ",\"outcome\":null}\n",
        header ++ "}\n" ++ statement ++ ",\"api_id\":\"module.bytes.unpack_be\"}\n",
    }) |invalid| {
        try std.testing.expectError(error.UnknownField, decode(arena, invalid));
    }
}
