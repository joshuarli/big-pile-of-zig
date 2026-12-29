//! Bounded evaluator-owned checked facts for imported scalar-constant leaves.
//! No AST, arena, Type table index, initialized export or IR is retained.
//! W9CACHE rows cover only these actually published/reused records; other
//! modules still go through the complete checker and are outside this trace.

const std = @import("std");

pub const max_entries = 32;
pub const max_constants = 32;
const max_path = 4096;
const max_source = 64 * 1024;
pub const Error = error{ OutOfMemory, TraceFailed, InconsistentFact };

/// Cheap admission before inspecting any statements or hashing source.
pub fn admitsLengths(path: usize, source: usize, statements: usize) bool {
    return path != 0 and path <= max_path and source <= max_source and statements != 0 and statements <= max_constants;
}

pub const Scalar = union(enum) {
    int: i64,
    uint: u64,
    float_bits: u64,
    boolean: bool,
    duration: u64,

    pub fn eql(a: Scalar, b: Scalar) bool {
        if (std.meta.activeTag(a) != std.meta.activeTag(b)) return false;
        return switch (a) {
            inline else => |value, tag| value == @field(b, @tagName(tag)),
        };
    }
};

/// User/import role is implicit in this cache: entry and embedded records
/// cannot obtain a key. IDs in source and type tables are never persisted.
pub const Key = struct {
    path: []const u8,
    digest: [32]u8,
    size: usize,
    bytes_arguments: bool,
    statements: u32,

    pub fn init(path: []const u8, source: []const u8, bytes_arguments: bool, statements: usize) ?Key {
        if (!admitsLengths(path.len, source.len, statements)) return null;
        if (std.mem.indexOfScalar(u8, path, 0) != null or !std.unicode.utf8ValidateSlice(path)) return null;
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(source, &digest, .{});
        return .{ .path = path, .digest = digest, .size = source.len, .bytes_arguments = bytes_arguments, .statements = @intCast(statements) };
    }

    fn eql(a: Key, b: Key) bool {
        return a.size == b.size and a.bytes_arguments == b.bytes_arguments and a.statements == b.statements and
            std.mem.eql(u8, a.path, b.path) and std.mem.eql(u8, &a.digest, &b.digest);
    }
};

const Entry = struct {
    key: Key,
    rows: []const Scalar,
    source_id: u64,
    used_epoch: u64 = 0,
};

const Event = enum { requested, prepared, reuse, checked, check_hit };

