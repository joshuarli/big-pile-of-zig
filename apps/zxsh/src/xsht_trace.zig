const std = @import("std");
const source_mod = @import("source.zig");
const coverage_wire = @import("coverage_child_wire.zig");
const coverage_events = @import("coverage_child_events.zig");

pub const Format = enum { text, jsonl, flamegraph };

pub const Trace = struct {
    io: std.Io,
    cwd: []const u8,
    output: std.Io.Writer.Allocating,
    limit: usize,
    format: Format,
    raw: bool,
    mutex: std.Io.Mutex = .init,
    count: usize = 0,
    timed: usize = 0,
    script_us: ?i96 = null,
    script: Start = undefined,
    samples: std.ArrayList(Sample) = .empty,
    /// Optional only after a complete source/decision/lifecycle plan is
    /// admitted; the existing child coverage route has not installed it.
    coverage: ?*coverage_events.Events = null,

    pub const Error = std.Io.Writer.Error || std.mem.Allocator.Error;

    pub const Start = struct {
        id: usize,
        parent: ?usize = null,
        depth: usize,
        timestamp: std.Io.Timestamp,
        time_us: i96,
    };

    pub const Status = struct { code: ?u32, kind: []const u8, success: bool };
    pub const ErrorContext = struct { kind: []const u8, message: ?[]const u8, span: ?Location };
    pub const ErrorDetail = struct {
        contexts: []const ErrorContext,
        facets: []const []const u8,
        family: []const u8,
        kind: []const u8,
        message: []const u8,
        span: ?Location,
        status: ?Status,
        variant: []const u8,
    };
    pub const ErrorChain = struct {
        causes: []const ErrorDetail,
        causes_truncated: bool,
        detail: ErrorDetail,
        kind: []const u8,
        message: []const u8,
    };
    pub const Environment = struct { name: []const u8, value: []const u8 };
    pub const Failure = struct { kind: []const u8, message: []const u8 };
    pub const Payload = union(enum) {
        none,
        stage: struct { name: []const u8, count: ?usize, failure: ?Failure = null },
        item: struct { name: []const u8, index: usize, failure: ?Failure = null, job: bool = false },
        signal: struct {
            escalation_signal_name: ?[]const u8,
            escalation_signal_number: ?u8,
            forwarded: bool,
            hook_error: ?Failure = null,
            matching_hook: bool,
            phase: []const u8,
            pre_cancel_ms: u64,
            signal_name: []const u8,
            signal_number: u8,
            type: []const u8 = "signal",
        },
        core: []const []const u8,
        run_start: struct { target: []const u8, args: []const []const u8, cwd: []const u8, env: []const Environment },
        run_end: struct { pid: ?i32 = null, status: ?Status = null, failure: ?Failure = null },
        pipeline_segment: struct { index: usize, pid: ?i32, status: Status, failure: ?Failure = null },
        pipeline_end: struct { status: ?Status, failure: ?Failure },
        redirection_failure: Failure,
        cwd: struct { previous: []const u8, current: []const u8 },
        runtime_error: Failure,
        result_propagate: struct { kind: []const u8, chain: ?ErrorChain },
        retry_attempt: struct { attempt: u64, max_attempts: u64, next_delay_ms: ?u64, @"error": ?ErrorDetail, selected: ?bool, stop_reason: ?[]const u8 },
    };

    const Location = struct {
        end_column: u32,
        end_line: u32,
        end_offset: u32,
        file: []const u8,
        start_column: u32,
        start_line: u32,
        start_offset: u32,

        pub fn writeLocation(at: Location, out: *std.Io.Writer) std.Io.Writer.Error!void {
            try out.print("{s}:{d}:{d}-{d}:{d}", .{ at.file, at.start_line, at.start_column, at.end_line, at.end_column });
        }
    };
    const Sample = struct {
        id: usize,
        parent: ?usize,
        self_us: i96,
        recursive: bool = false,
        name: []const u8,
        kind: []const u8,
        us: i96,
        location: Location,

        fn function(self: Sample) bool {
            return std.mem.eql(u8, self.kind, "proc") or std.mem.eql(u8, self.kind, "pure");
        }
    };

    pub fn location(self: *Trace, source: source_mod.Source, span: source_mod.Span) std.mem.Allocator.Error!Location {
        const file = source.fileAt(span.start);
        const from = source.position(span.start);
        const to: source_mod.Position = if (span.end == file.end and file.end > file.start and source.text[file.end - 1] == '\n')
            .{ .line = source.position(file.end - 1).line + 1, .column = 1 }
        else
            source.position(span.end);
        const allocator = self.output.allocator;
        const path = if (std.fs.path.isAbsolute(file.path))
            try allocator.dupe(u8, file.path)
        else
            try std.fs.path.resolveAlloc(allocator, &.{ self.cwd, file.path });
        return .{
            .end_column = to.column,
            .end_line = to.line,
            .end_offset = span.end - file.start,
            .file = path,
            .start_column = from.column,
            .start_line = from.line,
            .start_offset = span.start - file.start,
        };
    }

    fn captureCoverage(self: *Trace, kind: []const u8, name: ?[]const u8, api: ?[]const u8, source: source_mod.Source, span: source_mod.Span, definition: ?source_mod.Span) void {
        const recorder = self.coverage orelse return;
        const event_kind = std.meta.stringToEnum(coverage_wire.Kind, kind) orelse {
            recorder.incomplete = true;
            return;
        };
        recorder.runtime(event_kind, name, api, source, span, definition);
    }

    /// Only actual verified dispatch/decision sites may supply these
    /// observations. Share the same lock and source as runtime events.
    pub fn rejectCoverage(self: *Trace) void {
        const recorder = self.coverage orelse return;
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        recorder.incomplete = true;
    }

    pub fn coverageObservation(self: *Trace, kind: coverage_wire.Kind, source: source_mod.Source, span: source_mod.Span, outcome: ?[]const u8, count: u64) void {
        const recorder = self.coverage orelse return;
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        recorder.coverage(kind, source, span, outcome, count);
    }

    /// Replay only jobs actually claimed by a joined worker, retaining both
    /// timestamps and assigning event IDs in the owner's trace.
    pub fn workerJob(self: *Trace, source: source_mod.Source, span: source_mod.Span, parent: Start, index: usize, from: i96, to: i96) Error!void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        for ([_]i96{ from, to }, 0..) |time, i| {
            self.count += 1;
            if (self.coverage) |recorder| {
                // A joined job supplies authentic multiplicity, but a
                // retrospective replay is not live legacy event ordering.
                if (recorder.mode == .legacy) {
                    recorder.incomplete = true;
                } else {
                    self.captureCoverage(if (i == 0) "parallel.job.start" else "parallel.job.end", "par-map", null, source, span, null);
                }
            }
            if (self.count > self.limit or !self.raw or self.format == .flamegraph) continue;
            const start: Start = .{ .id = self.count, .depth = parent.depth + 1, .timestamp = .now(self.io, .awake), .time_us = time };
            try self.event(if (i == 0) "parallel.job.start" else "parallel.job.end", "par-map", null, try self.location(source, span), parent.id, start.depth, start, null, .{ .item = .{ .name = "par-map", .index = index, .job = true } });
        }
    }

    pub fn begin(self: *Trace, kind: []const u8, name: ?[]const u8, api: ?[]const u8, source: source_mod.Source, span: source_mod.Span, parent: ?usize, payload: Payload) Error!Start {
        return self.beginAt(kind, name, api, source, span, null, parent, @intFromBool(parent != null), payload);
    }

    pub fn child(self: *Trace, kind: []const u8, name: ?[]const u8, api: ?[]const u8, source: source_mod.Source, span: source_mod.Span, parent: Start, payload: Payload) Error!Start {
        return self.beginAt(kind, name, api, source, span, null, parent.id, parent.depth + 1, payload);
    }

    /// A function-entry location is distinct from its actual call site.
    /// A caller must obtain the definition from the verified prepared plan.
    pub fn childWithDefinition(self: *Trace, kind: []const u8, name: []const u8, source: source_mod.Source, span: source_mod.Span, definition: source_mod.Span, parent: Start) Error!Start {
        return self.beginAt(kind, name, null, source, span, definition, parent.id, parent.depth + 1, .none);
    }

    fn beginAt(self: *Trace, kind: []const u8, name: ?[]const u8, api: ?[]const u8, source: source_mod.Source, span: source_mod.Span, definition: ?source_mod.Span, parent: ?usize, depth: usize, payload: Payload) Error!Start {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        const start: Start = .{
            .id = self.count + 1,
            .parent = parent,
            .depth = depth,
            .timestamp = .now(self.io, .awake),
            .time_us = @divTrunc(std.Io.Timestamp.now(self.io, .real).nanoseconds, std.time.ns_per_us),
        };
        self.count += 1;
        self.captureCoverage(kind, name, api, source, span, definition);
        if (self.count <= self.limit and self.raw and self.format != .flamegraph) {
            try self.event(kind, name, api, try self.location(source, span), parent, depth, start, null, payload);
        }
        return start;
    }

    pub fn finish(self: *Trace, kind: []const u8, name: ?[]const u8, api: ?[]const u8, source: source_mod.Source, span: source_mod.Span, start: Start, payload: Payload, command: ?[]const u8) Error!void {
        const now: std.Io.Timestamp = .now(self.io, .awake);
        const duration = @divTrunc(now.nanoseconds - start.timestamp.nanoseconds, std.time.ns_per_us);
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        self.count += 1;
        self.captureCoverage(kind, name, api, source, span, null);
        if (self.count > self.limit) return;
        self.timed += 1;
        const at = try self.location(source, span);
        const script = start.depth == 0;
        if (script) self.script_us = duration;
        if (command) |target| {
            try self.samples.append(self.output.allocator, .{
                .id = start.id,
                .parent = start.parent,
                .self_us = duration,
                .name = try self.output.allocator.dupe(u8, target),
                .kind = kind[0 .. std.mem.indexOfScalar(u8, kind, '.') orelse kind.len],
                .us = duration,
                .location = at,
            });
        }
        if (self.raw and self.format != .flamegraph) {
            try self.event(kind, name, api, at, start.id, start.depth, start, duration, payload);
        }
    }

    fn event(self: *Trace, kind: []const u8, name: ?[]const u8, api: ?[]const u8, at: Location, parent: ?usize, depth: usize, start: Start, duration: ?i96, payload: Payload) Error!void {
        const out = &self.output.writer;
        if (self.format == .jsonl) {
            var json: std.json.Stringify = .{ .writer = out };
            try json.beginObject();
            try json.objectField("api_id");
            try json.write(api);
            try json.objectField("definition_span");
            try json.write(null);
            try json.objectField("depth");
            try json.write(depth);
            try json.objectField("duration_us");
            try json.write(duration);
            try json.objectField("event_id");
            try json.write(self.count);
            try json.objectField("kind");
            try json.write(kind);
            try json.objectField("name");
            try json.write(name);
            try json.objectField("parent_event_id");
            try json.write(parent);
            try json.objectField("payload");
            try self.jsonPayload(&json, payload);
            try json.objectField("source_span");
            try json.write(at);
            try json.objectField("start_time_us");
            try json.write(start.time_us);
            try json.endObject();
        } else {
            try out.print("id={d} parent=", .{self.count});
            if (parent) |id| try out.print("{d}", .{id}) else try out.writeByte('-');
            try out.print(" depth={d} kind={s}", .{ depth, kind });
            if (name) |text| {
                try out.writeAll(" name=");
                try std.json.Stringify.value(text, .{}, out);
            }
            if (api) |text| {
                try out.writeAll(" api_id=");
                try std.json.Stringify.value(text, .{}, out);
            }
            try out.print(" span={f} start_us={d}", .{ std.fmt.alt(at, .writeLocation), start.time_us });
            if (duration) |us| try out.print(" duration_us={d}", .{us});
            try textPayload(out, payload);
        }
        try out.writeByte('\n');
    }

    fn jsonPayload(self: *Trace, json: *std.json.Stringify, payload: Payload) Error!void {
        if (payload == .signal) return json.write(payload.signal);
        try json.beginObject();
        switch (payload) {
            .signal => unreachable,
            .none => try json.objectField("type"),
            .stage => |stage| {
                try json.objectField("error");
                try json.write(stage.failure);
                try json.objectField("item_count");
                try json.write(stage.count);
                try json.objectField("stage");
                try json.write(stage.name);
                try json.objectField("type");
            },
            .item => |item| {
                try json.objectField("error");
                try json.write(item.failure);
                try json.objectField("item_index");
                try json.write(item.index);
                try json.objectField("stage");
                try json.write(item.name);
                try json.objectField("type");
            },
            .core => |args| {
                try json.objectField("argv");
                try self.jsonArgs(json, args);
                try json.objectField("type");
            },
            .run_start => |run| {
                try json.objectField("argv");
                try self.jsonArgs(json, run.args);
                try json.objectField("cwd");
                try self.jsonBytes(json, run.cwd);
                try json.objectField("env");
                try json.beginArray();
                for (run.env) |entry| {
                    try json.beginObject();
                    try json.objectField("name");
                    try self.jsonBytes(json, entry.name);
                    try json.objectField("value");
                    try self.jsonBytes(json, entry.value);
                    try json.endObject();
                }
                try json.endArray();
                try json.objectField("target");
                try self.jsonBytes(json, run.target);
                try json.objectField("type");
            },
            .runtime_error => |failure| {
                try json.objectField("error");
                try json.write(failure);
                try json.objectField("type");
            },
            .cwd => |paths| {
                try json.objectField("current");
                try self.jsonBytes(json, paths.current);
                try json.objectField("previous");
                try self.jsonBytes(json, paths.previous);
                try json.objectField("type");
            },
            .redirection_failure => |failure| {
                try json.objectField("error");
                try json.write(failure);
                try json.objectField("fd");
                try json.write(null);
                try json.objectField("op");
                try json.write("failure");
                try json.objectField("target");
                try json.write(null);
                try json.objectField("type");
            },
            inline .run_end, .pipeline_segment, .pipeline_end => |run, tag| {
                try json.objectField("error");
                try json.write(run.failure);
                if (tag == .pipeline_segment) {
                    try json.objectField("index");
                    try json.write(run.index);
                }
                if (tag != .pipeline_end) {
                    try json.objectField("pid");
                    try json.write(run.pid);
                }
                try json.objectField("status");
                try json.write(run.status);
                try json.objectField("type");
            },
            .result_propagate => |result| {
                if (result.chain) |chain| {
                    try json.objectField("error");
                    try json.write(chain);
                }
                try json.objectField("error_kind");
                try json.write(result.kind);
                try json.objectField("type");
            },
            .retry_attempt => |attempt| {
                try json.objectField("attempt");
                try json.write(attempt.attempt);
                try json.objectField("error");
                if (attempt.@"error") |detail| try json.write(detail) else try json.write(null);
                try json.objectField("max_attempts");
                try json.write(attempt.max_attempts);
                try json.objectField("next_delay_ms");
                try json.write(attempt.next_delay_ms);
                try json.objectField("selected");
                try json.write(attempt.selected);
                try json.objectField("stop_reason");
                try json.write(attempt.stop_reason);
                try json.objectField("type");
            },
        }
        try json.write(switch (payload) {
            .signal => unreachable,
            .none => "none",
            .stage => "stream.stage",
            .item => |item| if (item.job) "parallel.job" else "stream.item",
            .core => "core",
            .run_start => "run.start",
            .run_end => "run.end",
            .pipeline_segment => "pipeline.segment.end",
            .pipeline_end => "pipeline.end",
            .redirection_failure => "redirection",
            .cwd => "cwd",
            .runtime_error => "runtime.error",
            .result_propagate => "result.propagate",
            .retry_attempt => "retry.attempt",
        });
        try json.endObject();
    }

    fn jsonArgs(self: *Trace, json: *std.json.Stringify, args: []const []const u8) Error!void {
        try json.beginArray();
        for (args) |arg| try self.jsonBytes(json, arg);
        try json.endArray();
    }

    fn jsonBytes(self: *Trace, json: *std.json.Stringify, value: []const u8) Error!void {
        const allocator = self.output.allocator;
        const display = if (std.unicode.utf8ValidateSlice(value)) value else try source_mod.lossyUtf8(allocator, value);
        const hex = try allocator.alloc(u8, value.len * 2);
        for (value, 0..) |byte, i| {
            const digits = "0123456789abcdef";
            hex[i * 2] = digits[byte >> 4];
            hex[i * 2 + 1] = digits[byte & 15];
        }
        try json.write(.{ .display = display, .hex = hex });
    }

    fn textPayload(out: *std.Io.Writer, payload: Payload) std.Io.Writer.Error!void {
        switch (payload) {
            .none => {},
            .stage => |stage| {
                try out.writeAll(" stage=");
                try textBytes(out, stage.name);
                if (stage.count) |count| try out.print(" item_count={d}", .{count});
                if (stage.failure) |failure| try textFailure(out, failure);
            },
            .item => |item| {
                try out.writeAll(" stage=");
                try textBytes(out, item.name);
                try out.print(" item_index={d}", .{item.index});
                if (item.failure) |failure| try textFailure(out, failure);
            },
            .signal => |signal| {
                try out.writeAll(" signal=");
                try textBytes(out, signal.signal_name);
                try out.print(" number={d} phase=", .{signal.signal_number});
                try textBytes(out, signal.phase);
                try out.print(" matching_hook={} forwarded={} pre_cancel_ms={d}", .{ signal.matching_hook, signal.forwarded, signal.pre_cancel_ms });
                if (signal.escalation_signal_name) |name| {
                    try out.writeAll(" escalation_signal=");
                    try textBytes(out, name);
                    try out.print(" escalation_number={d}", .{signal.escalation_signal_number.?});
                }
            },
            .result_propagate => |result| {
                try out.writeAll(" error_kind=");
                try std.json.Stringify.value(result.kind, .{}, out);
            },
            .retry_attempt => |attempt| {
                try out.print(" attempt={d} max_attempts={d}", .{ attempt.attempt, attempt.max_attempts });
                if (attempt.next_delay_ms) |ms| try out.print(" next_delay_ms={d}", .{ms});
                if (attempt.selected) |selected| try out.print(" selected={}", .{selected});
                if (attempt.stop_reason) |reason| try out.print(" stop_reason={s}", .{reason});
            },
            .core => |args| try textArgs(out, args),
            .run_start => |run| {
                try out.writeAll(" target=");
                try textBytes(out, run.target);
                try textArgs(out, run.args);
                try out.writeAll(" cwd=");
                try textBytes(out, run.cwd);
                if (run.env.len != 0) {
                    try out.writeAll(" env={");
                    for (run.env, 0..) |entry, index| {
                        if (index != 0) try out.writeAll(", ");
                        try textBytes(out, entry.name);
                        try out.writeByte(':');
                        try textBytes(out, entry.value);
                    }
                    try out.writeByte('}');
                }
            },
            .runtime_error => |failure| try textFailure(out, failure),
            .cwd => |paths| {
                try out.writeAll(" previous=");
                try textBytes(out, paths.previous);
                try out.writeAll(" current=");
                try textBytes(out, paths.current);
            },
            .redirection_failure => |failure| {
                try out.writeAll(" op=b\"failure\"");
                try textFailure(out, failure);
            },
            inline .run_end, .pipeline_segment, .pipeline_end => |run, tag| {
                if (tag == .pipeline_segment) try out.print(" index={d}", .{run.index});
                if (tag != .pipeline_end) if (run.pid) |pid| try out.print(" pid={d}", .{pid});
                if (@as(?Status, run.status)) |status| {
                    try out.print(" status={{kind:{s} success:{} code:", .{ status.kind, status.success });
                    if (status.code) |code| try out.print("{d}", .{code}) else try out.writeAll("null");
                    try out.writeByte('}');
                }
                if (run.failure) |failure| try textFailure(out, failure);
            },
        }
    }

    fn textFailure(out: *std.Io.Writer, failure: Failure) std.Io.Writer.Error!void {
        try out.writeAll(" error={kind:");
        try textBytes(out, failure.kind);
        try out.writeAll(" message:");
        try textBytes(out, failure.message);
        try out.writeByte('}');
    }

    fn textArgs(out: *std.Io.Writer, args: []const []const u8) std.Io.Writer.Error!void {
        try out.writeAll(" argv=[");
        for (args, 0..) |arg, i| {
            if (i != 0) try out.writeAll(", ");
            try textBytes(out, arg);
        }
        try out.writeByte(']');
    }

    fn textBytes(out: *std.Io.Writer, value: []const u8) std.Io.Writer.Error!void {
        try out.writeAll("b\"");
        for (value) |byte| switch (byte) {
            '\\', '"' => try out.print("\\{c}", .{byte}),
            '\n' => try out.writeAll("\\n"),
            '\r' => try out.writeAll("\\r"),
            '\t' => try out.writeAll("\\t"),
            32...33, 35...91, 93...126 => try out.writeByte(byte),
            else => try out.print("\\x{x:0>2}", .{byte}),
        };
        try out.writeByte('"');
    }

    fn indexSamples(self: *Trace) std.mem.Allocator.Error!void {
        const samples = self.samples.items;
        var indices: std.AutoHashMapUnmanaged(usize, usize) = .empty;
        defer indices.deinit(self.output.allocator);
        for (samples, 0..) |sample, i| try indices.put(self.output.allocator, sample.id, i);
        for (samples) |*sample| sample.parent = if (sample.parent) |id| indices.get(id) else null;
        for (samples) |*sample| {
            if (sample.parent) |parent| {
                samples[parent].self_us = @max(0, samples[parent].self_us - sample.us);
                if (!sample.function()) continue;
                var ancestor = sample.parent;
                while (ancestor) |index| {
                    const frame = samples[index];
                    if (std.mem.eql(u8, frame.kind, sample.kind) and std.mem.eql(u8, frame.name, sample.name)) {
                        sample.recursive = true;
                        break;
                    }
                    ancestor = frame.parent;
                }
            }
        }
    }

    pub fn render(self: *Trace) Error![]const u8 {
        const kept = @min(self.limit, self.count);
        const out = &self.output.writer;
        if (!self.raw or self.format == .flamegraph) try self.indexSamples();
        if (self.format == .flamegraph) {
            var self_us = self.script_us orelse 0;
            var stack: std.ArrayList(usize) = .empty;
            defer stack.deinit(self.output.allocator);
            for (self.samples.items, 0..) |sample, i| {
                if (sample.parent == null) self_us -= sample.us;
                if (sample.self_us == 0) continue;
                var current: ?usize = i;
                while (current) |index| {
                    try stack.append(self.output.allocator, index);
                    current = self.samples.items[index].parent;
                }
                try out.writeAll("script");
                while (stack.pop()) |index| {
                    const frame = self.samples.items[index];
                    const separator: u8 = if (frame.function() or std.mem.eql(u8, frame.kind, "run")) ':' else '.';
                    try out.print(";{s}{c}{s}", .{ frame.kind, separator, frame.name });
                }
                try out.print(" {d}\n", .{sample.self_us});
            }
            if (self_us > 0) try out.print("script {d}\n", .{self_us});
            return self.output.written();
        }
        if (!self.raw) {
            const hot = try self.hotCommands(false);
            const functions = try self.hotCommands(true);
            switch (self.format) {
                .text => try self.textSummary(kept, functions, hot),
                .jsonl => {
                    try std.json.Stringify.value(.{
                        .event_count = kept,
                        .function_calls = functions,
                        .hot_commands = hot,
                        .script_duration_us = self.script_us,
                        .timed_event_count = self.timed,
                        .type = "trace.summary",
                    }, .{}, out);
                    try out.writeByte('\n');
                },
                .flamegraph => unreachable,
            }
        }
        if (self.count > kept) {
            if (self.format == .jsonl) {
                try out.print("{{\"type\":\"trace.incomplete\",\"limit\":{d},\"stored_event_count\":{d},\"dropped_event_count\":{d}}}\n", .{ self.limit, kept, self.count - kept });
            } else {
                try out.print("trace incomplete: kept the first {d} events and dropped {d}; raise --trace-limit\n", .{ kept, self.count - kept });
            }
        }
        return self.output.written();
    }

    const HotCommand = struct {
        avg_us: f64,
        count: usize,
        kind: []const u8,
        max_us: i96,
        name: []const u8,
        outer_total_us: ?i96 = null,
        p50_us: i96,
        p75_us: i96,
        p90_us: i96,
        p99_us: i96,
        self_us: ?i96 = null,
        slowest_span: Location,
        total_us: i96,

        fn lessThan(_: void, a: HotCommand, b: HotCommand) bool {
            if (a.self_us) |us| {
                if (us != b.self_us.?) return us > b.self_us.?;
                return std.mem.lessThan(u8, a.name, b.name);
            }
            if (a.total_us != b.total_us) return a.total_us > b.total_us;
            const kind_order = std.mem.order(u8, a.kind, b.kind);
            if (kind_order != .eq) return kind_order == .lt;
            return std.mem.lessThan(u8, a.name, b.name);
        }
    };

    fn hotCommands(self: *Trace, functions: bool) std.mem.Allocator.Error![]const HotCommand {
        const allocator = self.output.allocator;
        var groups: std.StringArrayHashMapUnmanaged(std.ArrayList(Sample)) = .empty;
        for (self.samples.items) |sample| {
            if (sample.function() != functions) continue;
            const key = try std.mem.concat(allocator, u8, &.{ sample.kind, ":", sample.name });
            const entry = try groups.getOrPut(allocator, key);
            if (!entry.found_existing) entry.value_ptr.* = .empty;
            try entry.value_ptr.append(allocator, sample);
        }
        const hot = try allocator.alloc(HotCommand, groups.count());
        for (groups.values(), hot) |*group, *command| {
            const order = struct {
                fn lessThan(_: void, a: Sample, b: Sample) bool {
                    return a.us < b.us;
                }
            }.lessThan;
            std.mem.sort(Sample, group.items, {}, order);
            const last = group.items[group.items.len - 1];
            var total: i96 = 0;
            var outer: i96 = 0;
            var exclusive: i96 = 0;
            for (group.items) |sample| {
                total += sample.us;
                exclusive += sample.self_us;
                if (!sample.recursive) outer += sample.us;
            }
            command.* = .{
                .outer_total_us = if (functions) outer else null,
                .self_us = if (functions) exclusive else null,
                .avg_us = @as(f64, @floatFromInt(total)) / @as(f64, @floatFromInt(group.items.len)),
                .count = group.items.len,
                .kind = last.kind,
                .max_us = last.us,
                .name = last.name,
                .p50_us = quantile(group.items, 50),
                .p75_us = quantile(group.items, 75),
                .p90_us = quantile(group.items, 90),
                .p99_us = quantile(group.items, 99),
                .slowest_span = last.location,
                .total_us = total,
            };
        }
        std.mem.sort(HotCommand, hot, {}, HotCommand.lessThan);
        return if (functions) hot else hot[0..@min(10, hot.len)];
    }

    fn quantile(values: []const Sample, percent: usize) i96 {
        return values[(values.len * percent + 99) / 100 - 1].us;
    }

    fn textSummary(self: *Trace, kept: usize, functions: []const HotCommand, hot: []const HotCommand) Error!void {
        const out = &self.output.writer;
        const allocator = self.output.allocator;
        const event_count = try std.fmt.allocPrint(allocator, "{d}", .{kept});
        const timed_count = try std.fmt.allocPrint(allocator, "{d}", .{self.timed});
        const duration = if (self.script_us) |us| try std.fmt.allocPrint(allocator, "{d} µs", .{us}) else "-";
        try out.writeAll("trace summary\n");
        try table(2, out, &.{ .{ "metric", "value" }, .{ "events", event_count }, .{ "timed events", timed_count }, .{ "script duration", duration } }, .{ 15, 7 }, .{ false, true });
        try out.writeAll("\nfunction calls (duration µs)\n");
        try self.summaryRows(true, functions);
        try out.writeAll("\nhot commands (top 10 by total µs)\n");
        try self.summaryRows(false, hot);
    }

    fn summaryRows(self: *Trace, comptime functions: bool, hot: []const HotCommand) Error!void {
        const out = &self.output.writer;
        const allocator = self.output.allocator;
        if (hot.len == 0) {
            try table(1, out, &.{ .{"status"}, .{"none"} }, .{6}, .{false});
            return;
        }
        const n = if (functions) 13 else 11;
        const rows = try allocator.alloc([n][]const u8, hot.len + 1);
        rows[0] = [_][]const u8{ "kind", "name", "calls", "total" } ++ (if (functions) [_][]const u8{ "self", "outer" } else [_][]const u8{}) ++ [_][]const u8{ "p50", "p75", "p90", "p99", "slowest span", "max", "avg" };
        for (hot, rows[1..]) |command, *row| {
            row.* = [_][]const u8{
                command.kind,
                command.name,
                try std.fmt.allocPrint(allocator, "{d}", .{command.count}),
                try std.fmt.allocPrint(allocator, "{d}", .{command.total_us}),
            } ++ (if (functions) [_][]const u8{
                try std.fmt.allocPrint(allocator, "{d}", .{command.self_us.?}),
                try std.fmt.allocPrint(allocator, "{d}", .{command.outer_total_us.?}),
            } else [_][]const u8{}) ++ [_][]const u8{
                try std.fmt.allocPrint(allocator, "{d}", .{command.p50_us}),
                try std.fmt.allocPrint(allocator, "{d}", .{command.p75_us}),
                try std.fmt.allocPrint(allocator, "{d}", .{command.p90_us}),
                try std.fmt.allocPrint(allocator, "{d}", .{command.p99_us}),
                try std.fmt.allocPrint(allocator, "{f}", .{std.fmt.alt(command.slowest_span, .writeLocation)}),
                try std.fmt.allocPrint(allocator, "{d}", .{command.max_us}),
                try std.fmt.allocPrint(allocator, "{d:.2}", .{command.avg_us}),
            };
        }
        if (functions) {
            try table(13, out, rows, .{ 4, 4, 5, 5, 4, 5, 3, 3, 3, 3, 12, 3, 3 }, .{ false, false, true, true, true, true, true, true, true, true, false, true, true });
        } else {
            try table(11, out, rows, .{ 4, 8, 5, 5, 3, 3, 3, 3, 12, 3, 3 }, .{ false, false, true, true, true, true, true, true, false, true, true });
        }
    }

    fn table(comptime n: usize, out: *std.Io.Writer, rows: []const [n][]const u8, minimum: [n]usize, right: [n]bool) std.Io.Writer.Error!void {
        var widths = minimum;
        for (rows) |row| {
            for (row, &widths) |cell, *width| width.* = @max(width.*, @min(columns(cell), 38));
        }
        try border(n, out, widths, "┌", "┬", "┐");
        for (rows, 0..) |row, index| {
            if (index != 0) try border(n, out, widths, "├", "┼", "┤");
            var remaining = row;
            while (true) {
                try out.writeAll("│");
                var more = false;
                for (&remaining, widths, right) |*text, width, align_right| {
                    const end = columnOffset(text.*, width);
                    const part = text.*[0..end];
                    text.* = text.*[end..];
                    more = more or text.*.len != 0;
                    try out.writeByte(' ');
                    if (align_right) try out.splatByteAll(' ', width - columns(part));
                    try out.writeAll(part);
                    if (!align_right) try out.splatByteAll(' ', width - columns(part));
                    try out.writeAll(" │");
                }
                try out.writeByte('\n');
                if (!more) break;
            }
        }
        try border(n, out, widths, "└", "┴", "┘");
    }

    fn columns(text: []const u8) usize {
        var count: usize = 0;
        for (text) |byte| count += @intFromBool(byte & 0xc0 != 0x80);
        return count;
    }

    fn columnOffset(text: []const u8, limit: usize) usize {
        var count: usize = 0;
        for (text, 0..) |byte, index| {
            if (byte & 0xc0 == 0x80) continue;
            if (count == limit) return index;
            count += 1;
        }
        return text.len;
    }

    fn border(comptime n: usize, out: *std.Io.Writer, widths: [n]usize, left: []const u8, middle: []const u8, right: []const u8) std.Io.Writer.Error!void {
        try out.writeAll(left);
        for (widths, 0..) |width, i| {
            if (i > 0) try out.writeAll(middle);
            for (0..width + 2) |_| try out.writeAll("─");
        }
        try out.writeAll(right);
        try out.writeByte('\n');
    }
};

test "actual trace event hooks carry original source spans and definition identity" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    const source = try source_mod.Source.init(arena, "child.xsh", "proc main() {}\n");
    const def: source_mod.Span = .{ .start = 0, .end = 14 };
    const call_site: source_mod.Span = .{ .start = 0, .end = 0 };
    var recorder = try coverage_events.Events.init(arena, source, .counted_v1);
    var trace: Trace = .{
        .io = std.testing.io,
        .cwd = "/coverage-not-the-source-id",
        .output = .init(arena),
        .limit = 0,
        .format = .jsonl,
        .raw = false,
        .coverage = &recorder,
    };
    trace.script = try trace.begin("script.enter", "script", null, source, def, null, .none);
    const call = try trace.childWithDefinition("proc.enter", "main", source, call_site, def, trace.script);
    for (0..4) |_| {
        const operation = try trace.child("module.call", "bytes.unpack_be", "module.bytes.unpack_be", source, def, call, .none);
        try trace.finish("module.result", "bytes.unpack_be", "module.bytes.unpack_be", source, def, operation, .none, null);
    }
    try trace.workerJob(source, def, call, 0, 1, 2);
    trace.coverageObservation(.@"coverage.branch", source, def, "try:exit", 0);
    try trace.finish("proc.exit", "main", null, source, call_site, call, .none, null);
    try trace.finish("script.exit", "script", null, source, def, trace.script, .none, null);

    const rendered = try recorder.render(true);
    try std.testing.expect(std.mem.indexOf(u8, rendered, "coverage-not-the-source-id") == null);
    var rows = std.mem.splitScalar(u8, rendered[0 .. rendered.len - 1], '\n');
    var calls: usize = 0;
    var proc_entries: usize = 0;
    var jobs: usize = 0;
    while (rows.next()) |line| {
        const event = try std.json.parseFromSliceLeaky(coverage_wire.Row, arena, line, .{});
        switch (event.kind) {
            .@"module.call" => {
                try std.testing.expectEqual(@as(u64, 4), event.count.?);
                try std.testing.expectEqualStrings("module.bytes.unpack_be", event.api_id.?);
                try std.testing.expectEqualStrings("child.xsh", event.source_span.?.file);
                calls += 1;
            },
            .@"proc.enter" => {
                try std.testing.expectEqualStrings("main", event.name.?);
                try std.testing.expectEqual(@as(u32, 14), event.definition_span.?.end_offset);
                try std.testing.expectEqual(@as(u32, 0), event.source_span.?.end_offset);
                proc_entries += 1;
            },
            .@"parallel.job.start", .@"parallel.job.end" => jobs += 1,
            else => {},
        }
    }
    try std.testing.expectEqual(@as(usize, 1), calls);
    try std.testing.expectEqual(@as(usize, 1), proc_entries);
    try std.testing.expectEqual(@as(usize, 2), jobs);
    recorder = try coverage_events.Events.init(arena, source, .legacy);
    try trace.workerJob(source, def, call, 1, 1, 2);
    try std.testing.expectError(error.IncompleteCoverage, recorder.render(true));
}