pub const Cache = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    entries: std.ArrayList(Entry) = .empty,
    epoch: u64 = 0,
    next_source: u64 = 1,
    trace_path: ?[]const u8 = null,
    trace: ?std.Io.File = null,
    trace_failure: ?[]const u8 = null,
    sequence: u64 = 0,

    pub fn init(gpa: std.mem.Allocator, io: std.Io, trace_path: ?[]const u8) Cache {
        return .{ .gpa = gpa, .io = io, .trace_path = trace_path };
    }

    pub fn deinit(self: *Cache) void {
        if (self.trace) |file| file.close(self.io);
        for (self.entries.items) |entry| self.release(entry);
        self.entries.deinit(self.gpa);
        self.* = undefined;
    }

    fn release(self: *Cache, entry: Entry) void {
        self.gpa.free(entry.key.path);
        self.gpa.free(entry.rows);
    }

    /// One actual compiler invocation, not each internal inference pass.
    pub fn begin(self: *Cache) void {
        self.epoch +%= 1;
        if (self.epoch == 0) {
            for (self.entries.items) |*entry| entry.used_epoch = 0;
            self.epoch = 1;
        }
    }

    /// The checker may make several contextual inference passes. Only the
    /// final authoritative pass can establish that a prior record was used.
    pub fn resetPass(self: *Cache) void {
        for (self.entries.items) |*entry| {
            if (entry.used_epoch == self.epoch) entry.used_epoch = 0;
        }
    }

    fn find(self: *Cache, key: Key) ?*Entry {
        for (self.entries.items) |*entry| {
            if (entry.key.eql(key)) return entry;
        }
        return null;
    }

    pub fn peek(self: *Cache, key: Key) ?[]const Scalar {
        return if (self.find(key)) |entry| entry.rows else null;
    }

    /// Called only after successfully reprojecting the record's checked
    /// rows into the new module's actual AST and checker-owned index space.
    pub fn used(self: *Cache, key: Key) void {
        std.debug.assert(self.epoch != 0);
        self.find(key).?.used_epoch = self.epoch;
    }

    /// A valid but nonprojectable check must not leave a possibly stale
    /// record behind. Discard is never reported as a cache hit.
    pub fn discard(self: *Cache, key: Key) void {
        for (self.entries.items, 0..) |entry, i| {
            if (entry.key.eql(key)) {
                self.release(self.entries.orderedRemove(i));
                return;
            }
        }
    }

    pub fn wasUsed(self: *Cache, key: Key) bool {
        return if (self.find(key)) |entry| entry.used_epoch == self.epoch else false;
    }

    /// Publish only from a fully checked/lowered/verified compilation. A
    /// reuse trace is possible only after the checker actually consumed
    /// this prior record during this compilation, and the final facts agree.
    pub fn publish(self: *Cache, key: Key, rows: []const Scalar) Error!void {
        if (self.epoch == 0 or rows.len != key.statements) return error.InconsistentFact;
        if (self.find(key)) |entry| {
            if (entry.used_epoch != self.epoch or entry.rows.len != rows.len) return error.InconsistentFact;
            for (entry.rows, rows) |a, b| if (!a.eql(b)) return error.InconsistentFact;
            try self.event(.requested, entry.*);
            try self.event(.reuse, entry.*);
            try self.event(.check_hit, entry.*);
            return;
        }
        if (self.entries.items.len == max_entries) {
            // Protect hits from earlier checks in the same closure until
            // their own verified publication. A full cache may refuse a miss.
            for (self.entries.items, 0..) |entry, i| {
                if (entry.used_epoch == self.epoch) continue;
                self.release(self.entries.orderedRemove(i));
                break;
            } else return;
        }
        const path = try self.gpa.dupe(u8, key.path);
        errdefer self.gpa.free(path);
        const owned = try self.gpa.dupe(Scalar, rows);
        errdefer self.gpa.free(owned);
        const entry: Entry = .{ .key = .{
            .path = path,
            .digest = key.digest,
            .size = key.size,
            .bytes_arguments = key.bytes_arguments,
            .statements = key.statements,
        }, .rows = owned, .source_id = self.next_source };
        // No trace hit may arise from a failed allocation or write.
        try self.entries.ensureUnusedCapacity(self.gpa, 1);
        try self.event(.requested, entry);
        try self.event(.prepared, entry);
        try self.event(.checked, entry);
        self.next_source += 1;
        self.entries.appendAssumeCapacity(entry);
    }

    /// An explicit opt-in trace is claimed before script execution, not on
    /// a later module load after the entry may already have effects. An
    /// existing regular file/symlink is never opened for modification.
    pub fn openTrace(self: *Cache) !void {
        const path = self.trace_path orelse return;
        if (self.trace != null) return;
        if (std.mem.indexOfScalar(u8, path, 0) != null) return error.InvalidTracePath;
        const file = try std.Io.Dir.cwd().createFile(self.io, path, .{ .exclusive = true });
        self.trace = file;
        var header: [128]u8 = undefined;
        const row = std.fmt.bufPrint(&header, "W9CACHE\t2\t{d}\t0\t1\tshared\tcache\t-\t-\t-\t-\t-\t-\n", .{std.c.getpid()}) catch unreachable;
        try file.writeStreamingAll(self.io, row);
        self.sequence = 1;
    }

    fn event(self: *Cache, kind: Event, entry: Entry) Error!void {
        if (self.trace_path == null) return;
        self.openTrace() catch return error.TraceFailed;
        var output: std.Io.Writer.Allocating = .init(self.gpa);
        defer output.deinit();
        const w = &output.writer;
        w.print("W9CACHE\t2\t{d}\t{d}\t1\tshared\t{s}\t", .{ std.c.getpid(), self.sequence, @tagName(kind) }) catch return error.OutOfMemory;
        std.json.Stringify.value(entry.key.path, .{}, w) catch return error.OutOfMemory;
        // Source IDs and statement range belong to this cache, not Rust's
        // whole-workspace arena: this is a source-local checked leaf.
        w.print("\tSourceId({d})\t0\t{d}\tUser\t{s}\n", .{ entry.source_id, entry.key.statements, if (entry.key.bytes_arguments) "Bytes" else "Str" }) catch return error.OutOfMemory;
        self.trace.?.writeStreamingAll(self.io, output.written()) catch return error.TraceFailed;
        self.sequence += 1;
    }
};

test "checked leaf cache misses, actual hits, identity and trace" {
    const t = std.testing;
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    const base = try tmp.dir.realPathFileAlloc(t.io, ".", t.allocator);
    defer t.allocator.free(base);
    const trace_path = try std.fs.path.join(t.allocator, &.{ base, "trace.tsv" });
    defer t.allocator.free(trace_path);
    var cache = Cache.init(t.allocator, t.io, trace_path);
    defer cache.deinit();
    const first = Key.init("/modules/shared.xsh", "export const n = 42", false, 1).?;
    const changed = Key.init("/modules/shared.xsh", "export const n = 43", false, 1).?;
    const other_path = Key.init("/modules/other.xsh", "export const n = 42", false, 1).?;
    const other_args = Key.init("/modules/shared.xsh", "export const n = 42", true, 1).?;
    cache.begin();
    try t.expect(cache.peek(first) == null);
    try cache.publish(first, &.{.{ .int = 42 }});
    cache.begin();
    try t.expect(cache.peek(changed) == null);
    try t.expect(cache.peek(other_path) == null);
    try t.expect(cache.peek(other_args) == null);
    try t.expectEqual(@as(i64, 42), cache.peek(first).?[0].int);
    try t.expectError(error.InconsistentFact, cache.publish(first, &.{.{ .int = 42 }}));
    cache.used(first);
    cache.resetPass();
    try t.expect(!cache.wasUsed(first));
    try t.expectError(error.InconsistentFact, cache.publish(first, &.{.{ .int = 42 }}));
    cache.used(first);
    try t.expectError(error.InconsistentFact, cache.publish(first, &.{.{ .int = 43 }}));
    try cache.publish(first, &.{.{ .int = 42 }});
    try cache.publish(changed, &.{.{ .int = 43 }});
    const trace = try tmp.dir.readFileAlloc(t.io, "trace.tsv", t.allocator, .limited(16384));
    defer t.allocator.free(trace);
    try t.expectEqual(@as(usize, 2), std.mem.count(u8, trace, "\tchecked\t"));
    try t.expectEqual(@as(usize, 1), std.mem.count(u8, trace, "\tcheck_hit\t"));
    try t.expectEqual(@as(usize, 1), std.mem.count(u8, trace, "\treuse\t"));
    try t.expect(std.mem.indexOf(u8, trace, "\"/modules/shared.xsh\"\tSourceId(1)\t0\t1\tUser\tStr") != null);
    try t.expect(std.mem.indexOf(u8, trace, "\"/modules/shared.xsh\"\tSourceId(2)\t0\t1\tUser\tStr") != null);
}

test "checked leaf cache bounded and rejects preexisting trace" {
    const t = std.testing;
    var cache = Cache.init(t.allocator, t.io, null);
    defer cache.deinit();
    var buffer: [64]u8 = undefined;
    const first = Key.init("/modules/first.xsh", "const n = 0", false, 1).?;
    cache.begin();
    try cache.publish(first, &.{.{ .int = 0 }});
    for (0..max_entries) |i| {
        cache.begin();
        const path = try std.fmt.bufPrint(&buffer, "/modules/{d}.xsh", .{i});
        const key = Key.init(path, "const n = 0", false, 1).?;
        try cache.publish(key, &.{.{ .int = 0 }});
    }
    try t.expectEqual(@as(usize, max_entries), cache.entries.items.len);
    try t.expect(cache.peek(first) == null);
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(t.io, .{ .sub_path = "trace.tsv", .data = "keep" });
    const base = try tmp.dir.realPathFileAlloc(t.io, ".", t.allocator);
    defer t.allocator.free(base);
    const trace_path = try std.fs.path.join(t.allocator, &.{ base, "trace.tsv" });
    defer t.allocator.free(trace_path);
    var traced = Cache.init(t.allocator, t.io, trace_path);
    defer traced.deinit();
    traced.begin();
    try t.expectError(error.TraceFailed, traced.publish(first, &.{.{ .int = 0 }}));
    try t.expect(traced.peek(first) == null);
    const unchanged = try tmp.dir.readFileAlloc(t.io, "trace.tsv", t.allocator, .limited(32));
    defer t.allocator.free(unchanged);
    try t.expectEqualStrings("keep", unchanged);
}


test "checked leaf publication cleans up allocations on every failure" {
    const test_cache = struct {
        fn run(gpa: std.mem.Allocator) !void {
            var cache = Cache.init(gpa, std.testing.io, null);
            defer cache.deinit();
            cache.begin();
            const key = Key.init("/modules/shared.xsh", "const n = 42", false, 1).?;
            try cache.publish(key, &.{.{ .int = 42 }});
        }
    }.run;
    try std.testing.checkAllAllocationFailures(std.testing.allocator, test_cache, .{});
}
