//! Executes a verified indexed program. Decoding trusts the invariants
//! `verify` established; nothing here re-checks operand ranges or types.
//!
//! Lifetimes: the program (IR, source, string pool) lives as long as the
//! script. Reports use the supplied arena. Runtime strings, lists and
//! user-created or propagated Result failures are reference-counted on the
//! host allocator. A value is released when the last slot holding it
//! is overwritten, when its frame returns, and when the run ends, however it
//! ends. A list is copied only when it is changed while something else holds
//! it, so an alias keeps its contents and a list held once grows in place.
//! Temporary buffers are freed by the instruction that made them.

const std = @import("std");
const builtin = @import("builtin");
const datetime = @import("datetime");
const json_codec = @import("json");
const posix_regex = @import("posix-regex");
const process = @import("process");
const regex = @import("regex");
const sqlite = @import("sqlite");
const sqlite_adapter = @import("sqlite_adapter.zig");
const rootfs = @import("rootfs");
const file_walk = @import("walk").xsh;
const Root = rootfs.Root;
const temp_root = @import("temp_root.zig");
const host_stat = @import("host_stat.zig");
const fs_root_contract = @import("fs_root_contract.zig");
const host_api = @import("host.zig");
const archive_codec = @import("archive_codec.zig");
const archive_list = @import("archive_list.zig");
const archive_create = @import("archive_create.zig");
const archive_extract = @import("archive_extract.zig");
const host_process = @import("host_process.zig");
const host_identity = @import("host_identity.zig");
const host_system = @import("host_system.zig");
const host_tui = @import("host_tui.zig");
const host_process_control = @import("host_process_control.zig");
const linux_net_constants = @import("linux_net_constants.zig");
const host_scalar = @import("host_scalar.zig");
const host_dns = @import("host_dns.zig");
const test_mock = @import("test_mock.zig");
const compression = @import("compression.zig");
const host_ssh = @import("host_ssh.zig");
const ssh_client = @import("ssh_client.zig");
const ssh_exec = @import("ssh_exec.zig");
const host_net = @import("host_net.zig");
const host_http = @import("host_http.zig");
const net_job = @import("net_job.zig");
const net_transport = @import("net_transport.zig");
const NetJobs = net_job.Jobs(Slot, *net_transport.Operation);
const unicode_text = @import("text");
const diag = @import("diag.zig");
const textdiff = @import("textdiff.zig");
const table = @import("table.zig");
const ir = @import("ir.zig");
const loader = @import("loader.zig");
const cli = @import("cli.zig");
const cli_schema = @import("cli_schema.zig");
const source_mod = @import("source.zig");
const Source = source_mod.Source;
const invalidUtf8Offset = source_mod.invalidUtf8Offset;
const lossyUtf8 = source_mod.lossyUtf8;

// Rust XSH caps its Vec at a signed pointer offset divided by the 56-byte Value size.
const max_shape_items = std.math.maxInt(isize) / 56;

/// Open calls allowed beyond the script itself, as in XSH.
pub const max_call_depth = 100_000;
const max_machine_depth = 32;

extern "c" fn sysconf(c_int) c_long;
extern "c" fn snprintf(?[*]u8, usize, [*:0]const u8, ...) c_int;

fn renderNumber(buffer: ?[*]u8, length: usize, conversion: u8, precision: c_int, value: f64) c_int {
    const format: [*:0]const u8 = switch (conversion) {
        'd' => "%.*lld", 'i' => "%.*lli", 'o' => "%.*llo", 'u' => "%.*llu",
        'x' => "%.*llx", 'X' => "%.*llX", 'g' => "%.*g", 'G' => "%.*G",
        'e' => "%.*e", 'E' => "%.*E", 'f' => "%.*f", 'F' => "%.*F",
        else => unreachable,
    };
    return switch (conversion) {
        'd', 'i' => snprintf(buffer, length, format, precision, @as(i64, @intFromFloat(value))),
        'o', 'u', 'x', 'X' => snprintf(buffer, length, format, precision, @as(u64, @bitCast(@as(i64, @intFromFloat(value))))),
        else => snprintf(buffer, length, format, precision, value),
    };
}


fn scalarPosition(bytes: []const u8, value: u21) ?usize {
    var offset: usize = 0;
    var position: usize = 0;
    while (offset < bytes.len) : (position += 1) {
        const scalar = unicode_text.xsh.scalarAt(bytes, offset);
        if (scalar.cp == value) return position;
        offset += scalar.len;
    }
    return null;
}

fn scalarSlice(bytes: []const u8, position: usize) ?[]const u8 {
    var offset: usize = 0;
    var current: usize = 0;
    while (offset < bytes.len) : (current += 1) {
        const scalar = unicode_text.xsh.scalarAt(bytes, offset);
        if (current == position) return bytes[offset .. offset + scalar.len];
        offset += scalar.len;
    }
    return null;
}

fn batchArgvLimit() i64 {
    // _SC_ARG_MAX has different ABI values in Darwin and Linux libc.
    const arg_max_query: c_int = switch (builtin.os.tag) {
        .macos => 1,
        .linux => 0,
        else => @compileError("zxsh requires macOS or Linux"),
    };
    const limit = sysconf(arg_max_query);
    return std.math.clamp((if (limit > 0) @as(i64, limit) else @as(i64, 128 * 1024)) - 4096, 1, 128 * 1024);
}

var monotonic_origin_ns: std.atomic.Value(i64) = .init(std.math.minInt(i64));

fn monotonicNs(io: std.Io) ?i64 {
    const now = std.math.cast(i64, std.Io.Clock.Timestamp.now(io, .awake).raw.nanoseconds) orelse return null;
    const origin = monotonic_origin_ns.cmpxchgStrong(std.math.minInt(i64), now, .acq_rel, .acquire) orelse now;
    return std.math.sub(i64, now, origin) catch null;
}

/// XSH's process start_time: `YYYY-MM-DDTHH:MM:SSZ`, whole seconds.
fn formatEpochMsUtc(allocator: std.mem.Allocator, epoch_ms: i64) error{OutOfMemory}![]u8 {
    const seconds = @divFloor(epoch_ms, 1000);
    const seconds_of_day = @mod(seconds, 86_400);
    const z = @divFloor(seconds, 86_400) + 719_468;
    const era = @divTrunc(if (z >= 0) z else z - 146_096, 146_097);
    const day_of_era = z - era * 146_097;
    const year_of_era = @divTrunc(day_of_era - @divTrunc(day_of_era, 1_460) + @divTrunc(day_of_era, 36_524) - @divTrunc(day_of_era, 146_096), 365);
    const day_of_year = day_of_era - (365 * year_of_era + @divTrunc(year_of_era, 4) - @divTrunc(year_of_era, 100));
    const month_prime = @divTrunc(5 * day_of_year + 2, 153);
    const day = day_of_year - @divTrunc(153 * month_prime + 2, 5) + 1;
    const month = month_prime + @as(i64, if (month_prime < 10) 3 else -9);
    const year = year_of_era + era * 400 + @as(i64, if (month <= 2) 1 else 0);
    return std.fmt.allocPrint(allocator, "{d:0>4}-{d:0>2}-{d:0>2}T{d:0>2}:{d:0>2}:{d:0>2}Z", .{ @as(u64, @intCast(@max(year, 0))), @as(u64, @intCast(month)), @as(u64, @intCast(day)), @as(u64, @intCast(@divTrunc(seconds_of_day, 3_600))), @as(u64, @intCast(@divTrunc(@mod(seconds_of_day, 3_600), 60))), @as(u64, @intCast(@mod(seconds_of_day, 60))) });
}

test "process start times format as UTC seconds" {
    const cases = [_]struct { i64, []const u8 }{ .{ 0, "1970-01-01T00:00:00Z" }, .{ 951_782_400_000, "2000-02-29T00:00:00Z" }, .{ -1, "1969-12-31T23:59:59Z" } };
    for (cases) |case| {
        const text = try formatEpochMsUtc(std.testing.allocator, case[0]);
        defer std.testing.allocator.free(text);
        try std.testing.expectEqualStrings(case[1], text);
    }
}

fn epochMillis(nanos: i96) i64 {
    const millis = @divTrunc(nanos, std.time.ns_per_ms);
    return @intCast(std.math.clamp(millis, -@as(i96, std.math.maxInt(i64)), std.math.maxInt(i64)));
}

test "epoch milliseconds truncate and saturate" {
    try std.testing.expectEqual(@as(i64, 1), epochMillis(1_999_999));
    try std.testing.expectEqual(@as(i64, -1), epochMillis(-1_999_999));
    try std.testing.expectEqual(std.math.maxInt(i64), epochMillis(std.math.maxInt(i96)));
    try std.testing.expectEqual(-std.math.maxInt(i64), epochMillis(std.math.minInt(i96)));
}
/// How many innermost callers a stack-overflow report names.
const overflow_path_calls = 5;

/// A child is compiled and verified by the host before the machine can use it.
pub const ModulePreparation = union(enum) {
    program: struct { source: Source, ir: ir.Program },
    rejected: struct { source: Source, diagnostics: []const diag.Diagnostic },
};
pub const ModuleCompiler = *const fn (std.mem.Allocator, loader.Loaded) error{ OutOfMemory, SourceTooLarge, VerificationFailed }!ModulePreparation;

const Environment = struct {
    base: *const std.process.Environ.Map,
    current: ?std.process.Environ.Map = null,
    parallel_depth: usize = 0,

    fn get(self: *const Environment) *const std.process.Environ.Map {
        return if (self.current) |*map| map else self.base;
    }

    fn mutable(self: *Environment, gpa: std.mem.Allocator) error{OutOfMemory}!*std.process.Environ.Map {
        if (self.current == null) self.current = try self.base.clone(gpa);
        return &self.current.?;
    }

    fn deinit(self: *Environment) void {
        if (self.current) |*map| map.deinit();
        self.* = undefined;
    }
};

pub const Host = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    out: *std.Io.Writer,
    err: *std.Io.Writer,
    /// The interpreter's own path, reported in every runtime failure.
    executable: []const u8,
    script_path: ?[]const u8 = null,
    args: []const []const u8,
    env: *const std.process.Environ.Map,
    environment: ?*Environment = null,
    source: Source,
    stdout_file: ?std.Io.File = null,
    stderr_file: ?std.Io.File = null,
    stdin_closed: bool = false,
    checked_stdout: ?*@import("CheckedStdout.zig") = null,
    preparation_observation: ?std.Io.File = null,
    compile_module: ?ModuleCompiler = null,
    /// Receives the run's allocation accounting when set.
    stats: ?*Stats = null,
    /// Runs nested scripts for `test.run_script` and `test.expect`; only
    /// the test runner installs one.
    scripts: ?ScriptHost = null,
};

pub const preparation_observation_env = "ZXSH_TEST_PREPARATION_OBSERVATION";
pub const preparation_observation_prefix = "zxsh-test-preparation-v1\n";
pub const preparation_observation_env_limit = 65535;

const refusal_marker = "unsupported\n";
const brief_preparation_prefix = "zxsh-test-preparation-b1\n";

pub const PreparationHeader = struct {
    size: usize,
    brief: bool,

    fn prefix(brief: bool) *const [preparation_observation_prefix.len]u8 {
        return if (brief) brief_preparation_prefix else preparation_observation_prefix;
    }
};

/// Observation descriptors remain identifiable after a launcher replaces its environment.
pub fn readPreparationHeader(io: std.Io, file: std.Io.File) ?PreparationHeader {
    if (file.handle < 3) return null;
    const flags = std.c.fcntl(file.handle, std.c.F.GETFL);
    if (flags < 0) return null;
    const open_flags: std.posix.O = @bitCast(@as(u32, @intCast(flags)));
    if (!open_flags.NONBLOCK or open_flags.ACCMODE != .RDWR) return null;
    const info = file.stat(io) catch return null;
    if (info.kind != .file or info.nlink != 0 or info.size <= preparation_observation_prefix.len or
        info.size > preparation_observation_prefix.len + 1 + preparation_observation_env_limit) return null;
    var header: [preparation_observation_prefix.len]u8 = undefined;
    const count = file.readPositionalAll(io, &header, 0) catch return null;
    if (count != header.len) return null;
    const brief = std.mem.eql(u8, &header, brief_preparation_prefix);
    if (!brief and !std.mem.eql(u8, &header, preparation_observation_prefix)) return null;
    return .{ .size = @intCast(info.size), .brief = brief };
}

pub fn markPreparationRefusal(io: std.Io, file: std.Io.File, reason: []const u8) !void {
    try file.writePositionalAll(io, reason, refusal_marker.len);
    try file.setLength(io, refusal_marker.len + reason.len);
    try file.writePositionalAll(io, refusal_marker, 0);
}

pub const InvocationEnvironment = struct { name: []const u8, value: []const u8 };

pub const InvocationRecord = struct {
    source: []const u8,
    argv: []const []const u8,
    termination: []const u8,
    status: i64,
    stderr_hex: []const u8,
    expected_status: ?i64,
    expected_stderr: []const []const u8,
    environment: []const InvocationEnvironment = &.{},
    inherited_environment_changed: bool = false,
    preparation_refused: bool = false,
};

pub fn writeInvocationRecords(arena: std.mem.Allocator, io: std.Io, root: []const u8, records: []const InvocationRecord) !void {
    var json: std.Io.Writer.Allocating = .init(arena);
    try std.json.Stringify.value(records, .{}, &json.writer);
    const path = try std.fs.path.join(arena, &.{ root, "zxsh-invocations.json" });
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = json.written() });
}

pub const ScriptHost = struct {
    records: ?*std.ArrayList(InvocationRecord) = null,
    stop_on_refusal: bool = false,
    /// The zxsh that runs each nested script.
    xsh_bin: []const u8,
    /// Directory for generated scripts and the test's temporary files.
    temp_root: []const u8,
    /// XSH_MODULE_PATH for each nested script, before the test's own overrides.
    module_path: ?[]const u8 = null,
    /// When the running test's time limit ends. A script still running then
    /// is killed with its process group and the test fails.
    deadline: std.Io.Timeout,
    clock: ?*TestClock = null,
};

/// Shared deadline for a native test and the children it starts.
pub const TestClock = struct {
    started: std.Io.Clock.Timestamp,
    enabled: bool,
    limit_ms: std.atomic.Value(u64),
    expired: std.atomic.Value(bool) = .init(false),
    worker_lock: std.Io.Mutex = .init,
    worker_groups: ?*WorkerGroup = null,
    worker_launches: usize = 0,
    worker_launched: std.Io.Condition = .init,
    owned_group: std.atomic.Value(std.posix.pid_t) = .init(0),
    child_state: std.atomic.Value(NativeChildState) = .init(.idle),
    supervised: bool = false,

    const WorkerGroup = struct { pid: std.posix.pid_t, group: bool = true, next: ?*WorkerGroup };

    fn beginWorkerLaunch(self: *TestClock) bool {
        const io = ParallelAllocator.sync_io;
        self.worker_lock.lockUncancelable(io);
        defer self.worker_lock.unlock(io);
        if (native_interrupt_signal.load(.acquire) != 0 or self.expired.load(.acquire)) return false;
        self.worker_launches += 1;
        return true;
    }

    fn finishWorkerLaunch(self: *TestClock, group: ?*WorkerGroup) void {
        const io = ParallelAllocator.sync_io;
        self.worker_lock.lockUncancelable(io);
        defer self.worker_lock.unlock(io);
        if (group) |node| {
            node.next = self.worker_groups;
            self.worker_groups = node;
        }
        self.worker_launches -= 1;
        if (self.worker_launches == 0) self.worker_launched.signal(io);
    }

    pub fn stopWorkerGroups(self: *TestClock) void {
        self.worker_lock.lockUncancelable(ParallelAllocator.sync_io);
        defer self.worker_lock.unlock(ParallelAllocator.sync_io);
        while (self.worker_launches != 0) self.worker_launched.waitUncancelable(ParallelAllocator.sync_io, &self.worker_lock);
        var group = self.worker_groups;
        while (group) |node| : (group = node.next) _ = std.c.kill(if (node.group) -node.pid else node.pid, .KILL);
    }

    fn removeWorkerGroup(self: *TestClock, group: *WorkerGroup) void {
        self.worker_lock.lockUncancelable(ParallelAllocator.sync_io);
        defer self.worker_lock.unlock(ParallelAllocator.sync_io);
        var link = &self.worker_groups;
        while (link.* != group) link = &link.*.?.next;
        link.* = group.next;
    }

    pub fn init(io: std.Io, initial: ?std.Io.Duration) TestClock {
        return .{ .started = .now(io, .awake), .enabled = initial != null, .limit_ms = .init(if (initial) |value| @intCast(@divTrunc(value.nanoseconds, std.time.ns_per_ms)) else 0) };
    }

    pub fn limit(self: *const TestClock) ?std.Io.Duration {
        if (!self.enabled) return null;
        return .fromNanoseconds(@as(i96, self.limit_ms.load(.acquire)) * std.time.ns_per_ms);
    }

    pub fn deadline(self: *const TestClock) std.Io.Timeout {
        const duration = self.limit() orelse return .none;
        const end = self.started.addDuration(.{ .raw = duration, .clock = .awake });
        return .{ .deadline = if (self.expired.load(.acquire)) end.addDuration(.{ .raw = .fromSeconds(5), .clock = .awake }) else end };
    }

    pub fn elapsed(self: *const TestClock, io: std.Io) bool {
        const end = switch (self.deadline()) {
            .none => return false,
            .deadline => |value| value,
            .duration => unreachable,
        };
        return std.Io.Clock.Timestamp.untilNow(end, io).raw.nanoseconds >= 0;
    }

    /// Claims the launch slot before spawning. A pending interrupt prevents a
    /// later child from escaping the supervisor's process-group kill.
    pub fn beginChildLaunch(self: *TestClock) bool {
        if (native_interrupt_signal.load(.acquire) != 0) return false;
        if (self.child_state.cmpxchgStrong(.idle, .launching, .acq_rel, .acquire) != null) return false;
        if (native_interrupt_signal.load(.acquire) == 0) return true;
        _ = self.child_state.cmpxchgStrong(.launching, .idle, .acq_rel, .acquire);
        return false;
    }

    pub fn publishChild(self: *TestClock, pid: std.posix.pid_t) void {
        self.owned_group.store(pid, .release);
        self.child_state.store(.active, .release);
    }

    pub fn cancelChildLaunch(self: *TestClock) void {
        _ = self.child_state.cmpxchgStrong(.launching, .idle, .acq_rel, .acquire);
    }

    /// Leaves the group visible until the main thread can no longer mistake a
    /// just-cleared PID for a live, published child.
    pub fn finishChild(self: *TestClock) void {
        if (self.child_state.cmpxchgStrong(.active, .finishing, .acq_rel, .acquire) == null) {
            self.owned_group.store(0, .release);
            self.child_state.store(.idle, .release);
        }
    }

    /// Claims the current child or the idle launch slot for signal shutdown.
    pub fn claimInterrupt(self: *TestClock) NativeChildClaim {
        while (true) switch (self.child_state.load(.acquire)) {
            .launching, .finishing => return .wait,
            .idle => {
                if (self.child_state.cmpxchgStrong(.idle, .stopping, .acq_rel, .acquire) != null) continue;
                return .forward;
            },
            .active => {
                if (self.child_state.cmpxchgStrong(.active, .stopping, .acq_rel, .acquire) != null) continue;
                return .{ .kill_group = self.owned_group.load(.acquire) };
            },
            .stopping => return .forward,
        };
    }
};

pub const NativeChildState = enum(u8) { idle, launching, active, finishing, stopping };
pub const NativeChildClaim = union(enum) { wait, forward, kill_group: std.posix.pid_t };

/// Signal handler records the request; the supervisor thread performs process
/// operations after it has coordinated with an in-progress spawn.
pub var native_interrupt_signal: std.atomic.Value(i32) = .init(0);
pub var native_supervisor_active: std.atomic.Value(bool) = .init(false);

/// The script runner's `SIGINT` and `SIGTERM` requests (XSH SPEC 12.1). The
/// handler only records them; the evaluator acts at its checkpoints.
fn archiveCanceled() bool {
    return shutdown.requested();
}

pub const shutdown = struct {
    var primary: std.atomic.Value(u8) = .init(0);
    var escalation: std.atomic.Value(u8) = .init(0);

    /// Async-signal-safe: the first signal starts shutdown, a later one escalates it.
    pub fn record(signal: u8) void {
        if (primary.cmpxchgStrong(0, signal, .acq_rel, .acquire) != null) _ = escalation.cmpxchgStrong(0, signal, .acq_rel, .acquire);
    }

    pub fn clear() void {
        primary.store(0, .release);
        escalation.store(0, .release);
    }

    fn requested() bool {
        return primary.load(.acquire) != 0;
    }
};

/// Relays a shutdown signal to a waited child's process group as XSH does:
/// the signal itself, then `SIGKILL` after the grace period or at once on a
/// second signal. The wait still ends only when the child is reaped.
const Relay = struct {
    hook_owner: ?*Machine = null,
    io: std.Io,
    signal: u8 = 0,
    kill_at: std.Io.Clock.Timestamp = undefined,
    killed: bool = false,

    const grace: std.Io.Duration = .fromMilliseconds(150);

    fn checkpoint(self: *Relay) process.Checkpoint {
        return .{ .context = self, .run = relay, .interrupted = if (self.hook_owner != null) hookPending else null };
    }

    fn hookPending(context: *anyopaque) bool {
        const self: *Relay = @ptrCast(@alignCast(context));
        return shutdown.escalation.load(.acquire) == 0 and self.hook_owner.?.pendingHook() != null;
    }

    fn relay(context: *anyopaque, status: *process.Status) void {
        const self: *Relay = @ptrCast(@alignCast(context));
        if (self.killed) return;
        const first = shutdown.primary.load(.acquire);
        if (first == 0) return;
        const escalated = shutdown.escalation.load(.acquire) != 0;
        if (self.hook_owner) |machine| if (!escalated) {
            if (machine.hook_frame != null) machine.forwardOverdueHook();
            if (machine.shutdown_handled or machine.pendingHook() != null) return;
        };
        if (self.signal == 0) {
            self.signal = first;
            self.kill_at = std.Io.Clock.Timestamp.now(self.io, .awake).addDuration(.{ .raw = grace, .clock = .awake });
            if (!escalated) {
                _ = if (status.pgid != null) status.signalGroup(first) else status.signal(first);
                return;
            }
        }
        if (escalated or std.Io.Clock.Timestamp.untilNow(self.kill_at, self.io).raw.nanoseconds >= 0) {
            status.sendGroupKill();
            self.killed = true;
        }
    }
};

/// What XSH lets one captured stream hold: each stream of a nested script,
/// and the stdout of `run.bytes`.
const capture_limit = 16 * 1024 * 1024;
/// The most stdout one `run.stream --bytes` chunk holds, as in XSH.
const process_chunk = 8192;

/// What the evaluator allocated through the host allocator: values, frames,
/// globals and temporaries. A child process's own spawn allocations are not
/// counted. `allocated_bytes` counts a resized block at its new size.
pub const Stats = struct {
    allocations: u64 = 0,
    reallocations: u64 = 0,
    frees: u64 = 0,
    allocated_bytes: u64 = 0,
    live_bytes: u64 = 0,
    peak_live_bytes: u64 = 0,
};

const Counting = struct {
    child: std.mem.Allocator,
    stats: Stats = .{},

    fn allocator(self: *Counting) std.mem.Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };
    }

    fn grew(self: *Counting, old_len: usize, new_len: usize) void {
        if (old_len == 0) self.stats.allocations += 1 else self.stats.reallocations += 1;
        self.stats.allocated_bytes += new_len;
        self.stats.live_bytes = self.stats.live_bytes - old_len + new_len;
        self.stats.peak_live_bytes = @max(self.stats.peak_live_bytes, self.stats.live_bytes);
    }

    fn alloc(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
        const self: *Counting = @ptrCast(@alignCast(ctx));
        const memory = self.child.rawAlloc(len, alignment, ret_addr) orelse return null;
        self.grew(0, len);
        return memory;
    }

    fn resize(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) bool {
        const self: *Counting = @ptrCast(@alignCast(ctx));
        if (!self.child.rawResize(memory, alignment, new_len, ret_addr)) return false;
        self.grew(memory.len, new_len);
        return true;
    }

    fn remap(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) ?[*]u8 {
        const self: *Counting = @ptrCast(@alignCast(ctx));
        const moved = self.child.rawRemap(memory, alignment, new_len, ret_addr) orelse return null;
        self.grew(memory.len, new_len);
        return moved;
    }

    fn free(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret_addr: usize) void {
        const self: *Counting = @ptrCast(@alignCast(ctx));
        self.child.rawFree(memory, alignment, ret_addr);
        self.stats.frees += 1;
        self.stats.live_bytes -= memory.len;
    }
};

const StrObj = struct {
    refs: u32,
    bytes: []u8,
};

const Str = struct {
    bytes: []const u8,
    /// The owner of `bytes`, or null for program and host data, which
    /// outlive the run.
    obj: ?*StrObj,

    const empty: Str = .{ .bytes = "", .obj = null };
};

const ListObj = struct {
    refs: u32,
    items: std.ArrayList(Slot),
};

const RecordObj = struct {
    refs: u32,
    /// The type's fields, for reports; program data.
    names: []const ir.types.Field,
    owned_names: ?*RecordNames = null,
    without_metadata: bool = false,
    lowered_stats: bool = false,
    values: []Slot,
};

const RecordNames = struct {
    refs: usize = 1,
    fields: []ir.types.Field,
};

/// A value. Its tag says which references it holds, so ownership never
/// needs the static type. `none` is `null`, and also a slot not yet written.
const ResultSuccess = struct { refs: u32, value: Slot };

const FsRoot = struct {
    refs: usize = 1,
    root: ?Root,
    temporary_path: ?[]u8,
};

/// A child started by `spawn`. `child` is null once a wait or cancel has
/// reaped it; the last reference stops a child still running.
const ProcessHandle = struct {
    refs: usize = 1,
    id: u64 = 0,
    pid: std.posix.pid_t,
    child: ?process.Child,
    clock: ?*TestClock,
    group: TestClock.WorkerGroup,
    relay: Relay,
    deadline: ?std.Io.Clock.Timestamp,
    accept: ?SpawnAccept = null,
    input: ?SpawnInput = null,
    owner: ?*Machine = null,
    hook_owned: bool = false,
    observation: ?SpawnObservation = null,
    /// A copy that crossed a multi-worker par-map stage: it names the child
    /// but cannot act on it.
    foreign: bool = false,
    node: std.DoublyLinkedList.Node = .{},

    fn unlink(self: *ProcessHandle) void {
        if (self.owner) |owner| owner.live_handles.remove(&self.node);
        self.owner = null;
    }
};

const SpawnAccept = struct {
    target: Str,
    codes: std.StaticBitSet(256),
};

const SpawnInput = struct {
    bytes: Str,
    written: usize = 0,
};

const SpawnPolicy = struct {
    timeout: ?u64 = null,
    accept: ?SpawnAccept = null,
    input: ?Str = null,
    observation: ?SpawnObservation = null,
};

const SpawnObservation = struct {
    file: std.Io.File,
    source: []const u8,
};

const handle_release_grace_ms = 250;
const cancel_grace_ms = 2000;

const FsLock = struct {
    owner: u64,
    id: u64,
    path: Str,
    shared: bool,
};

var next_lock_owner: std.atomic.Value(u64) = .init(1);

const Database = struct {
    refs: u32,
    connection: ?sqlite.Connection,
    foreign: bool = false,
};

const SshSession = struct {
    refs: std.atomic.Value(u32),
    connection: ?*ssh_client.Connection,
    owner: *const Machine,
    busy: std.atomic.Value(bool) = .init(false),

    fn acquire(session: *SshSession) bool {
        return session.busy.cmpxchgStrong(false, true, .acquire, .monotonic) == null;
    }

    fn releaseUse(session: *SshSession) void {
        session.busy.store(false, .release);
    }
};

const ResultFailureKind = enum {
    empty_stream,
    missing_field,
    validation,
    module_load,
    module_check,
    schema,
    map_missing,
    index_out_of_bounds,
    cleanup,
    nul_argv,
    env_value,
    env_name,
    cwd,
    cwd_not_directory,
    fs_temp_dir,
    fs_remove,
    fs_mkdir,
    assertion_failed,
    parse_int,
    parse_uint,
    codec_limit,
    codec_unsupported_value,
    sqlite_closed,
    sqlite_open,
    sqlite_invalid_argument,
    sqlite_invalid_data,
    sqlite_limit,
    sqlite_busy,
    sqlite_constraint,
    sqlite_canceled,
    sqlite_engine,

    fn name(self: ResultFailureKind) []const u8 {
        return switch (self) {
            .empty_stream => "empty-stream",
            .nul_argv => "nul-argv",
            .env_value => "env-value",
            .env_name => "env-name",
            .cwd => "cwd",
            .cwd_not_directory => "cwd-not-directory",
            .fs_temp_dir => "fs-temp-dir",
            .fs_remove => "fs-remove",
            .fs_mkdir => "fs-mkdir",
            .missing_field => "missing-field",
            .validation => "validation",
            .module_load => "module-load",
            .module_check => "module-check",
            .schema => "schema",
            .map_missing => "map-missing",
            .index_out_of_bounds => "index-out-of-bounds",
            .cleanup => "cleanup",
            .assertion_failed => "AssertionError.Failed",
            .parse_int => "parse-int",
            .parse_uint => "parse-uint",
            .codec_limit => "CodecError.Limit",
            .codec_unsupported_value => "CodecError.UnsupportedValue",
            .sqlite_closed => "SqliteError.Closed",
            .sqlite_open => "SqliteError.Open",
            .sqlite_invalid_argument => "SqliteError.InvalidArgument",
            .sqlite_invalid_data => "SqliteError.InvalidData",
            .sqlite_limit => "SqliteError.Limit",
            .sqlite_busy => "SqliteError.Busy",
            .sqlite_constraint => "SqliteError.Constraint",
            .sqlite_canceled => "SqliteError.Canceled",
            .sqlite_engine => "SqliteError.Engine",
        };
    }
};

const ErrorVariantIdentity = struct { family: ir.Type, variant: u32 };

const ModuleReadFailure = struct {
    path: []const u8,
    cause: std.Io.Dir.ReadFileAllocError,
    contextual_message: ?[]const u8 = null,

    const prefix = "failed to read module: ";

    fn description(self: ModuleReadFailure) []const u8 {
        return switch (self.cause) {
            error.FileNotFound => "No such file or directory (os error 2)",
            else => @errorName(self.cause),
        };
    }

    fn copy(self: ModuleReadFailure, arena: std.mem.Allocator) error{OutOfMemory}!ModuleReadFailure {
        return .{
            .path = try arena.dupe(u8, self.path),
            .cause = self.cause,
            .contextual_message = if (self.contextual_message) |message| try arena.dupe(u8, message) else null,
        };
    }

    fn matchesMessage(self: ModuleReadFailure, message: []const u8) bool {
        if (self.contextual_message) |contextual| return std.mem.eql(u8, contextual, message);
        return std.mem.startsWith(u8, message, prefix) and
            std.mem.eql(u8, message[prefix.len..], self.description());
    }
};

const FailureDetail = union(enum) {
    text: Str,
    module_read: ModuleReadFailure,

    fn fromText(bytes: []const u8) FailureDetail {
        return .{ .text = .{ .bytes = bytes, .obj = null } };
    }

    fn display(self: FailureDetail, arena: std.mem.Allocator) error{OutOfMemory}!Str {
        return switch (self) {
            .text => |text| text,
            .module_read => |failure| .{
                .bytes = failure.contextual_message orelse try std.mem.concat(arena, u8, &.{ ModuleReadFailure.prefix, failure.description() }),
                .obj = null,
            },
        };
    }

    fn sameMessage(self: FailureDetail, other: FailureDetail) bool {
        return switch (self) {
            .text => |text| switch (other) {
                .text => |other_text| std.mem.eql(u8, text.bytes, other_text.bytes),
                .module_read => other.sameMessage(self),
            },
            .module_read => |failure| switch (other) {
                .text => |text| failure.matchesMessage(text.bytes),
                .module_read => |other_failure| if (failure.contextual_message) |message|
                    other_failure.matchesMessage(message)
                else
                    other_failure.contextual_message == null and std.mem.eql(u8, failure.description(), other_failure.description()),
            },
        };
    }
};

test "contextual module read failures retain path and cause through worker transfer and recovery" {
    const testing = std.testing;
    const heap = testing.allocator;
    var arena_state: std.heap.ArenaAllocator = .init(heap);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "file", .data = "" });
    const dir = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const source = try Source.init(arena, "test.xsh", "load?\n");
    var output: std.Io.Writer.Allocating = .init(arena);
    const env: std.process.Environ.Map = .init(arena);
    const compiler = struct {
        fn compile(_: std.mem.Allocator, _: loader.Loaded) error{VerificationFailed}!ModulePreparation {
            return error.VerificationFailed;
        }
    }.compile;
    var program: ir.Program = undefined;
    program.spans = &.{ .{ .start = 0, .end = 4 }, .{ .start = 0, .end = 5 } };
    var machine: Machine = .{
        .arena = arena,
        .heap = heap,
        .p = program,
        .host = .{
            .gpa = heap,
            .io = testing.io,
            .out = &output.writer,
            .err = &output.writer,
            .executable = "zxsh",
            .args = &.{},
            .env = &env,
            .source = source,
            .compile_module = compiler,
        },
    };
    defer machine.frames.deinit(heap);
    defer machine.cleanups.deinit(heap);
    defer if (machine.failure) |active| machine.release(.{ .result_fail = active.result_failure });
    try machine.frames.append(heap, .{
        .func = 0,
        .pc = 0,
        .base = 0,
        .ret_slot = ir.none,
        .call_span = ir.none,
        .cleanup_base = 0,
        .recovery = .{ .slot = 0, .end = 0, .cleanup_base = 0 },
    });
    const cases = [_]struct { name: []const u8, cause: std.Io.Dir.ReadFileAllocError, message: []const u8 }{
        .{ .name = "missing-λ.xsh", .cause = error.FileNotFound, .message = "failed to read module: No such file or directory (os error 2)" },
        .{ .name = "file/child.xsh", .cause = error.NotDir, .message = "failed to read module: NotDir" },
    };
    for (cases) |input| {
        const requested = try std.fs.path.join(arena, &.{ dir, input.name });
        var argument = try machine.ownPath(try heap.dupe(u8, requested));
        errdefer machine.release(argument);
        const loaded = try machine.loadChild(argument.path.bytes, 0);
        machine.store(&argument, .none);
        try testing.expect(loaded == .failure);
        const original = try machine.boxFailure(loaded.failure);
        defer machine.release(original);
        const first = try machine.propagatedFailure(original.result_fail, 0, null);
        defer machine.release(.{ .result_fail = first });
        try machine.cleanups.append(heap, .{ .scope = .{ .label = .{ .bytes = "read plugin", .obj = null } } });
        _ = try machine.returnPropagatedResult(first, 0);
        _ = machine.cleanups.pop();
        const propagated_message = try std.mem.concat(arena, u8, &.{ input.message, " (ctx: read plugin)" });
        try testing.expect(first.detail == .module_read);
        try testing.expectEqual(input.cause, first.detail.module_read.cause);
        try testing.expectEqualStrings(requested, first.detail.module_read.path);
        try testing.expectEqualStrings(propagated_message, (try first.detail.display(arena)).bytes);
        try testing.expectEqualStrings(input.message, (try original.result_fail.detail.display(arena)).bytes);
        try testing.expect(!first.detail.sameMessage(original.result_fail.detail));
        try testing.expect(first.detail.sameMessage(.fromText(propagated_message)));
        const returned = round_trip: {
            var worker_arena: std.heap.ArenaAllocator = .init(heap);
            defer worker_arena.deinit();
            var worker: Machine = .{ .arena = worker_arena.allocator(), .heap = heap, .host = machine.host, .p = machine.p };
            const local = try worker.transferSlot(.{ .result_fail = first }, 0);
            defer worker.release(local);
            try testing.expect(local.result_fail.detail.module_read.path.ptr != first.detail.module_read.path.ptr);
            try testing.expect(local.result_fail.detail.module_read.contextual_message.?.ptr != first.detail.module_read.contextual_message.?.ptr);
            const diagnostic = try WorkerFault.copyFailure(.{ .result_failure = local.result_fail }, arena);
            const read = diagnostic.result_failure.detail.module_read;
            try testing.expect(read.path.ptr != local.result_fail.detail.module_read.path.ptr);
            try testing.expect(read.contextual_message.?.ptr != local.result_fail.detail.module_read.contextual_message.?.ptr);
            try testing.expectEqualStrings(requested, read.path);
            try testing.expectEqual(input.cause, read.cause);
            try testing.expectEqualStrings(propagated_message, read.contextual_message.?);
            break :round_trip try machine.transferSlot(local, 0);
        };
        defer machine.release(returned);
        try testing.expect(returned.result_fail.detail.module_read.path.ptr != first.detail.module_read.path.ptr);
        try testing.expectEqualStrings(propagated_message, (try returned.result_fail.detail.display(arena)).bytes);
        const copy = try machine.propagatedFailure(returned.result_fail, 0, null);
        machine.failure = .{ .result_failure = copy };
        try machine.cleanups.append(heap, .{ .scope = .{ .label = .{ .bytes = "recover", .obj = null } } });
        const captured = try machine.captureFailure();
        _ = machine.cleanups.pop();
        const detail = captured.recoverable.?.detail;
        try testing.expect(detail == .module_read);
        try testing.expectEqual(input.cause, detail.module_read.cause);
        try testing.expectEqualStrings(requested, detail.module_read.path);
        const recovered_message = try std.mem.concat(arena, u8, &.{ propagated_message, " (ctx: recover)" });
        try testing.expectEqualStrings(recovered_message, (try detail.display(arena)).bytes);
        try testing.expect(std.mem.indexOf(u8, captured.rendered.?, recovered_message) != null);
    }
}

test "discarded sqlite failures retain bounded runtime storage" {
    const testing = std.testing;
    var heap = @import("test_heap.zig").init();
    defer _ = heap.deinit();
    var runtime: std.heap.ArenaAllocator = .init(testing.allocator);
    defer runtime.deinit();
    var counted: Counting = .{ .child = heap.allocator() };
    var machine: Machine = .{ .arena = runtime.allocator(), .heap = counted.allocator(), .p = undefined, .host = undefined };
    var capacity: usize = 0;
    var live_bytes: u64 = 0;
    for (0..10000) |i| {
        const detail = try machine.sqliteErrorDetail(sqlite.c.ERROR);
        const result = try machine.databaseFailure("query", .sqlite_engine, detail);
        machine.heap.free(detail);
        const alias = Machine.share(result);
        machine.release(result);
        try testing.expectEqualStrings("sqlite.query: Error code 1: SQL logic error", alias.result_fail.detail.text.bytes);
        machine.release(alias);
        if (i == 99) {
            capacity = runtime.queryCapacity();
            live_bytes = counted.stats.live_bytes;
        }
    }
    try testing.expectEqual(capacity, runtime.queryCapacity());
    try testing.expectEqual(live_bytes, counted.stats.live_bytes);
    try testing.expectEqual(@as(u64, 0), live_bytes);
}

test "sqlite failure allocation cleans up on error" {
    const check = struct {
        fn run(heap: std.mem.Allocator) !void {
            var machine: Machine = .{ .arena = undefined, .heap = heap, .p = undefined, .host = undefined };
            const result = try machine.databaseFailure("query", .sqlite_engine, "bad statement");
            machine.release(result);
        }
    }.run;
    try std.testing.checkAllAllocationFailures(std.testing.allocator, check, .{});
}

test "discarded module failures retain bounded runtime storage" {
    const testing = std.testing;
    var heap = @import("test_heap.zig").init();
    defer _ = heap.deinit();
    var runtime: std.heap.ArenaAllocator = .init(testing.allocator);
    defer runtime.deinit();
    const arena = runtime.allocator();
    var counted: Counting = .{ .child = heap.allocator() };
    const source = try Source.init(arena, "test.xsh", "load?\n");
    var output: std.Io.Writer.Allocating = .init(arena);
    const env: std.process.Environ.Map = .init(arena);
    const compiler = struct {
        fn compile(_: std.mem.Allocator, _: loader.Loaded) error{VerificationFailed}!ModulePreparation {
            return error.VerificationFailed;
        }
    }.compile;
    var machine: Machine = .{
        .arena = arena, .heap = counted.allocator(), .p = undefined,
        .host = .{ .gpa = testing.allocator, .io = testing.io, .out = &output.writer, .err = &output.writer, .executable = "zxsh", .args = &.{}, .env = &env, .source = source, .compile_module = compiler },
    };
    const diagnostics = [_]diag.Diagnostic{.{ .code = "parse.bad", .message = "bad source", .span = .{ .start = 0, .end = 1 }, .label = "" }};
    var capacity: usize = 0;
    var live_bytes: u64 = 0;
    for (0..10000) |i| {
        const loaded = try machine.loadChild("/zxsh-missing-test-module", 0);
        try testing.expect(loaded == .failure);
        const module = try machine.boxFailure(loaded.failure);
        const alias = Machine.share(module);
        machine.release(module);
        try testing.expectEqualStrings("/zxsh-missing-test-module", alias.result_fail.detail.module_read.path);
        try testing.expectEqual(error.FileNotFound, alias.result_fail.detail.module_read.cause);
        machine.release(alias);
        const rejected = try machine.boxFailure(try machine.modulePreparationFailure("plugin.xsh", source, &diagnostics));
        try testing.expectEqualStrings("module `plugin.xsh` failed to parse: test.xsh:1:1: parse.bad: bad source", rejected.result_fail.detail.text.bytes);
        machine.release(rejected);
        if (i == 99) {
            capacity = runtime.queryCapacity();
            live_bytes = counted.stats.live_bytes;
        }
    }
    try testing.expectEqual(capacity, runtime.queryCapacity());
    try testing.expectEqual(live_bytes, counted.stats.live_bytes);
    try testing.expectEqual(@as(u64, 0), live_bytes);
}

test "module failure allocation cleans up on error" {
    const check = struct {
        fn run(heap: std.mem.Allocator) !void {
            var machine: Machine = .{ .arena = undefined, .heap = heap, .p = undefined, .host = undefined };
            const result = try machine.boxFailure(.{ .kind = .module_load, .detail = .{ .module_read = .{ .path = "missing.xsh", .cause = error.FileNotFound, .contextual_message = "context" } } });
            machine.release(result);
        }
    }.run;
    try std.testing.checkAllAllocationFailures(std.testing.allocator, check, .{});
}

const FailureContext = struct { kind: Str, message: ?Str };
const FailureAnnotations = struct { refs: u32, cause: ?Slot, contexts: []FailureContext };

const ResultFailure = struct {
    detail: FailureDetail,
    kind: ResultFailureKind = .validation,
    kind_label: ?[]const u8 = null,
    errno: ?i64 = null,
    origin: ?u32 = null,
    payload_span: ?u32 = null,
    calls: []const ResultCall = &.{},
    traced_completion: bool = false,
    typed: ?*TypedError = null,
    annotations: ?*FailureAnnotations = null,
    typed_string: bool = false,
    typed_null: bool = false,
    recovered_variant: ?ErrorVariantIdentity = null,
    facets: std.EnumSet(ir.ErrorFacet) = .empty,
    cli_stop: ?CliExit = null,
    plan_shutdown: bool = false,
    refs: u32 = 0,
    cleanup_rendered: ?[]const u8 = null,
    owned_module_path: ?Str = null,
    owned_module_context: ?Str = null,

    fn errorVariant(self: *const ResultFailure) ?ErrorVariantIdentity {
        if (self.typed) |value| return .{ .family = value.family, .variant = value.variant };
        return self.recovered_variant;
    }

    fn kindName(self: *const ResultFailure) []const u8 {
        return self.kind_label orelse self.kind.name();
    }
};

const TypedError = struct { refs: u32, family: ir.Type, variant: u32, fields: []Slot, contextual_message: ?Str = null };
const StreamCursor = struct {
    refs: u32,
    origin: u32,
    /// Intrusive worklist link, used only once the last reference is released.
    release_next: ?*StreamCursor = null,
    remaining: ?u64 = null,
    finished: bool = false,
    source: union(enum) {
        producer: struct {
            function: u32,
            slots: []Slot,
            argument_slots: u32,
            pc: u32 = 0,
            delegated: bool = false,
            cleanups: std.ArrayList(Cleanup) = .empty,
        },
        file_lines: *FileLines,
        process_lines: *ProcessLines,
        directory: *DirectoryEntries,
        directory_snapshot: struct { entries: *ListObj, next: usize = 0 },
        archive: *ArchiveEntries,
        /// A stream that crossed into a multi-worker par-map stage; pulling
        /// it fails, as the stream belongs to another evaluator.
        foreign,
    },
};

const ArchiveEntries = struct {
    listing: archive_list.Listing,
    fields: []const ir.types.Field,
    kind: ir.Type,
    failure: ir.Type,
    format: archive_list.Format,
};

const DirectoryEntries = struct {
    source: union(enum) {
        children: *std.c.DIR,
        walk: struct { root: Root, walker: file_walk.Walker, pending_root: ?Machine.HostStat = null },
        single: Machine.HostStat,
        closed,
    },
    path: []u8,
    fields: []const ir.types.Field,
    stat: bool,
    extensions: ?*ListObj = null,
    every_kind: bool = false,
};

/// The child of a `run.stream --text` and the stdout it has not yet split
/// into lines. `child` is null once the child has been reaped.
const ProcessLines = struct {
    relay: Relay,
    owner: *Machine,
    cursor: *StreamCursor,
    node: std.DoublyLinkedList.Node = .{},
    hook_owned: bool,
    child: ?process.Child,
    stdout: ?std.Io.File,
    foreground: ?std.Io.File,
    name: []u8,
    pending: std.ArrayList(u8) = .empty,
    start: usize = 0,
    captured: usize = 0,
    /// `run.stream --bytes`: each pull yields the next stdout chunk.
    bytes: bool = false,
    /// A failed exit XSH reports on the pull after the final unterminated line.
    deferred: ?process.Term = null,
};

const FileLines = struct {
    binary: bool = false,
    reader: std.Io.File.Reader,
    buffer: [4096]u8,
};

const ResultCall = struct { func: u32, span: u32 };

const ProcessStatus = union(enum) { exited: u32, signal: u32, exec };

test "error annotations release on allocation failure and transfer" {
    const check = struct {
        fn run(heap: std.mem.Allocator) !void {
            var machine: Machine = .{ .arena = heap, .heap = heap, .host = undefined, .p = undefined };
            const original = try machine.failureValue("outer", null, 0);
            defer machine.release(original);
            const cause = try machine.failureValue("inner", null, 0);
            defer machine.release(cause);
            const attached = Slot{ .result_fail = try machine.annotateFailure(original.result_fail, cause, null, null) };
            defer machine.release(attached);
            const decorated = Slot{ .result_fail = try machine.annotateFailure(attached.result_fail, null, .{ .bytes = "stage", .obj = null }, .{ .bytes = "detail", .obj = null }) };
            defer machine.release(decorated);
            const alias = Machine.share(decorated);
            defer machine.release(alias);
            const copied = try machine.transferSlot(decorated, 0);
            defer machine.release(copied);
            try std.testing.expect(valuesEqual(alias, copied));
            var fault_arena: std.heap.ArenaAllocator = .init(heap);
            defer fault_arena.deinit();
            const fault = try WorkerFault.copyFailure(.{ .result_failure = decorated.result_fail }, fault_arena.allocator());
            try std.testing.expect(fault == .result_failure);
            const metadata = fault.result_failure.annotations.?;
            try std.testing.expect(metadata != decorated.result_fail.annotations.?);
            try std.testing.expect(metadata.cause.?.result_fail != decorated.result_fail.annotations.?.cause.?.result_fail);
            try std.testing.expect(annotationsEqual(metadata, decorated.result_fail.annotations));
            try std.testing.expectEqualStrings("outer", original.result_fail.detail.text.bytes);
            try std.testing.expectEqualStrings("outer (stage: detail)", decorated.result_fail.detail.text.bytes);
        }
    }.run;
    try std.testing.checkAllAllocationFailures(std.testing.allocator, check, .{});
}

test "command and status retain their runtime identities" {
    const testing = std.testing;
    var program: ir.Program = undefined;
    program.types = &.{};
    var machine: Machine = .{ .arena = testing.allocator, .heap = testing.allocator, .host = undefined, .p = program };
    var list: ListObj = .{ .refs = 1, .items = .empty };
    try testing.expect(!machine.holds(.{ .list = &list }, .command));
    try testing.expect(!machine.holds(.{ .int = 0 }, .process_status));
    const plan = Slot{ .command = try machine.newList(&.{}, 0) };
    try testing.expect(machine.holds(plan, .command));
    try testing.expect(!machine.holds(plan, .int));
    const copied = Machine.share(plan);
    const transferred = try machine.transferSlot(plan, 0);
    machine.release(plan);
    try testing.expect(machine.holds(copied, .command));
    try testing.expect(machine.holds(transferred, .command));
    machine.release(copied);
    machine.release(transferred);
    const status: Slot = .{ .process_status = .{ .exited = 0 } };
    try testing.expect(machine.holds(status, .process_status));
    try testing.expect(!machine.holds(status, .int));
    const moved = try machine.transferSlot(status, 0);
    try testing.expect(machine.holds(moved, .process_status));
}

const Slot = union(enum) {
    none,
    unit,
    result_ok: ?*ResultSuccess,
    result_fail: *ResultFailure,
    typed_error: *TypedError,
    stream: *StreamCursor,
    int: i64,
    process_status: ProcessStatus,
    command: *ListObj,
    tag: struct { declaration: ir.Type, ordinal: i64, payload: ?*ListObj = null },
    float: f64,
    duration: u64,
    boolean: bool,
    str: Str,
    bytes: Str,
    path: Str,
    regex: Str,
    database: *Database,
    ssh_session: *SshSession,
    net_job: *NetJobs.Job,
    fs_root: *FsRoot,
    process_handle: *ProcessHandle,
    fs_lock: FsLock,
    module_handle: *ChildModule,
    module_callable: struct { child: *ChildModule, ty: ir.Type, export_index: u32 },
    function_ref: u32,
    pure_handle: u32,
    proc_handle: u32,
    list: *ListObj,
    set: *ListObj,
    map: *ListObj,
    record: *RecordObj,
};

fn cleanupCarriesResource(failure: CleanupFailure) bool {
    if (failure.result) |result| if (carriesResource(.{ .result_fail = result })) return true;
    if (failure.recoverable) |captured| return errorCarriesResource(captured.typed, captured.annotations);
    return false;
}

fn errorCarriesResource(typed: ?*TypedError, annotations: ?*FailureAnnotations) bool {
    if (typed) |payload| if (carriesResource(.{ .typed_error = payload })) return true;
    if (annotations) |notes| if (notes.cause) |cause| return carriesResource(cause);
    return false;
}

fn carriesResource(value: Slot) bool {
    const children = switch (value) {
        .stream, .process_handle, .net_job => return true,
        .result_ok => |ok| return if (ok) |payload| carriesResource(payload.value) else false,
        .result_fail => |failure| return errorCarriesResource(failure.typed, failure.annotations),
        .typed_error => |typed| typed.fields,
        .list, .map, .set => |list| list.items.items,
        .record => |record| record.values,
        else => return false,
    };
    for (children) |child| if (carriesResource(child)) return true;
    return false;
}

fn mapKeyLess(_: void, lhs: Slot, rhs: Slot) bool {
    if (lhs == .bytes) return std.mem.order(u8, lhs.bytes.bytes, rhs.bytes.bytes) == .lt;
    return orderValues(lhs, rhs) == .lt;
}

// The caller frees the returned indices with heap; entries remain borrowed.
fn sortedMapIndices(heap: std.mem.Allocator, entries: []const Slot) error{OutOfMemory}![]usize {
    const indices = try heap.alloc(usize, entries.len / 2);
    for (indices, 0..) |*index, i| index.* = i;
    const Sort = struct {
        fn less(items: []const Slot, a: usize, b: usize) bool {
            return mapKeyLess({}, items[a * 2], items[b * 2]);
        }
    };
    std.mem.sort(usize, indices, entries, Sort.less);
    return indices;
}

fn sortKeyLess(descending: bool, lhs: Slot, rhs: Slot) bool {
    const ordering = sortKeyOrder(lhs, rhs);
    return if (descending) ordering == .gt else ordering == .lt;
}

const SortIndices = struct {
    keys: []const Slot,
    descending: bool,

    fn less(context: SortIndices, left: usize, right: usize) bool {
        const order = sortKeyOrder(context.keys[left], context.keys[right]);
        if (order == .eq) return left < right;
        return if (context.descending) order == .gt else order == .lt;
    }
};

fn orderValues(lhs: Slot, rhs: Slot) std.math.Order {
    return switch (lhs) {
        .int => |value| std.math.order(value, rhs.int),
        .duration => |value| std.math.order(value, rhs.duration),
        .str => |value| std.mem.order(u8, value.bytes, rhs.str.bytes),
        .boolean => |value| std.math.order(@intFromBool(value), @intFromBool(rhs.boolean)),
        .path => |value| std.mem.order(u8, value.bytes, rhs.path.bytes),
        else => unreachable,
    };
}

fn extremaOrder(left: Slot, right: Slot) std.math.Order {
    if (std.meta.activeTag(left) == std.meta.activeTag(right)) {
        switch (left) {
            .int, .duration, .str, .boolean, .path => return orderValues(left, right),
            .float => |a| {
                const b = right.float;
                if (a < b) return .lt;
                if (a > b) return .gt;
                return .eq;
            },
            .record => |record| return recordExtremaOrder(record, right.record),
            else => {},
        }
    }
    return sortKeyOrder(left, right);
}

fn recordExtremaOrder(left: *const RecordObj, right: *const RecordObj) std.math.Order {
    const common = @min(left.names.len, right.names.len);
    for (0..common) |index| {
        const name_order = std.mem.order(u8, left.names[index].name, right.names[index].name);
        if (name_order != .eq) return name_order;
        const value_order = extremaOrder(left.values[index], right.values[index]);
        if (value_order != .eq) return value_order;
    }
    return std.math.order(left.names.len, right.names.len);
}

fn sortKeyOrder(left: Slot, right: Slot) std.math.Order {
    if (std.meta.activeTag(left) == std.meta.activeTag(right)) {
        switch (left) {
            .int, .path, .boolean, .str => return orderValues(left, right),
            .record => |record| return recordSortOrder(record, right.record),
            else => {},
        }
    }
    return std.mem.order(u8, slotTypeName(left), slotTypeName(right));
}

fn setKeyOrder(left: Slot, right: Slot) std.math.Order {
    if (left == .bytes) return std.mem.order(u8, left.bytes.bytes, right.bytes.bytes);
    return orderValues(left, right);
}

fn setKeyLess(_: void, left: Slot, right: Slot) bool {
    return setKeyOrder(left, right) == .lt;
}

fn recordSortOrder(left: *const RecordObj, right: *const RecordObj) std.math.Order {
    const common = @min(left.names.len, right.names.len);
    for (0..common) |index| {
        const name_order = std.mem.order(u8, left.names[index].name, right.names[index].name);
        if (name_order != .eq) return name_order;
        const a = left.values[index];
        const b = right.values[index];
        const value_order = sortKeyOrder(a, b);
        if (value_order != .eq) return value_order;
    }
    return std.math.order(left.names.len, right.names.len);
}

fn slotTypeName(slot: Slot) []const u8 {
    return switch (slot) {
        .none => "Null", .unit => "Unit", .int => "Int", .tag => "Tag", .float => "Float", .duration => "Duration",
        .boolean => "Bool", .str => "Str", .bytes => "Bytes", .path => "Path",
        .regex => "Regex", .database => "SqliteDb", .ssh_session => "SshSession", .net_job => "NetJob", .fs_root => "FsRoot", .fs_lock => "FsLock", .process_handle => "ProcessHandle", .command => "Command", .process_status => "Status", .module_handle => "Module", .list => "List", .set => "Set", .map => "Map", .record => "Record",
        .result_ok, .result_fail => "Result",
        .typed_error => "Error",
        .function_ref, .module_callable => "callable",
        .pure_handle => "Pure",
        .proc_handle => "Proc",
        .stream => "Stream",
    };
}

const Recovery = struct { slot: u32, end: u32, cleanup_base: usize, span: u32 = ir.none, retry: bool = false, preserve_origin: bool = false, outer: ?u32 = null };

const Frame = struct {
    func: u32,
    /// Offset of this frame's slots in the machine's value stack.
    base: u32,
    pc: u32,
    ret_slot: u32,
    /// Span index of the call that created this frame.
    call_span: u32,
    observes_result: bool = false,
    boxes_unit: bool = false,
    completes_as_result: bool = false,
    wraps_proc_result: bool = false,
    cleanup_base: usize,
    stream: ?*StreamCursor = null,
    machine_depth: u32 = 1,
    stream_close_action: ?usize = null,
    recovery: ?Recovery = null,
};

const SavedEnvironment = struct { previous: ?std.process.Environ.Map, parallel_depth: usize };

const SavedCwd = struct { previous: []const u8 };

const ScopedTempdir = struct { path: []u8, span: u32 };

const ScopeFailure = struct { kind: ResultFailureKind, message: []const u8 };

const HostPath = struct {
    bytes: []const u8,
    owned: ?[]u8 = null,

    fn deinit(self: HostPath, heap: std.mem.Allocator) void {
        if (self.owned) |bytes| heap.free(bytes);
    }
};

const Deadline = struct { when: std.Io.Clock.Timestamp, scope: ?Within };

const Within = struct {
    millis: u64,
    owner: usize,
    base: usize,
    action: ?usize,
    recovery: ?Recovery,
    recovery_depth: usize,
    end: u32,
    slot: u32,
    span: u32,
};

const OwnedResource = struct {
    value: Slot,
    next: ?*OwnedResource,
};

const BlockScope = struct {
    label: ?Str = null,
    hosts: ?*OwnedResource = null,
};

const Cleanup = union(enum) {
    within,
    context: u32,
    scope: BlockScope,
    parallel_item: i64,
    resource: struct { value: Slot, span: u32 },
    environment: *SavedEnvironment,
    cwd: *SavedCwd,
    tempdir: *ScopedTempdir,
    action: u32,
    error_action: u32,
    stream: *StreamCursor,
};

const ArithmeticFailure = enum { division_by_zero, overflow, duration_overflow, duration_underflow, duration_negative_factor, duration_divisor, duration_quotient };

fn arithmeticDescription(kind: ArithmeticFailure) struct { []const u8, []const u8 } {
    return switch (kind) {
        .division_by_zero => .{ "division by zero", "division-by-zero" },
        .overflow => .{ "integer overflow", "integer-overflow" },
        .duration_overflow => .{ "Duration arithmetic exceeds representable milliseconds", "duration-overflow" },
        .duration_underflow => .{ "Duration subtraction would be negative", "duration-underflow" },
        .duration_negative_factor => .{ "Duration multiplier must be nonnegative", "duration-negative-factor" },
        .duration_divisor => .{ "Duration divisor must be positive", "division-by-zero" },
        .duration_quotient => .{ "Duration interval count exceeds Int", "integer-overflow" },
    };
}

const PropagatedError = struct { kind: []const u8, message: []const u8, span: u32 };

const Propagation = struct {
    kind: union(enum) { ordinary: ResultFailureKind, runtime: []const u8 },
    message: []const u8,
    span: u32,
    result_call_span: ?u32 = null,

    fn kindName(self: Propagation) []const u8 {
        return switch (self.kind) {
            .ordinary => |kind| kind.name(),
            .runtime => |kind| kind,
        };
    }
};

const Failure = union(enum) {
    arithmetic: struct { kind: ArithmeticFailure, span: u32 },
    stream_stage: u32,
    stream_jobs: u32,
    reduce_mode: u32,
    reduce_jobs: u32,
    map_index: struct { span: u32, message: []const u8 },
    reduce_type: struct { span: u32, message: []const u8 },
    adapter_error: PropagatedError,
    shape_capacity: struct { kind: enum { range, repeat }, span: u32 },
    uint_conversion: struct { span: u32, mode: u32 },
    uint_schema: u32,
    membership_key: u32,
    uint_list: struct { span: u32, optional: bool },
    uint_record: struct { span: u32, message: u32 },
    exit_status: struct { code: []const u8, span: u32 },
    abort: struct { status: u8, span: u32 },
    runtime_error: struct { kind: []const u8, message: []const u8, span: u32 },
    nul_path: struct { span: u32 },
    assertion: struct { info: u32, span: u32 },
    command: struct { kind: Command, argv: []const []const u8, span: u32 },
    /// A process failure XSH reports without the command line, such as a
    /// timeout or an overflowing capture.
    process: struct { kind: []const u8, message: []const u8, span: u32 },
    /// A `run.stream` child that exited nonzero, reported where the stream
    /// was started.
    stream_exit: struct { name: []const u8, code: u32, span: u32 },
    stack_overflow: struct { span: u32, callee: u32 },
    /// A call found a global it captures uninitialized.
    uninitialized: struct { global: u32, span: u32 },
    index: struct { index: i64, span: u32 },
    /// `list[index]` outside the list.
    list_index: struct { span: u32 },
    missing_field: struct { name: []const u8, span: u32 },
    /// A value the checker proved present was null: a zxsh defect.
    null_unwrapped: struct { span: u32 },
    /// `test.skip` or `test.fail` ended the running test.
    test_stop: struct { skip: bool, message: []const u8 },
    /// `test.expect` found the script's status or output not as required.
    expectation: struct { message: []const u8, span: u32 },
    nested_refusal: []const u8,
    dynamic_unsupported: struct { message: []const u8, span: u32 },
    main_dispatch: struct { span: u32 },
    call_argument_type: struct { span: u32, found: []const u8, expected: ?ir.Type },
    call_arity: struct { span: u32, required: u32, fixed: u32, rest: bool, found: usize },
    /// An `Err` propagated with `?` to the script. `span` is where it arose;
    /// `span + 1` is the `?`.
    propagated: Propagation,
    stream_producer: struct { kind: []const u8, message: ?[]const u8, span: u32, variant: ErrorVariantIdentity, typed: ?*TypedError = null },
    result_failure: *ResultFailure,
    worker_fault: *const WorkerFault,
    rendered: []const u8,
    cli_stop: CliStop,

    const Command = union(enum) {
        exited: u32,
        signal: u8,
        not_found,
        exec_format,
        not_executable: NotExecutable,
        spawn: anyerror,
    };

    const NotExecutable = enum {
        path,
        search,

        fn message(reason: NotExecutable) []const u8 {
            return switch (reason) {
                .path => "path is not an executable file",
                .search => "executable was found but is not executable",
            };
        }
    };
};

const WorkerFault = struct {
    failure: Failure,
    item: usize,
    /// The program source belongs to the parent for the duration of the run.
    source: Source,
    crossed_call: bool,
    call_span: u32,
    assertion_body: []const u8 = "",
    overflow_calls: []const u32 = &.{},
    identity: []const u8,

    fn copy(self: WorkerFault, arena: std.mem.Allocator) error{OutOfMemory}!*const WorkerFault {
        const fault = try arena.create(WorkerFault);
        fault.* = self;
        fault.failure = try copyFailure(self.failure, arena);
        fault.assertion_body = try arena.dupe(u8, self.assertion_body);
        fault.overflow_calls = try arena.dupe(u32, self.overflow_calls);
        fault.identity = try arena.dupe(u8, self.identity);
        return fault;
    }

    fn copyFailure(failure: Failure, arena: std.mem.Allocator) error{OutOfMemory}!Failure {
        return switch (failure) {
            inline .map_index, .reduce_type, .dynamic_unsupported => |payload, tag| blk: {
                var copy_payload = payload;
                copy_payload.message = try arena.dupe(u8, payload.message);
                break :blk @unionInit(Failure, @tagName(tag), copy_payload);
            },
            inline .adapter_error, .runtime_error, .process => |payload, tag| blk: {
                var copy_payload = payload;
                copy_payload.kind = try arena.dupe(u8, payload.kind);
                copy_payload.message = try arena.dupe(u8, payload.message);
                break :blk @unionInit(Failure, @tagName(tag), copy_payload);
            },
            .propagated => |payload| blk: {
                var copy_payload = payload;
                if (payload.kind == .runtime) copy_payload.kind = .{ .runtime = try arena.dupe(u8, payload.kind.runtime) };
                copy_payload.message = try arena.dupe(u8, payload.message);
                break :blk .{ .propagated = copy_payload };
            },
            .missing_field => |payload| .{ .missing_field = .{ .name = try arena.dupe(u8, payload.name), .span = payload.span } },
            .result_failure => |result| blk: {
                var copier: Machine = .{ .arena = arena, .heap = arena, .host = undefined, .p = undefined };
                const annotations = if (result.annotations) |metadata| copier.transferAnnotations(metadata, 0) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    // Transferring an annotation copies values without I/O.
                    error.WriteFailed, error.Canceled => unreachable,
                    error.Failed => break :blk .{ .dynamic_unsupported = .{ .message = "sharing a resource in an error from a parallel worker is not supported by zxsh yet", .span = if (result.origin) |origin| origin - 1 else 0 } },
                } else null;
                const kept = try arena.create(ResultFailure);
                kept.* = result.*;
                kept.detail = switch (result.detail) {
                    .text => |value| .fromText(try arena.dupe(u8, value.bytes)),
                    .module_read => |read| .{ .module_read = try read.copy(arena) },
                };
                if (result.kind_label) |label| kept.kind_label = try arena.dupe(u8, label);
                if (result.cleanup_rendered) |rendered| kept.cleanup_rendered = try arena.dupe(u8, rendered);
                kept.calls = try arena.dupe(ResultCall, result.calls);
                kept.recovered_variant = result.errorVariant();
                kept.typed = null;
                kept.annotations = annotations;
                kept.owned_module_path = null;
                kept.owned_module_context = null;
                kept.refs = 0;
                break :blk .{ .result_failure = kept };
            },
            .rendered => |rendered| .{ .rendered = try arena.dupe(u8, rendered) },
            .cli_stop => |stop| .{ .cli_stop = .{ .exit = stop.exit, .message = try arena.dupe(u8, stop.message), .rendered = try arena.dupe(u8, stop.rendered) } },
            .command => |command| blk: {
                const argv = try arena.alloc([]const u8, command.argv.len);
                for (argv, command.argv) |*dst, arg| dst.* = try arena.dupe(u8, arg);
                break :blk .{ .command = .{ .argv = argv, .kind = command.kind, .span = command.span } };
            },
            .stream_exit => |failure_exit| .{ .stream_exit = .{ .name = try arena.dupe(u8, failure_exit.name), .code = failure_exit.code, .span = failure_exit.span } },
            .expectation => |expectation| .{ .expectation = .{ .message = try arena.dupe(u8, expectation.message), .span = expectation.span } },
            .nested_refusal => |stderr| .{ .nested_refusal = try arena.dupe(u8, stderr) },
            .test_stop, .call_argument_type, .exit_status, .stream_producer, .worker_fault => unreachable,
            else => failure,
        };
    }
};

const CliExit = union(enum) { help, usage: u8 };

const CliStop = struct {
    exit: CliExit,
    message: []const u8,
    rendered: []const u8,

    fn of(arena: std.mem.Allocator, exit: CliExit, failure: *const ResultFailure, rendered: []const u8) error{OutOfMemory}!CliStop {
        const message = try arena.dupe(u8, (try failure.detail.display(arena)).bytes);
        return .{ .exit = exit, .message = message, .rendered = rendered };
    }
};

const RecoverableError = struct {
    cli_stop: ?CliExit = null,
    detail: FailureDetail,
    annotations: ?*FailureAnnotations = null,
    error_variant: ?ErrorVariantIdentity = null,
    typed: ?*TypedError = null,
    kind: ResultFailureKind = .validation,
    label: ?[]const u8 = null,
    errno: ?i64 = null,
    origin: ?u32 = null,
    payload_span: ?u32 = null,
    cleanup_rendered: ?[]const u8 = null,
    facets: std.EnumSet(ir.ErrorFacet) = .empty,
};

const CleanupFailure = struct {
    failure: Failure,
    rendered: ?[]const u8,
    secondary: []const u8,
    identity: []const u8,
    recoverable: ?RecoverableError = null,
    observed_error: ?RecoverableError = null,
    /// A deferred action's own Result failure, holding one reference that
    /// `releaseCapturedPayload` drops.
    result: ?*ResultFailure = null,
    from_stream_close: bool = false,
};

const ScopeLeave = struct {
    value: u32,
    result: u32,
    transfer: bool,
};

const Step = union(enum) {
    next,
    scope: ScopeLeave,
    returned: Slot,
    halt: u8,
    exit: struct { status: u8, span: u32 },
    action_end: u32,
    yielded: Slot,
};

const Unwind = struct {
    owner: usize,
    base: usize,
    mode: union(enum) {
        scope: ScopeLeave,
        returned: Slot,
        convert: struct { failure: CleanupFailure, observed: ?RecoverableError = null },
        fatal: CleanupFailure,
        recovered: CleanupFailure,
        captured_result: ?u32,
        timed_out: ?Within,
        action_failure: struct { target: usize, failure: CleanupFailure },
        halt: u8,
        exit: u8,
    },
    active: bool = false,
    cleanup: bool = false,
    scope_prepared: bool = false,
    saved_pc: u32 = 0,
    action_temps: ir.Range = .{ .start = 0, .len = 0 },
    action_base: usize = 0,
    failure: ?CleanupFailure = null,
};

/// File-read and timestamp-copy cancellation is returned to the host.
pub const Error = error{ OutOfMemory, WriteFailed, Canceled };

/// Runs the program and returns the script's exit status.
pub fn run(arena: std.mem.Allocator, host: Host, p: ir.Program) Error!u8 {
    var cli_values: []const cli.Value = &.{};
    var selected: u32 = 0;
    if (p.cli) |params| switch (try cli.route(arena, params, p.cli_entries, p.cli_description, host.source.path, host.args, host.out, host.err)) {
        .status => |status| return status,
        .selected => |choice| {
            selected = choice.index;
            const values = try arena.alloc(cli.Value, params.len);
            @memset(values, .missing);
            const range = p.cli_entries[selected].params;
            @memcpy(values[range.start..range.end()], choice.values);
            cli_values = values;
        },
    };
    var counting: Counting = .{ .child = host.gpa };
    defer if (host.stats) |stats| {
        stats.* = counting.stats;
    };
    var environment: Environment = .{ .base = host.env };
    defer environment.deinit();
    var execution_host = host;
    execution_host.environment = &environment;
    var m: Machine = .{ .arena = arena, .heap = counting.allocator(), .host = execution_host, .p = p, .cli_values = cli_values, .cli_selected = selected };
    defer m.deinit();
    const status = m.execute() catch |err| switch (err) {
        error.Failed => {
            const stopped: ?CliStop = switch (m.failure.?) {
                .cli_stop => |stop| stop,
                .result_failure => |failure| if (failure.cli_stop) |exit| try CliStop.of(arena, exit, failure, "") else null,
                else => null,
            };
            if (stopped) |stop| {
                const writer = switch (stop.exit) {
                    .help => host.out,
                    .usage => host.err,
                };
                switch (stop.exit) {
                    .help => try writer.writeAll(stop.message),
                    .usage => try cli_schema.writeUsageDiagnostic(writer, stop.message),
                }
                try writer.writeByte('\n');
                try host.out.flush();
                try host.err.flush();
                return switch (stop.exit) {
                    .help => 0,
                    .usage => |status| status,
                };
            }
            try host.out.flush();
            try host.err.writeAll(try m.renderFailure());
            try host.err.flush();
            return if (m.failure.? == .null_unwrapped) 70 else if (m.failure.? == .dynamic_unsupported) 2 else 3;
        },
        else => |other| return other,
    };
    try host.out.flush();
    try host.err.flush();
    return status;
}

pub const TestOutcome = union(enum) {
    passed,
    timed_out: std.Io.Duration,
    /// The failure report went to the host's stderr.
    failed,
    skipped: []const u8,
};

/// Runs one test of a verified program in a fresh machine: the module's
/// top level, then the test. Output goes to the host's writers.
pub fn runTest(arena: std.mem.Allocator, host: Host, p: ir.Program, test_fn: u32, name: []const u8) Error!TestOutcome {
    var counting: Counting = .{ .child = host.gpa };
    var environment: Environment = .{ .base = host.env };
    defer environment.deinit();
    var execution_host = host;
    execution_host.environment = &environment;
    var m: Machine = .{ .arena = arena, .heap = counting.allocator(), .host = execution_host, .p = p };
    defer m.deinit();
    m.executeTest(test_fn, name) catch |err| switch (err) {
        error.Failed => {
            if (host.scripts) |scripts| if (scripts.clock) |clock| if (clock.expired.load(.acquire)) {
                try host.out.flush();
                try host.err.flush();
                return .{ .timed_out = clock.limit().? };
            };
            const failure = m.failure.?;
            if (failure == .test_stop and failure.test_stop.skip) {
                try host.out.flush();
                try host.err.flush();
                return .{ .skipped = failure.test_stop.message };
            }
            if (failure == .result_failure and std.mem.eql(u8, failure.result_failure.kindName(), "test-skip")) {
                try host.out.flush();
                try host.err.flush();
                return .{ .skipped = (try failure.result_failure.detail.display(arena)).bytes };
            }
            try host.out.flush();
            try host.err.writeAll(try m.renderFailure());
            try host.err.flush();
            return .failed;
        },
        else => |other| return other,
    };
    try host.out.flush();
    try host.err.flush();
    if (host.scripts) |scripts| if (scripts.clock) |clock| if (clock.expired.load(.acquire)) {
        return .{ .timed_out = clock.limit().? };
    };
    return .passed;
}

const ChildModule = struct {
    arena_state: std.heap.ArenaAllocator,
    path: []const u8,
    fingerprint: [32]u8,
    machine: *Machine,
    refs: usize = 1,

    fn exportIndex(self: *const ChildModule, name: []const u8) ?u32 {
        for (self.machine.p.exports, 0..) |entry, index| {
            if (std.mem.eql(u8, entry.name, name)) return @intCast(index);
        }
        return null;
    }
};

const module_cache_limit = 16;

/// Nested-script records outlive a worker's arena, so a par-map worker adds
/// them in the arena of the machine that started its stage, one worker at
/// a time; a worker also runs its nested scripts one at a time, since the
/// test clock tracks a single child.
var worker_records_lock: std.Io.Mutex = .init;

const ParallelAllocator = struct {
    child: std.mem.Allocator,
    mutex: std.Io.Mutex = .init,

    // Raw worker threads need OS futexes even when the host uses evented I/O.
    const sync_io = std.Io.Threaded.global_single_threaded.io();

    fn allocator(self: *ParallelAllocator) std.mem.Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };
    }

    fn alloc(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, address: usize) ?[*]u8 {
        const self: *ParallelAllocator = @ptrCast(@alignCast(ctx));
        self.mutex.lockUncancelable(sync_io);
        defer self.mutex.unlock(sync_io);
        return self.child.rawAlloc(len, alignment, address);
    }

    fn resize(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, len: usize, address: usize) bool {
        const self: *ParallelAllocator = @ptrCast(@alignCast(ctx));
        self.mutex.lockUncancelable(sync_io);
        defer self.mutex.unlock(sync_io);
        return self.child.rawResize(memory, alignment, len, address);
    }

    fn remap(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, len: usize, address: usize) ?[*]u8 {
        const self: *ParallelAllocator = @ptrCast(@alignCast(ctx));
        self.mutex.lockUncancelable(sync_io);
        defer self.mutex.unlock(sync_io);
        return self.child.rawRemap(memory, alignment, len, address);
    }

    fn free(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, address: usize) void {
        const self: *ParallelAllocator = @ptrCast(@alignCast(ctx));
        self.mutex.lockUncancelable(sync_io);
        defer self.mutex.unlock(sync_io);
        self.child.rawFree(memory, alignment, address);
    }
};

const ParallelStop = struct {
    const running = std.math.maxInt(usize);
    const Reason = enum { failure, control_transfer };

    next: std.atomic.Value(usize) = .init(0),
    cutoff: std.atomic.Value(usize) = .init(running),
    canceled: std.atomic.Value(bool) = .init(false),

    fn claim(self: *ParallelStop, len: usize) ?usize {
        const index = self.next.fetchAdd(1, .monotonic);
        if (index >= len or self.cutoff.load(.acquire) != running) return null;
        return index;
    }

    // Only independently completed items report. A worker stopped at a
    // checkpoint does not compete, regardless of its input index.
    fn report(self: *ParallelStop, index: usize, reason: Reason) void {
        if (reason == .failure) self.canceled.store(true, .release);
        _ = self.cutoff.fetchMin(index, .acq_rel);
    }
};

fn uintListMessage(optional: bool) []const u8 {
    return if (optional) "value violates UInt constraint in List[UInt?]" else "value violates UInt constraint in List[UInt]";
}

fn parallelWorkerCount(jobs: u64, items: usize) usize {
    return @intCast(@min(jobs, items));
}

test "par-map bounds workers and arbitrates independently reported failures by input index" {
    const testing = std.testing;
    try testing.expectEqual(@as(usize, 2), parallelWorkerCount(2, 100));
    try testing.expectEqual(@as(usize, 3), parallelWorkerCount(100, 3));
    try testing.expectEqual(@as(usize, 0), parallelWorkerCount(2, 0));

    for ([_][2]usize{ .{ 0, 1 }, .{ 1, 0 } }) |completion_order| {
        var stop: ParallelStop = .{};
        try testing.expectEqual(@as(?usize, 0), stop.claim(3));
        try testing.expectEqual(@as(?usize, 1), stop.claim(3));
        stop.report(completion_order[0], .failure);
        try testing.expect(stop.canceled.load(.acquire));
        try testing.expectEqual(@as(?usize, null), stop.claim(3));
        // The other callback had already failed before noticing the stop.
        stop.report(completion_order[1], .failure);
        try testing.expectEqual(@as(usize, 0), stop.cutoff.load(.acquire));
    }
}

const ParallelStage = struct {
    parent: *const Machine,
    slots: []const Slot,
    input: []const Slot,
    output: []Slot,
    function: u32,
    span: u32,
    stop: ParallelStop = .{},
};

const ParallelWorker = struct {
    stage: *ParallelStage,
    arena: std.heap.ArenaAllocator,
    machine: Machine,
    diagnostics: std.Io.Writer.Allocating = undefined,
    output: std.Io.Writer.Allocating = undefined,
    index: usize = 0,
    failure: ?(Error || error{Failed}) = null,
    canceled: bool = false,
    transferred: bool = false,
    propagated: bool = false,
    control: ?Slot = null,

    environment: Environment,

    fn run(worker: *ParallelWorker) void {
        const stage = worker.stage;
        const machine = &worker.machine;
        machine.arena = worker.arena.allocator();
        machine.parallel_worker = worker;
        machine.host.environment = &worker.environment;
        var threaded: std.Io.Threaded = .init_single_threaded;
        machine.host.io = threaded.io();
        machine.host.gpa = machine.heap;
        worker.diagnostics = .init(machine.arena);
        worker.output = .init(machine.arena);
        if (!machine.shares_resources) {
            machine.host.out = &worker.output.writer;
            machine.host.err = &worker.diagnostics.writer;
        }
        const f = machine.p.functions[stage.function];
        const captures = f.worker_slots.?;
        const slots = machine.p.extra[captures.start..captures.end()];
        while (true) {
            worker.index = stage.stop.claim(stage.input.len) orelse return;
            worker.runItem(slots) catch |err| {
                if (worker.canceled) return;
                worker.failure = err;
                stage.stop.report(worker.index, .failure);
                return;
            };
            if (worker.canceled) return;
            if (worker.transferred) {
                stage.stop.report(worker.index, if (worker.propagated or worker.control.? == .result_fail) .failure else .control_transfer);
                return;
            }
        }
    }

    fn runItem(worker: *ParallelWorker, slots: []const u32) (Error || error{Failed})!void {
        const stage = worker.stage;
        const machine = &worker.machine;
        try machine.newFrame(stage.function, ir.none, stage.span);
        const dst = machine.slotsOf(machine.frames.items[0]);
        dst[slots[0]] = try machine.transferSlot(stage.input[worker.index], stage.span);
        for (slots[1..]) |slot| dst[slot] = try machine.transferSlot(stage.slots[slot], stage.span);
        _ = try machine.drive();
        if (machine.host.scripts) |scripts| if (scripts.clock) |clock| if (clock.expired.load(.acquire)) {
            if (machine.returned) |value| machine.release(value);
            machine.returned = null;
            return machine.failTestDeadline(clock);
        };
        if (worker.canceled) {
            if (machine.returned) |value| machine.release(value);
            machine.returned = null;
            return;
        }
        if (worker.transferred) {
            worker.control = machine.returned.?;
        } else {
            stage.output[worker.index] = machine.returned.?;
        }
        machine.returned = null;
    }
};

const Machine = struct {
    cwd: []const u8 = ".",
    process_cwd: []const u8 = ".",
    executable_cache: std.StringHashMapUnmanaged([:0]const u8) = .empty,
    scope_failure: ?ScopeFailure = null,
    owned_hosts: usize = 0,
    arena: std.mem.Allocator,
    heap: std.mem.Allocator,
    host: Host,
    p: ir.Program,
    cli_values: []const cli.Value = &.{},
    cli_selected: u32 = 0,
    globals: []Slot = &.{},
    /// Whether each global's initializer has run.
    initialized: []bool = &.{},
    frames: std.ArrayList(Frame) = .empty,
    stack: std.ArrayList(Slot) = .empty,
    lock_owner: u64 = 0,
    next_lock: u64 = 0,
    locks: std.AutoHashMapUnmanaged(u64, std.posix.fd_t) = .empty,
    cleanups: std.ArrayList(Cleanup) = .empty,
    unwinds: std.ArrayList(Unwind) = .empty,
    outer_recoveries: std.ArrayList(Recovery) = .empty,
    failure: ?Failure = null,
    failure_rendered: ?[]const u8 = null,
    failure_secondary: ?[]const u8 = null,
    failure_identity: ?[]const u8 = null,
    named_failure_labels: std.AutoHashMapUnmanaged(ErrorVariantIdentity, []const u8) = .empty,
    /// How many temporary paths the running test has named.
    temp_paths: u32 = 0,
    children: std.ArrayList(*ChildModule) = .empty,
    parallel_worker: ?*ParallelWorker = null,
    parallel_depth: usize = 0,
    /// Rust XSH runs a par-map with one worker in the caller's evaluator, so
    /// resource handles cross that stage without changing owner.
    shares_resources: bool = false,
    /// Set while a caller takes its workers' results: a worker's own
    /// resource is closed first, as worker teardown does. Either way the
    /// receiver gets a foreign copy that cannot act on the resource.
    exporting: bool = false,
    deadlines: std.ArrayList(Deadline) = .empty,
    inherited_deadline: ?std.Io.Clock.Timestamp = null,
    test_cancel_delivered: bool = false,
    shutdown_handled: bool = false,
    shutdown_exit: ?u8 = null,
    hook_in_cleanup: bool = false,
    sleep_resume: ?struct { frame: usize, pc: u32, wake: std.Io.Clock.Timestamp } = null,
    signal_hooks: [2]?struct { target: u32, span: u32, captures: []Slot } = @splat(null),
    hook_frame: ?usize = null,
    running_hook: ir.HookSignal = .interrupt,
    hook_deadline: ?std.Io.Clock.Timestamp = null,
    hook_escalated: bool = false,
    interrupted_command: ?ProcessHandle = null,
    interrupted_stream: ?u32 = null,
    live_handles: std.DoublyLinkedList = .{},
    live_process_lines: std.DoublyLinkedList = .{},
    next_process_handle_id: u64 = 1,
    capture_return: bool = false,
    returned: ?Slot = null,
    /// Reuse one released success box for the next result.
    spare_success: ?*ResultSuccess = null,
    legacy_matches: std.StringHashMapUnmanaged(?bool) = .empty,
    net_runtime: ?*net_transport.Transport = null,
    test_mocks: test_mock.Registry(Slot) = .{},
    net_jobs: NetJobs = .{},

    /// Releases every value still held, by any frame or global.
    fn activeEnv(self: *Machine) *const std.process.Environ.Map {
        return if (self.host.environment) |state| state.get() else self.host.env;
    }

    fn deinit(self: *Machine) void {
        while (self.frames.items.len != 0) self.popFrame();
        for (self.cleanups.items) |cleanup| self.releaseCleanup(cleanup);
        if (self.interrupted_command) |*command| self.stopHandle(command, @intFromEnum(std.posix.SIG.TERM), handle_release_grace_ms);
        for (self.signal_hooks) |registered| if (registered) |hook| {
            for (hook.captures) |value| self.release(value);
        };
        for (self.globals) |g| self.release(g);
        while (self.live_handles.first) |node| {
            const handle: *ProcessHandle = @alignCast(@fieldParentPtr("node", node));
            handle.unlink();
            self.settleObservation(handle);
        }
        if (self.failure) |failure| if (failure == .result_failure) self.release(.{ .result_fail = failure.result_failure });
        self.heap.free(self.globals);
        self.heap.free(self.initialized);
        self.frames.deinit(self.heap);
        self.stack.deinit(self.heap);
        var locks = self.locks.valueIterator();
        while (locks.next()) |fd| _ = std.c.close(fd.*);
        self.locks.deinit(self.heap);
        self.cleanups.deinit(self.heap);
        self.deadlines.deinit(self.heap);
        self.outer_recoveries.deinit(self.heap);
        for (self.unwinds.items) |job| {
            if (job.mode == .returned) self.release(job.mode.returned);
            if (job.failure) |failure| self.releaseCapturedPayload(failure);
            switch (job.mode) {
                .recovered, .fatal => |failure| self.releaseCapturedPayload(failure),
                .convert => |conversion| self.releaseCapturedPayload(conversion.failure),
                .action_failure => |context| self.releaseCapturedPayload(context.failure),
                else => {},
            }
        }
        self.unwinds.deinit(self.heap);
        if (self.returned) |value| self.release(value);
        for (self.children.items) |child| self.release(.{ .module_handle = child });
        self.children.deinit(self.heap);
        if (self.spare_success) |box| self.heap.destroy(box);
        var legacy_keys = self.legacy_matches.keyIterator();
        while (legacy_keys.next()) |key| self.heap.free(key.*);
        self.legacy_matches.deinit(self.heap);
        if (self.net_runtime) |transport| transport.destroy();
        self.test_mocks.deinit(self.heap, self, release);
        self.* = undefined;
    }

    // Values ------------------------------------------------------------

    /// `v` with one more reference, for a second slot to hold.
    fn share(v: Slot) Slot {
        switch (v) {
            .str, .bytes, .path, .regex => |text| if (text.obj) |o| {
                o.refs += 1;
            },
            .list, .set, .map, .command => |l| l.refs += 1,
            .tag => |tag| if (tag.payload) |payload| { payload.refs += 1; },
            .record => |r| r.refs += 1,
            .database => |db| db.refs += 1,
            .ssh_session => |session| _ = session.refs.fetchAdd(1, .monotonic),
            .net_job => |job| job.refs += 1,
            .fs_root => |root| root.refs += 1,
            .process_handle => |handle| handle.refs += 1,
            .fs_lock => |lock| if (lock.path.obj) |path| { path.refs += 1; },
            .module_handle => |child| child.refs += 1,
            .module_callable => |callable| callable.child.refs += 1,
            .result_ok => |result| if (result) |value| { value.refs += 1; },
            .result_fail => |failure| if (failure.refs != 0) { failure.refs += 1; },
            .typed_error => |value| value.refs += 1,
            .stream => |value| value.refs += 1,
            .none, .unit, .int, .process_status, .float, .duration, .boolean, .function_ref, .pure_handle, .proc_handle => {},
        }
        return v;
    }

    fn scopeBefore(self: *Machine, end: usize) ?usize {
        var i = end;
        while (i != 0) {
            i -= 1;
            if (self.cleanups.items[i] == .scope) return i;
        }
        return null;
    }

    fn ownHost(self: *Machine, value: Slot) Error!void {
        const index = self.scopeBefore(self.cleanups.items.len).?;
        const scope = &self.cleanups.items[index].scope;
        const node = try self.heap.create(OwnedResource);
        node.* = .{ .value = share(value), .next = scope.hosts };
        scope.hosts = node;
        self.owned_hosts += 1;
    }

    fn discardHost(self: *Machine, node: *OwnedResource) void {
        self.release(node.value);
        self.heap.destroy(node);
        self.owned_hosts -= 1;
    }

    fn releaseActivities(self: *Machine, scope: *BlockScope) void {
        var producer = scope.hosts;
        while (producer) |node| : (producer = node.next) {
            if (node.value == .stream) self.closeProcessLines(node.value.stream);
        }
        var link = &scope.hosts;
        while (link.*) |node| {
            switch (node.value) {
                .stream => {},
                .process_handle => |handle| {
                    const signal = shutdown.primary.load(.acquire);
                    self.stopHandle(handle, if (self.shutdown_handled and signal != 0) signal else @intFromEnum(std.posix.SIG.TERM), 150);
                },
                .net_job => |job| self.dropNetJob(job),
                .fs_lock, .fs_root => {
                    link = &node.next;
                    continue;
                },
                else => unreachable,
            }
            link.* = node.next;
            self.discardHost(node);
        }
    }

    fn sameResource(value: Slot, owned: Slot) bool {
        return switch (value) {
            .fs_lock => |lock| owned == .fs_lock and lock.owner == owned.fs_lock.owner and lock.id == owned.fs_lock.id,
            .process_handle => |handle| owned == .process_handle and handle == owned.process_handle,
            .stream => |stream| owned == .stream and stream == owned.stream,
            .net_job => |job| owned == .net_job and job == owned.net_job,
            .fs_root => |root| owned == .fs_root and root == owned.fs_root,
            else => false,
        };
    }

    fn takeOwnedResource(entries: []Cleanup, value: Slot) ?*OwnedResource {
        for (entries) |*item| {
            if (item.* != .scope) continue;
            var link = &item.scope.hosts;
            while (link.*) |node| : (link = &node.next) {
                if (sameResource(value, node.value)) {
                    link.* = node.next;
                    return node;
                }
            }
        }
        return null;
    }

    fn recordArena(self: *const Machine) std.mem.Allocator {
        var machine = self;
        while (machine.parallel_worker) |worker| machine = worker.stage.parent;
        return machine.arena;
    }

    fn forgetResource(self: *Machine, value: Slot) void {
        if (takeOwnedResource(self.cleanups.items, value)) |node| self.discardHost(node);
    }

    fn transferHosts(self: *Machine, value: Slot, to: usize) Error!void {
        const sources = self.cleanups.items[to + 1 ..];
        for (sources) |entry| {
            if (entry == .scope and entry.scope.hosts != null) break;
        } else return;
        const destination = &self.cleanups.items[to].scope;

        var remaining: std.ArrayList(Slot) = .empty;
        defer remaining.deinit(self.heap);
        var visited: std.AutoHashMapUnmanaged(usize, void) = .empty;
        defer visited.deinit(self.heap);
        var current = value;
        while (true) {
            const children: []const Slot, const identity: usize = switch (current) {
                .fs_lock, .fs_root, .process_handle, .stream, .net_job => leaf: {
                    if (current == .stream and current.stream.source == .producer) break :leaf .{ current.stream.source.producer.slots, @intFromPtr(current.stream) };
                    if (takeOwnedResource(sources, current)) |node| {
                        node.next = destination.hosts;
                        destination.hosts = node;
                    }
                    break :leaf .{ &.{}, 0 };
                },
                .result_ok => |ok| if (ok) |box| .{ @as(*const [1]Slot, &box.value), @intFromPtr(box) } else .{ &.{}, 0 },
                .result_fail => |failure| result: {
                    if (failure.typed) |typed| try remaining.append(self.heap, .{ .typed_error = typed });
                    if (failure.annotations) |notes| if (notes.cause) |*cause| break :result .{ @as(*const [1]Slot, cause), @intFromPtr(failure) };
                    break :result .{ &.{}, 0 };
                },
                .typed_error => |typed| .{ typed.fields, @intFromPtr(typed) },
                .tag => |tag| if (tag.payload) |payload| .{ payload.items.items, @intFromPtr(payload) } else .{ &.{}, 0 },
                .list, .map, .set => |list| .{ list.items.items, @intFromPtr(list) },
                .record => |record| .{ record.values, @intFromPtr(record) },
                else => .{ &.{}, 0 },
            };
            if (children.len != 0 and !(try visited.getOrPut(self.heap, identity)).found_existing) {
                try remaining.appendSlice(self.heap, children[1..]);
                current = children[0];
            } else current = remaining.pop() orelse break;
        }
    }

    fn transferToGlobal(self: *Machine, value: Slot) Error!void {
        if (self.owned_hosts == 0) return;
        for (self.cleanups.items, 0..) |entry, index| {
            if (entry == .scope) return self.transferHosts(value, index);
        }
    }

    fn transferOutward(self: *Machine, value: Slot, levels: u32) Error!void {
        if (self.owned_hosts == 0 or levels == 0) return;
        var scope = self.scopeBefore(self.cleanups.items.len).?;
        for (0..levels) |_| scope = self.scopeBefore(scope).?;
        try self.transferHosts(value, scope);
    }

    fn releaseCleanup(self: *Machine, cleanup: Cleanup) void {
        switch (cleanup) {
            .scope => |scope| {
                var owned = scope;
                self.releaseActivities(&owned);
                while (owned.hosts) |host| {
                    owned.hosts = host.next;
                    switch (host.value) {
                        .fs_lock => |lock| if (self.locks.fetchRemove(lock.id)) |entry| {
                            _ = std.c.close(entry.value);
                        },
                        .fs_root => |root| if (self.closeFsRoot(root, true, ir.none)) |closed| self.release(closed) else |_| {},
                        else => unreachable,
                    }
                    self.discardHost(host);
                }
                if (scope.label) |label| self.release(.{ .str = label });
            },
            .parallel_item => self.parallel_depth -= 1,
            .stream => |stream| self.release(.{ .stream = stream }),
            .environment => |saved| self.restoreEnvironment(saved),
            .cwd => |saved| self.restoreCwd(saved),
            .tempdir => |scoped| {
                const span = scoped.span;
                if (self.removeTempdir(scoped) catch null) |failure| {
                    defer self.release(failure);
                    self.reportReleaseFailure(failure.result_fail, span + 1) catch return;
                }
            },
            .resource => |resource| self.release(resource.value),
            .action, .error_action, .within, .context => {},
        }
    }

    fn enqueueReleasedStream(pending: *?*StreamCursor, stream: *StreamCursor) void {
        stream.refs -= 1;
        if (stream.refs != 0) return;
        stream.release_next = pending.*;
        pending.* = stream;
    }

    fn releaseStream(self: *Machine, value: *StreamCursor) void {
        var pending: ?*StreamCursor = null;
        enqueueReleasedStream(&pending, value);
        while (pending) |stream| {
            pending = stream.release_next;
            switch (stream.source) {
                .producer => |*producer| {
                    for (producer.cleanups.items) |cleanup| switch (cleanup) {
                        .stream => |child| enqueueReleasedStream(&pending, child),
                        .environment => |saved| {
                            if (saved.previous) |*map| map.deinit();
                            self.heap.destroy(saved);
                        },
                        else => self.releaseCleanup(cleanup),
                    };
                    producer.cleanups.deinit(self.heap);
                    for (producer.slots) |slot| switch (slot) {
                        .stream => |child| enqueueReleasedStream(&pending, child),
                        else => self.release(slot),
                    };
                    self.heap.free(producer.slots);
                },
                .file_lines => |lines| {
                    self.closeFileLines(stream);
                    self.heap.destroy(lines);
                },
                .process_lines => |lines| {
                    self.closeProcessLines(stream);
                    lines.pending.deinit(self.heap);
                    self.heap.free(lines.name);
                    self.heap.destroy(lines);
                },
                .directory => |entries| {
                    self.closeDirectory(stream);
                    if (entries.extensions) |extensions| self.release(.{ .list = extensions });
                    self.heap.free(entries.path);
                    self.heap.destroy(entries);
                },
                .directory_snapshot => |snapshot| self.release(.{ .list = snapshot.entries }),
                .archive => |entries| {
                    entries.listing.deinit();
                    self.heap.destroy(entries);
                },
                .foreign => {},
            }
            self.heap.destroy(stream);
        }
    }

    fn release(self: *Machine, v: Slot) void {
        switch (v) {
            .tag => |tag| if (tag.payload) |payload| self.release(.{ .list = payload }),
            .str, .bytes, .path, .regex => |text| if (text.obj) |o| {
                o.refs -= 1;
                if (o.refs == 0) {
                    self.heap.free(o.bytes);
                    self.heap.destroy(o);
                }
            },
            .list, .set, .map, .command => |l| {
                l.refs -= 1;
                if (l.refs == 0) {
                    for (l.items.items) |item| self.release(item);
                    l.items.deinit(self.heap);
                    self.heap.destroy(l);
                }
            },
            .record => |r| {
                r.refs -= 1;
                if (r.refs == 0) {
                    for (r.values) |value| self.release(value);
                    self.heap.free(r.values);
                    if (r.owned_names) |names| {
                        names.refs -= 1;
                        if (names.refs == 0) {
                            for (names.fields) |field| self.heap.free(field.name);
                            self.heap.free(names.fields);
                            self.heap.destroy(names);
                        }
                    }
                    self.heap.destroy(r);
                }
            },
            .database => |db| {
                db.refs -= 1;
                if (db.refs == 0) {
                    if (db.connection) |*connection| connection.close() catch unreachable;
                    self.heap.destroy(db);
                }
            },
            .ssh_session => |session| {
                if (session.refs.fetchSub(1, .acq_rel) == 1) {
                    if (session.connection) |connection| connection.destroy();
                    self.heap.destroy(session);
                }
            },
            .net_job => |job| {
                job.refs -= 1;
                if (job.refs == 0) {
                    self.dropNetJob(job);
                    self.heap.destroy(job);
                }
            },
            .fs_root => |root| {
                root.refs -= 1;
                if (root.refs == 0) {
                    defer self.heap.destroy(root);
                    if (root.root) |dir| {
                        defer dir.close();
                        if (root.temporary_path) |path| {
                            defer self.heap.free(path);
                            if (temp_root.remove(self.heap, dir.fd, path)) |_| {} else |_| {}
                        }
                    }
                }
            },
            .process_handle => |handle| {
                handle.refs -= 1;
                if (handle.refs == 0) {
                    const signal = shutdown.primary.load(.acquire);
                    self.stopHandle(handle, if (self.shutdown_handled and signal != 0) signal else @intFromEnum(std.posix.SIG.TERM), handle_release_grace_ms);
                    if (handle.accept) |accept| self.release(.{ .str = accept.target });
                    self.heap.destroy(handle);
                }
            },
            .fs_lock => |lock| self.release(.{ .path = lock.path }),
            .module_callable => |callable| self.release(.{ .module_handle = callable.child }),
            .module_handle => |child| {
                child.refs -= 1;
                if (child.refs == 0) {
                    child.machine.deinit();
                    self.heap.destroy(child.machine);
                    child.arena_state.deinit();
                    self.heap.destroy(child);
                }
            },
            .result_ok => |result| if (result) |value| {
                value.refs -= 1;
                if (value.refs == 0) {
                    self.release(value.value);
                    if (self.spare_success == null) {
                        self.spare_success = value;
                    } else self.heap.destroy(value);
                }
            },
            .typed_error => |value| {
                value.refs -= 1;
                if (value.refs == 0) {
                    if (value.contextual_message) |message| self.release(.{ .str = message });
                    for (value.fields) |field| self.release(field);
                    self.heap.free(value.fields);
                    self.heap.destroy(value);
                }
            },
            .stream => |value| self.releaseStream(value),
            .result_fail => |failure| if (failure.refs != 0) {
                failure.refs -= 1;
                if (failure.refs == 0) {
                    if (failure.typed) |value| self.release(.{ .typed_error = value });
                    if (failure.annotations) |annotations| self.releaseAnnotations(annotations);
                    if (failure.detail == .text) self.release(.{ .str = failure.detail.text });
                    if (failure.owned_module_path) |path| self.release(.{ .str = path });
                    if (failure.owned_module_context) |context| self.release(.{ .str = context });
                    if (failure.calls.len != 0) self.heap.free(failure.calls);
                    self.heap.destroy(failure);
                }
            },
            .none, .unit, .int, .process_status, .float, .duration, .boolean, .function_ref, .pure_handle, .proc_handle => {},
        }
    }

    fn releaseAnnotations(self: *Machine, annotations: *FailureAnnotations) void {
        annotations.refs -= 1;
        if (annotations.refs != 0) return;
        if (annotations.cause) |cause| self.release(cause);
        for (annotations.contexts) |context| {
            self.release(.{ .str = context.kind });
            if (context.message) |message| self.release(.{ .str = message });
        }
        self.heap.free(annotations.contexts);
        self.heap.destroy(annotations);
    }

    fn annotateFailure(self: *Machine, prior: *const ResultFailure, cause: ?Slot, kind: ?Str, message: ?Str) Error!*ResultFailure {
        const copy = try self.propagatedFailure(prior, 0, null);
        errdefer self.release(.{ .result_fail = copy });
        copy.origin = prior.origin;
        if (kind) |value| {
            const original = (try prior.detail.display(self.arena)).bytes;
            const text = if (message) |detail| try std.fmt.allocPrint(self.heap, "{s} ({s}: {s})", .{ original, value.bytes, detail.bytes }) else try std.fmt.allocPrint(self.heap, "{s} ({s})", .{ original, value.bytes });
            const updated = try self.ownStr(text);
            if (copy.detail == .text) self.release(.{ .str = copy.detail.text });
            copy.detail = .{ .text = updated.str };
        }
        const old = prior.annotations;
        const count = if (old) |value| value.contexts.len else 0;
        const annotations = try self.heap.create(FailureAnnotations);
        errdefer self.heap.destroy(annotations);
        const contexts = try self.heap.alloc(FailureContext, count + @intFromBool(kind != null));
        for (contexts[0..count], 0..) |*dst, index| {
            const entry = old.?.contexts[index];
            dst.* = .{ .kind = share(.{ .str = entry.kind }).str, .message = if (entry.message) |value| share(.{ .str = value }).str else null };
        }
        if (kind) |value| contexts[count] = .{ .kind = share(.{ .str = value }).str, .message = if (message) |text| share(.{ .str = text }).str else null };
        annotations.* = .{ .refs = 1, .cause = if (cause) |value| share(value) else if (old) |value| if (value.cause) |previous| share(previous) else null else null, .contexts = contexts };
        if (copy.annotations) |value| self.releaseAnnotations(value);
        copy.annotations = annotations;
        return copy;
    }

    fn releaseCapturedPayload(self: *Machine, failure: CleanupFailure) void {
        if (failure.result) |result| self.release(.{ .result_fail = result });
        if (failure.recoverable) |recoverable| {
            if (recoverable.typed) |typed| self.release(.{ .typed_error = typed });
            if (recoverable.annotations) |annotations| self.releaseAnnotations(annotations);
        }
    }

    /// Moves `v`, whose reference the caller owns, into `dst`.
    fn store(self: *Machine, dst: *Slot, v: Slot) void {
        const old = dst.*;
        dst.* = v;
        self.release(old);
    }

    /// A new string owning `bytes`, which were allocated on the heap.
    fn ownStr(self: *Machine, bytes: []u8) Error!Slot {
        errdefer self.heap.free(bytes);
        const obj = try self.heap.create(StrObj);
        obj.* = .{ .refs = 1, .bytes = bytes };
        return .{ .str = .{ .bytes = bytes, .obj = obj } };
    }

    fn comparisonDisplay(self: *Machine, value: Slot, span: u32) (Error || error{Failed})![]const u8 {
        return switch (value) {
            .str => |text| text.bytes,
            .path => |path| path.bytes,
            .int => |n| try std.fmt.allocPrint(self.arena, "{d}", .{n}),
            .float => |n| try floatText(self.arena, n),
            .duration => |n| try durationText(self.arena, n),
            .boolean => |b| if (b) "true" else "false",
            else => self.fail(.{ .runtime_error = .{ .kind = "display-conversion", .message = try std.fmt.allocPrint(self.arena, "cannot display {s}", .{slotTypeName(value)}), .span = span } }),
        };
    }

    fn messageErrorPayload(self: *Machine, family: ir.Type, variant: u32, message: []const u8) Error!*TypedError {
        const text = try self.ownStr(try self.heap.dupe(u8, message));
        errdefer self.release(text);
        const fields = try self.heap.dupe(Slot, &.{text});
        errdefer self.heap.free(fields);
        const typed = try self.heap.create(TypedError);
        typed.* = .{ .refs = 1, .family = family, .variant = variant, .fields = fields };
        return typed;
    }

    fn comparisonFailure(self: *Machine, family: ir.Type, message: []const u8) Error!Slot {
        const typed = try self.messageErrorPayload(family, 0, message);
        defer self.release(.{ .typed_error = typed });
        const failure = try self.heap.create(ResultFailure);
        errdefer self.heap.destroy(failure);
        failure.* = try self.typedErrorFailure(typed);
        return .{ .result_fail = failure };
    }

    fn failureValue(self: *Machine, message: []const u8, kind: ?[]const u8, payload_span: ?u32) Error!Slot {
        const owned_message = try self.ownStr(try self.heap.dupe(u8, message));
        errdefer self.release(owned_message);
        const failure = try self.heap.create(ResultFailure);
        errdefer self.heap.destroy(failure);
        failure.* = .{ .detail = .{ .text = owned_message.str }, .kind_label = kind, .payload_span = payload_span, .refs = 1 };
        if (kind) |name| if (std.mem.eql(u8, name, "not-found")) failure.facets.insert(.not_found);
        return .{ .result_fail = failure };
    }

    fn typedErrorErrno(self: *const Machine, value: *const TypedError) ?i64 {
        const family = self.p.types[@intFromEnum(value.family)].error_family;
        for (family.variants[value.variant].fields, 0..) |field, index| {
            if (std.mem.eql(u8, field.name, "errno") and (field.ty == .int or field.ty == .uint)) return value.fields[index].int;
        }
        return null;
    }

    fn typedErrorFailure(self: *Machine, value: *TypedError) Error!ResultFailure {
        const family = self.p.types[@intFromEnum(value.family)].error_family;
        const variant = family.variants[value.variant];
        const label = try self.namedFailureLabel(value);
        const message = if (value.contextual_message) |text| share(.{ .str = text }).str else if (@import("types.zig").streamErrorMessageField(variant)) |index|
            share(value.fields[index]).str
        else
            Str{ .bytes = label, .obj = null };
        var facets: std.EnumSet(ir.ErrorFacet) = .empty;
        for (variant.facets) |name| if (ir.ErrorFacet.fromDeclaredName(name)) |facet| {
            facets.insert(facet);
        };
        return .{ .detail = .{ .text = message }, .kind_label = label, .errno = self.typedErrorErrno(value), .facets = facets, .refs = 1, .typed = share(.{ .typed_error = value }).typed_error };
    }

    fn namedFailureLabel(self: *Machine, value: *const TypedError) Error![]const u8 {
        const identity: ErrorVariantIdentity = .{ .family = value.family, .variant = value.variant };
        if (self.named_failure_labels.get(identity)) |label| return label;
        const family = self.p.types[@intFromEnum(value.family)].error_family;
        const variant = family.variants[value.variant];
        const label = try std.fmt.allocPrint(self.arena, "{s}.{s}", .{ family.name, variant.name });
        try self.named_failure_labels.put(self.arena, identity, label);
        return label;
    }

    fn propagatedFailure(self: *Machine, prior: *const ResultFailure, span: u32, caller: ?ResultCall) Error!*ResultFailure {
        const call = if (self.hook_frame == self.frames.items.len) null else caller;
        const failure = try self.heap.create(ResultFailure);
        errdefer self.heap.destroy(failure);
        const detail: FailureDetail = switch (prior.detail) {
            .text => |text| .{ .text = (if (prior.refs != 0) share(.{ .str = text }) else try self.ownStr(try self.heap.dupe(u8, text.bytes))).str },
            .module_read => prior.detail,
        };
        errdefer if (detail == .text) self.release(.{ .str = detail.text });
        const count = prior.calls.len + @intFromBool(call != null);
        const calls: []ResultCall = if (count == 0) &.{} else try self.heap.alloc(ResultCall, count);
        if (call) |item| calls[0] = item;
        @memcpy(calls[@intFromBool(call != null)..], prior.calls);
        const typed = if (prior.typed) |value| share(.{ .typed_error = value }).typed_error else null;
        const annotations = prior.annotations;
        if (annotations) |value| value.refs += 1;
        const path = if (prior.owned_module_path) |value| share(.{ .str = value }).str else null;
        const context = if (prior.owned_module_context) |value| share(.{ .str = value }).str else null;
        failure.* = .{ .owned_module_path = path, .owned_module_context = context, .detail = detail, .typed = typed, .annotations = annotations, .typed_string = prior.typed_string, .typed_null = prior.typed_null, .recovered_variant = prior.recovered_variant, .facets = prior.facets, .cleanup_rendered = prior.cleanup_rendered, .cli_stop = prior.cli_stop, .kind = prior.kind, .kind_label = prior.kind_label, .errno = prior.errno, .origin = prior.origin orelse span + 1, .payload_span = prior.payload_span, .calls = calls, .traced_completion = prior.traced_completion, .refs = 1 };
        failure.plan_shutdown = prior.plan_shutdown;
        return failure;
    }

    fn ownPath(self: *Machine, bytes: []u8) Error!Slot {
        const value = try self.ownStr(bytes);
        return .{ .path = value.str };
    }

    /// A new list holding one more reference to each of `parts`' items, in
    /// order, with room for `spare` more.
    fn newList(self: *Machine, parts: []const []const Slot, spare: usize) Error!*ListObj {
        var total: usize = spare;
        for (parts) |part| total += part.len;
        const l = try self.heap.create(ListObj);
        errdefer self.heap.destroy(l);
        l.* = .{ .refs = 1, .items = try .initCapacity(self.heap, total) };
        for (parts) |part| {
            for (part) |v| l.items.appendAssumeCapacity(share(v));
        }
        return l;
    }

    fn expandGlobLiteral(self: *Machine, pattern: []const u8, span: u32) (Error || error{Failed})!Slot {
        var buffer = std.heap.ArenaAllocator.init(self.heap);
        defer buffer.deinit();
        const paths = @import("glob_literal.zig").expand(buffer.allocator(), self.host.io, self.cwd, pattern) catch |err| switch (err) {
            error.OutOfMemory, error.Canceled => |failure| return failure,
            error.InvalidGlobPattern => return self.fail(.{ .runtime_error = .{ .kind = "glob-pattern", .message = "glob patterns cannot contain NUL", .span = span } }),
            else => return self.fail(.{ .runtime_error = .{ .kind = "glob-read", .message = (try fileErrorDetail(self.arena, err)).message, .span = span } }),
        };
        const result = try self.newList(&.{}, paths.len);
        errdefer self.release(.{ .list = result });
        for (paths) |path| result.items.appendAssumeCapacity(try self.ownPath(try self.heap.dupe(u8, path)));
        return .{ .list = result };
    }

    fn combineSets(self: *Machine, op: ir.Op, left: []const Slot, right: []const Slot) Error!*ListObj {
        const capacity = switch (op) {
            .set_union => left.len + right.len,
            .set_intersect => @min(left.len, right.len),
            .set_difference => left.len,
            else => unreachable,
        };
        const result = try self.newList(&.{}, capacity);
        var i: usize = 0;
        var j: usize = 0;
        while (i < left.len and j < right.len) {
            switch (setKeyOrder(left[i], right[j])) {
                .lt => {
                    if (op != .set_intersect) result.items.appendAssumeCapacity(share(left[i]));
                    i += 1;
                },
                .eq => {
                    if (op != .set_difference) result.items.appendAssumeCapacity(share(left[i]));
                    i += 1;
                    j += 1;
                },
                .gt => {
                    if (op == .set_union) result.items.appendAssumeCapacity(share(right[j]));
                    j += 1;
                },
            }
        }
        if (op != .set_intersect) for (left[i..]) |item| result.items.appendAssumeCapacity(share(item));
        if (op == .set_union) for (right[j..]) |item| result.items.appendAssumeCapacity(share(item));
        return result;
    }

    fn newRecord(self: *Machine, names: []const ir.types.Field, values: []const Slot) Error!*RecordObj {
        const record = try self.heap.create(RecordObj);
        errdefer self.heap.destroy(record);
        const copy = try self.heap.alloc(Slot, values.len);
        for (values, copy) |value, *target| target.* = share(value);
        record.* = .{ .refs = 1, .names = names, .values = copy };
        return record;
    }

    fn cloneRecord(self: *Machine, record: *const RecordObj) Error!*RecordObj {
        const copy = try self.newRecord(record.names, record.values);
        copy.without_metadata = record.without_metadata;
        copy.lowered_stats = record.lowered_stats;
        if (record.owned_names) |names| {
            names.refs += 1;
            copy.owned_names = names;
        }
        return copy;
    }

    fn transferSlots(self: *Machine, source: []const Slot, span: u32) (Error || error{Failed})![]Slot {
        const values = try self.heap.alloc(Slot, source.len);
        errdefer self.heap.free(values);
        var initialized_count: usize = 0;
        errdefer for (values[0..initialized_count]) |value| self.release(value);
        for (source, values) |value, *dst| {
            dst.* = try self.transferSlot(value, span);
            initialized_count += 1;
        }
        return values;
    }

    fn transferAnnotations(self: *Machine, annotations: *const FailureAnnotations, span: u32) (Error || error{Failed})!*FailureAnnotations {
        const copy = try self.heap.create(FailureAnnotations);
        errdefer self.heap.destroy(copy);
        const cause = if (annotations.cause) |value| try self.transferSlot(value, span) else null;
        errdefer if (cause) |value| self.release(value);
        const contexts = try self.heap.alloc(FailureContext, annotations.contexts.len);
        errdefer self.heap.free(contexts);
        var initialized: usize = 0;
        errdefer for (contexts[0..initialized]) |entry| {
            self.release(.{ .str = entry.kind });
            if (entry.message) |message| self.release(.{ .str = message });
        };
        for (annotations.contexts, contexts) |entry, *dst| {
            const kind = (try self.transferSlot(.{ .str = entry.kind }, span)).str;
            errdefer self.release(.{ .str = kind });
            const message = if (entry.message) |text| (try self.transferSlot(.{ .str = text }, span)).str else null;
            dst.* = .{ .kind = kind, .message = message };
            initialized += 1;
        }
        copy.* = .{ .refs = 1, .cause = cause, .contexts = contexts };
        return copy;
    }

    fn transferSlot(self: *Machine, value: Slot, span: u32) (Error || error{Failed})!Slot {
        return switch (value) {
            .none, .unit, .int, .process_status, .float, .duration, .boolean, .function_ref, .pure_handle, .proc_handle => value,
            .tag => |tag| if (tag.payload) |payload| blk: {
                const copy = (try self.transferSlot(.{ .list = payload }, span)).list;
                break :blk .{ .tag = .{ .declaration = tag.declaration, .ordinal = tag.ordinal, .payload = copy } };
            } else value,
            .str, .bytes, .path, .regex => |text| blk: {
                const owned = try self.ownStr(try self.heap.dupe(u8, text.bytes));
                break :blk switch (value) {
                    .str => owned,
                    .bytes => .{ .bytes = owned.str },
                    .path => .{ .path = owned.str },
                    .regex => .{ .regex = owned.str },
                    else => unreachable,
                };
            },
            .list, .set, .map, .command => |list| blk: {
                const copy = try self.heap.create(ListObj);
                errdefer self.heap.destroy(copy);
                const values = try self.transferSlots(list.items.items, span);
                copy.* = .{ .refs = 1, .items = .fromOwnedSlice(values) };
                break :blk switch (value) {
                    .list => .{ .list = copy },
                    .command => .{ .command = copy },
                    .set => .{ .set = copy },
                    .map => .{ .map = copy },
                    else => unreachable,
                };
            },
            .record => |record| blk: {
                const copy = try self.heap.create(RecordObj);
                errdefer self.heap.destroy(copy);
                const values = try self.transferSlots(record.values, span);
                errdefer {
                    for (values) |field| self.release(field);
                    self.heap.free(values);
                }
                copy.* = .{ .refs = 1, .names = record.names, .without_metadata = record.without_metadata, .values = values };
                if (record.owned_names != null) {
                    const names = try self.heap.create(RecordNames);
                    errdefer self.heap.destroy(names);
                    const fields = try self.heap.alloc(ir.types.Field, record.names.len);
                    errdefer self.heap.free(fields);
                    var field_count: usize = 0;
                    errdefer for (fields[0..field_count]) |field| self.heap.free(field.name);
                    for (record.names, fields) |field, *dst| {
                        dst.* = .{ .name = try self.heap.dupe(u8, field.name), .ty = field.ty };
                        field_count += 1;
                    }
                    names.* = .{ .fields = fields };
                    copy.names = fields;
                    copy.owned_names = names;
                }
                break :blk .{ .record = copy };
            },
            .result_ok => |result| if (result) |payload|
                try self.successValue(try self.transferSlot(payload.value, span))
            else
                .{ .result_ok = null },
            .typed_error => |typed| blk: {
                const copy = try self.heap.create(TypedError);
                errdefer self.heap.destroy(copy);
                const message: ?Str = if (typed.contextual_message) |text| (try self.transferSlot(.{ .str = text }, span)).str else null;
                errdefer if (message) |text| self.release(.{ .str = text });
                copy.* = .{ .refs = 1, .family = typed.family, .variant = typed.variant, .fields = try self.transferSlots(typed.fields, span), .contextual_message = message };
                break :blk .{ .typed_error = copy };
            },
            .result_fail => |failure| blk: {
                const copy = try self.heap.create(ResultFailure);
                errdefer self.heap.destroy(copy);
                var path: ?Str = null;
                var context: ?Str = null;
                errdefer if (path) |part| self.release(.{ .str = part });
                errdefer if (context) |part| self.release(.{ .str = part });
                const detail: FailureDetail = switch (failure.detail) {
                    .text => |text| .{ .text = (try self.ownStr(try self.heap.dupe(u8, text.bytes))).str },
                    .module_read => |read| module: {
                        path = (try self.ownStr(try self.heap.dupe(u8, read.path))).str;
                        context = if (read.contextual_message) |message| (try self.ownStr(try self.heap.dupe(u8, message))).str else null;
                        break :module .{ .module_read = .{ .path = path.?.bytes, .cause = read.cause, .contextual_message = if (context) |part| part.bytes else null } };
                    },
                };
                errdefer if (detail == .text) self.release(.{ .str = detail.text });
                const calls = try self.heap.dupe(ResultCall, failure.calls);
                errdefer self.heap.free(calls);
                const label = if (failure.kind_label) |label| try self.arena.dupe(u8, label) else null;
                const cleanup = if (failure.cleanup_rendered) |rendered| try self.arena.dupe(u8, rendered) else null;
                const typed = if (failure.typed) |typed| (try self.transferSlot(.{ .typed_error = typed }, span)).typed_error else null;
                errdefer if (typed) |payload| self.release(.{ .typed_error = payload });
                const annotations = if (failure.annotations) |metadata| try self.transferAnnotations(metadata, span) else null;
                copy.* = failure.*;
                copy.refs = 1;
                copy.detail = detail;
                copy.owned_module_path = path;
                copy.owned_module_context = context;
                copy.calls = calls;
                copy.kind_label = label;
                copy.cleanup_rendered = cleanup;
                copy.typed = typed;
                copy.annotations = annotations;
                break :blk .{ .result_fail = copy };
            },
            .fs_lock => |lock| blk: {
                var copy = lock;
                copy.path = (try self.transferSlot(.{ .path = lock.path }, span)).path;
                break :blk .{ .fs_lock = copy };
            },
            .database => blk: {
                if (self.shares_resources) break :blk share(value);
                const db = try self.heap.create(Database);
                db.* = .{ .refs = 1, .connection = null, .foreign = true };
                break :blk .{ .database = db };
            },
            .ssh_session => |session| blk: {
                if (!self.shares_resources and !self.inherits(session.owner)) {
                    if (session.connection) |connection| connection.destroy();
                    session.connection = null;
                }
                break :blk share(value);
            },
            .process_handle => |handle| blk: {
                if (self.shares_resources) break :blk share(value);
                if (self.exporting) self.stopHandle(handle, @intFromEnum(std.posix.SIG.TERM), 150);
                const copy = try self.heap.create(ProcessHandle);
                copy.* = .{
                    .id = handle.id, .pid = handle.pid, .child = null, .clock = null,
                    .group = .{ .pid = handle.pid, .group = false, .next = null },
                    .relay = .{ .io = self.host.io }, .deadline = null, .foreign = true,
                };
                break :blk .{ .process_handle = copy };
            },
            .fs_root => |root| blk: {
                if (self.shares_resources) break :blk share(value);
                if (self.exporting) self.release(try self.closeFsRoot(root, true, span));
                const copy = try self.heap.create(FsRoot);
                copy.* = .{ .root = null, .temporary_path = null };
                break :blk .{ .fs_root = copy };
            },
            .net_job => |job| blk: {
                if (self.shares_resources) break :blk share(value);
                if (self.exporting) return self.fail(.{ .dynamic_unsupported = .{
                    .message = "returning a NetJob from a multi-worker par-map callback is not supported by zxsh yet", .span = span,
                } });
                const copy = try self.heap.create(NetJobs.Job);
                copy.* = .{ .id = job.id, .reserved = 0, .outcome = null };
                break :blk .{ .net_job = copy };
            },
            .stream => |stream| blk: {
                if (self.shares_resources) break :blk share(value);
                if (self.exporting) return self.fail(.{ .dynamic_unsupported = .{
                    .message = "returning a stream from a multi-worker par-map callback is not supported by zxsh yet", .span = span,
                } });
                const copy = try self.heap.create(StreamCursor);
                copy.* = .{ .refs = 1, .origin = stream.origin, .source = .foreign };
                break :blk .{ .stream = copy };
            },
            .module_handle, .module_callable => self.fail(.{ .dynamic_unsupported = .{
                .message = "sharing a resource with a multi-worker par-map callback is not supported by zxsh yet", .span = span,
            } }),
        };
    }

    fn adoptWorkerOutput(self: *Machine, workers: []ParallelWorker) Error!void {
        for (workers) |*worker| try self.host.out.writeAll(worker.output.written());
        for (workers) |*worker| try self.host.err.writeAll(worker.diagnostics.written());
    }

    fn inherits(self: *const Machine, owner: *const Machine) bool {
        var machine: ?*const Machine = self;
        while (machine) |current| : (machine = if (current.parallel_worker) |worker| worker.stage.parent else null) {
            if (current == owner) return true;
        }
        return false;
    }

    const ParallelOutcome = union(enum) { list: *ListObj, returned: struct { value: Slot, propagated: bool } };

    fn validateExtremaItem(self: *Machine, value: Slot, span: u32) (Error || error{Failed})!void {
        switch (value) {
            .int, .duration, .boolean, .str, .path => return,
            .float => |number| if (!std.math.isNan(number)) return,
            .record => |record| {
                for (record.values) |field| try self.validateExtremaItem(field, span);
                return;
            },
            else => {},
        }
        const message = if (value == .float)
            "min/max cannot order NaN"
        else
            try std.fmt.allocPrint(self.arena, "min/max cannot order {s}", .{slotTypeName(value)});
        return self.fail(.{ .runtime_error = .{ .kind = "unordered-extrema", .message = message, .span = span } });
    }

    fn validateExtremaPair(self: *Machine, left: Slot, right: Slot, span: u32) (Error || error{Failed})!void {
        if (left == .record and right == .record) {
            var li: usize = 0;
            var ri: usize = 0;
            while (li < left.record.names.len and ri < right.record.names.len) {
                switch (std.mem.order(u8, left.record.names[li].name, right.record.names[ri].name)) {
                    .lt => li += 1,
                    .gt => ri += 1,
                    .eq => {
                        try self.validateExtremaPair(left.record.values[li], right.record.values[ri], span);
                        li += 1;
                        ri += 1;
                    },
                }
            }
            return;
        }
        const valid = switch (left) {
            .int, .duration, .boolean, .str, .path, .float => std.meta.activeTag(left) == std.meta.activeTag(right),
            else => false,
        };
        if (!valid) {
            const message = try std.fmt.allocPrint(self.arena, "min/max cannot compare {s} and {s}", .{ slotTypeName(left), slotTypeName(right) });
            return self.fail(.{ .runtime_error = .{ .kind = "unordered-extrema", .message = message, .span = span } });
        }
    }

    fn selectExtrema(self: *Machine, previous: Slot, item: Slot, maximum: bool, span: u32) (Error || error{Failed})!Slot {
        try self.validateExtremaItem(previous, span);
        try self.validateExtremaItem(item, span);
        try self.validateExtremaPair(previous, item, span);
        const ordering = extremaOrder(item, previous);
        return if ((maximum and ordering == .gt) or (!maximum and ordering == .lt)) item else previous;
    }

    fn mapInWorkers(self: *Machine, slots: []const Slot, inst: ir.Inst) (Error || error{Failed, WithinExpired, ShutdownPending})!ParallelOutcome {
        // XSH runs par-map with one worker when the host cannot report its CPU count.
        const jobs: i64 = if (inst.c == ir.none) @intCast(@min(@max(std.Thread.getCpuCount() catch 1, 1), 6)) else slots[inst.c].int;
        if (jobs <= 0) return self.fail(.{ .stream_jobs = inst.span });
        const input = slots[inst.b].list.items.items;
        const count = parallelWorkerCount(@intCast(jobs), input.len);
        const result = try self.newList(&.{}, input.len);
        errdefer self.release(.{ .list = result });
        if (count == 0) return .{ .list = result };

        var synchronized: ParallelAllocator = .{ .child = self.heap };
        const heap = synchronized.allocator();
        const output = try self.heap.alloc(Slot, input.len);
        defer self.heap.free(output);
        @memset(output, .none);
        var stage: ParallelStage = .{ .parent = self, .slots = slots, .input = input, .output = output, .function = inst.d, .span = inst.span };
        const workers = try self.heap.alloc(ParallelWorker, count);
        defer self.heap.free(workers);
        for (workers) |*worker| worker.* = .{
            .stage = &stage,
            .arena = .init(heap),
            .machine = .{ .arena = undefined, .heap = heap, .host = self.host, .p = self.p, .capture_return = true, .cwd = self.cwd, .process_cwd = self.process_cwd, .inherited_deadline = if (self.nearestWithin()) |scope| scope.when else null, .parallel_depth = self.parallel_depth + 1, .shares_resources = count == 1 },
            .environment = .{ .base = self.activeEnv(), .parallel_depth = if (self.host.environment) |env| env.parallel_depth else 0 },
        };
        defer {
            for (output) |value| workers[0].machine.release(value);
            for (workers) |*worker| {
                if (worker.control) |value| worker.machine.release(value);
                worker.machine.deinit();
                worker.environment.deinit();
                worker.arena.deinit();
            }
        }
        const threads = try self.heap.alloc(std.Thread, count - 1);
        defer self.heap.free(threads);
        var started: usize = 0;
        const spawn_failure: ?std.Thread.SpawnError = blk: {
            defer for (threads[0..started]) |thread| thread.join();
            for (threads, workers[1..]) |*thread, *worker| {
                thread.* = std.Thread.spawn(.{}, ParallelWorker.run, .{worker}) catch |err| {
                    stage.stop.report(0, .failure);
                    break :blk err;
                };
                started += 1;
            }
            workers[0].run();
            break :blk null;
        };
        if (spawn_failure) |err| {
            const message = try std.fmt.allocPrint(self.arena, "could not start a par-map worker: {s}", .{@errorName(err)});
            return self.fail(.{ .runtime_error = .{ .kind = "stream-jobs", .message = message, .span = inst.span } });
        }
        try self.checkWithin();
        const shared_resources = self.shares_resources;
        self.shares_resources = count == 1;
        defer self.shares_resources = shared_resources;
        self.exporting = true;
        defer self.exporting = false;
        const cutoff = stage.stop.cutoff.load(.acquire);
        for (workers) |*worker| {
            if (worker.index != cutoff) continue;
            if (worker.control) |value| {
                const transferred = try self.transferSlot(value, inst.span);
                errdefer self.release(transferred);
                try adoptWorkerOutput(self, workers);
                self.release(.{ .list = result });
                return .{ .returned = .{ .value = transferred, .propagated = worker.propagated } };
            }
            if (worker.failure != null and worker.machine.shutdown_handled and self.shutdownRequested()) return error.ShutdownPending;
            switch (worker.failure orelse continue) {
                error.Failed => {
                    const failure = worker.machine.failure.?;
                    if (failure == .dynamic_unsupported or failure == .null_unwrapped) return self.fail(failure);
                    return self.fail(.{ .worker_fault = try failure.worker_fault.copy(self.arena) });
                },
                else => |err| return err,
            }
        }
        for (output) |value| result.items.appendAssumeCapacity(try self.transferSlot(value, inst.span));
        try adoptWorkerOutput(self, workers);
        return .{ .list = result };
    }

    const JsonEncoder = struct {
        const EncodeError = Error || error{ CodecFailure, UnsupportedSlot };
        const max_output = 128 * 1024 * 1024;

        output: *std.Io.Writer.Allocating,
        json: std.json.Stringify,
        heap: std.mem.Allocator,
        types: ir.types.View,
        problem: []const u8 = "",
        kind: ResultFailureKind = .codec_limit,
        events: usize = 0,
        payload: usize = 0,

        fn limit(self: *JsonEncoder, message: []const u8) error{CodecFailure} {
            self.problem = message;
            return error.CodecFailure;
        }

        fn unsupported(self: *JsonEncoder, message: []const u8) error{CodecFailure} {
            self.kind = .codec_unsupported_value;
            self.problem = message;
            return error.CodecFailure;
        }

        fn event(self: *JsonEncoder) EncodeError!void {
            if (self.output.written().len > max_output) return self.limit("codec output exceeds 128 MiB");
            self.events += 1;
            if (self.events > 4_000_000) return self.limit("codec events exceed 4000000");
        }

        fn text(self: *JsonEncoder, value: []const u8, key: bool) EncodeError!void {
            if (value.len > max_output - self.payload) return self.limit("codec payload exceeds 128 MiB");
            self.payload += value.len;
            if (value.len > 16 * 1024 * 1024) return self.limit("codec string exceeds 16 MiB");
            if (key) try self.json.objectField(value) else try self.json.write(value);
        }

        fn container(self: *JsonEncoder, depth: usize, len: usize) EncodeError!void {
            if (depth >= 128) return self.limit("codec nesting exceeds 128");
            if (len > 1_000_000) return self.limit("codec container exceeds 1000000 entries");
        }

        fn number(self: *JsonEncoder, value: f64) EncodeError!void {
            if (!std.math.isFinite(value)) return self.unsupported("non-finite Float values are not JSON-compatible");
            // The oracle uses shortest round-trip digits with fixed notation
            // for decimal exponents from -5 through 15, and retains .0.
            var buffer: [64]u8 = undefined;
            const sci = std.fmt.bufPrint(&buffer, "{e}", .{value}) catch unreachable;
            const e = std.mem.indexOfScalar(u8, sci, 'e').?;
            const exponent = std.fmt.parseInt(i16, sci[e + 1 ..], 10) catch unreachable;
            if (exponent < -5 or exponent > 15) {
                try self.json.print("{s}e{s}{d}", .{ sci[0..e], if (exponent >= 0) "+" else "", exponent });
            } else {
                var fixed: [64]u8 = undefined;
                const decimal = std.fmt.bufPrint(&fixed, "{d}", .{value}) catch unreachable;
                try self.json.print("{s}{s}", .{ decimal, if (std.mem.indexOfScalar(u8, decimal, '.') == null) ".0" else "" });
            }
        }

        fn write(self: *JsonEncoder, value: Slot, depth: usize) EncodeError!void {
            try self.event();
            switch (value) {
                .none => try self.json.write(null),
                .boolean => |item| try self.json.write(item),
                .int => |item| try self.json.write(item),
                .float => |item| try self.number(item),
                .str => |item| try self.text(item.bytes, false),
                .tag => |item| {
                    const declaration = self.types.desc(item.declaration).enumeration;
                    if (declaration.wire_values) |values| {
                        try self.text(values[@intCast(item.ordinal)], false);
                    } else return self.unsupported("Tag is not JSON-compatible; convert Path, Bytes, Status, Result, and errors explicitly");
                },
                .list, .set => |list| {
                    try self.container(depth, list.items.items.len);
                    try self.json.beginArray();
                    for (list.items.items) |item| try self.write(item, depth + 1);
                    try self.event();
                    try self.json.endArray();
                },
                .record => |record| {
                    try self.container(depth, record.names.len);
                    try self.json.beginObject();
                    for (record.names, record.values) |field, item| {
                        try self.event();
                        try self.text(field.name, true);
                        try self.write(item, depth + 1);
                    }
                    try self.event();
                    try self.json.endObject();
                },
                .map => |map| {
                    const entries = map.items.items;
                    try self.container(depth, entries.len / 2);
                    for (0..entries.len / 2) |i| {
                        if (entries[2 * i] != .str) return self.unsupported("JSON objects require Str map keys");
                    }
                    const sorted = try sortedMapIndices(self.heap, entries);
                    defer self.heap.free(sorted);
                    try self.json.beginObject();
                    for (sorted) |index| {
                        try self.event();
                        try self.text(entries[2 * index].str.bytes, true);
                        try self.write(entries[2 * index + 1], depth + 1);
                    }
                    try self.event();
                    try self.json.endObject();
                },
                else => {
                    self.problem = slotTypeName(value);
                    return error.UnsupportedSlot;
                },
            }
        }
    };

    fn encodeJson(self: *Machine, value: Slot, pretty: bool, span: u32) Error!Slot {
        var output: std.Io.Writer.Allocating = .init(self.heap);
        defer output.deinit();
        var encoder: JsonEncoder = .{
            .output = &output,
            .json = .{ .writer = &output.writer, .options = .{ .whitespace = if (pretty) .indent_2 else .minified } },
            .heap = self.heap,
            .types = .{ .descs = self.p.types },
        };
        encoder.write(value, 0) catch |err| switch (err) {
            error.CodecFailure => return self.jsonEncodeFailure(encoder.problem, encoder.kind, span),
            error.UnsupportedSlot => {
                const message = try std.fmt.allocPrint(self.heap, "{s} is not JSON-compatible; convert Path, Bytes, Status, Result, and errors explicitly", .{encoder.problem});
                defer self.heap.free(message);
                return self.jsonEncodeFailure(message, .codec_unsupported_value, span);
            },
            error.WriteFailed => return error.OutOfMemory,
            else => |other| return other,
        };
        if (output.written().len > JsonEncoder.max_output) return self.jsonEncodeFailure("codec output exceeds 128 MiB", .codec_limit, span);
        return self.successValue(try self.ownStr(try output.toOwnedSlice()));
    }

    fn jsonEncodeFailure(self: *Machine, message: []const u8, kind: ResultFailureKind, span: u32) Error!Slot {
        const value = try self.failureValue(message, null, span);
        value.result_fail.kind = kind;
        return value;
    }

    fn regexSearch(self: *Machine, op: enum { matches, captures }, pattern: []const u8, text: []const u8, span: u32) (Error || error{Failed})!Slot {
        if (op == .matches) {
            if (try self.legacyRegexMatch(pattern, text)) |found| return .{ .boolean = found };
        }
        var compiled = regex.Regex.compile(self.heap, pattern, .{}) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Invalid, error.Unsupported, error.TooLarge => return self.propagate("RegexError", "could not compile regular expression", span),
        };
        defer compiled.deinit();
        var cache = try compiled.cache(self.heap);
        defer cache.deinit();
        if (op == .matches) {
            const found = compiled.isMatch(&cache, text) catch return self.propagate("RegexError", "regular expression input is too large", span);
            return .{ .boolean = found };
        }
        const groups = try self.heap.alloc(?regex.Span, compiled.captureCount());
        defer self.heap.free(groups);
        const found = compiled.captures(&cache, text, groups) catch return self.propagate("RegexError", "regular expression input is too large", span);
        const list = try self.newList(&.{}, if (found) groups.len else 0);
        errdefer self.release(.{ .list = list });
        if (found) for (groups) |group| {
            const bytes = if (group) |range| text[range.start..range.end] else "";
            const value = try self.ownStr(try self.heap.dupe(u8, bytes));
            list.items.appendAssumeCapacity(value);
        };
        return .{ .list = list };
    }

    fn legacyRegexMatch(self: *Machine, pattern: []const u8, text: []const u8) Error!?bool {
        const legacy = @import("regex_literal.zig");
        if (text.len > legacy_match_text_limit) return legacy.matchesLegacy(self.heap, pattern, text);
        const key = try self.heap.alloc(u8, @sizeOf(u64) + pattern.len + text.len);
        var kept = false;
        defer if (!kept) self.heap.free(key);
        std.mem.writeInt(u64, key[0..@sizeOf(u64)], pattern.len, .little);
        @memcpy(key[@sizeOf(u64)..][0..pattern.len], pattern);
        @memcpy(key[@sizeOf(u64) + pattern.len ..], text);
        if (self.legacy_matches.get(key)) |found| return found;
        const found = try legacy.matchesLegacy(self.heap, pattern, text);
        if (self.legacy_matches.count() < legacy_match_limit) {
            try self.legacy_matches.put(self.heap, key, found);
            kept = true;
        }
        return found;
    }

    fn regexReplace(self: *Machine, pattern: []const u8, text: []const u8, replacement: []const u8, span: u32) (Error || error{Failed})!Slot {
        var compiled = regex.Regex.compile(self.heap, pattern, .{}) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Invalid, error.Unsupported, error.TooLarge => return self.propagate("RegexError", "could not compile regular expression", span),
        };
        defer compiled.deinit();
        var cache = try compiled.cache(self.heap);
        defer cache.deinit();
        const groups = try self.heap.alloc(?regex.Span, compiled.captureCount());
        defer self.heap.free(groups);
        var output: std.Io.Writer.Allocating = .init(self.heap);
        defer output.deinit();
        _ = compiled.replace(&cache, &output.writer, text, replacement, groups, null) catch |err| switch (err) {
            error.WriteFailed => return error.OutOfMemory,
            else => return self.propagate("RegexError", "regular expression input is too large", span),
        };
        return self.ownStr(try output.toOwnedSlice());
    }

    fn regexCompile(self: *Machine, pattern: []const u8, span: u32) (Error || error{Failed})!Slot {
        if (try @import("regex_literal.zig").validate(self.heap, pattern) != .valid) {
            const message = (try regex.refusal(self.heap, pattern)) orelse return self.fail(.{ .dynamic_unsupported = .{
                .message = "this regex pattern is not supported by zxsh yet", .span = span,
            } });
            return self.failureValue(message, "regex-compile", span);
        }
        const owned = try self.ownStr(try self.heap.dupe(u8, pattern));
        return self.successValue(.{ .regex = owned.str });
    }

    fn regexFind(self: *Machine, pattern: []const u8, text: []const u8, result_type: ir.Type, span: u32) (Error || error{Failed})!Slot {
        var compiled = regex.Regex.compile(self.heap, pattern, .{}) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Invalid, error.Unsupported, error.TooLarge => return self.propagate("RegexError", "could not compile regular expression", span),
        };
        defer compiled.deinit();
        var cache = try compiled.cache(self.heap);
        defer cache.deinit();
        const view: ir.types.View = .{ .descs = self.p.types };
        const fields = view.desc(view.desc(result_type).list).record;
        const list = try self.newList(&.{}, 0);
        errdefer self.release(.{ .list = list });
        var all = compiled.findAll(&cache, text);
        while (all.next() catch return self.propagate("RegexError", "regular expression input is too large", span)) |found| {
            const matched = try self.ownStr(try self.heap.dupe(u8, text[found.start..found.end]));
            defer self.release(matched);
            const values = [_]Slot{ .{ .int = @intCast(found.end) }, .{ .int = @intCast(found.start) }, matched };
            const record = try self.newRecord(fields, &values);
            errdefer self.release(.{ .record = record });
            try list.items.append(self.heap, .{ .record = record });
        }
        return .{ .list = list };
    }

    fn regexCapturesBytes(self: *Machine, scratch: std.mem.Allocator, args: HostOperands, host_dialect: bool, result_type: ir.Type, span: u32) Error!Slot {
        const pattern = args.get(0).?.str.bytes;
        const input = args.get(1).?.bytes.bytes;
        const flags: posix_regex.Flags = .{ .extended = args.flag(3, false), .ignore_case = args.flag(4, false), .host_dialect = host_dialect };
        var compiled = posix_regex.Regex.compile(scratch, pattern, flags) catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            const message = (try posix_regex.refusal(scratch, pattern, flags)) orelse "Invalid regexp";
            return self.failureValue(message, "regex-match", span);
        };
        defer compiled.deinit();
        const offset = args.optionalInt(2) orelse 0;
        if (offset < 0) return self.failureValue("match offset must be nonnegative", "regex-match", span);
        const found = compiled.captures(scratch, input, @intCast(offset)) catch |err| {
            const message = switch (err) {
                error.OffsetOutOfRange => "match offset outside input",
                error.NulInInput => "POSIX regular expressions do not support NUL input on this platform",
                error.BadPattern => "Invalid regexp",
                error.OutOfMemory => return error.OutOfMemory,
            };
            return self.failureValue(message, "regex-match", span);
        };
        const view: ir.types.View = .{ .descs = self.p.types };
        const fields = view.desc(view.desc(view.desc(view.desc(result_type).result).list).optional).record;
        const slots = if (found) |captures| captures.slots.len else 0;
        const list = try self.newList(&.{}, slots);
        errdefer self.release(.{ .list = list });
        if (found) |captures| for (captures.slots) |slot| {
            const range = slot orelse {
                list.items.appendAssumeCapacity(.none);
                continue;
            };
            const values = [_]Slot{ .{ .int = @intCast(range.end) }, .{ .int = @intCast(range.start) } };
            list.items.appendAssumeCapacity(.{ .record = try self.newRecord(fields, &values) });
        };
        return self.successValue(.{ .list = list });
    }

    fn regexFindBytes(self: *Machine, scratch: std.mem.Allocator, args: HostOperands, result_type: ir.Type, span: u32) Error!Slot {
        const matches = posix_regex.find(scratch, args.get(0).?.str.bytes, args.get(1).?.bytes.bytes, .{
            .extended = args.flag(2, false),
            .ignore_case = args.flag(3, false),
        }) catch |err| {
            const message = switch (err) {
                error.NulInPattern => "NUL in regular expression",
                error.NulInInput => "POSIX regular expressions do not support NUL input on this platform",
                error.UnsupportedWordBoundary => "GNU word-boundary regex escapes are unsupported by the POSIX byte matcher",
                error.BadPattern => (try posix_regex.refusal(scratch, args.get(0).?.str.bytes, .{ .extended = args.flag(2, false), .ignore_case = args.flag(3, false) })) orelse "Invalid regexp",
                error.OffsetOutOfRange => "match offset outside input",
                error.OutOfMemory => return error.OutOfMemory,
            };
            return self.failureValue(message, "regex-match", span);
        };
        const view: ir.types.View = .{ .descs = self.p.types };
        const fields = view.desc(view.desc(view.desc(result_type).result).list).record;
        const list = items: {
            const output = try self.newList(&.{}, matches.len);
            errdefer self.release(.{ .list = output });
            for (matches) |match| {
                const values = [_]Slot{ .{ .int = @intCast(match.end) }, .{ .int = @intCast(match.start) } };
                output.items.appendAssumeCapacity(.{ .record = try self.newRecord(fields, &values) });
            }
            break :items output;
        };
        return self.successValue(.{ .list = list });
    }

    fn jsonFailureKind(problem: json_codec.Kind) []const u8 {
        return switch (problem) {
            .syntax => "CodecError.Syntax",
            .duplicate_key => "CodecError.DuplicateKey",
            .overflow => "CodecError.Overflow",
            .limit => "CodecError.Limit",
            .io => "CodecError.UnsupportedValue",
        };
    }

    fn decodeJson(self: *Machine, input: []const u8, span: u32) Error!Slot {
        const options: json_codec.Options = .{};
        if (input.len > options.input_limit) return self.jsonDecodeFailure("codec input exceeds 64 MiB", .limit, span);
        var diagnostic: json_codec.Diagnostics = .{};
        var document = json_codec.parseToEvents(self.heap, input, options, &diagnostic) catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            const message = if (std.mem.eql(u8, diagnostic.message, "unexpected end of input")) "unexpected end of file" else diagnostic.message;
            return self.jsonDecodeFailure(message, diagnostic.kind, span);
        };
        defer document.deinit();
        var events: []const json_codec.Event = document.items.items;
        if (events.len == 0) return self.jsonDecodeFailure("unexpected end of file", .syntax, span);
        return self.successValue(try self.jsonEventValue(&events));
    }

    fn jsonDecodeFailure(self: *Machine, message: []const u8, kind: json_codec.Kind, span: u32) Error!Slot {
        return self.failureValue(message, jsonFailureKind(kind), span);
    }

    fn parseJsonLines(self: *Machine, input: []const u8, span: u32) (Error || error{Failed})!Slot {
        var lines = json_codec.Lines.init(self.heap, input, .{});
        const list = try self.newList(&.{}, 0);
        errdefer self.release(.{ .list = list });
        while (true) {
            var record = (lines.next() catch |err| {
                if (err == error.OutOfMemory) return error.OutOfMemory;
                const problem = lines.diagnostics();
                const kind = jsonFailureKind(problem.kind);
                const message = try self.arena.dupe(u8, problem.message);
                return self.fail(.{ .adapter_error = .{ .kind = kind, .message = message, .span = span } });
            }) orelse break;
            defer record.deinit();
            var events: []const json_codec.Event = record.events.items.items;
            const value = try self.jsonEventValue(&events);
            errdefer self.release(value);
            try list.items.append(self.heap, value);
        }
        return .{ .list = list };
    }

    fn jsonEventValue(self: *Machine, events: *[]const json_codec.Event) Error!Slot {
        const event = events.*[0];
        events.* = events.*[1..];
        return switch (event) {
            .null => .none,
            .boolean => |value| .{ .boolean = value },
            .integer => |value| .{ .int = value },
            .float => |value| .{ .float = value },
            .string => |value| self.ownStr(try self.heap.dupe(u8, value)),
            .object_begin => .{ .record = try self.jsonEventRecord(events) },
            .array_begin => blk: {
                const list = try self.newList(&.{}, 0);
                errdefer self.release(.{ .list = list });
                while (events.*[0] != .array_end) {
                    const item = try self.jsonEventValue(events);
                    errdefer self.release(item);
                    try list.items.append(self.heap, item);
                }
                events.* = events.*[1..];
                break :blk .{ .list = list };
            },
            .key, .object_end, .array_end => unreachable,
        };
    }

    const JsonEntry = struct {
        name: []const u8,
        value: Slot,

        fn less(_: void, left: JsonEntry, right: JsonEntry) bool {
            return std.mem.order(u8, left.name, right.name) == .lt;
        }
    };

    fn jsonEventRecord(self: *Machine, events: *[]const json_codec.Event) Error!*RecordObj {
        var entries: std.ArrayList(JsonEntry) = .empty;
        defer entries.deinit(self.heap);
        defer for (entries.items) |entry| self.release(entry.value);
        while (events.*[0] != .object_end) {
            const name = events.*[0].key;
            events.* = events.*[1..];
            const value = try self.jsonEventValue(events);
            errdefer self.release(value);
            try entries.append(self.heap, .{ .name = name, .value = value });
        }
        events.* = events.*[1..];
        return self.newJsonRecord(entries.items);
    }

    fn newJsonRecord(self: *Machine, entries: []JsonEntry) Error!*RecordObj {
        std.mem.sort(JsonEntry, entries, {}, JsonEntry.less);
        const record = try self.heap.create(RecordObj);
        errdefer self.heap.destroy(record);
        const names = try self.heap.create(RecordNames);
        errdefer self.heap.destroy(names);
        const fields = try self.heap.alloc(ir.types.Field, entries.len);
        errdefer self.heap.free(fields);
        const values = try self.heap.alloc(Slot, entries.len);
        errdefer self.heap.free(values);
        var populated: usize = 0;
        errdefer for (fields[0..populated], values[0..populated]) |field, value| {
            self.heap.free(field.name);
            self.release(value);
        };
        for (entries, fields, values) |entry, *field, *value| {
            field.* = .{ .name = try self.heap.dupe(u8, entry.name), .ty = .any };
            value.* = share(entry.value);
            populated += 1;
        }
        names.* = .{ .fields = fields };
        record.* = .{ .refs = 1, .names = fields, .owned_names = names, .values = values };
        return record;
    }

    fn jsonPathError(self: *Machine, fallback: ?Slot, comptime format: []const u8, args: anytype) Error!Slot {
        if (fallback) |value| return share(value);
        const message = try self.ownStr(try std.fmt.allocPrint(self.heap, format, args));
        errdefer self.release(message);
        const failure = try self.heap.create(ResultFailure);
        failure.* = .{
            .detail = .{ .text = message.str },
            .kind_label = "json-path",
            .refs = 1,
        };
        return .{ .result_fail = failure };
    }

    fn invalidJsonPath(self: *Machine, path: []const Slot, fallback: ?Slot) Error!?Slot {
        for (path) |segment| switch (segment) {
            .str => {},
            .int => |index| if (index < 0) return try self.jsonPathError(fallback, "path list indexes must be non-negative", .{}),
            else => return try self.jsonPathError(fallback, "path segments must be Str or Int, found {s}", .{slotTypeName(segment)}),
        };
        return null;
    }

    fn jsonPathGet(self: *Machine, input: Slot, path: []const Slot, fallback: ?Slot) Error!Slot {
        if (try self.invalidJsonPath(path, fallback)) |failure_or_fallback| return failure_or_fallback;

        var current = input;
        for (path) |segment| {
            switch (segment) {
                .int => |index| {
                    if (current != .list) return self.jsonPathError(fallback, "expected list at index {d}, found {s}", .{ index, slotTypeName(current) });
                    const items = current.list.items.items;
                    const offset: usize = @intCast(index);
                    if (offset >= items.len) return self.jsonPathError(fallback, "list index {d} out of bounds", .{index});
                    current = items[offset];
                },
                .str => |key| {
                    var found: ?Slot = null;
                    switch (current) {
                        .record => |record| {
                            for (record.names, record.values) |field, value| {
                                if (std.mem.eql(u8, field.name, key.bytes)) {
                                    found = value;
                                    break;
                                }
                            }
                        },
                        .map => |map| {
                            const pairs = map.items.items;
                            var index: usize = 0;
                            while (index < pairs.len) : (index += 2) {
                                if (pairs[index] != .str) return self.jsonPathError(fallback, "JSON paths require Str map keys", .{});
                                if (std.mem.eql(u8, pairs[index].str.bytes, key.bytes)) found = pairs[index + 1];
                            }
                        },
                        else => return self.jsonPathError(fallback, "expected object at key `{s}`, found {s}", .{ key.bytes, slotTypeName(current) }),
                    }
                    current = found orelse return self.jsonPathError(fallback, "missing object key `{s}`", .{key.bytes});
                },
                else => unreachable,
            }
        }
        return if (fallback != null) share(current) else self.successValue(share(current));
    }

    const JsonEditStep = struct {
        container: Slot,
        segment: Slot,
        position: usize,
    };

    fn editJson(self: *Machine, input: Slot, path: []const Slot, replacement: ?Slot, span: u32) Error!Slot {
        if (replacement) |value| {
            for ([_]Slot{ input, value }) |candidate| {
                const checked = try self.encodeJson(candidate, false, span);
                if (checked == .result_fail) return checked;
                self.release(checked);
            }
        }
        if (try self.invalidJsonPath(path, null)) |failure| return failure;
        const steps = try self.heap.alloc(JsonEditStep, path.len);
        defer self.heap.free(steps);
        var current = input;
        for (path, steps, 0..) |segment, *frame, depth| {
            const leaf = depth + 1 == path.len;
            var child: ?Slot = null;
            const position = switch (segment) {
                .int => |index| blk: {
                    if (current != .list) return self.jsonPathError(null, "expected list at index {d}, found {s}", .{ index, slotTypeName(current) });
                    const items = current.list.items.items;
                    const offset = std.math.cast(usize, index) orelse items.len;
                    if (offset >= items.len) return self.jsonPathError(null, "list index {d} out of bounds", .{index});
                    child = items[offset];
                    break :blk offset;
                },
                .str => |key| switch (current) {
                    .record => |record| for (record.names, record.values, 0..) |field, value, position| {
                        if (std.mem.eql(u8, field.name, key.bytes)) {
                            child = value;
                            break position;
                        }
                    } else record.values.len,
                    .map => |map| blk: {
                        const pairs = map.items.items;
                        var position: usize = pairs.len;
                        var i: usize = 0;
                        while (i < pairs.len) : (i += 2) {
                            if (pairs[i] != .str) return self.jsonPathError(null, "JSON paths require Str map keys", .{});
                            if (std.mem.eql(u8, pairs[i].str.bytes, key.bytes)) position = i;
                        }
                        if (position != pairs.len) child = pairs[position + 1];
                        break :blk position;
                    },
                    else => return self.jsonPathError(null, "expected object at key `{s}`, found {s}", .{ key.bytes, slotTypeName(current) }),
                },
                else => unreachable,
            };
            frame.* = .{ .container = current, .segment = segment, .position = position };
            if (child) |value| {
                current = value;
            } else if (!leaf) {
                return self.jsonPathError(null, "missing intermediate object key `{s}`", .{segment.str.bytes});
            } else if (replacement == null) {
                return self.jsonPathError(null, "missing object key `{s}`", .{segment.str.bytes});
            }
        }
        var edited: ?Slot = if (replacement) |value| share(value) else null;
        defer if (edited) |value| self.release(value);
        var remaining = steps.len;
        while (remaining != 0) {
            remaining -= 1;
            const next = try self.rebuildJsonContainer(steps[remaining], edited);
            if (edited) |value| self.release(value);
            edited = next;
        }
        return self.successValue(if (edited) |value| share(value) else .none);
    }

    fn rebuildJsonContainer(self: *Machine, frame: JsonEditStep, edited: ?Slot) Error!Slot {
        const pos = frame.position;
        switch (frame.container) {
            .list => |list| {
                const items = list.items.items;
                const middle: []const Slot = if (edited) |value| &.{value} else &.{};
                return .{ .list = try self.newList(&.{ items[0..pos], middle, items[pos + 1 ..] }, 0) };
            },
            .map => |map| {
                const items = map.items.items;
                const middle: []const Slot = if (edited) |value| &.{ frame.segment, value } else &.{};
                return .{ .map = try self.newList(&.{ items[0..pos], middle, items[@min(pos + 2, items.len)..] }, 0) };
            },
            .record => |record| {
                const count = record.values.len;
                const entries = try self.heap.alloc(JsonEntry, if (edited == null) count - 1 else if (pos == count) count + 1 else count);
                defer self.heap.free(entries);
                var next: usize = 0;
                for (record.names, record.values, 0..) |field, value, i| {
                    if (i == pos and edited == null) continue;
                    entries[next] = .{ .name = field.name, .value = if (i == pos) edited.? else value };
                    next += 1;
                }
                if (pos == count) entries[next] = .{ .name = frame.segment.str.bytes, .value = edited.? };
                return .{ .record = try self.newJsonRecord(entries) };
            },
            else => unreachable,
        }
    }

    fn groupAppend(self: *Machine, target: *Slot, fields: []const ir.types.Field, key: Slot, item: Slot) Error!void {
        var groups = target.list;
        if (groups.refs != 1) {
            groups = try self.newList(&.{groups.items.items}, 0);
            self.store(target, .{ .list = groups });
        }
        for (groups.items.items) |*entry| {
            var row = entry.record;
            if (!valuesEqual(row.values[1], key)) continue;
            if (row.refs != 1) {
                row = try self.cloneRecord(row);
                self.store(entry, .{ .record = row });
            }
            const items = row.values[0].list;
            if (items.refs == 1) {
                try items.items.ensureUnusedCapacity(self.heap, 1);
                items.items.appendAssumeCapacity(share(item));
            } else {
                const updated = try self.newList(&.{ items.items.items, &.{item} }, 0);
                self.store(&row.values[0], .{ .list = updated });
            }
            return;
        }
        try groups.items.ensureUnusedCapacity(self.heap, 1);
        const items: Slot = .{ .list = try self.newList(&.{&.{item}}, 0) };
        defer self.release(items);
        const row = try self.newRecord(fields, &.{ items, key });
        groups.items.appendAssumeCapacity(.{ .record = row });
    }

    fn batchItemBytes(item: Slot) usize {
        return switch (item) {
            .str => item.str.bytes.len,
            .path => item.path.bytes.len,
            .int => std.fmt.count("{d}", .{item.int}),
            .float => if (specialFloat(item.float)) |text| text.len else std.fmt.count("{d}", .{item.float}),
            else => slotTypeName(item).len,
        };
    }

    fn batchPush(self: *Machine, output: *Slot, item: Slot, bytes: *Slot, count: i64, max_bytes: ?i64, max_argv: i64, at: u32) (Error || error{Failed})!void {
        var rows = output.list;
        const item_bytes: i64 = if (max_bytes != null or max_argv != 0) @intCast(batchItemBytes(item)) else 0;
        if (max_bytes != null and item_bytes > max_bytes.?) return self.fail(.{ .adapter_error = .{
            .kind = "argv-limit", .message = "batch item exceeds byte budget", .span = at,
        } });
        if (rows.refs > 1) {
            rows = try self.newList(&.{rows.items.items}, 0);
            self.store(output, .{ .list = rows });
        }
        const last = if (rows.items.items.len > 0) &rows.items.items[rows.items.items.len - 1] else null;
        if (last) |current| {
            const current_len: i64 = @intCast(current.list.items.items.len);
            const next_bytes = bytes.int +| item_bytes;
            if ((count == 0 or current_len < count) and
                (max_bytes == null or next_bytes <= max_bytes.?) and
                (max_argv == 0 or next_bytes +| current_len <= max_argv))
            {
                if (current.list.refs > 1) {
                    const copied = try self.newList(&.{current.list.items.items}, 1);
                    self.store(current, .{ .list = copied });
                }
                try current.list.items.ensureUnusedCapacity(self.heap, 1);
                current.list.items.appendAssumeCapacity(share(item));
                bytes.int = next_bytes;
                return;
            }
        }
        try rows.items.ensureUnusedCapacity(self.heap, 1);
        const row = try self.newList(&.{&.{item}}, 0);
        rows.items.appendAssumeCapacity(.{ .list = row });
        bytes.int = item_bytes;
    }

    fn appendString(self: *Machine, list: *ListObj, bytes: []const u8) Error!void {
        const value = try self.ownStr(try self.heap.dupe(u8, bytes));
        errdefer self.release(value);
        try list.items.append(self.heap, value);
    }

    /// Appends `other`'s first `count` items to the list in `dst`, copying
    /// that list first if anything else holds it.
    fn extend(self: *Machine, dst: *Slot, other: *ListObj, count: usize) Error!void {
        var target = dst.list;
        if (target.refs > 1) {
            const copy = try self.newList(&.{target.items.items}, count);
            target.refs -= 1;
            dst.* = .{ .list = copy };
            target = copy;
        }
        try target.items.ensureUnusedCapacity(self.heap, count);
        // `other` may be `target` itself; its first `count` items stay put.
        for (0..count) |i| target.items.appendAssumeCapacity(share(other.items.items[i]));
    }

    fn scriptArgumentItem(self: *const Machine) ir.Type {
        const types = ir.types.View{ .descs = self.p.types };
        return types.item(self.p.global_types[0]);
    }

    fn argsList(self: *Machine) Error!Slot {
        const l = try self.heap.create(ListObj);
        errdefer self.heap.destroy(l);
        l.* = .{ .refs = 1, .items = try .initCapacity(self.heap, self.host.args.len) };
        const item = self.scriptArgumentItem();
        for (self.host.args) |arg| {
            const text: Str = .{ .bytes = arg, .obj = null };
            l.items.appendAssumeCapacity(if (item == .bytes) .{ .bytes = text } else .{ .str = text });
        }
        return .{ .list = l };
    }

    // Frames ------------------------------------------------------------

    fn newFrame(self: *Machine, func: u32, ret_slot: u32, call_span: u32) Error!void {
        const f = self.p.functions[func];
        const base: u32 = @intCast(self.stack.items.len);
        try self.frames.ensureUnusedCapacity(self.heap, 1);
        try self.cleanups.ensureUnusedCapacity(self.heap, 1);
        const slots = try self.stack.addManyAsSlice(self.heap, f.slots.len);
        @memset(slots, .none);
        const machine_depth = if (self.frames.getLastOrNull()) |caller| caller.machine_depth else 1;
        self.frames.appendAssumeCapacity(.{ .func = func, .base = base, .pc = 0, .ret_slot = ret_slot, .call_span = call_span, .cleanup_base = self.cleanups.items.len, .machine_depth = machine_depth });
        self.cleanups.appendAssumeCapacity(.{ .scope = .{} });
    }

    fn popFrame(self: *Machine) void {
        if (self.hook_frame == self.frames.items.len) {
            self.swapHookCaptures(self.running_hook);
            self.hook_frame = null;
            self.hook_in_cleanup = false;
            self.stopLiveHandles();
            self.closeLiveProcessLines();
        }
        const frame = self.frames.pop().?;
        if (frame.recovery) |active| if (active.outer) |index| {
            var bottom = index;
            while (self.outer_recoveries.items[bottom].outer) |below| bottom = below;
            self.outer_recoveries.shrinkRetainingCapacity(bottom);
        };
        if (frame.stream) |stream| stream.finished = true;
        for (self.slotsOf(frame)) |slot| self.release(slot);
        self.stack.shrinkRetainingCapacity(frame.base);
        if (frame.stream_close_action != null) self.release(.{ .stream = frame.stream.? });
    }

    fn closeResource(self: *Machine, value: Slot, span: u32) Error!Slot {
        return switch (value) {
            .database => |db| blk: {
                if (db.foreign) break :blk self.sqliteFailure("close", .sqlite_closed, "database handle is closed or belongs to another evaluator");
                if (db.connection) |*connection| {
                    connection.close() catch |err| break :blk self.sqliteFailure("close", .sqlite_closed, @errorName(err));
                    db.connection = null;
                }
                break :blk .{ .result_ok = null };
            },
            .ssh_session => |session| blk: {
                if (session.connection) |connection| connection.destroy();
                session.connection = null;
                break :blk .{ .result_ok = null };
            },
            .fs_root => |root| self.closeFsRoot(root, true, span),
            .fs_lock => |lock| self.unlockFile(lock, true, span),
            else => unreachable,
        };
    }

    fn contextMessage(self: *Machine, message: []const u8, base: usize) error{OutOfMemory}![]const u8 {
        return self.contextMessageAlloc(self.arena, message, base);
    }

    fn contextMessageAlloc(self: *Machine, arena: std.mem.Allocator, message: []const u8, base: usize) error{OutOfMemory}![]const u8 {
        var output: std.Io.Writer.Allocating = .init(arena);
        var remaining = std.mem.reverseIterator(self.cleanups.items[base..]);
        while (remaining.next()) |cleanup| {
            const label = if (cleanup == .scope) cleanup.scope.label orelse continue else continue;
            if (output.written().len == 0) {
                if (message.len == 0) {
                    output.writer.print("ctx: {s}", .{label.bytes}) catch return error.OutOfMemory;
                    continue;
                }
                output.writer.writeAll(message) catch return error.OutOfMemory;
            }
            output.writer.print(" (ctx: {s})", .{label.bytes}) catch return error.OutOfMemory;
        }
        return if (output.written().len == 0) message else output.written();
    }

    fn contextualizeResult(self: *Machine, failure: *ResultFailure, base: usize) Error!void {
        for (self.cleanups.items[base..]) |cleanup| {
            if (cleanup == .scope and cleanup.scope.label != null) break;
        } else return;
        var temporary: std.heap.ArenaAllocator = .init(self.heap);
        defer temporary.deinit();
        const detail = (try failure.detail.display(temporary.allocator())).bytes;
        const contextual = try self.contextMessageAlloc(temporary.allocator(), detail, base);
        if (contextual.ptr == detail.ptr) return;
        switch (failure.detail) {
            .text => |text| {
                const owned = try self.ownStr(try self.heap.dupe(u8, contextual));
                self.release(.{ .str = text });
                failure.detail = .{ .text = owned.str };
            },
            .module_read => |*read| {
                const owned = try self.ownStr(try self.heap.dupe(u8, contextual));
                if (failure.owned_module_context) |previous| self.release(.{ .str = previous });
                failure.owned_module_context = owned.str;
                read.contextual_message = owned.str.bytes;
            },
        }
    }

    fn contextualizeRetryNominal(self: *Machine, failure: *ResultFailure) Error!void {
        const value = failure.typed orelse return;
        if (failure.detail != .text) return;
        const family = self.p.types[@intFromEnum(value.family)].error_family;
        const index = @import("types.zig").streamErrorMessageField(family.variants[value.variant]) orelse return;
        const message = failure.detail.text;
        if (std.mem.eql(u8, value.fields[index].str.bytes, message.bytes)) return;
        const fields = try self.heap.alloc(Slot, value.fields.len);
        errdefer self.heap.free(fields);
        for (value.fields, fields) |field, *copy| copy.* = share(field);
        errdefer for (fields) |field| self.release(field);
        const replacement = try self.heap.create(TypedError);
        replacement.* = .{ .refs = 1, .family = value.family, .variant = value.variant, .fields = fields, .contextual_message = share(.{ .str = message }).str };
        self.release(.{ .typed_error = value });
        failure.typed = replacement;
    }

    fn renderFailure(self: *Machine) error{OutOfMemory}![]const u8 {
        if (self.failure_rendered) |rendered| return rendered;
        var buffer: std.Io.Writer.Allocating = .init(self.arena);
        self.report(&buffer.writer) catch return error.OutOfMemory;
        return buffer.written();
    }

    fn failureIdentity(self: *Machine) Error![]const u8 {
        if (self.failure_identity) |identity| return identity;
        return switch (self.failure.?) {
            .worker_fault => |fault| fault.identity,
            .assertion => |assertion| std.fmt.allocPrint(self.arena, "assertion:{d}:{s}", .{ assertion.span, try self.assertionBody(self.arena, assertion.info) }),
            .result_failure => |failure| std.fmt.allocPrint(self.arena, "{s}:{s}", .{ failure.kindName(), (try failure.detail.display(self.arena)).bytes }),
            .propagated => |failure| std.fmt.allocPrint(self.arena, "{s}:{s}", .{ failure.kindName(), failure.message }),
            .stream_producer => |failure| if (failure.message) |message| std.fmt.allocPrint(self.arena, "{s}:{s}", .{ failure.kind, message }) else failure.kind,
            else => |failure| std.fmt.allocPrint(self.arena, "{s}:{any}", .{ @tagName(self.failure.?), failure }),
        };
    }

    fn workerMessage(self: *Machine, worker: ?*const WorkerFault, message: []const u8) Error![]const u8 {
        const fault = worker orelse return message;
        return std.fmt.allocPrint(self.arena, "stream stage `par-map` item {d} failed: {s}", .{ fault.item, message });
    }

    fn cleanupDiagnostic(self: *Machine, worker: ?*const WorkerFault, kind: []const u8, message: []const u8, span: u32) Error![]const u8 {
        const at = self.p.spans[span].start;
        const source = if (worker) |fault| fault.source else self.host.source;
        const position = source.position(at);
        const detail = if (std.mem.eql(u8, kind, "abort")) message else try self.contextMessage(message, 0);
        return std.fmt.allocPrint(self.arena, "cleanup error [{s}] at {s}:{d}:{d}: {s}\n", .{ kind, source.fileAt(at).path, position.line, position.column, try self.workerMessage(worker, detail) });
    }

    fn commandDirectory(self: *Machine) error{OutOfMemory}![]const u8 {
        if (self.childCwd()) |cwd| return cwd;
        return std.process.currentPathAlloc(self.host.io, self.arena) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => ".",
        };
    }

    const stream_stage_kind = "stream-stage-error";
    const stream_stage_message = "stream stage failed with Str";
    const stream_jobs_message = "stream worker count must be positive";
    const reduce_mode_message = "reduce-by requires exactly one enabled reduction mode";
    const reduce_jobs_message = "stream worker count must be a positive Int";

    fn renderCleanupFailure(self: *Machine) Error![]const u8 {
        if (self.failure_secondary) |rendered| return rendered;
        return self.renderCleanupFailureFor(self.failure.?, null);
    }

    fn commandSummary(self: *Machine, argv: []const []const u8, kind: Failure.Command) error{OutOfMemory}!RecoverableError {
        const name = argv[0];
        var message: std.Io.Writer.Allocating = .init(self.arena);
        const label: []const u8 = switch (kind) {
            .exited => |status| label_text: {
                message.writer.print("`{s}` exited with status {d}", .{ name, status }) catch return error.OutOfMemory;
                break :label_text "nonzero-exit";
            },
            .signal => |signal| label_text: {
                message.writer.print("`{s}` was terminated by signal {d}", .{ name, signal }) catch return error.OutOfMemory;
                break :label_text "signal";
            },
            .not_found => label_text: {
                message.writer.print("`{s}` failed to execute: {s}", .{ name, try executableNotFound(self.arena, name) }) catch return error.OutOfMemory;
                break :label_text "not-found";
            },
            .exec_format => label_text: {
                message.writer.print("`{s}` failed to execute: executable format error", .{name}) catch return error.OutOfMemory;
                break :label_text "exec-format";
            },
            .not_executable => |reason| label_text: {
                message.writer.print("`{s}` failed to execute: {s}", .{ name, reason.message() }) catch return error.OutOfMemory;
                break :label_text "not-executable";
            },
            .spawn => |err| label_text: {
                message.writer.print("`{s}` failed to execute: {s}", .{ name, @errorName(err) }) catch return error.OutOfMemory;
                break :label_text "spawn";
            },
        };
        const cwd = try self.commandDirectory();
        message.writer.print("\ncwd: {s}\nargv: ", .{cwd}) catch return error.OutOfMemory;
        for (argv, 0..) |arg, i| {
            if (i != 0) message.writer.writeByte(' ') catch return error.OutOfMemory;
            writeQuoted(&message.writer, arg) catch return error.OutOfMemory;
        }
        return .{ .label = label, .detail = .fromText(message.written()) };
    }

    fn renderCleanupFailureFor(self: *Machine, primary: Failure, worker: ?*const WorkerFault) Error![]const u8 {
        return switch (primary) {
            .worker_fault => |fault| self.renderCleanupFailureFor(fault.failure, fault),
            .arithmetic => |failure| blk: {
                const message, const kind = arithmeticDescription(failure.kind);
                break :blk self.cleanupDiagnostic(worker, kind, message, failure.span);
            },
            .stream_stage => |at| self.cleanupDiagnostic(worker, stream_stage_kind, stream_stage_message, at),
            .stream_jobs => |at| self.cleanupDiagnostic(worker, "stream-jobs", stream_jobs_message, at),
            .reduce_mode => |at| self.cleanupDiagnostic(worker, "stream-reduce-mode", reduce_mode_message, at),
            .reduce_jobs => |at| self.cleanupDiagnostic(worker, "stream-jobs", reduce_jobs_message, at),
            .map_index => |missing| self.cleanupDiagnostic(worker, "map-missing", missing.message, missing.span),
            .reduce_type => |invalid| self.cleanupDiagnostic(worker, "type-error", invalid.message, invalid.span),
            .adapter_error => |failure| self.cleanupDiagnostic(worker, failure.kind, failure.message, failure.span),
            .assertion => |assertion| blk: {
                const body = if (worker) |fault| fault.assertion_body else try self.assertionBody(self.arena, assertion.info);
                const context = if (worker) |fault| if (fault.crossed_call) fault else null else null;
                break :blk self.cleanupDiagnostic(context, "AssertionError.Failed", std.mem.trimEnd(u8, body, "\n"), assertion.span);
            },
            .command => |failure| blk: {
                const summary = try self.commandSummary(failure.argv, failure.kind);
                break :blk self.cleanupDiagnostic(worker, summary.label.?, summary.detail.text.bytes, failure.span);
            },
            .process => |failure| self.cleanupDiagnostic(worker, failure.kind, failure.message, failure.span),
            .stream_exit => |failure| self.cleanupDiagnostic(worker, "nonzero-exit", try std.fmt.allocPrint(self.arena, "`{s}` exited with status {d}", .{ failure.name, failure.code }), failure.span),
            .list_index => |failure| self.cleanupDiagnostic(worker, "index-out-of-range", "list index", failure.span),
            .index => |failure| self.cleanupDiagnostic(worker, "index-out-of-bounds", try std.fmt.allocPrint(self.arena, "list index {d} is out of bounds", .{failure.index}), failure.span),
            .uint_conversion => |failure| self.cleanupDiagnostic(worker, "type-error", if (failure.mode == 0) "expected UInt, found Int" else if (failure.mode == 1) "assignment violates UInt constraint in UInt" else if (failure.mode == ir.none) "return violates UInt constraint in UInt" else self.p.strings[failure.mode - 2], failure.span),
            .uint_schema, .membership_key => |span| self.cleanupDiagnostic(worker, "schema", "schema check failed: expected UInt, found Int", span),
            .uint_list => |failure| self.cleanupDiagnostic(worker, "type-error", uintListMessage(failure.optional), failure.span),
            .uint_record => |failure| self.cleanupDiagnostic(worker, "type-error", if (failure.message == ir.none) "return violates UInt constraint in Record" else self.p.strings[failure.message], failure.span),
            .nul_path => |failure| self.cleanupDiagnostic(worker, "nul-path", "paths cannot contain NUL bytes", failure.span),
            .propagated => |failure| self.cleanupDiagnostic(worker, failure.kindName(), failure.message, if (worker != null) failure.span else failure.span + 1),
            .runtime_error => |failure| if (std.mem.eql(u8, failure.kind, "canceled"))
                self.cleanupDiagnostic(null, failure.kind, failure.message, failure.span)
            else if (worker != null) self.cleanupDiagnostic(worker, failure.kind, failure.message, failure.span) else try self.renderFailure(),
            .stream_producer => |failure| self.cleanupDiagnostic(worker, failure.kind, failure.message orelse failure.kind, self.frames.items[self.frames.items.len - 1].stream.?.origin),
            .result_failure => |failure| blk: {
                if (worker) |fault| {
                    break :blk failure.cleanup_rendered orelse try self.cleanupDiagnostic(worker, failure.kindName(), (try failure.detail.display(self.arena)).bytes, fault.call_span);
                }
                if (self.capturedActionSpan() orelse failure.origin) |span| {
                    break :blk self.cleanupDiagnostic(null, failure.kindName(), (try failure.detail.display(self.arena)).bytes, span);
                }
                break :blk self.renderFailure();
            },
            else => if (worker) |fault| self.renderCapturedWorkerFault(fault) else try self.renderFailure(),
        };
    }

    fn databaseFailure(self: *Machine, operation: []const u8, kind: ResultFailureKind, detail: []const u8) Error!Slot {
        const message = try self.ownStr(try std.fmt.allocPrint(self.heap, "sqlite.{s}: {s}", .{ operation, detail }));
        errdefer self.release(message);
        const failure = try self.heap.create(ResultFailure);
        failure.* = .{ .kind = kind, .detail = .{ .text = message.str }, .refs = 1 };
        return .{ .result_fail = failure };
    }

    fn sqliteFailure(self: *Machine, operation: []const u8, kind: ResultFailureKind, detail: []const u8) Error!Slot {
        return self.sqliteCodedFailure(operation, kind, detail, null);
    }

    fn sqliteCodedFailure(self: *Machine, operation: []const u8, kind: ResultFailureKind, detail: []const u8, code: ?c_int) Error!Slot {
        const family = for (self.p.types, 0..) |desc, index| {
            if (desc == .error_family and sqlite_adapter.isFamily(desc.error_family)) break index;
        } else return self.databaseFailure(operation, kind, detail);
        const variant: sqlite_adapter.Variant = switch (kind) {
            .sqlite_closed => .Closed,
            .sqlite_open => .Open,
            .sqlite_invalid_argument => .InvalidArgument,
            .sqlite_invalid_data => .InvalidData,
            .sqlite_limit => .Limit,
            .sqlite_busy => .Busy,
            .sqlite_constraint => .Constraint,
            .sqlite_canceled => .Canceled,
            else => .Engine,
        };
        const typed = typed: {
            const message = try self.ownStr(try std.fmt.allocPrint(self.heap, "sqlite.{s}: {s}", .{ operation, detail }));
            errdefer self.release(message);
            const name = try self.ownStr(try self.heap.dupe(u8, operation));
            errdefer self.release(name);
            const primary: Slot = if (code) |value| .{ .int = value & 255 } else .none;
            const extended: Slot = if (code) |value| .{ .int = value } else .none;
            const fields = try self.heap.dupe(Slot, &.{ message, name, primary, extended });
            errdefer self.heap.free(fields);
            const payload = try self.heap.create(TypedError);
            payload.* = .{ .refs = 1, .family = @enumFromInt(family), .variant = @intFromEnum(variant), .fields = fields };
            break :typed payload;
        };
        defer self.release(.{ .typed_error = typed });
        const result = try self.heap.create(ResultFailure);
        errdefer self.heap.destroy(result);
        result.* = try self.typedErrorFailure(typed);
        return .{ .result_fail = result };
    }

    fn openFsRoot(self: *Machine, path: []const u8, span: u32) Error!Slot {
        if (std.mem.indexOfScalar(u8, path, 0) != null) return self.failureValue("file name contained an unexpected NUL byte", "fs-root", span);
        var scratch = std.heap.ArenaAllocator.init(self.heap);
        defer scratch.deinit();
        const allocator = scratch.allocator();
        const absolute = if (std.fs.path.isAbsolute(path)) path else try std.fs.path.join(allocator, &.{ self.cwd, path });
        const root = Root.open(absolute) catch |err| {
            const detail = try fileErrorDetail(allocator, err);
            const failure = try self.failureValue(detail.message, "fs-root", span);
            failure.result_fail.errno = detail.errno;
            return failure;
        };
        return self.ownFsRoot(root, null);
    }

    fn ownFsRoot(self: *Machine, root: Root, temporary_path: ?[]u8) Error!Slot {
        const resource = self.heap.create(FsRoot) catch |err| {
            root.close();
            return err;
        };
        resource.* = .{ .root = root, .temporary_path = temporary_path };
        return self.successValue(.{ .fs_root = resource });
    }

    fn closeFsRoot(self: *Machine, root: *FsRoot, if_open: bool, span: u32) Error!Slot {
        const dir = root.root orelse return if (if_open) .{ .result_ok = null } else self.inactiveRoot(span);
        defer dir.close();
        root.root = null;
        const path = root.temporary_path orelse return .{ .result_ok = null };
        root.temporary_path = null;
        defer self.heap.free(path);
        const reason = switch (try temp_root.remove(self.heap, dir.fd, path)) {
            .removed => return .{ .result_ok = null },
            .replaced => "temporary root was moved or replaced; its directory was left in place",
            .changed => "directory tree changed while it was being removed",
            .failed => |errno| try osErrorMessage(self.arena, errno),
        };
        const message = try std.fmt.allocPrint(self.arena, "could not remove temporary root: {s}", .{reason});
        return self.failureValue(message, "fs-root", span);
    }

    fn inactiveRoot(self: *Machine, span: u32) Error!Slot {
        return self.failureValue("root handle is not active", "fs-root", span);
    }

    fn rootFileFailure(self: *Machine, operation: []const u8, err: anyerror, span: u32) Error!Slot {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        if (err == error.Canceled) return error.Canceled;
        const detail = try fileErrorDetail(self.arena, err);
        const failure = try self.failureValue(detail.message, operation, span);
        failure.result_fail.errno = detail.errno;
        return failure;
    }

    const RootEntry = union(enum) {
        entry: struct { parent: std.posix.fd_t, name: [std.posix.PATH_MAX - 1:0]u8 },
        failure: Slot,
    };

    fn openRootEntry(self: *Machine, root_fd: std.posix.fd_t, path: []const u8, kind: []const u8, span: u32) Error!RootEntry {
        if (@import("types.zig").relativePathProblem(path)) |problem| {
            return .{ .failure = try self.failureValue(switch (problem) {
                .empty => "rooted path cannot be empty",
                .absolute => "rooted path cannot be absolute",
                .escapes_start => "rooted path cannot escape the root",
            }, kind, span) };
        }
        if (std.mem.indexOfScalar(u8, path, 0) != null) return .{ .failure = try self.failureValue("rooted path cannot contain an embedded NUL byte", kind, span) };
        const leaf = rootLeaf(path) orelse return .{ .failure = try self.failureValue("path must name an entry below the root", kind, span) };
        const name = std.posix.toPosixPath(leaf.name) catch return .{ .failure = try self.hostFailure(kind, null, .NAMETOOLONG, span) };
        return switch (rootfs.confine.openObservation(root_fd, leaf.parent, .directory)) {
            .fd => |fd| .{ .entry = .{ .parent = fd, .name = name } },
            .invalid_path => .{ .failure = try self.failureValue("rooted path cannot escape the root", kind, span) },
            .errno => |code| .{ .failure = try self.hostFailure(kind, null, code, span) },
        };
    }

    fn makeRootDirs(self: *Machine, root_fd: std.posix.fd_t, path: []const u8, mode: std.posix.mode_t, kind: []const u8, span: u32) Error!?Slot {
        var end: usize = 0;
        while (end < path.len) {
            end = if (std.mem.indexOfScalarPos(u8, path, end + 1, '/')) |slash| slash else path.len;
            if (rootLeaf(path[0..end]) == null) continue;
            switch (try self.openRootEntry(root_fd, path[0..end], kind, span)) {
                .failure => |failure| return failure,
                .entry => |entry| {
                    defer _ = std.c.close(entry.parent);
                    const code = std.posix.errno(std.c.mkdirat(entry.parent, &entry.name, mode));
                    if (code != .SUCCESS and code != .EXIST) return try self.hostFailure(kind, null, code, span);
                },
            }
        }
        return null;
    }

    fn rootedEntryCall(self: *Machine, call: host_api.Call, root_fd: std.posix.fd_t, args: HostOperands, span: u32) Error!Slot {
        switch (call) {
            .root_mkdir => {
                const kind = "fs-root-mkdir";
                const path = args.path(1);
                const raw_mode = args.optionalInt(2) orelse 0o777;
                if (raw_mode < 0 or raw_mode > 0o7777) return self.failureValue("mode is out of range", kind, span);
                const mode: std.posix.mode_t = @intCast(raw_mode);
                if (args.flag(3, false)) {
                    if (try self.makeRootDirs(root_fd, path, mode, kind, span)) |failure| return failure;
                    return .{ .result_ok = null };
                }
                const entry = switch (try self.openRootEntry(root_fd, path, kind, span)) {
                    .failure => |failure| return failure,
                    .entry => |entry| entry,
                };
                defer _ = std.c.close(entry.parent);
                return self.hostUnit(std.posix.errno(std.c.mkdirat(entry.parent, &entry.name, mode)), kind, null, span);
            },
            .root_symlink => {
                const kind = "fs-root-symlink";
                const target = std.posix.toPosixPath(args.path(1)) catch return self.hostFailure(kind, null, .NAMETOOLONG, span);
                const path = args.path(2);
                if (args.flag(3, true)) if (rootLeaf(path)) |leaf| if (!std.mem.eql(u8, leaf.parent, ".")) {
                    if (try self.makeRootDirs(root_fd, leaf.parent, 0o777, kind, span)) |failure| return failure;
                };
                const entry = switch (try self.openRootEntry(root_fd, path, kind, span)) {
                    .failure => |failure| return failure,
                    .entry => |entry| entry,
                };
                defer _ = std.c.close(entry.parent);
                var code = std.posix.errno(std.c.symlinkat(&target, entry.parent, &entry.name));
                if (code == .EXIST and args.flag(4, true)) {
                    var probe: [1]u8 = undefined;
                    if (std.posix.errno(std.c.readlinkat(entry.parent, &entry.name, &probe, probe.len)) == .SUCCESS) {
                        code = std.posix.errno(std.c.unlinkat(entry.parent, &entry.name, 0));
                        if (code == .SUCCESS) code = std.posix.errno(std.c.symlinkat(&target, entry.parent, &entry.name));
                    }
                }
                return self.hostUnit(code, kind, null, span);
            },
            .root_readlink => {
                const kind = "fs-root-readlink";
                const entry = switch (try self.openRootEntry(root_fd, args.path(1), kind, span)) {
                    .failure => |failure| return failure,
                    .entry => |entry| entry,
                };
                defer _ = std.c.close(entry.parent);
                var buffer: [std.fs.max_path_bytes]u8 = undefined;
                const count = std.c.readlinkat(entry.parent, &entry.name, &buffer, buffer.len);
                const code = std.posix.errno(count);
                if (code != .SUCCESS) return self.hostFailure(kind, null, code, span);
                return self.successValue(try self.ownPath(try self.heap.dupe(u8, buffer[0..@intCast(count)])));
            },
            else => unreachable,
        }
    }

    fn rootedHostCall(self: *Machine, call: host_api.Call, args: HostOperands, span: u32) Error!Slot {
        const resource = args.get(0).?.fs_root;
        if (call == .root_close) return self.closeFsRoot(resource, false, span);
        const root = resource.root orelse return self.inactiveRoot(span);
        if (call == .root_path) {
            const dir: std.Io.Dir = .{ .handle = root.fd };
            var buffer: [std.fs.max_path_bytes]u8 = undefined;
            const len = dir.realPath(self.host.io, &buffer) catch |err| return self.rootFileFailure("fs-root", err, span);
            return self.successValue(try self.ownPath(try self.heap.dupe(u8, buffer[0..len])));
        }
        const path = args.path(1);
        switch (call) {
            .root_open_root => {
                const fd = rootfs.confine.open(root.fd, path, .dir, 0, false) catch |err| return self.rootFileFailure("fs-root", err, span);
                return self.ownFsRoot(.{ .fd = fd }, null);
            },
            .root_exists => {
                const file = root.openFile(path) catch |err| switch (err) {
                    error.FileNotFound => return self.successValue(.{ .boolean = false }),
                    else => return self.rootFileFailure("fs-root-exists", err, span),
                };
                file.close(self.host.io);
                return self.successValue(.{ .boolean = true });
            },
            .root_mkdir, .root_symlink, .root_readlink => return self.rootedEntryCall(call, root.fd, args, span),
            .root_read_bytes => {
                const kind = "fs-root-read";
                const fd = switch (rootfs.confine.openObservation(root.fd, path, .read)) {
                    .fd => |fd| fd,
                    .invalid_path => return self.failureValue("rooted path cannot escape the root", kind, span),
                    .errno => |code| return self.hostFailure(kind, null, code, span),
                };
                defer _ = std.c.close(fd);
                var bytes: std.ArrayList(u8) = .empty;
                defer bytes.deinit(self.heap);
                var chunk: [65536]u8 = undefined;
                while (true) {
                    const count = std.c.read(fd, &chunk, chunk.len);
                    const code = std.posix.errno(count);
                    if (code == .INTR) continue;
                    if (code != .SUCCESS) return self.hostFailure(kind, null, code, span);
                    if (count == 0) break;
                    try bytes.appendSlice(self.heap, chunk[0..@intCast(count)]);
                }
                return self.successValue(.{ .bytes = (try self.ownStr(try bytes.toOwnedSlice(self.heap))).str });
            },
            .root_read_text => {
                const bytes = root.readAlloc(self.host.io, self.heap, path, std.math.maxInt(usize)) catch |err| return self.rootFileFailure("fs-root-read", err, span);
                if (!std.unicode.utf8ValidateSlice(bytes)) {
                    const offset = invalidUtf8Offset(bytes);
                    self.heap.free(bytes);
                    return self.failureValue(try std.fmt.allocPrint(self.arena, "file is not valid UTF-8 at byte {d}", .{offset}), "invalid-utf8", span);
                }
                return self.successValue(try self.ownStr(bytes));
            },
            .root_write => {
                const value = args.get(2).?;
                const bytes = if (value == .str) value.str.bytes else value.bytes.bytes;
                root.write(self.host.io, path, bytes, 0o666) catch |err| return self.rootFileFailure("fs-root-write", err, span);
                return .{ .result_ok = null };
            },
            else => unreachable,
        }
    }

    fn lockFile(self: *Machine, scratch: std.mem.Allocator, args: HostOperands, span: u32) Error!Slot {
        const shown = args.get(0).?.path;
        const path = try self.hostPath(scratch, shown.bytes);
        const fd = switch (hostOpen(path, .{ .ACCMODE = .RDWR, .CREAT = true, .CLOEXEC = true }, 0o666)) {
            .fd => |fd| fd,
            .errno => |code| return self.hostFailure("fs-lock", null, code, span),
        };
        var owned = true;
        defer if (owned) { _ = std.c.close(fd); };
        const shared = args.flag(1, false);
        const mode: c_int = if (shared) std.posix.LOCK.SH else std.posix.LOCK.EX;
        const nonblocking: c_int = if (args.flag(2, false)) std.posix.LOCK.NB else 0;
        const flags = mode | nonblocking;
        const status = std.posix.errno(std.c.flock(fd, flags));
        if (status != .SUCCESS) return self.hostFailure("fs-lock", null, status, span);
        if (self.lock_owner == 0) self.lock_owner = next_lock_owner.fetchAdd(1, .monotonic);
        self.next_lock += 1;
        const id = self.next_lock;
        const lock: FsLock = .{ .owner = self.lock_owner, .id = id, .path = share(.{ .path = shown }).path, .shared = shared };
        const result = try self.successValue(.{ .fs_lock = lock });
        errdefer self.release(result);
        try self.locks.ensureUnusedCapacity(self.heap, 1);
        try self.ownHost(.{ .fs_lock = lock });
        self.locks.putAssumeCapacity(id, fd);
        owned = false;
        return result;
    }

    fn unlockFile(self: *Machine, lock: FsLock, if_held: bool, span: u32) Error!Slot {
        if (lock.owner != self.lock_owner) return self.failureValue("lock handle is not active", "fs-lock", span);
        const entry = self.locks.fetchRemove(lock.id) orelse return if (if_held)
            .{ .result_ok = null }
        else
            self.failureValue("lock handle is not active", "fs-lock", span);
        defer _ = std.c.close(entry.value);
        self.forgetResource(.{ .fs_lock = lock });
        return self.hostUnit(std.posix.errno(std.c.flock(entry.value, std.posix.LOCK.UN)), "fs-lock", null, span);
    }

    const RootObservationError = union(enum) {
        invalid_path,
        errno: std.posix.E,

        fn state(failure: RootObservationError) []const u8 {
            return switch (failure) {
                .errno => |code| switch (code) {
                    .NOENT => "absent",
                    .ACCES, .PERM => "permission_denied",
                    else => "read_failure",
                },
                .invalid_path => "read_failure",
            };
        }

        fn kind(failure: RootObservationError) []const u8 {
            return switch (failure) {
                .invalid_path => "invalid_input",
                .errno => |code| switch (code) {
                    .NOENT => "not_found",
                    .ACCES, .PERM => "permission_denied",
                    .INTR => "interrupted",
                    .AGAIN => "would_block",
                    .TIMEDOUT => "timed_out",
                    .INVAL => "invalid_input",
                    .NOMEM => "out_of_memory",
                    else => "other",
                },
            };
        }
    };

    fn rootedRead(self: *Machine, root: *FsRoot, path: []const u8, max_bytes: i64, result_type: ir.Type, span: u32) (Error || error{Failed})!Slot {
        if (max_bytes < 0 or max_bytes > fs_root_contract.max_read_limit) {
            return self.failureValue(std.fmt.comptimePrint("max_bytes must be between 0 and {d}", .{fs_root_contract.max_read_limit}), "fs-root-read-result", span);
        }
        const limit: usize = @intCast(max_bytes);
        const fd = switch (rootfs.confine.openObservation((root.root orelse return self.inactiveRoot(span)).fd, path, .read)) {
            .fd => |fd| fd,
            .invalid_path => return self.rootReadRecord(result_type, null, .invalid_path, false),
            .errno => |code| return self.rootReadRecord(result_type, null, .{ .errno = code }, false),
        };
        defer _ = std.posix.system.close(fd);
        var data: std.ArrayList(u8) = .empty;
        defer data.deinit(self.heap);
        var scratch: [8192]u8 = undefined;
        while (data.items.len <= limit) {
            try self.checkTestDeadline();
            const wanted = @min(scratch.len, limit + 1 - data.items.len);
            const count = std.posix.system.read(fd, &scratch, wanted);
            switch (std.posix.errno(count)) {
                .SUCCESS => {
                    if (count == 0) break;
                    try data.appendSlice(self.heap, scratch[0..@intCast(count)]);
                },
                .INTR => continue,
                else => |code| return self.rootReadRecord(result_type, if (data.items.len == 0) null else data.items, .{ .errno = code }, false),
            }
        }
        return self.rootReadRecord(result_type, data.items[0..@min(limit, data.items.len)], null, data.items.len > limit);
    }

    fn rootReadRecord(self: *Machine, result_type: ir.Type, data: ?[]const u8, failure: ?RootObservationError, truncated: bool) Error!Slot {
        const bytes: Slot = if (data) |input| .{ .bytes = (try self.ownStr(try self.heap.dupe(u8, input))).str } else .none;
        defer self.release(bytes);
        const values = std.enums.EnumArray(fs_root_contract.ReadField, Slot).init(.{
            .data = bytes,
            .errno = rootObservationErrno(failure),
            .error_kind = if (failure) |problem| staticText(problem.kind()) else .none,
            .state = staticText(if (failure) |problem| problem.state() else "observed"),
            .truncated = .{ .boolean = truncated },
        });
        return self.rootObservationRecord(result_type, &values.values);
    }

    fn rootObservationErrno(failure: ?RootObservationError) Slot {
        return if (failure != null and failure.? == .errno) .{ .int = @intFromEnum(failure.?.errno) } else .none;
    }

    fn staticText(text: []const u8) Slot {
        return .{ .str = .{ .bytes = text, .obj = null } };
    }

    fn rootObservationRecord(self: *Machine, result_type: ir.Type, values: []const Slot) Error!Slot {
        const view: ir.types.View = .{ .descs = self.p.types };
        const fields = view.desc(view.desc(result_type).result).record;
        return self.successValue(.{ .record = try self.newRecord(fields, values) });
    }

    const RootLeaf = struct { parent: []const u8, name: []const u8 };

    fn rootLeaf(path: []const u8) ?RootLeaf {
        var rest = path;
        while (true) {
            rest = std.mem.trimEnd(u8, rest, "/");
            if (rest.len == 0) return null;
            const start = if (std.mem.lastIndexOfScalar(u8, rest, '/')) |slash| slash + 1 else 0;
            const name = rest[start..];
            if (std.mem.eql(u8, name, "..")) return null;
            if (std.mem.eql(u8, name, ".")) {
                rest = rest[0..start];
                continue;
            }
            return .{ .parent = if (start == 0) "." else rest[0..start], .name = name };
        }
    }

    fn rootedReadlink(self: *Machine, root: *FsRoot, path: []const u8, result_type: ir.Type, span: u32) Error!Slot {
        const kind = "fs-root-readlink-result";
        if (@import("types.zig").relativePathProblem(path)) |problem| {
            return self.failureValue(switch (problem) {
                .empty => "rooted path cannot be empty",
                .absolute => "rooted path cannot be absolute",
                .escapes_start => "rooted path cannot escape the root",
            }, kind, span);
        }
        if (std.mem.indexOfScalar(u8, path, 0) != null) return self.failureValue("rooted path cannot contain an embedded NUL byte", kind, span);
        const leaf = rootLeaf(path) orelse return self.failureValue("path must name an entry below the root", kind, span);
        const name = std.posix.toPosixPath(leaf.name) catch return self.rootLinkRecord(result_type, .none, .{ .errno = .NAMETOOLONG });
        const parent = switch (rootfs.confine.openObservation((root.root orelse return self.inactiveRoot(span)).fd, leaf.parent, .directory)) {
            .fd => |fd| fd,
            .invalid_path => return self.rootLinkRecord(result_type, .none, .invalid_path),
            .errno => |code| return self.rootLinkRecord(result_type, .none, .{ .errno = code }),
        };
        defer _ = std.posix.system.close(parent);
        var storage: std.ArrayList(u8) = .empty;
        defer storage.deinit(self.heap);
        var scratch: [1024]u8 = undefined;
        var buffer: []u8 = &scratch;
        while (true) {
            const count = std.c.readlinkat(parent, &name, buffer.ptr, buffer.len);
            const code = std.posix.errno(count);
            if (code != .SUCCESS) return self.rootLinkRecord(result_type, .none, .{ .errno = code });
            const length: usize = @intCast(count);
            if (length < buffer.len) {
                const target = try self.ownPath(try self.heap.dupe(u8, buffer[0..length]));
                defer self.release(target);
                return self.rootLinkRecord(result_type, target, null);
            }
            try storage.resize(self.heap, buffer.len * 2);
            buffer = storage.items;
        }
    }

    fn rootLinkRecord(self: *Machine, result_type: ir.Type, target: Slot, failure: ?RootObservationError) Error!Slot {
        const values = std.enums.EnumArray(fs_root_contract.ReadlinkField, Slot).init(.{
            .errno = rootObservationErrno(failure),
            .error_kind = if (failure) |problem| staticText(problem.kind()) else .none,
            .state = staticText(if (failure) |problem| problem.state() else "observed"),
            .target = target,
        });
        return self.rootObservationRecord(result_type, &values.values);
    }

    fn rootMetadataFailure(self: *Machine, code: std.posix.E, span: u32) Error!Slot {
        const message = try osErrorMessage(self.heap, code);
        defer self.heap.free(message);
        const failure = try self.failureValue(message, "fs-root-stat", span);
        failure.result_fail.errno = @intFromEnum(code);
        return failure;
    }

    fn rootedMetadata(self: *Machine, root: *FsRoot, path: Slot, result_type: ir.Type, span: u32) Error!Slot {
        const raw = path.path.bytes;
        const fd = switch (rootfs.confine.openObservation((root.root orelse return self.inactiveRoot(span)).fd, raw, .read)) {
            .fd => |fd| fd,
            .invalid_path => return self.failureValue(if (raw.len == 0) "path cannot be empty" else if (raw[0] == '/') "rooted path must be relative" else "path cannot contain an embedded NUL byte", "fs-root-stat", span),
            .errno => |code| return self.rootMetadataFailure(code, span),
        };
        defer _ = std.posix.system.close(fd);
        const stat = switch (rootfs.observeDescriptor(fd)) {
            .stat => |stat| stat,
            .errno => |code| return self.rootMetadataFailure(code, span),
        };
        const leaf = if (rootLeaf(raw)) |entry| entry.name else "";
        const name = try self.ownStr(try lossyUtf8(self.heap, leaf));
        defer self.release(name);
        const dot = std.mem.lastIndexOfScalar(u8, leaf, '.') orelse 0;
        const ext = try self.ownStr(try lossyUtf8(self.heap, if (dot == 0) "" else leaf[dot + 1 ..]));
        defer self.release(ext);
        const mode = stat.mode;
        const values = std.enums.EnumArray(fs_root_contract.MetadataField, Slot).init(.{
            .accessed = .{ .int = @intCast(@divFloor(stat.atime_ns, 1_000_000_000)) },
            .blocks_512 = .{ .int = @bitCast(stat.blocks_512) },
            .executable = .{ .boolean = mode & 0o111 != 0 },
            .ext = ext,
            .gid = .{ .int = stat.gid },
            .group_executable = .{ .boolean = mode & 0o010 != 0 },
            .kind = staticText(switch (mode & std.posix.S.IFMT) {
                std.posix.S.IFDIR => "dir",
                std.posix.S.IFREG => "file",
                std.posix.S.IFLNK => "symlink",
                else => "other",
            }),
            .mode = .{ .int = mode },
            .modified = .{ .int = @intCast(@divFloor(stat.mtime_ns, 1_000_000_000)) },
            .name = name,
            .other_executable = .{ .boolean = mode & 0o001 != 0 },
            .owner_executable = .{ .boolean = mode & 0o100 != 0 },
            .path = path,
            .setgid = .{ .boolean = mode & 0o2000 != 0 },
            .setuid = .{ .boolean = mode & 0o4000 != 0 },
            .size = .{ .int = @bitCast(stat.size) },
            .sticky = .{ .boolean = mode & 0o1000 != 0 },
            .uid = .{ .int = stat.uid },
            .world_writable = .{ .boolean = mode & 0o002 != 0 },
        });
        return self.rootObservationRecord(result_type, &values.values);
    }

    const HostOperands = struct {
        slots: []Slot,
        indexes: []const u32,

        fn get(arguments: HostOperands, index: usize) ?Slot {
            const operand = arguments.indexes[index];
            return if (operand == ir.none) null else arguments.slots[operand];
        }

        fn path(arguments: HostOperands, index: usize) []const u8 {
            return arguments.get(index).?.path.bytes;
        }

        fn int(arguments: HostOperands, index: usize) i64 {
            return arguments.get(index).?.int;
        }

        fn flag(arguments: HostOperands, index: usize, default: bool) bool {
            return if (arguments.get(index)) |value| value.boolean else default;
        }

        fn optionalInt(arguments: HostOperands, index: usize) ?i64 {
            const value = arguments.get(index) orelse return null;
            return if (value == .int) value.int else null;
        }
    };

    const TimeRequest = struct { ns: ?i64, sec: ?i64, nsec: ?i64, now: bool };

    /// One timestamp for `utimensat`: nanoseconds since the epoch, whole
    /// seconds with a nanosecond part, the kernel's current time, or omitted.
    fn timeSpec(self: *Machine, request: TimeRequest, comptime field: []const u8, span: u32) Error!union(enum) { spec: std.c.timespec, failure: Slot } {
        const nanos = std.time.ns_per_s;
        const sources = @as(u8, @intFromBool(request.ns != null)) + @intFromBool(request.sec != null) + @intFromBool(request.now);
        if (sources > 1) return .{ .failure = try self.failureValue(field ++ "_ns, " ++ field ++ "_sec and " ++ field ++ "_now are mutually exclusive", "fs-set-times", span) };
        if (request.nsec != null and request.sec == null) return .{ .failure = try self.failureValue(field ++ "_nsec requires " ++ field ++ "_sec", "fs-set-times", span) };
        if (request.now) return .{ .spec = std.c.UTIME.NOW };
        if (request.ns) |ns| return .{ .spec = .{ .sec = @divFloor(ns, nanos), .nsec = @mod(ns, nanos) } };
        if (request.sec) |sec| {
            const nsec = request.nsec orelse 0;
            if (nsec < 0 or nsec >= nanos) return .{ .failure = try self.failureValue(field ++ "_nsec must be between 0 and 999999999", "fs-set-times", span) };
            return .{ .spec = .{ .sec = sec, .nsec = nsec } };
        }
        return .{ .spec = std.c.UTIME.OMIT };
    }

    fn setTimes(self: *Machine, scratch: std.mem.Allocator, args: HostOperands, span: u32) Error!Slot {
        const access = switch (try self.timeSpec(.{ .ns = args.optionalInt(1), .sec = args.optionalInt(6), .nsec = args.optionalInt(7), .now = args.flag(3, false) }, "atime", span)) {
            .spec => |spec| spec,
            .failure => |failure| return failure,
        };
        const modification = switch (try self.timeSpec(.{ .ns = args.optionalInt(2), .sec = args.optionalInt(8), .nsec = args.optionalInt(9), .now = args.flag(4, false) }, "mtime", span)) {
            .spec => |spec| spec,
            .failure => |failure| return failure,
        };
        const raw = args.path(0);
        const path = try self.hostPath(scratch, raw);
        const times = [2]std.c.timespec{ access, modification };
        const flags: u32 = if (args.flag(5, false)) 0 else std.c.AT.SYMLINK_NOFOLLOW;
        const code = std.posix.errno(std.c.utimensat(std.c.AT.FDCWD, path, &times, flags));
        if (code != .SUCCESS) return self.hostFailure("fs-set-times", try lossyUtf8(scratch, raw), code, span);
        return self.successValue(.unit);
    }

    fn xattrCall(self: *Machine, call: host_api.Call, scratch: std.mem.Allocator, args: HostOperands, span: u32) Error!Slot {
        const kind: []const u8, const follow_index: usize = switch (call) {
            .fs_xattr_list => .{ "fs-xattr-list", 1 },
            .fs_xattr_get => .{ "fs-xattr-get", 2 },
            .fs_xattr_set => .{ "fs-xattr-set", 4 },
            else => .{ "fs-xattr-remove", 2 },
        };
        const follow = args.flag(follow_index, true);
        var flags: Xattr.Flags = .upsert;
        if (call == .fs_xattr_set) if (args.get(3)) |mode| {
            flags = std.meta.stringToEnum(Xattr.Flags, mode.str.bytes) orelse return self.failureValue("mode must be `upsert`, `create`, or `replace`", kind, span);
        };
        const path = try self.hostPath(scratch, args.path(0));
        const shown = try lossyUtf8(scratch, path);
        if (call == .fs_xattr_list) {
            const names = switch (try xattrRead(scratch, path, null, follow)) {
                .value => |value| value,
                .errno => |code| return self.hostFailure(kind, shown, code, span),
            };
            var kept: std.ArrayList([]const u8) = .empty;
            var parts = std.mem.tokenizeScalar(u8, names, 0);
            while (parts.next()) |name| {
                if (host_scalar.utf8Failure(name)) |failure| {
                    var buffer: [host_scalar.utf8_message_len]u8 = undefined;
                    const message = try std.fmt.allocPrint(scratch, "attribute name is not UTF-8: {s}", .{host_scalar.utf8Message(&buffer, failure)});
                    return self.failureValue(message, kind, span);
                }
                try kept.append(scratch, name);
            }
            std.mem.sort([]const u8, kept.items, {}, struct {
                fn less(_: void, left: []const u8, right: []const u8) bool {
                    return std.mem.order(u8, left, right) == .lt;
                }
            }.less);
            const list: Slot = .{ .list = try self.newList(&.{}, kept.items.len) };
            defer self.release(list);
            for (kept.items) |name| try self.appendString(list.list, name);
            return self.successValue(share(list));
        }
        const raw_name = args.get(1).?.str.bytes;
        if (std.mem.indexOfScalar(u8, raw_name, 0) != null) return self.hostFailure(kind, shown, .INVAL, span);
        const name = try scratch.dupeSentinel(u8, raw_name, 0);
        switch (call) {
            .fs_xattr_get => {
                const value = switch (try xattrRead(scratch, path, name, follow)) {
                    .value => |value| value,
                    .errno => |code| return self.hostFailure(kind, shown, code, span),
                };
                const text = try self.ownStr(try self.heap.dupe(u8, value));
                return self.successValue(.{ .bytes = text.str });
            },
            .fs_xattr_set => return self.hostUnit(std.posix.errno(Xattr.set(path, name, args.get(2).?.bytes.bytes, flags, follow)), kind, shown, span),
            else => return self.hostUnit(std.posix.errno(Xattr.remove(path, name, follow)), kind, shown, span),
        }
    }

    fn makeNode(self: *Machine, scratch: std.mem.Allocator, args: HostOperands, span: u32) Error!Slot {
        const kind = "fs-mknod";
        const Kind = enum { file, fifo, socket, char, block };
        const mode = args.int(2);
        if (mode < 0 or mode > 0o7777) return self.failureValue("mode is out of range", kind, span);
        const node = std.meta.stringToEnum(Kind, args.get(1).?.str.bytes) orelse
            return self.failureValue("kind must be `file`, `fifo`, `socket`, `char`, or `block`", kind, span);
        const major = if (args.get(3)) |value| value.int else 0;
        const minor = if (args.get(4)) |value| value.int else 0;
        const limit = std.math.maxInt(u32);
        if (major < 0 or major > limit or minor < 0 or minor > limit) return self.failureValue("major and minor must be between 0 and 4294967295", kind, span);
        if (node != .char and node != .block and (major != 0 or minor != 0)) return self.failureValue("major and minor apply only to `char` and `block`", kind, span);
        const dev = DeviceNumber.make(major, minor);
        const path = try self.hostPath(scratch, args.path(0));
        const shown = try lossyUtf8(scratch, path);
        const permissions: std.c.mode_t = @intCast(mode);
        const format: std.c.mode_t = switch (node) {
            .file => std.posix.S.IFREG,
            .fifo => std.posix.S.IFIFO,
            .socket => std.posix.S.IFSOCK,
            .char => std.posix.S.IFCHR,
            .block => std.posix.S.IFBLK,
        };
        if (builtin.os.tag == .linux) return self.hostUnit(std.posix.errno(mknodat(std.c.AT.FDCWD, path, format | permissions, @bitCast(dev))), kind, shown, span);
        const code: std.posix.E = switch (node) {
            .file => code: {
                const fd = std.c.open(path, .{ .ACCMODE = .WRONLY, .CREAT = true, .EXCL = true, .CLOEXEC = true }, permissions);
                if (fd < 0) break :code std.posix.errno(fd);
                _ = std.c.close(fd);
                break :code .SUCCESS;
            },
            .fifo => std.posix.errno(mkfifo(path, permissions)),
            .socket => .OPNOTSUPP,
            .char, .block => std.posix.errno(mknod(path, format | permissions, @truncate(dev))),
        };
        return self.hostUnit(code, kind, shown, span);
    }

    /// Rust's data_ranges: the file's data extents by SEEK_DATA and SEEK_HOLE,
    /// or one extent when the filesystem does not report holes.
    fn dataRanges(self: *Machine, scratch: std.mem.Allocator, args: HostOperands, result_type: ir.Type, span: u32) Error!Slot {
        const kind = "fs-data-ranges";
        const path = try self.hostPath(scratch, args.path(0));
        const shown = try lossyUtf8(scratch, path);
        const fd = std.c.open(path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true });
        if (fd < 0) return self.hostFailure(kind, shown, std.posix.errno(fd), span);
        defer _ = std.c.close(fd);
        const size: i64 = switch (hostStat(fd, null, true)) {
            .stat => |stat| stat.size,
            .errno => |code| return self.hostFailure(kind, shown, code, span),
        };
        const extents = switch (try dataExtents(scratch, fd, size)) {
            .extents => |extents| extents,
            .errno => |code| return self.hostFailure(kind, shown, code, span),
        };
        const view: ir.types.View = .{ .descs = self.p.types };
        const fields = view.desc(view.desc(view.desc(result_type).result).list).record;
        const list: Slot = .{ .list = try self.newList(&.{}, extents.len) };
        defer self.release(list);
        for (extents) |extent| {
            const values = [_]Slot{ .{ .int = extent[1] }, .{ .int = extent[0] } };
            try list.list.items.append(self.heap, .{ .record = try self.newRecord(fields, &values) });
        }
        return self.successValue(share(list));
    }

    const MountSource = struct { filesystem: []const u8, mounted_on: []const u8, fstype: []const u8, device: i64, mount_id: ?u64 = null };

    fn mountSources(self: *Machine, scratch: std.mem.Allocator, span: u32) Error!union(enum) { sources: []const MountSource, failure: Slot } {
        var sources: std.ArrayList(MountSource) = .empty;
        if (builtin.os.tag.isDarwin()) {
            var entries: ?[*]StatFs = null;
            const count = getmntinfo(&entries, 2);
            if (count <= 0) return .{ .failure = try self.failureValue(try osErrorMessage(scratch, std.posix.errno(-1)), "fs-mount", span) };
            const mounted = entries orelse return .{ .failure = try self.failureValue("getmntinfo returned a null mount table", "fs-mount", span) };
            for (mounted[0..@intCast(count)]) |*entry| {
                const mounted_on = try scratch.dupe(u8, std.mem.sliceTo(&entry.f_mntonname, 0));
                const at = try scratch.dupeSentinel(u8, mounted_on, 0);
                try sources.append(scratch, .{
                    .filesystem = try lossyUtf8(scratch, std.mem.sliceTo(&entry.f_mntfromname, 0)),
                    .mounted_on = mounted_on,
                    .fstype = try lossyUtf8(scratch, std.mem.sliceTo(&entry.f_fstypename, 0)),
                    .device = switch (hostStat(-1, at, true)) {
                        .stat => |stat| stat.dev,
                        .errno => 0,
                    },
                });
            }
            return .{ .sources = sources.items };
        }
        const data = std.Io.Dir.cwd().readFileAlloc(self.host.io, "/proc/self/mountinfo", scratch, .unlimited) catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            const detail = try fileErrorDetail(scratch, err);
            const failure = try self.failureValue(detail.message, "fs-mount", span);
            failure.result_fail.errno = detail.errno;
            if (err == error.FileNotFound) failure.result_fail.facets.insert(.not_found);
            return .{ .failure = failure };
        };
        var lines = std.mem.splitScalar(u8, data, '\n');
        while (lines.next()) |line| {
            const separator = std.mem.indexOf(u8, line, " - ") orelse continue;
            var left: [5][]const u8 = undefined;
            var left_count: usize = 0;
            var left_words = std.mem.splitScalar(u8, line[0..separator], ' ');
            while (left_words.next()) |word| : (left_count += 1) if (left_count < left.len) {
                left[left_count] = word;
            };
            var right_words = std.mem.splitScalar(u8, line[separator + 3 ..], ' ');
            const fstype = right_words.next() orelse continue;
            const filesystem = right_words.next() orelse continue;
            if (left_count < 5) continue;
            const device: i64 = device: {
                const colon = std.mem.indexOfScalar(u8, left[2], ':') orelse break :device 0;
                const major_number = std.fmt.parseInt(u32, left[2][0..colon], 10) catch break :device 0;
                const minor_number = std.fmt.parseInt(u32, left[2][colon + 1 ..], 10) catch break :device 0;
                break :device DeviceNumber.make(major_number, minor_number);
            };
            try sources.append(scratch, .{
                .filesystem = try lossyUtf8(scratch, try unescapeMount(scratch, filesystem)),
                .mounted_on = try unescapeMount(scratch, left[4]),
                .fstype = try lossyUtf8(scratch, fstype),
                .device = device,
                .mount_id = std.fmt.parseInt(u64, left[0], 10) catch null,
            });
        }
        return .{ .sources = sources.items };
    }

    fn unescapeMount(scratch: std.mem.Allocator, bytes: []const u8) error{OutOfMemory}![]const u8 {
        var result: std.ArrayList(u8) = .empty;
        var index: usize = 0;
        while (index < bytes.len) {
            if (bytes[index] == '\\' and index + 3 < bytes.len) {
                const octal = bytes[index + 1 .. index + 4];
                if (for (octal) |digit| {
                    if (digit < '0' or digit > '7') break false;
                } else true) {
                    const decoded = @as(u16, octal[0] - '0') * 64 + @as(u16, octal[1] - '0') * 8 + (octal[2] - '0');
                    if (decoded <= 0xff) {
                        try result.append(scratch, @intCast(decoded));
                        index += 4;
                        continue;
                    }
                }
            }
            try result.append(scratch, bytes[index]);
            index += 1;
        }
        return result.items;
    }

    fn capacityPercent(used: u64, available: u64) i64 {
        const denominator = used +| available;
        if (denominator == 0) return 0;
        return @bitCast(((used *| 100) +| (denominator - 1)) / denominator);
    }

    fn mountRecord(self: *Machine, fields: []const ir.types.Field, source: MountSource, stats: StatVfs) Error!Slot {
        const block_size: u128 = if (stats.f_frsize == 0) stats.f_bsize else stats.f_frsize;
        const toK = struct {
            fn of(blocks: u128, size: u128) u64 {
                return @intCast(@min((blocks *| size) / 1024, std.math.maxInt(u64)));
            }
        }.of;
        const blocks_1k = toK(stats.f_blocks, block_size);
        const available_1k = toK(stats.f_bavail, block_size);
        const used_1k = blocks_1k -| toK(stats.f_bfree, block_size);
        const files: u64 = @intCast(stats.f_files);
        const files_free: u64 = @intCast(stats.f_ffree);
        const files_used = files -| files_free;
        const filesystem = try self.ownStr(try self.heap.dupe(u8, source.filesystem));
        defer self.release(filesystem);
        const fstype = try self.ownStr(try self.heap.dupe(u8, source.fstype));
        defer self.release(fstype);
        const mounted_on = try self.ownPath(try self.heap.dupe(u8, source.mounted_on));
        defer self.release(mounted_on);
        const values = [_]Slot{
            .{ .int = @bitCast(available_1k) },
            .{ .int = @bitCast(blocks_1k) },
            .{ .int = capacityPercent(used_1k, available_1k) },
            .{ .int = source.device },
            .{ .int = @bitCast(files) },
            .{ .int = capacityPercent(files_used, files_free) },
            .{ .int = @bitCast(files_free) },
            .{ .int = @bitCast(files_used) },
            filesystem,
            fstype,
            mounted_on,
            .{ .boolean = stats.f_flag & 1 != 0 },
            .{ .int = @bitCast(used_1k) },
        };
        return .{ .record = try self.newRecord(fields, &values) };
    }

    fn mountsCall(self: *Machine, scratch: std.mem.Allocator, result_type: ir.Type, span: u32) Error!Slot {
        const sources = switch (try self.mountSources(scratch, span)) {
            .sources => |sources| sources,
            .failure => |failure| return failure,
        };
        const view: ir.types.View = .{ .descs = self.p.types };
        const fields = view.desc(view.desc(view.desc(result_type).result).stream).record;
        const records = try self.newList(&.{}, sources.len);
        var own_records = true;
        defer if (own_records) self.release(.{ .list = records });
        for (sources) |source| {
            var stats: StatVfs = undefined;
            if (statvfs(try scratch.dupeSentinel(u8, source.mounted_on, 0), &stats) != 0) {
                const code = std.posix.errno(-1);
                if (code == .ACCES or code == .PERM) continue;
                return self.hostFailure("fs-mount", null, code, span);
            }
            const entry = try self.mountRecord(fields, source, stats);
            errdefer self.release(entry);
            try records.items.append(self.heap, entry);
        }
        const snapshot = try self.heap.create(StreamCursor);
        snapshot.* = .{ .refs = 1, .origin = span, .source = .{ .directory_snapshot = .{ .entries = records } } };
        own_records = false;
        return self.successValue(.{ .stream = snapshot });
    }

    fn mountFor(self: *Machine, scratch: std.mem.Allocator, args: HostOperands, result_type: ir.Type, span: u32) Error!Slot {
        const target = try self.hostPath(scratch, args.path(0));
        const sources = switch (try self.mountSources(scratch, span)) {
            .sources => |sources| sources,
            .failure => |failure| return failure,
        };
        const selected: ?MountSource = selected: {
            if (builtin.os.tag.isDarwin()) {
                var stats: StatFs = undefined;
                if (statfs(target, &stats) == 0) {
                    const mounted_on = std.mem.sliceTo(&stats.f_mntonname, 0);
                    for (sources) |source| if (std.mem.eql(u8, source.mounted_on, mounted_on)) break :selected source;
                }
            }
            if (builtin.os.tag == .linux) {
                var stx: std.os.linux.Statx = undefined;
                const mnt_id_mask: u32 = 0x1000;
                const code = std.os.linux.errno(std.os.linux.statx(std.os.linux.AT.FDCWD, target, 0, @bitCast(mnt_id_mask), &stx));
                if (code == .SUCCESS and @as(u32, @bitCast(stx.mask)) & mnt_id_mask != 0) {
                    const id = stx.mnt_id;
                    for (sources) |source| if (source.mount_id == id) break :selected source;
                    break :selected null;
                }
            }
            var buffer: [std.fs.max_path_bytes]u8 = undefined;
            const resolved: []const u8 = if (std.c.realpath(target, &buffer)) |found| std.mem.sliceTo(found, 0) else std.mem.sliceTo(target, 0);
            var best: ?MountSource = null;
            var best_depth: usize = 0;
            for (sources) |source| {
                if (!pathStartsWith(resolved, source.mounted_on)) continue;
                const depth = pathComponents(source.mounted_on);
                if (best == null or depth >= best_depth) {
                    best = source;
                    best_depth = depth;
                }
            }
            break :selected best;
        };
        const source = selected orelse return self.failureValue("mount not found", "fs-mount", span);
        var stats: StatVfs = undefined;
        if (statvfs(target, &stats) != 0) return self.hostFailure("fs-mount", null, std.posix.errno(-1), span);
        const view: ir.types.View = .{ .descs = self.p.types };
        const fields = view.desc(view.desc(result_type).result).record;
        return self.successValue(try self.mountRecord(fields, source, stats));
    }

    fn pathComponents(path: []const u8) usize {
        var count: usize = if (std.mem.startsWith(u8, path, "/")) 1 else 0;
        var parts = std.mem.tokenizeScalar(u8, path, '/');
        while (parts.next()) |part| {
            if (!std.mem.eql(u8, part, ".")) count += 1;
        }
        return count;
    }

    fn pathStartsWith(path: []const u8, prefix: []const u8) bool {
        var whole = std.mem.tokenizeScalar(u8, path, '/');
        var base = std.mem.tokenizeScalar(u8, prefix, '/');
        if (std.mem.startsWith(u8, prefix, "/") != std.mem.startsWith(u8, path, "/")) return false;
        while (base.next()) |part| {
            if (std.mem.eql(u8, part, ".")) continue;
            const next = while (whole.next()) |candidate| {
                if (!std.mem.eql(u8, candidate, ".")) break candidate;
            } else return false;
            if (!std.mem.eql(u8, next, part)) return false;
        }
        return true;
    }

    const CopyMethod = enum { clone, copy_file_range, read_write };
    const CopyFailure = union(enum) { errno: std.posix.E, message: []const u8 };
    const CopyPolicy = enum { auto, always, never };
    const CopyOutcome = struct { method: CopyMethod, bytes: i64, holes: i64 };
    const CopyStep = union(enum) { done: CopyOutcome, errno: std.posix.E };
    const CopyAttempts = struct { reflink: ?std.posix.E = null, offload: ?std.posix.E = null };

    fn copyableKind(mode: u32) bool {
        const kind = mode & std.posix.S.IFMT;
        return kind == std.posix.S.IFREG or kind == std.posix.S.IFIFO or kind == std.posix.S.IFCHR or kind == std.posix.S.IFBLK;
    }

    fn copyFile(self: *Machine, scratch: std.mem.Allocator, args: HostOperands, result_type: ir.Type, span: u32) Error!Slot {
        const kind = "fs-copy";
        var policies: [2]CopyPolicy = .{ .auto, .never };
        for (&policies, [_]usize{ 2, 3 }, [_][]const u8{ "sparse must be `auto`, `always`, or `never`", "reflink must be `auto`, `always`, or `never`" }) |*policy, index, refusal| {
            const text = args.get(index) orelse continue;
            policy.* = std.meta.stringToEnum(CopyPolicy, text.str.bytes) orelse return self.failureValue(refusal, kind, span);
        }
        const source = try self.hostPath(scratch, args.path(0));
        const dest = try self.hostPath(scratch, args.path(1));
        const shown = try std.fmt.allocPrint(scratch, "{s} -> {s}", .{ try lossyUtf8(scratch, source), try lossyUtf8(scratch, dest) });
        var attempts: CopyAttempts = .{};
        var replaced = false;
        const outcome = copyFileUnnamed(scratch, source, dest, .{
            .sparse = policies[0],
            .reflink = policies[1],
            .overwrite = args.flag(4, true),
            .mode = args.optionalInt(5),
            .force = args.flag(6, false),
        }, &attempts, &replaced) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
        };
        const done = switch (outcome) {
            .done => |done| done,
            .failure => |failure| return switch (failure) {
                .errno => |code| self.hostFailure(kind, shown, code, span),
                .message => |message| self.hostRefusal(kind, shown, message, span),
            },
        };
        var errors: [2]Slot = .{ .none, .none };
        defer for (errors) |slot| self.release(slot);
        for (&errors, [_]?std.posix.E{ attempts.offload, attempts.reflink }) |*slot, attempt| {
            const code = attempt orelse continue;
            const failure = try self.hostFailure(kind, null, code, span);
            slot.* = failure;
        }
        const values = [_]Slot{
            .{ .int = done.bytes },
            .{ .boolean = replaced },
            .{ .int = done.holes },
            staticText(@tagName(done.method)),
            errors[0],
            errors[1],
        };
        return self.rootObservationRecord(result_type, &values);
    }

    const CopyFileOptions = struct { sparse: CopyPolicy, reflink: CopyPolicy, overwrite: bool, mode: ?i64, force: bool };

    fn copyFileUnnamed(scratch: std.mem.Allocator, source: [*:0]const u8, dest: [*:0]const u8, options: CopyFileOptions, attempts: *CopyAttempts, replaced: *bool) error{OutOfMemory}!union(enum) { done: CopyOutcome, failure: CopyFailure } {
        const Result = @typeInfo(@typeInfo(@TypeOf(copyFileUnnamed)).@"fn".return_type.?).error_union.payload;
        const refuse = struct {
            fn message(text: []const u8) Result {
                return .{ .failure = .{ .message = text } };
            }
            fn errno(code: std.posix.E) Result {
                return .{ .failure = .{ .errno = code } };
            }
        };
        if (options.mode) |mode| if (mode < 0 or mode > 0o7777) return refuse.message("mode is out of range");
        const source_stat = switch (hostStat(-1, source, true)) {
            .stat => |stat| stat,
            .errno => |code| return refuse.errno(code),
        };
        if (!copyableKind(source_stat.mode)) return refuse.message("source is not a regular file, FIFO, or device");
        var existed = switch (hostStat(-1, dest, true)) {
            .stat => |existing| existed: {
                if (existing.dev == source_stat.dev and existing.ino == source_stat.ino) return refuse.message("source and destination are the same file");
                if (!copyableKind(existing.mode)) return refuse.message("destination is not a regular file, FIFO, or device");
                break :existed true;
            },
            .errno => |code| switch (code) {
                .NOENT => switch (hostStat(-1, dest, false)) {
                    .stat => true,
                    .errno => |missing| if (missing == .NOENT) false else return refuse.errno(missing),
                },
                .LOOP => if (options.force and options.overwrite) switch (hostStat(-1, dest, false)) {
                    .stat => |link| if (link.mode & std.posix.S.IFMT == std.posix.S.IFLNK) true else return refuse.errno(code),
                    .errno => |other| return refuse.errno(other),
                } else return refuse.errno(code),
                else => return refuse.errno(code),
            },
        };
        const nonblocking = options.reflink == .always;
        const input = std.c.open(source, .{ .ACCMODE = .RDONLY, .NONBLOCK = nonblocking, .CLOEXEC = true });
        if (input < 0) return refuse.errno(std.posix.errno(input));
        defer _ = std.c.close(input);
        const opened = switch (hostStat(input, null, true)) {
            .stat => |stat| stat,
            .errno => |code| return refuse.errno(code),
        };
        if (!copyableKind(opened.mode)) return refuse.message("source is not a regular file, FIFO, or device");
        const mode: std.c.mode_t = @intCast(options.mode orelse (opened.mode & 0o777));
        const output_flags: std.c.O = .{ .ACCMODE = .WRONLY, .CREAT = true, .EXCL = !options.overwrite, .NONBLOCK = nonblocking, .CLOEXEC = true };
        var output = std.c.open(dest, output_flags, mode);
        if (output < 0) {
            const code = std.posix.errno(output);
            if (!(options.force and options.overwrite and existed)) return refuse.errno(code);
            switch (hostStat(-1, dest, true)) {
                .stat => |existing| if (existing.dev == opened.dev and existing.ino == opened.ino) return refuse.message("source and destination are the same file"),
                .errno => |other| switch (other) {
                    .NOENT => {},
                    .LOOP => switch (hostStat(-1, dest, false)) {
                        .stat => |link| if (link.mode & std.posix.S.IFMT != std.posix.S.IFLNK) return refuse.errno(other),
                        .errno => |lstat| return refuse.errno(lstat),
                    },
                    else => return refuse.errno(other),
                },
            }
            const removed = std.posix.errno(std.c.unlink(dest));
            if (removed != .SUCCESS) return refuse.errno(removed);
            existed = false;
            output = std.c.open(dest, output_flags, mode);
            if (output < 0) return refuse.errno(std.posix.errno(output));
            replaced.* = true;
        }
        defer _ = std.c.close(output);
        const written = switch (hostStat(output, null, true)) {
            .stat => |stat| stat,
            .errno => |code| return refuse.errno(code),
        };
        if (written.dev == opened.dev and written.ino == opened.ino) return refuse.message("source and destination are the same file");
        if (!copyableKind(written.mode)) return refuse.message("destination is not a regular file, FIFO, or device");
        const outcome: CopyStep = if (written.mode & std.posix.S.IFMT == std.posix.S.IFREG) regular: {
            const truncated = std.posix.errno(std.c.ftruncate(output, 0));
            if (truncated != .SUCCESS) break :regular .{ .errno = truncated };
            break :regular copyTransfer(scratch, input, output, opened, options, attempts);
        } else if (options.reflink == .always) cloneAlways(input, output, opened.size) else copySpecial(input, output);
        switch (outcome) {
            .done => |done| return .{ .done = done },
            .errno => |code| {
                if (!existed) _ = std.c.unlink(dest);
                return refuse.errno(code);
            },
        }
    }

    fn cloneAlways(input: std.posix.fd_t, output: std.posix.fd_t, len: i64) CopyStep {
        if (builtin.os.tag == .linux) {
            const ficlone: u32 = 0x40049409;
            const code = std.posix.errno(std.c.ioctl(output, @bitCast(ficlone), input));
            if (code != .SUCCESS) return .{ .errno = code };
            return .{ .done = .{ .method = .clone, .bytes = len, .holes = 0 } };
        }
        return .{ .errno = .OPNOTSUPP };
    }

    fn copySpecial(input: std.posix.fd_t, output: std.posix.fd_t) CopyStep {
        var buffer: [1 << 16]u8 = undefined;
        var copied: i64 = 0;
        while (true) {
            const read = std.c.read(input, &buffer, buffer.len);
            if (read < 0) {
                const code = std.posix.errno(read);
                if (code == .INTR) continue;
                return .{ .errno = code };
            }
            if (read == 0) return .{ .done = .{ .method = .read_write, .bytes = copied, .holes = 0 } };
            var rest = buffer[0..@intCast(read)];
            while (rest.len > 0) {
                const count = std.c.write(output, rest.ptr, rest.len);
                if (count < 0) {
                    const code = std.posix.errno(count);
                    if (code == .INTR) continue;
                    return .{ .errno = code };
                }
                rest = rest[@intCast(count)..];
            }
            copied += read;
        }
    }

    fn punchHole(output: std.posix.fd_t, start: i64, length: i64) ?std.posix.E {
        if (!builtin.os.tag.isDarwin()) return null;
        const Punch = extern struct { flags: u32 = 0, reserved: u32 = 0, offset: i64, length: i64 };
        const end = (start +| length) & ~@as(i64, 4095);
        const aligned = (start +| 4095) & ~@as(i64, 4095);
        if (end <= aligned) return null;
        var range: Punch = .{ .offset = aligned, .length = end - aligned };
        const f_punchhole: c_int = 99;
        const code = std.posix.errno(std.c.fcntl(output, f_punchhole, &range));
        return switch (code) {
            .SUCCESS, .OPNOTSUPP, .INVAL, .NOTTY => null,
            else => code,
        };
    }

    fn copyStream(scratch: std.mem.Allocator, input: std.posix.fd_t, output: std.posix.fd_t, sparse: bool) error{OutOfMemory}!union(enum) { done: [2]i64, errno: std.posix.E } {
        const block = 4096;
        var buffer: [1 << 16]u8 = undefined;
        var offset: i64 = 0;
        var written: i64 = 0;
        var holes: std.ArrayList([2]i64) = .empty;
        while (true) {
            const read = std.c.read(input, &buffer, buffer.len);
            if (read < 0) {
                const code = std.posix.errno(read);
                if (code == .INTR) continue;
                return .{ .errno = code };
            }
            if (read == 0) break;
            const data = buffer[0..@intCast(read)];
            var index: usize = 0;
            while (index < data.len) : (index += block) {
                const chunk = data[index..@min(index + block, data.len)];
                const at = offset + @as(i64, @intCast(index));
                if (!sparse or std.mem.indexOfNone(u8, chunk, &.{0}) != null) {
                    if (pwriteAll(output, chunk, at)) |code| return .{ .errno = code };
                    written += @intCast(chunk.len);
                } else if (builtin.os.tag.isDarwin()) {
                    if (holes.items.len > 0 and holes.items[holes.items.len - 1][0] + holes.items[holes.items.len - 1][1] == at) {
                        holes.items[holes.items.len - 1][1] += @intCast(chunk.len);
                    } else try holes.append(scratch, .{ at, @intCast(chunk.len) });
                }
            }
            offset += read;
        }
        const sized = std.posix.errno(std.c.ftruncate(output, offset));
        if (sized != .SUCCESS) return .{ .errno = sized };
        for (holes.items) |hole| if (punchHole(output, hole[0], hole[1])) |code| return .{ .errno = code };
        return .{ .done = .{ offset, written } };
    }

    fn pwriteAll(output: std.posix.fd_t, bytes: []const u8, offset: i64) ?std.posix.E {
        var done: usize = 0;
        while (done < bytes.len) {
            const count = std.c.pwrite(output, bytes[done..].ptr, bytes.len - done, offset + @as(i64, @intCast(done)));
            if (count < 0) {
                const code = std.posix.errno(count);
                if (code == .INTR) continue;
                return code;
            }
            done += @intCast(count);
        }
        return null;
    }

    fn copyRange(input: std.posix.fd_t, output: std.posix.fd_t, offset: i64, length: i64, attempts: *CopyAttempts) union(enum) { done: struct { method: CopyMethod, count: i64 }, errno: std.posix.E } {
        var done: i64 = 0;
        var method: CopyMethod = .read_write;
        if (builtin.os.tag == .linux) {
            var from: i64 = offset;
            var to: i64 = offset;
            while (done < length) {
                const chunk: usize = @intCast(@min(length - done, 1 << 30));
                const count = std.os.linux.copy_file_range(input, &from, output, &to, chunk, 0);
                const code = std.os.linux.errno(count);
                if (code != .SUCCESS) {
                    if (attempts.offload == null) attempts.offload = code;
                    break;
                }
                if (count == 0) break;
                done += @intCast(count);
                method = .copy_file_range;
            }
        }
        var buffer: [1 << 16]u8 = undefined;
        while (done < length) {
            const want: usize = @intCast(@min(length - done, buffer.len));
            const read = std.c.pread(input, &buffer, want, offset + done);
            if (read < 0) {
                const code = std.posix.errno(read);
                if (code == .INTR) continue;
                return .{ .errno = code };
            }
            if (read == 0) break;
            if (pwriteAll(output, buffer[0..@intCast(read)], offset + done)) |code| return .{ .errno = code };
            done += read;
        }
        return .{ .done = .{ .method = method, .count = done } };
    }

    fn copyTransfer(scratch: std.mem.Allocator, input: std.posix.fd_t, output: std.posix.fd_t, metadata: HostStat, options: CopyFileOptions, attempts: *CopyAttempts) CopyStep {
        if (options.reflink == .always) return cloneAlways(input, output, metadata.size);
        if (builtin.os.tag == .linux and options.reflink == .auto) {
            const ficlone: u32 = 0x40049409;
            const code = std.posix.errno(std.c.ioctl(output, @bitCast(ficlone), input));
            if (code == .SUCCESS) return .{ .done = .{ .method = .clone, .bytes = metadata.size, .holes = 0 } };
            attempts.reflink = code;
        }
        const len = metadata.size;
        const regular = metadata.mode & std.posix.S.IFMT == std.posix.S.IFREG;
        if (!regular or len == 0 or options.sparse == .always) {
            const streamed = copyStream(scratch, input, output, options.sparse == .always) catch return .{ .errno = .NOMEM };
            return switch (streamed) {
                .done => |done| .{ .done = .{ .method = .read_write, .bytes = done[0], .holes = done[0] - done[1] } },
                .errno => |code| .{ .errno = code },
            };
        }
        const extents = if (options.sparse == .auto and metadata.blocks * 512 < len) switch (dataExtents(scratch, input, len) catch return .{ .errno = .NOMEM }) {
            .extents => |extents| extents,
            .errno => |code| return .{ .errno = code },
        } else &[_][2]i64{.{ 0, len }};
        var method: CopyMethod = .read_write;
        var copied: i64 = 0;
        var bytes = len;
        var holes: std.ArrayList([2]i64) = .empty;
        var previous: i64 = 0;
        for (extents) |extent| {
            const offset = extent[0];
            const length = extent[1];
            if (offset > previous) holes.append(scratch, .{ previous, offset - previous }) catch return .{ .errno = .NOMEM };
            previous = offset + length;
            const range = switch (copyRange(input, output, offset, length, attempts)) {
                .done => |range| range,
                .errno => |code| return .{ .errno = code },
            };
            if (range.method == .copy_file_range) method = .copy_file_range;
            copied += range.count;
            if (range.count < length) {
                bytes = offset + range.count;
                break;
            }
        }
        if (previous < bytes) holes.append(scratch, .{ previous, bytes - previous }) catch return .{ .errno = .NOMEM };
        const sized = std.posix.errno(std.c.ftruncate(output, bytes));
        if (sized != .SUCCESS) return .{ .errno = sized };
        for (holes.items) |hole| if (punchHole(output, hole[0], hole[1])) |code| return .{ .errno = code };
        return .{ .done = .{ .method = method, .bytes = bytes, .holes = bytes - copied } };
    }

    fn dataExtents(scratch: std.mem.Allocator, fd: std.posix.fd_t, size: i64) error{OutOfMemory}!union(enum) { extents: []const [2]i64, errno: std.posix.E } {
        const seek_data: c_int = if (builtin.os.tag.isDarwin()) 4 else 3;
        const seek_hole: c_int = if (builtin.os.tag.isDarwin()) 3 else 4;
        var extents: std.ArrayList([2]i64) = .empty;
        var position: i64 = 0;
        while (position < size) {
            const start = std.c.lseek(fd, position, seek_data);
            if (start < 0) {
                const code = std.posix.errno(start);
                if (code == .NXIO) break;
                if (extents.items.len == 0 and (code == .INVAL or code == .OPNOTSUPP or code == .NOSYS)) {
                    try extents.append(scratch, .{ 0, size });
                    break;
                }
                return .{ .errno = code };
            }
            const hole = std.c.lseek(fd, start, seek_hole);
            if (hole < 0) return .{ .errno = std.posix.errno(hole) };
            if (start >= size) break;
            const end = @min(hole, size);
            try extents.append(scratch, .{ start, end - start });
            position = end;
        }
        return .{ .extents = extents.items };
    }

    const CopyTreeStats = struct { dirs: i64 = 0, files: i64 = 0, symlinks: i64 = 0 };
    const CopyTreeFailure = union(enum) { errno: std.posix.E, message: []const u8 };
    const CopyTree = struct {
        scratch: std.mem.Allocator,
        overwrite: bool,
        follow: bool,
        stats: CopyTreeStats = .{},
        failure: CopyTreeFailure = .{ .errno = .SUCCESS },

        fn fail(tree: *CopyTree, failure: CopyTreeFailure) error{CopyFailed} {
            tree.failure = failure;
            return error.CopyFailed;
        }
    };

    /// Rust's copy_tree: the source must be a directory and the destination
    /// absent, or an existing directory when overwriting. Host errors do not
    /// name a path, as Rust's do not.
    fn copyTree(self: *Machine, scratch: std.mem.Allocator, args: HostOperands, result_type: ir.Type, span: u32) Error!Slot {
        const kind = "fs-copy-tree";
        const source = try self.hostPath(scratch, args.path(0));
        const dest = try self.hostPath(scratch, args.path(1));
        var tree: CopyTree = .{ .scratch = scratch, .overwrite = args.flag(3, false), .follow = args.flag(4, false) };
        copyTreeRoot(&tree, source, dest, args.flag(2, true)) catch |err| switch (err) {
            error.CopyFailed => return switch (tree.failure) {
                .errno => |code| self.hostFailure(kind, null, code, span),
                .message => |message| self.failureValue(message, kind, span),
            },
            else => |other| return other,
        };
        const values = [_]Slot{ .{ .int = tree.stats.dirs }, .{ .int = tree.stats.files }, .{ .int = tree.stats.symlinks } };
        return self.rootObservationRecord(result_type, &values);
    }

    fn copyTreeRoot(tree: *CopyTree, source: [:0]const u8, dest: [:0]const u8, parents: bool) (Error || error{CopyFailed})!void {
        switch (hostStat(-1, source, false)) {
            .stat => |stat| if (stat.mode & std.posix.S.IFMT != std.posix.S.IFDIR) return tree.fail(.{ .message = "source is not a directory" }),
            .errno => |code| return tree.fail(.{ .errno = code }),
        }
        switch (hostStat(-1, dest, false)) {
            .stat => |stat| {
                const format = stat.mode & std.posix.S.IFMT;
                if (format == std.posix.S.IFLNK) return tree.fail(.{ .message = "destination is a symlink" });
                if (format != std.posix.S.IFDIR) return tree.fail(.{ .message = "destination is not a directory" });
                if (!tree.overwrite) return tree.fail(.{ .message = "destination exists" });
            },
            .errno => |code| {
                if (code != .NOENT) return tree.fail(.{ .errno = code });
                if (parents) try makeDirectories(tree, try tree.scratch.dupeSentinel(u8, std.fs.path.dirname(dest) orelse ".", 0));
            },
        }
        try copyTreeEntry(tree, source, dest);
    }

    /// Rust's create_dir_all: an existing directory is success at every level.
    fn makeDirectories(tree: *CopyTree, path: [:0]const u8) (Error || error{CopyFailed})!void {
        if (path.len == 0) return;
        const code = std.posix.errno(std.c.mkdir(path, 0o777));
        if (code == .SUCCESS or copyTargetIsDirectory(path)) return;
        if (code != .NOENT) return tree.fail(.{ .errno = code });
        const parent = std.fs.path.dirname(path) orelse return tree.fail(.{ .message = "failed to create whole tree" });
        try makeDirectories(tree, try tree.scratch.dupeSentinel(u8, parent, 0));
        const again = std.posix.errno(std.c.mkdir(path, 0o777));
        if (again != .SUCCESS and !copyTargetIsDirectory(path)) return tree.fail(.{ .errno = again });
    }

    fn copyTargetIsDirectory(path: [*:0]const u8) bool {
        return switch (hostStat(-1, path, true)) {
            .stat => |stat| stat.mode & std.posix.S.IFMT == std.posix.S.IFDIR,
            .errno => false,
        };
    }

    fn copyTreeEntry(tree: *CopyTree, source: [:0]const u8, dest: [:0]const u8) (Error || error{CopyFailed})!void {
        const stat = switch (hostStat(-1, source, tree.follow)) {
            .stat => |value| value,
            .errno => |code| return tree.fail(.{ .errno = code }),
        };
        const existing: ?u32 = switch (hostStat(-1, dest, false)) {
            .stat => |value| value.mode & std.posix.S.IFMT,
            .errno => |code| if (code == .NOENT) null else blk: {
                if (stat.mode & std.posix.S.IFMT != std.posix.S.IFREG) return tree.fail(.{ .errno = code });
                break :blk null;
            },
        };
        switch (stat.mode & std.posix.S.IFMT) {
            std.posix.S.IFDIR => {
                if (existing) |format| {
                    if (format == std.posix.S.IFLNK) return tree.fail(.{ .message = "destination is a symlink" });
                    if (format != std.posix.S.IFDIR) return tree.fail(.{ .message = "destination is not a directory" });
                } else {
                    const code = std.posix.errno(std.c.mkdir(dest, 0o777));
                    if (code != .SUCCESS) return tree.fail(.{ .errno = code });
                    tree.stats.dirs += 1;
                }
                const mode_code = std.posix.errno(std.c.chmod(dest, @intCast(stat.mode)));
                if (mode_code != .SUCCESS) return tree.fail(.{ .errno = mode_code });
                var names: std.ArrayList([]const u8) = .empty;
                const handle = std.c.opendir(source) orelse return tree.fail(.{ .errno = std.posix.errno(-1) });
                defer _ = std.c.closedir(handle);
                while (true) {
                    std.c._errno().* = 0;
                    const entry = std.c.readdir(handle) orelse {
                        const code: std.posix.E = @enumFromInt(std.c._errno().*);
                        if (code != .SUCCESS) return tree.fail(.{ .errno = code });
                        break;
                    };
                    const name = std.mem.sliceTo(&entry.name, 0);
                    if (std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) continue;
                    try names.append(tree.scratch, try tree.scratch.dupe(u8, name));
                }
                std.mem.sort([]const u8, names.items, {}, struct {
                    fn less(_: void, left: []const u8, right: []const u8) bool {
                        return std.mem.order(u8, left, right) == .lt;
                    }
                }.less);
                for (names.items) |name| {
                    const child_source = try std.fs.path.joinZ(tree.scratch, &.{ source, name });
                    const child_dest = try std.fs.path.joinZ(tree.scratch, &.{ dest, name });
                    try copyTreeEntry(tree, child_source, child_dest);
                }
            },
            std.posix.S.IFREG => {
                try copyTreeFile(tree, source, dest, existing, stat.mode);
                tree.stats.files += 1;
            },
            std.posix.S.IFLNK => {
                const target = switch (try hostReadlink(tree.scratch, source)) {
                    .target => |value| try tree.scratch.dupeSentinel(u8, value, 0),
                    .errno => |code| return tree.fail(.{ .errno = code }),
                };
                if (existing) |format| {
                    if (format == std.posix.S.IFDIR) return tree.fail(.{ .message = "destination is a directory" });
                    if (!tree.overwrite) return tree.fail(.{ .message = "destination exists" });
                    const code = std.posix.errno(std.c.unlink(dest));
                    if (code != .SUCCESS) return tree.fail(.{ .errno = code });
                }
                const code = std.posix.errno(std.c.symlink(target, dest));
                if (code != .SUCCESS) return tree.fail(.{ .errno = code });
                tree.stats.symlinks += 1;
            },
            else => return tree.fail(.{ .message = try std.fmt.allocPrint(tree.scratch, "source entry is not copyable: {s} (mode {o})", .{ try lossyUtf8(tree.scratch, source), stat.mode }) }),
        }
    }

    fn copyTreeFile(tree: *CopyTree, source: [*:0]const u8, dest: [*:0]const u8, existing: ?u32, mode: u32) (Error || error{CopyFailed})!void {
        if (existing) |format| {
            if (format == std.posix.S.IFLNK) return tree.fail(.{ .message = "destination is a symlink" });
            if (format == std.posix.S.IFDIR) return tree.fail(.{ .message = "destination is a directory" });
            if (!tree.overwrite) return tree.fail(.{ .message = "destination exists" });
        }
        const input = std.c.open(source, .{ .ACCMODE = .RDONLY, .CLOEXEC = true });
        if (input < 0) return tree.fail(.{ .errno = std.posix.errno(input) });
        defer _ = std.c.close(input);
        const output = std.c.open(dest, .{ .ACCMODE = .WRONLY, .CREAT = true, .EXCL = !tree.overwrite, .TRUNC = tree.overwrite, .CLOEXEC = true }, @as(std.c.mode_t, 0o666));
        if (output < 0) return tree.fail(.{ .errno = std.posix.errno(output) });
        defer _ = std.c.close(output);
        var buffer: [64 * 1024]u8 = undefined;
        while (true) {
            const count = std.c.read(input, &buffer, buffer.len);
            if (count < 0) {
                if (std.posix.errno(count) == .INTR) continue;
                return tree.fail(.{ .errno = std.posix.errno(count) });
            }
            if (count == 0) break;
            var written: usize = 0;
            while (written < @as(usize, @intCast(count))) {
                const chunk = std.c.write(output, buffer[written..].ptr, @as(usize, @intCast(count)) - written);
                if (chunk < 0) {
                    if (std.posix.errno(chunk) == .INTR) continue;
                    return tree.fail(.{ .errno = std.posix.errno(chunk) });
                }
                written += @intCast(chunk);
            }
        }
        const code = std.posix.errno(std.c.fchmod(output, @intCast(mode)));
        if (code != .SUCCESS) return tree.fail(.{ .errno = code });
    }

    /// Rust's sync_path: a nonblocking open keeps a FIFO without a writer from
    /// hanging, and a write descriptor is tried only when reading is denied.
    fn syncPath(self: *Machine, scratch: std.mem.Allocator, args: HostOperands, span: u32) Error!Slot {
        const kind = "fs-sync-path";
        const Mode = enum { all, data, filesystem };
        const mode = if (args.get(1)) |value| std.meta.stringToEnum(Mode, value.str.bytes) orelse
            return self.failureValue("mode must be `all`, `data`, or `filesystem`", kind, span) else .all;
        const path = try self.hostPath(scratch, args.path(0));
        const shown = try lossyUtf8(scratch, path);
        const common: std.c.O = .{ .NONBLOCK = true, .CLOEXEC = true };
        var read_flags = common;
        read_flags.ACCMODE = .RDONLY;
        var fd = std.c.open(path, read_flags);
        if (fd < 0 and std.posix.errno(fd) == .ACCES) {
            var write_flags = common;
            write_flags.ACCMODE = .WRONLY;
            fd = std.c.open(path, write_flags);
        }
        if (fd < 0) return self.hostFailure(kind, shown, std.posix.errno(fd), span);
        defer _ = std.c.close(fd);
        const code: std.posix.E = switch (mode) {
            .all => std.posix.errno(std.c.fsync(fd)),
            .data => if (builtin.os.tag == .linux) std.posix.errno(std.c.fdatasync(fd)) else .OPNOTSUPP,
            .filesystem => if (builtin.os.tag == .linux) std.posix.errno(syncfs(fd)) else .OPNOTSUPP,
        };
        return self.hostUnit(code, kind, shown, span);
    }

    /// Rust's read_attribute: size the buffer, read, and retry a bounded number
    /// of times when the attribute grows in between.
    fn xattrRead(scratch: std.mem.Allocator, path: [*:0]const u8, name: ?[*:0]const u8, follow: bool) Error!union(enum) { value: []u8, errno: std.posix.E } {
        for (0..8) |_| {
            const size = Xattr.read(path, name, &.{}, follow);
            if (size < 0) return .{ .errno = std.posix.errno(size) };
            const buffer = try scratch.alloc(u8, @max(@as(usize, @intCast(size)), 1));
            const count = Xattr.read(path, name, buffer, follow);
            if (count >= 0) return .{ .value = buffer[0..@intCast(count)] };
            const code = std.posix.errno(count);
            if (code != .RANGE) return .{ .errno = code };
        }
        return .{ .errno = .AGAIN };
    }

    const HostStat = struct {
        mode: u32,
        size: i64,
        blocks: i64,
        blksize: i64,
        uid: u32,
        gid: u32,
        nlink: i64,
        dev: i64,
        ino: i64,
        rdev: i64,
        atime: i64,
        mtime: i64,
        atime_ns: i64,
        mtime_ns: i64,
        ctime_ns: i64,
        birth_ns: ?i64,
    };

    const HostStatResult = union(enum) { stat: HostStat, errno: std.posix.E };

    const host_unsupported: std.posix.E = if (@hasField(std.posix.E, "NOTSUP")) .NOTSUP else .OPNOTSUPP;

    fn hostTime(seconds: i64, nanos: i64) i64 {
        return seconds *| std.time.ns_per_s +| nanos;
    }

    fn linuxDevice(major: u32, minor: u32) u64 {
        const high: u64 = major;
        const low: u64 = minor;
        return ((high & 0xfffff000) << 32) | ((high & 0xfff) << 8) | ((low & 0xffffff00) << 12) | (low & 0xff);
    }

    /// Stats `path` relative to the working directory, or the open
    /// descriptor `fd` when `path` is null.
    fn hostStat(fd: std.posix.fd_t, path: ?[*:0]const u8, follow: bool) HostStatResult {
        if (builtin.os.tag == .linux) {
            const linux = std.os.linux;
            var st: linux.Statx = undefined;
            const mask: linux.STATX = .{ .TYPE = true, .MODE = true, .NLINK = true, .UID = true, .GID = true, .ATIME = true, .MTIME = true, .CTIME = true, .INO = true, .SIZE = true, .BLOCKS = true, .BTIME = true };
            const flags: u32 = if (path == null) 0x1000 else if (follow) 0 else std.c.AT.SYMLINK_NOFOLLOW;
            const code = std.posix.errno(std.c.statx(if (path == null) fd else std.c.AT.FDCWD, path orelse "", flags, mask, &st));
            if (code != .SUCCESS) return .{ .errno = code };
            return .{ .stat = .{
                .mode = st.mode,
                .size = @bitCast(st.size),
                .blocks = @bitCast(st.blocks),
                .blksize = st.blksize,
                .uid = st.uid,
                .gid = st.gid,
                .nlink = st.nlink,
                .dev = @bitCast(linuxDevice(st.dev_major, st.dev_minor)),
                .ino = @bitCast(st.ino),
                .rdev = @bitCast(linuxDevice(st.rdev_major, st.rdev_minor)),
                .atime = st.atime.sec,
                .mtime = st.mtime.sec,
                .atime_ns = hostTime(st.atime.sec, st.atime.nsec),
                .mtime_ns = hostTime(st.mtime.sec, st.mtime.nsec),
                .ctime_ns = hostTime(st.ctime.sec, st.ctime.nsec),
                .birth_ns = if (st.mask.BTIME and st.btime.sec >= 0) hostTime(st.btime.sec, st.btime.nsec) else null,
            } };
        }
        var st: std.c.Stat = undefined;
        const rc = if (path) |name| std.c.fstatat(std.c.AT.FDCWD, name, &st, @as(u32, if (follow) 0 else std.c.AT.SYMLINK_NOFOLLOW)) else std.c.fstat(fd, &st);
        const code = std.posix.errno(rc);
        if (code != .SUCCESS) return .{ .errno = code };
        const birth: ?i64 = if (@hasField(std.c.Stat, "birthtimespec") and st.birthtimespec.sec >= 0) hostTime(st.birthtimespec.sec, st.birthtimespec.nsec) else null;
        return .{ .stat = .{
            .mode = st.mode,
            .size = st.size,
            .blocks = st.blocks,
            .blksize = st.blksize,
            .uid = st.uid,
            .gid = st.gid,
            .nlink = st.nlink,
            .dev = st.dev,
            .ino = @bitCast(st.ino),
            .rdev = st.rdev,
            .atime = st.atimespec.sec,
            .mtime = st.mtimespec.sec,
            .atime_ns = hostTime(st.atimespec.sec, st.atimespec.nsec),
            .mtime_ns = hostTime(st.mtimespec.sec, st.mtimespec.nsec),
            .ctime_ns = hostTime(st.ctimespec.sec, st.ctimespec.nsec),
            .birth_ns = birth,
        } };
    }

    fn hostKind(mode: u32, detailed: bool) []const u8 {
        return switch (mode & std.posix.S.IFMT) {
            std.posix.S.IFDIR => "dir",
            std.posix.S.IFREG => "file",
            std.posix.S.IFLNK => "symlink",
            std.posix.S.IFIFO => if (detailed) "fifo" else "other",
            std.posix.S.IFSOCK => if (detailed) "socket" else "other",
            std.posix.S.IFBLK => if (detailed) "block" else "other",
            std.posix.S.IFCHR => if (detailed) "char" else "other",
            else => "other",
        };
    }

    /// XSH joins a relative path onto its working directory without
    /// normalizing it.
    fn hostPath(self: *const Machine, scratch: std.mem.Allocator, path: []const u8) Error![:0]const u8 {
        return absoluteHostPath(scratch, self.cwd, path);
    }

    /// An `Err` whose message names `shown` unless it already does.
    fn hostRefusal(self: *Machine, kind: []const u8, shown: ?[]const u8, message: []const u8, span: u32) Error!Slot {
        const name = shown orelse return self.failureValue(message, kind, span);
        if (std.mem.indexOf(u8, message, name) != null) return self.failureValue(message, kind, span);
        const text = try std.fmt.allocPrint(self.heap, "{s}: {s}", .{ name, message });
        defer self.heap.free(text);
        return self.failureValue(text, kind, span);
    }

    fn hostFailure(self: *Machine, kind: []const u8, shown: ?[]const u8, code: std.posix.E, span: u32) Error!Slot {
        const message = try osErrorMessage(self.heap, code);
        defer self.heap.free(message);
        const failure = try self.hostRefusal(kind, shown, message, span);
        failure.result_fail.errno = @intFromEnum(code);
        if (code == .NOENT) failure.result_fail.facets.insert(.not_found);
        if (code == .TIMEDOUT) failure.result_fail.facets.insert(.timeout);
        return failure;
    }

    fn validateRootBundle(self: *Machine, pem: []const u8, span: u32) Error!Slot {
        const message = try host_net.rootBundleRejection(self.heap, pem) orelse return self.successValue(.unit);
        defer self.heap.free(message);
        for (self.p.types, 0..) |desc, family| {
            if (desc != .error_family or !host_net.isFamily(desc.error_family)) continue;
            const typed = typed: {
                const text = try self.ownStr(try self.heap.dupe(u8, message));
                errdefer self.release(text);
                const fields = try self.heap.dupe(Slot, &.{ text, .none });
                errdefer self.heap.free(fields);
                const payload = try self.heap.create(TypedError);
                payload.* = .{ .refs = 1, .family = @enumFromInt(family), .variant = host_net.variantIndex("TrustStore"), .fields = fields };
                break :typed payload;
            };
            defer self.release(.{ .typed_error = typed });
            const failure = try self.heap.create(ResultFailure);
            errdefer self.heap.destroy(failure);
            failure.* = try self.typedErrorFailure(typed);
            failure.kind_label = host_net.trust_store_kind;
            failure.payload_span = span;
            return .{ .result_fail = failure };
        }
        return self.failureValue(message, host_net.trust_store_kind, span);
    }

    fn netField(record: *const RecordObj, name: []const u8) ?Slot {
        for (record.names, record.values) |field, value| if (std.mem.eql(u8, field.name, name)) return value;
        return null;
    }

    fn netAbort(self: *Machine, kind: []const u8, comptime format: []const u8, args: anytype, span: u32) (Error || error{Failed}) {
        return self.fail(.{ .runtime_error = .{ .kind = kind, .message = try std.fmt.allocPrint(self.arena, format, args), .span = span } });
    }

    fn netStr(self: *Machine, record: *const RecordObj, name: []const u8, default: ?[]const u8, span: u32) (Error || error{Failed})![]const u8 {
        const value = netField(record, name) orelse return default orelse self.netAbort("missing-field", "missing `{s}`", .{name}, span);
        if (value != .str) return self.netAbort("type-error", "{s} expected Str, found {s}", .{ name, slotTypeName(value) }, span);
        return value.str.bytes;
    }

    fn netBool(self: *Machine, record: *const RecordObj, name: []const u8, default: bool, span: u32) (Error || error{Failed})!bool {
        const value = netField(record, name) orelse return default;
        if (value != .boolean) return self.netAbort("type-error", "{s} expected Bool, found {s}", .{ name, slotTypeName(value) }, span);
        return value.boolean;
    }

    fn netPath(self: *Machine, scratch: std.mem.Allocator, value: Slot, name: []const u8, span: u32) (Error || error{Failed})![]const u8 {
        const text = switch (value) {
            .path => |path| path.bytes,
            .str => |path| path.bytes,
            else => return self.netAbort("type-error", "{s} expected Path, found {s}", .{ name, slotTypeName(value) }, span),
        };
        return self.hostPath(scratch, text);
    }

    fn netDuration(self: *Machine, record: *const RecordObj, name: []const u8, span: u32) (Error || error{Failed})!?u64 {
        const value = netField(record, name) orelse return null;
        if (value != .duration) return self.netAbort("type-error", "{s} expected Duration, found {s}", .{ name, slotTypeName(value) }, span);
        if (value.duration == 0) return self.netAbort("range-error", "{s} must be greater than zero", .{name}, span);
        return value.duration;
    }

    fn netCount(self: *Machine, record: *const RecordObj, name: []const u8, span: u32) (Error || error{Failed})!?u64 {
        const value = netField(record, name) orelse return null;
        if (value != .int) return self.netAbort("type-error", "{s} expected Int, found {s}", .{ name, slotTypeName(value) }, span);
        if (value.int < 0) return self.netAbort("range-error", "{s} cannot be negative", .{name}, span);
        return @intCast(value.int);
    }

    fn netHeaders(self: *Machine, scratch: std.mem.Allocator, record: *const RecordObj, span: u32) (Error || error{Failed})![]const host_http.Header {
        const value = netField(record, "headers") orelse return &.{};
        if (value != .list) return self.netAbort("type-error", "headers expected List[Record]", .{}, span);
        const headers = try scratch.alloc(host_http.Header, value.list.items.items.len);
        for (value.list.items.items, headers) |item, *header| {
            if (item != .record) return self.netAbort("type-error", "headers expected List[Record]", .{}, span);
            header.* = .{ .name = try self.netStr(item.record, "name", null, span), .value = try self.netStr(item.record, "value", null, span) };
        }
        return headers;
    }

    fn netTimeouts(self: *Machine, record: *const RecordObj, span: u32) (Error || error{Failed})!host_http.Timeouts {
        return .{
            .total = try self.netDuration(record, "timeout", span),
            .dns = try self.netDuration(record, "dns_timeout", span),
            .connect = try self.netDuration(record, "connect_timeout", span),
            .tls = try self.netDuration(record, "tls_timeout", span),
            .headers = try self.netDuration(record, "headers_timeout", span),
            .body_idle = try self.netDuration(record, "body_idle_timeout", span),
        };
    }

    fn netRedirectLimit(self: *Machine, record: *const RecordObj, span: u32) (Error || error{Failed})!host_http.RedirectLimit {
        const text = try self.netStr(record, "redirect_limit", "error", span);
        if (std.mem.eql(u8, text, "error")) return .fail;
        if (std.mem.eql(u8, text, "return")) return .give_back;
        return self.netAbort("range-error", "redirect_limit must be `error` or `return`, found `{s}`", .{text}, span);
    }

    /// A transfer failure as XSH reports it: a `NetError` variant when the
    /// program names the family, and an untyped failure of its kind otherwise.
    fn netFailure(self: *Machine, failure: host_http.Failure, span: u32) Error!Slot {
        for (self.p.types, 0..) |desc, family| {
            if (desc != .error_family or !host_net.isFamily(desc.error_family)) continue;
            const typed = typed: {
                const text = try self.ownStr(try self.heap.dupe(u8, failure.message));
                errdefer self.release(text);
                const status: Slot = if (failure.status) |code| .{ .int = code } else .none;
                const fields = try self.heap.dupe(Slot, &.{ text, status });
                errdefer self.heap.free(fields);
                const payload = try self.heap.create(TypedError);
                payload.* = .{ .refs = 1, .family = @enumFromInt(family), .variant = host_net.variantNamed(host_http.variantName(failure.kind)), .fields = fields };
                break :typed payload;
            };
            defer self.release(.{ .typed_error = typed });
            const result = try self.heap.create(ResultFailure);
            errdefer self.heap.destroy(result);
            result.* = try self.typedErrorFailure(typed);
            result.kind_label = failure.kind;
            result.payload_span = span;
            return .{ .result_fail = result };
        }
        return self.failureValue(failure.message, failure.kind, span);
    }

    fn netResponse(self: *Machine, response: host_http.Response, result_type: ir.Type) Error!Slot {
        const view: ir.types.View = .{ .descs = self.p.types };
        const fields = view.desc(view.desc(result_type).result).record;
        const values = try self.heap.alloc(Slot, fields.len);
        defer self.heap.free(values);
        var made: usize = 0;
        defer for (values[0..made]) |value| self.release(value);
        for (fields) |field| {
            values[made] = if (std.mem.eql(u8, field.name, "body"))
                .{ .bytes = (try self.ownStr(try self.heap.dupe(u8, response.body orelse ""))).str }
            else if (std.mem.eql(u8, field.name, "bytes"))
                .{ .int = @intCast(response.bytes) }
            else if (std.mem.eql(u8, field.name, "effective_url"))
                try self.ownStr(try self.heap.dupe(u8, response.effective_url))
            else if (std.mem.eql(u8, field.name, "headers")) headers: {
                const item = view.desc(view.desc(field.ty).list).record;
                const list = try self.newList(&.{}, response.headers.len);
                errdefer self.release(.{ .list = list });
                for (response.headers) |header| {
                    const name = try self.ownStr(try self.heap.dupe(u8, header.name));
                    defer self.release(name);
                    const text = try self.ownStr(try self.heap.dupe(u8, header.value));
                    defer self.release(text);
                    list.items.appendAssumeCapacity(.{ .record = try self.newRecord(item, &.{ name, text }) });
                }
                break :headers .{ .list = list };
            } else if (std.mem.eql(u8, field.name, "reason"))
                try self.ownStr(try self.heap.dupe(u8, response.reason))
            else if (std.mem.eql(u8, field.name, "redirect_count"))
                .{ .int = @intCast(response.redirect_count) }
            else if (std.mem.eql(u8, field.name, "status"))
                .{ .int = response.status }
            else
                try self.ownStr(try self.heap.dupe(u8, response.url));
            made += 1;
        }
        return self.successValue(.{ .record = try self.newRecord(fields, values) });
    }

    fn netCall(self: *Machine, scratch: std.mem.Allocator, call: host_api.Call, args: HostOperands, result_type: ir.Type, span: u32) (Error || error{ Failed, WithinExpired, ShutdownPending })!Slot {
        const op = switch (call) {
            .net_request => "net.request",
            .net_download => "net.download",
            else => "net.upload",
        };
        if (try self.mockedReply(op, args.get(0).?, span)) |reply| return reply;
        const record = args.get(0).?.record;
        const options = try self.netOptions(scratch, record, span);
        const request = switch (try self.netRequest(scratch, call, record, span)) {
            .request => |request| request,
            .refused => |refused| return self.netFailure(refused, span),
        };
        const transport = try self.netTransport();
        const agent = switch (try host_http.prepare(&transport.client, scratch, options, host_net.rootBundleRejection)) {
            .agent => |agent| agent,
            .failure => |refused| return self.netFailure(refused, span),
        };
        const operation = try transport.submit(agent, request, span) orelse
            return self.failureValue(net_transport.overload_message, net_transport.overload_kind, span);
        try self.netAwait(operation);
        defer transport.release(operation);
        return self.netOutcome(operation.outcome, result_type, span);
    }

    fn netTransport(self: *Machine) Error!*net_transport.Transport {
        if (self.net_runtime == null) self.net_runtime = try net_transport.Transport.create();
        return self.net_runtime.?;
    }

    /// Waits for `operation` to finish, giving the evaluator's deadlines and
    /// signals a turn; one that ends the wait releases, and so cancels, it.
    fn netAwait(self: *Machine, operation: *net_transport.Operation) error{ Failed, WithinExpired, ShutdownPending }!void {
        const transport = self.net_runtime.?;
        while (transport.poll(&.{operation}) == null) {
            self.checkInputWait() catch |err| {
                transport.release(operation);
                return err;
            };
        }
    }

    /// A finished transfer's response or failure; a program that never reads
    /// a response has no `result_type` for it.
    fn netOutcome(self: *Machine, outcome: host_http.Outcome, result_type: ?ir.Type, span: u32) Error!Slot {
        return switch (outcome) {
            .response => |response| if (result_type) |ty| self.netResponse(response, ty) else self.successValue(.unit),
            .failure => |refused| self.netFailure(refused, span),
        };
    }

    fn dropNetJob(self: *Machine, job: *NetJobs.Job) void {
        const outcome = self.net_jobs.take(job) orelse return;
        switch (outcome) {
            .done => |value| self.release(value),
            .running => |operation| self.net_runtime.?.release(operation),
        }
    }

    /// `net.request_many` and `net.download_many`: XSH reads every item
    /// first, then keeps at most `concurrency` transfers in flight, admitting
    /// the next item as each one finishes, and reports each item's outcome in
    /// input order. An item the transport refuses waits for a sibling to
    /// finish; with none in flight the whole batch fails.
    fn netMany(self: *Machine, scratch: std.mem.Allocator, call: host_api.Call, args: HostOperands, result_type: ir.Type, span: u32) (Error || error{ Failed, WithinExpired, ShutdownPending })!Slot {
        const downloads = call == .net_download_many;
        const op = if (downloads) "net.download_many" else "net.request_many";
        if (try self.mockedReply(op, args.get(0).?, span)) |reply| return reply;
        const batch = args.get(0).?.record;
        const Names = struct { field: []const u8, required: []const u8, kind: []const u8, shape: []const u8 };
        const names: Names = if (downloads)
            .{ .field = "downloads", .required = "downloads is required", .kind = "net-download-many", .shape = "downloads must be List[Record]" }
        else
            .{ .field = "requests", .required = "requests is required", .kind = "net-request-many", .shape = "requests must be List[Record]" };
        const value = netField(batch, names.field) orelse return self.failureValue(names.required, names.kind, span);
        if (value != .list) return self.failureValue(names.shape, "type-error", span);
        const items = value.list.items.items;
        const plans = try scratch.alloc(NetPlan, items.len);
        for (items, plans) |item, *plan| {
            if (item != .record) return self.netAbort("type-error", "{s}", .{names.shape}, span);
            plan.* = try self.netRequest(scratch, if (downloads) .net_download else .net_request, item.record, span);
        }
        const concurrency: usize = if (netField(batch, "concurrency")) |limit| switch (limit) {
            .int => |count| if (count > 0) @intCast(count) else return self.failureValue("concurrency must be at least one", "net-concurrency", span),
            else => return self.failureValue("concurrency must be Int", "type-error", span),
        } else 16;
        const options = try self.netOptions(scratch, batch, span);
        const transport = try self.netTransport();
        const agent = switch (try host_http.prepare(&transport.client, scratch, options, host_net.rootBundleRejection)) {
            .agent => |agent| agent,
            .failure => |refused| return self.netFailure(refused, span),
        };
        const view: ir.types.View = .{ .descs = self.p.types };
        const item_type = view.desc(view.desc(result_type).result).list;
        const results = try self.heap.alloc(Slot, items.len);
        @memset(results, .none);
        defer {
            for (results) |result| self.release(result);
            self.heap.free(results);
        }
        var active: std.ArrayList(struct { index: usize, operation: *net_transport.Operation }) = .empty;
        var waiting: std.ArrayList(*net_transport.Operation) = .empty;
        defer for (active.items) |entry| transport.release(entry.operation);
        var next: usize = 0;
        while (next < items.len or active.items.len != 0) {
            while (active.items.len < concurrency and next < items.len) {
                switch (plans[next]) {
                    .refused => |refused| results[next] = try self.netFailure(refused, span),
                    .request => |request| {
                        try active.ensureUnusedCapacity(scratch, 1);
                        var offered = request;
                        offered.protocol = .auto;
                        const operation = try transport.submit(agent, offered, span) orelse {
                            if (active.items.len != 0) break;
                            return self.failureValue(net_transport.overload_message, net_transport.overload_kind, span);
                        };
                        active.appendAssumeCapacity(.{ .index = next, .operation = operation });
                    },
                }
                next += 1;
            }
            if (active.items.len == 0) continue;
            waiting.clearRetainingCapacity();
            for (active.items) |entry| try waiting.append(scratch, entry.operation);
            const finished = while (true) {
                if (transport.poll(waiting.items)) |index| break index;
                try self.checkInputWait();
            };
            const entry = active.swapRemove(finished);
            defer transport.release(entry.operation);
            results[entry.index] = try self.netOutcome(entry.operation.outcome, item_type, span);
        }
        const list = try self.newList(&.{}, items.len);
        for (results) |*result| {
            list.items.appendAssumeCapacity(result.*);
            result.* = .none;
        }
        return self.successValue(.{ .list = list });
    }

    /// `net.pool`: the limits a pool name's next connections use. XSH keeps
    /// no connection of the pool's earlier agents for them.
    fn netPool(self: *Machine, args: HostOperands, result_type: ir.Type, span: u32) Error!Slot {
        const name = if (args.get(0)) |value| value.str.bytes else "default";
        const max_idle = if (args.get(1)) |value| value.int else 8;
        if (max_idle < 0) return self.failureValue("max_idle_per_host cannot be negative", "net-pool", span);
        const idle_ms = if (args.get(2)) |value| value.duration else 90 * std.time.ms_per_s;
        if (idle_ms == 0) return self.failureValue("idle_timeout must be greater than zero", "net-pool", span);
        const transport = try self.netTransport();
        try transport.client.configurePool(name, .{ .max_idle_per_host = @intCast(max_idle), .idle_timeout_ms = idle_ms });
        const view: ir.types.View = .{ .descs = self.p.types };
        const fields = view.desc(view.desc(result_type).result).record;
        const text = try self.ownStr(try self.heap.dupe(u8, name));
        defer self.release(text);
        var values: [3]Slot = undefined;
        for (fields, &values) |entry, *slot| {
            slot.* = if (std.mem.eql(u8, entry.name, "name")) text else if (std.mem.eql(u8, entry.name, "max_idle_per_host")) .{ .int = max_idle } else .{ .int = std.math.cast(i64, idle_ms) orelse std.math.maxInt(i64) };
        }
        return self.successValue(.{ .record = try self.newRecord(fields, &values) });
    }

    fn netClosePool(self: *Machine, args: HostOperands) Error!Slot {
        if (self.net_runtime) |transport| try transport.client.retire(if (args.get(0)) |value| value.str.bytes else "default");
        return self.successValue(.unit);
    }

    fn netCloseAllPools(self: *Machine) Error!Slot {
        if (self.net_runtime) |transport| try transport.client.retire(null);
        return self.successValue(.unit);
    }

    fn netOptions(self: *Machine, scratch: std.mem.Allocator, record: *const RecordObj, span: u32) (Error || error{Failed})!host_http.CallOptions {
        var options: host_http.CallOptions = .{
            .pool = try self.netStr(record, "pool", "default", span),
            .tls_verify = try self.netBool(record, "tls_verify", true, span),
        };
        if (netField(record, "ca_certificate")) |value| options.ca_certificate = try self.netPath(scratch, value, "ca_certificate", span);
        options.cert_file = self.activeEnv().get("SSL_CERT_FILE");
        options.cert_dir = self.activeEnv().get("SSL_CERT_DIR");
        return options;
    }

    const NetPlan = union(enum) { request: host_http.Request, refused: host_http.Failure };

    /// A transfer's request read from its record, or the refusal XSH gives before any transport work.
    fn netRequest(self: *Machine, scratch: std.mem.Allocator, call: host_api.Call, record: *const RecordObj, span: u32) (Error || error{Failed})!NetPlan {
        var request: host_http.Request = .{ .method = "GET", .url = "", .headers = &.{} };
        switch (call) {
            .net_request => {
                var bodies: usize = 0;
                for ([_][]const u8{ "body", "body_text", "body_file" }) |name| {
                    if (netField(record, name) != null) bodies += 1;
                }
                if (bodies > 1) return self.netAbort("net-body", "only one of body, body_text, or body_file can be set", .{}, span);
                if (netField(record, "body")) |value| {
                    if (value != .bytes) return self.netAbort("type-error", "body expected Bytes, found {s}", .{slotTypeName(value)}, span);
                    request.body = value.bytes.bytes;
                } else if (netField(record, "body_text")) |value| {
                    if (value != .str) return self.netAbort("type-error", "body_text expected Str, found {s}", .{slotTypeName(value)}, span);
                    request.body = value.str.bytes;
                } else if (netField(record, "body_file")) |value| {
                    request.body_file = try self.netPath(scratch, value, "body_file", span);
                }
                request.method = try self.netStr(record, "method", null, span);
            },
            .net_download => {
                const dest = netField(record, "dest") orelse return self.netAbort("missing-field", "missing `dest`", .{}, span);
                request.transfer = .{ .download = .{ .dest = try self.netPath(scratch, dest, "dest", span), .atomic = true, .overwrite = false } };
            },
            .net_upload => {
                const source = netField(record, "source") orelse return self.netAbort("missing-field", "missing `source`", .{}, span);
                request.transfer = .{ .upload = try self.netPath(scratch, source, "source", span) };
                request.method = try self.netStr(record, "method", "PUT", span);
            },
            else => unreachable,
        }
        request.url = try self.netStr(record, "url", null, span);
        request.headers = try self.netHeaders(scratch, record, span);
        request.timeouts = try self.netTimeouts(record, span);
        request.redirects = try self.netCount(record, "redirects", span) orelse host_http.default_redirects;
        request.redirect_limit = try self.netRedirectLimit(record, span);
        request.fail_status = try self.netBool(record, "fail_status", false, span);
        const limit = try self.netCount(record, "max_body_bytes", span);
        request.max_body_bytes = limit orelse if (call == .net_download) std.math.maxInt(u64) else host_http.default_max_body_bytes;
        switch (request.transfer) {
            .download => |*download| {
                download.atomic = try self.netBool(record, "atomic", true, span);
                download.overwrite = try self.netBool(record, "overwrite", false, span);
            },
            .request, .upload => {},
        }
        const invalid = if (call == .net_download)
            host_http.validateDownload(request.url, request.headers)
        else
            host_http.validateRequest(request.method, request.url, request.headers, call == .net_upload);
        if (invalid) |refused| return .{ .refused = refused };
        return .{ .request = request };
    }

    /// `net.start`: XSH reads and validates the request, then consults a mock
    /// or admits the job before any transfer. A job's transfer runs in the
    /// background and its outcome waits until the job is consumed.
    fn netStart(self: *Machine, scratch: std.mem.Allocator, args: HostOperands, span: u32) (Error || error{Failed})!Slot {
        const record = args.get(0).?.record;
        var request = switch (try self.netRequest(scratch, .net_request, record, span)) {
            .request => |request| request,
            .refused => |refused| return self.netFailure(refused, span),
        };
        request.protocol = .auto;
        const reserved = request.max_body_bytes;
        var outcome: NetJobs.Outcome = undefined;
        if (try self.mockedReply("net.start", args.get(0).?, span)) |reply| {
            if (reply == .result_fail) return reply;
            if (!self.net_jobs.admit(reserved)) {
                self.release(reply);
                return self.failureValue(net_job.overload_message, net_job.overload_kind, span);
            }
            outcome = .{ .done = reply };
        } else {
            const options = try self.netOptions(scratch, record, span);
            const transport = try self.netTransport();
            const agent = switch (try host_http.prepare(&transport.client, scratch, options, host_net.rootBundleRejection)) {
                .agent => |agent| agent,
                .failure => |refused| return self.netFailure(refused, span),
            };
            if (!self.net_jobs.admit(reserved)) return self.failureValue(net_job.overload_message, net_job.overload_kind, span);
            const submitted = transport.submit(agent, request, span) catch |err| {
                self.net_jobs.unadmit(reserved);
                return err;
            };
            const operation = submitted orelse {
                self.net_jobs.unadmit(reserved);
                return self.failureValue(net_transport.overload_message, net_transport.overload_kind, span);
            };
            outcome = .{ .running = operation };
        }
        const job = self.net_jobs.create(self.heap, reserved, outcome) catch |err| {
            self.net_jobs.unadmit(reserved);
            switch (outcome) {
                .done => |value| self.release(value),
                .running => |operation| self.net_runtime.?.release(operation),
            }
            return err;
        };
        const value: Slot = .{ .net_job = job };
        errdefer self.release(value);
        try self.ownHost(value);
        return self.successValue(value);
    }

    /// The program's `Result[NetResponse]`, which `NetJob.wait` returns; a
    /// program without one never reads a job's response.
    fn netResponseResult(self: *const Machine) ?ir.Type {
        const view: ir.types.View = .{ .descs = self.p.types };
        for (self.p.types, 0..) |desc, index| {
            if (desc == .result and host_http.matchesResponse(view, desc.result, true)) return @enumFromInt(index);
        }
        return null;
    }

    fn netJobFinish(self: *Machine, call: host_api.Call, args: HostOperands, span: u32) (Error || error{ Failed, WithinExpired, ShutdownPending })!Slot {
        const job = args.get(0).?.net_job;
        const outcome = self.net_jobs.take(job) orelse
            return self.failureValue(try net_job.notLiveMessage(self.arena, job.id), net_job.not_live_kind, span);
        self.forgetResource(.{ .net_job = job });
        switch (outcome) {
            .done => |value| {
                if (call == .net_job_wait) return value;
                self.release(value);
            },
            .running => |operation| {
                if (call == .net_job_wait) {
                    try self.netAwait(operation);
                    defer self.net_runtime.?.release(operation);
                    return self.netOutcome(operation.outcome, self.netResponseResult(), operation.span);
                }
                self.net_runtime.?.release(operation);
            },
        }
        return .{ .result_ok = null };
    }

    fn hostBytes(self: *Machine, data: []const u8) Error!Slot {
        const value = try self.ownStr(try self.heap.dupe(u8, data));
        return self.successValue(.{ .bytes = value.str });
    }

    fn bytesChunks(self: *Machine, bytes: []const u8, length: i64, span: u32) (Error || error{Failed})!Slot {
        if (length <= 0) return self.fail(.{ .adapter_error = .{
            .kind = "bytes-chunks",
            .message = "chunk size must be positive",
            .span = span,
        } });
        const size = std.math.cast(usize, length) orelse bytes.len;
        const list = try self.newList(&.{}, 0);
        errdefer self.release(.{ .list = list });
        var start: usize = 0;
        while (start < bytes.len) {
            const end = start + @min(size, bytes.len - start);
            const chunk = try self.ownStr(try self.heap.dupe(u8, bytes[start..end]));
            errdefer self.release(chunk);
            try list.items.append(self.heap, .{ .bytes = chunk.str });
            start = end;
        }
        return .{ .list = list };
    }

    fn unpackFloat(self: *Machine, args: HostOperands, span: u32) Error!Slot {
        const kind = "bytes-unpack-float";
        const Format = enum { binary16, bfloat16, binary32, binary64 };
        const format = std.meta.stringToEnum(Format, args.get(2).?.str.bytes) orelse
            return self.failureValue("format must be binary16, bfloat16, binary32, or binary64", kind, span);
        const endian = std.meta.stringToEnum(std.builtin.Endian, args.get(3).?.str.bytes) orelse
            return self.failureValue("endian must be little or big", kind, span);
        const offset = args.int(1);
        if (offset < 0) return self.failureValue("offset cannot be negative", kind, span);
        const start = std.math.cast(usize, offset) orelse return self.failureValue("offset is outside byte data", kind, span);
        const bytes = args.get(0).?.bytes.bytes;
        const width: usize = switch (format) { .binary16, .bfloat16 => 2, .binary32 => 4, .binary64 => 8 };
        if (start > bytes.len or width > bytes.len - start) return self.failureValue("requested float extends past end of byte data", kind, span);
        const value: f64 = switch (format) {
            .binary16 => @floatCast(@as(f16, @bitCast(std.mem.readInt(u16, bytes[start..][0..2], endian)))),
            .bfloat16 => @floatCast(@as(f32, @bitCast(@as(u32, std.mem.readInt(u16, bytes[start..][0..2], endian)) << 16))),
            .binary32 => @floatCast(@as(f32, @bitCast(std.mem.readInt(u32, bytes[start..][0..4], endian)))),
            .binary64 => @bitCast(std.mem.readInt(u64, bytes[start..][0..8], endian)),
        };
        return self.successValue(.{ .float = value });
    }

    fn floatToInt(self: *Machine, value: f64, span: u32) Error!Slot {
        if (value >= -0x1p63 and value < 0x1p63) return self.successValue(.{ .int = @intFromFloat(value) });
        return self.failureValue("Float value cannot be represented as Int", "float-conversion", span);
    }

    fn hostUnit(self: *Machine, code: std.posix.E, kind: []const u8, shown: ?[]const u8, span: u32) Error!Slot {
        if (code != .SUCCESS) return self.hostFailure(kind, shown, code, span);
        return self.successValue(.unit);
    }

    const HostLink = union(enum) { target: []u8, errno: std.posix.E };

    fn hostReadlink(scratch: std.mem.Allocator, path: [*:0]const u8) Error!HostLink {
        var size: usize = 256;
        while (true) : (size *= 2) {
            const buffer = try scratch.alloc(u8, size);
            const count = std.c.readlink(path, buffer.ptr, buffer.len);
            const code = std.posix.errno(count);
            if (code != .SUCCESS) return .{ .errno = code };
            const length: usize = @intCast(count);
            if (length < buffer.len) return .{ .target = buffer[0..length] };
        }
    }

    fn hostOpen(path: [*:0]const u8, flags: std.c.O, mode: std.c.mode_t) HostOpened {
        while (true) {
            const fd = std.c.open(path, flags, @as(c_uint, mode));
            const code = std.posix.errno(fd);
            if (code == .INTR) continue;
            return if (code == .SUCCESS) .{ .fd = fd } else .{ .errno = code };
        }
    }

    const open_flag_names = [_][]const u8{ "direct", "noatime", "nofollow", "directory", "dsync", "sync", "append", "nonblock", "noctty" };

    /// The open(2) bits of a `unix.open_fd` flag name, or null for a name
    /// this platform does not offer.
    fn openFlagBits(name: []const u8) ?u32 {
        const linux = builtin.os.tag == .linux;
        const flags: std.c.O = if (std.mem.eql(u8, name, "nofollow")) .{ .NOFOLLOW = true }
            else if (std.mem.eql(u8, name, "directory")) .{ .DIRECTORY = true }
            else if (std.mem.eql(u8, name, "dsync")) .{ .DSYNC = true }
            else if (std.mem.eql(u8, name, "sync")) (if (linux) .{ .SYNC = true, .DSYNC = true } else .{ .SYNC = true })
            else if (std.mem.eql(u8, name, "append")) .{ .APPEND = true }
            else if (std.mem.eql(u8, name, "nonblock")) .{ .NONBLOCK = true }
            else if (std.mem.eql(u8, name, "noctty")) .{ .NOCTTY = true }
            else if (linux and std.mem.eql(u8, name, "direct")) (if (linux) .{ .DIRECT = true } else unreachable)
            else if (linux and std.mem.eql(u8, name, "noatime")) (if (linux) .{ .NOATIME = true } else unreachable)
            else return null;
        return @bitCast(flags);
    }

    /// A descriptor argument XSH checks against the standard streams that
    /// were absent at startup.
    fn hostDescriptor(self: *Machine, fd: i64, range_kind: []const u8, range_message: []const u8, startup_kind: []const u8, span: u32) Error!union(enum) { fd: std.posix.fd_t, failure: Slot } {
        if (fd < 0 or fd > std.math.maxInt(c_int)) return .{ .failure = try self.failureValue(range_message, range_kind, span) };
        if (fd == 0 and self.host.stdin_closed) return .{ .failure = try self.hostFailure(startup_kind, null, .BADF, span) };
        return .{ .fd = @intCast(fd) };
    }

    fn flushStderr(self: *Machine, span: u32) (Error || error{Failed, WithinExpired, ShutdownPending})!Slot {
        const kind = "io-flush-stderr";
        const file = self.host.stderr_file orelse return self.successValue(.unit);
        const writer = self.host.err;
        var remaining = writer.buffered();
        defer _ = writer.consumeAll();
        while (remaining.len != 0) {
            try self.checkInputWait();
            const count = std.c.write(file.handle, remaining.ptr, remaining.len);
            switch (std.c.errno(count)) {
                .SUCCESS => {
                    if (count == 0) return self.hostFailure(kind, null, .IO, span);
                    remaining = remaining[@intCast(count)..];
                },
                .INTR => continue,
                .AGAIN => {
                    var fd: std.posix.pollfd = .{ .fd = file.handle, .events = std.posix.POLL.OUT, .revents = 0 };
                    const code = std.c.errno(std.c.poll(@ptrCast(&fd), 1, 10));
                    if (code != .SUCCESS and code != .INTR) return self.hostFailure(kind, null, code, span);
                },
                else => |code| return self.hostFailure(kind, null, code, span),
            }
        }
        return self.successValue(.unit);
    }

    fn flushDescriptor(self: *Machine, target: std.posix.fd_t, span: u32) (Error || error{Failed, WithinExpired, ShutdownPending})!?Slot {
        if (target == 1) {
            if (self.host.checked_stdout) |output| if (self.host.out == &output.interface) {
                if (output.flushChecked()) |code| {
                    const failure = try self.hostFailure("io-flush-stdout", null, code, span);
                    return failure;
                }
            };
        } else if (target == 2) {
            const result = try self.flushStderr(span);
            if (result == .result_fail) return result;
            self.release(result);
        }
        return null;
    }

    fn compressionTransform(self: *Machine, scratch: std.mem.Allocator, args: HostOperands, span: u32) (Error || error{ Failed, WithinExpired, ShutdownPending })!Slot {
        const kind = "compression-transform";
        if (try self.flushDescriptor(1, span)) |failure| return failure;
        var paths: [2]?[:0]const u8 = .{ null, null };
        for (&paths, 0..) |*path, index| if (args.get(index)) |value| if (value == .path) {
            path.* = try self.hostPath(scratch, value.path.bytes);
        };
        const checked = if (self.host.checked_stdout) |output| if (self.host.out == &output.interface) output else null else null;
        const outcome = try compression.transform(scratch, .{
            .source = paths[0],
            .destination = paths[1],
            .format = if (args.get(2)) |value| value.str.bytes else "gzip",
            .decode = args.flag(3, false),
            .level = if (args.get(4)) |value| value.int else 6,
            .integrity = args.flag(5, false),
            .metadata = args.flag(6, true),
            .overwrite = args.flag(7, false),
            .pass_through = args.flag(8, false),
        }, .{ .writer = self.host.out, .absent = if (checked) |output| output.absent else false }, self.host.stdin_closed);
        const flushed: ?std.posix.E = if (checked) |output| output.flushChecked() else if (self.host.out.flush()) null else |_| .IO;
        return switch (outcome) {
            .ok => if (flushed) |code| self.hostFailure(kind, null, code, span) else self.successValue(.unit),
            .failure => |failure| switch (failure) {
                .errno => |code| self.hostFailure(kind, null, code, span),
                .stdout => self.hostFailure(kind, null, flushed orelse .IO, span),
                .message => |message| self.failureValue(message, kind, span),
            },
        };
    }

    fn compressionGzipName(self: *Machine, scratch: std.mem.Allocator, args: HostOperands, span: u32) Error!Slot {
        const kind = "compression-header";
        return switch (try compression.gzipName(scratch, try self.hostPath(scratch, args.path(0)))) {
            .errno => |code| self.hostFailure(kind, null, code, span),
            .invalid_header => self.failureValue("invalid gzip header", kind, span),
            .name => |name| self.successValue(if (name) |bytes| try self.ownPath(try self.heap.dupe(u8, bytes)) else .none),
        };
    }

    fn ttyAttrs(self: *Machine, number: i64, result_type: ir.Type, span: u32) Error!Slot {
        const kind = "unix-tty-attrs";
        const fd = switch (try self.hostDescriptor(number, kind, "fd must be non-negative", kind, span)) {
            .fd => |fd| fd,
            .failure => |failure| return failure,
        };
        var attrs: std.c.termios = undefined;
        const code = std.c.errno(std.c.tcgetattr(fd, &attrs));
        if (code != .SUCCESS) return self.hostFailure(kind, null, code, span);
        const chars = try self.newList(&.{}, attrs.cc.len);
        defer self.release(.{ .list = chars });
        for (attrs.cc) |char| chars.items.appendAssumeCapacity(.{ .int = char });
        const local = attrs.lflag;
        const input = attrs.iflag;
        const values = [_]Slot{
            .{ .int = flagWord(attrs.cflag) },
            .{ .list = chars },
            .{ .boolean = input.ICRNL },
            .{ .boolean = local.ECHO },
            .{ .int = flagWord(input) },
            .{ .int = ttySpeed(cfgetispeed(&attrs)) },
            .{ .int = flagWord(local) },
            .{ .int = if (@hasField(std.c.termios, "line")) attrs.line else 0 },
            .{ .int = flagWord(attrs.oflag) },
            .{ .int = ttySpeed(cfgetospeed(&attrs)) },
            .{ .boolean = !(local.ICANON or local.ECHO or local.ISIG) and !(input.ICRNL or input.IXON) },
        };
        return self.rootObservationRecord(result_type, &values);
    }

    fn identityCall(self: *Machine, scratch: std.mem.Allocator, call: host_api.Call, args: HostOperands, result_type: ir.Type, span: u32) Error!Slot {
        switch (call) {
            .user_current => return self.userRecord(try host_identity.userByUid(scratch, std.c.getuid()), result_type, span),
            .user_lookup => return self.userRecord(try host_identity.userByName(scratch, args.get(0).?.str.bytes), result_type, span),
            .user_by_uid => {
                const uid = std.math.cast(u32, args.int(0)) orelse return self.failureValue("uid is out of range", "uid-range", span);
                return self.userRecord(try host_identity.userByUid(scratch, uid), result_type, span);
            },
            .group_current => return self.groupRecord(try host_identity.groupByGid(scratch, std.c.getgid()), result_type, span),
            .group_lookup => return self.groupRecord(try host_identity.groupByName(scratch, args.get(0).?.str.bytes), result_type, span),
            .group_by_gid => {
                const gid = std.math.cast(u32, args.int(0)) orelse return self.failureValue("gid is out of range", "gid-range", span);
                return self.groupRecord(try host_identity.groupByGid(scratch, gid), result_type, span);
            },
            .user_groups => {
                const ids = switch (try host_identity.memberships(scratch, args.get(0).?.str.bytes, args.optionalInt(1))) {
                    .found => |ids| ids,
                    .failure => |failure| return self.identityFailure(failure, span),
                };
                const list = try self.newList(&.{}, ids.len);
                for (ids) |id| list.items.appendAssumeCapacity(.{ .int = id });
                return self.successValue(.{ .list = list });
            },
            .unix_id => {
                const identity = switch (try host_identity.process(scratch)) {
                    .found => |found| found,
                    .failure => |failure| return self.identityFailure(failure, span),
                };
                const view: ir.types.View = .{ .descs = self.p.types };
                const fields = view.desc(view.desc(result_type).result).record;
                const group_fields = view.desc(view.desc(fields[3].ty).list).record;
                const groups = try self.newList(&.{}, identity.groups.len);
                defer self.release(.{ .list = groups });
                for (identity.groups) |group| {
                    const name = try self.ownStr(try self.heap.dupe(u8, group.name));
                    defer self.release(name);
                    groups.items.appendAssumeCapacity(.{ .record = try self.newRecord(group_fields, &.{ .{ .int = group.gid }, name }) });
                }
                const supplementary = try self.newList(&.{}, identity.supplementary.len);
                defer self.release(.{ .list = supplementary });
                for (identity.supplementary) |gid| supplementary.items.appendAssumeCapacity(.{ .int = gid });
                return self.rootObservationRecord(result_type, &.{
                    .{ .int = std.c.getegid() },
                    .{ .int = std.c.geteuid() },
                    .{ .int = std.c.getgid() },
                    .{ .list = groups },
                    .{ .list = supplementary },
                    .{ .int = std.c.getuid() },
                });
            },
            else => unreachable,
        }
    }

    fn linuxUnavailable(self: *Machine, call: host_api.Call, message: []const u8, kind: []const u8, span: u32) (Error || error{Failed})!Slot {
        if (builtin.os.tag == .linux) return self.fail(.{ .dynamic_unsupported = .{ .message = try std.fmt.allocPrint(self.arena, "`linux.{s}` on Linux is not supported by zxsh yet", .{call.signature().name}), .span = span } });
        return self.failureValue(message, kind, span);
    }

    fn runInNamespaces(self: *Machine, scratch: std.mem.Allocator, args: HostOperands, span: u32) (Error || error{Failed})!Slot {
        const invalid = "invalid-argument";
        const kinds = [_][]const u8{ "mnt", "uts", "ipc", "net", "pid", "user", "cgroup", "time" };
        var unshare_mnt = false;
        var unshare_user = false;
        if (args.get(1)) |names| for (names.list.items.items) |item| {
            const name = item.str.bytes;
            for (kinds) |kind| {
                if (std.mem.eql(u8, kind, name)) break;
            } else return self.processErrorValue(try std.fmt.allocPrint(scratch, "unshare names a namespace by its /proc/PID/ns name (mnt, uts, ipc, net, pid, user, cgroup, time), found `{s}`", .{name}), invalid, span);
            unshare_mnt = unshare_mnt or std.mem.eql(u8, name, "mnt");
            unshare_user = unshare_user or std.mem.eql(u8, name, "user");
        };
        const map_root_user = args.flag(3, false);
        const propagation = if (args.get(4)) |value| value.str.bytes else "unchanged";
        for ([_][]const u8{ "private", "shared", "slave", "unchanged" }) |known| {
            if (std.mem.eql(u8, known, propagation)) break;
        } else return self.processErrorValue(try std.fmt.allocPrint(scratch, "propagation must be private, shared, slave or unchanged, found `{s}`", .{propagation}), invalid, span);
        const mount_proc = if (args.get(5)) |value| value == .path else false;
        for ([_]struct { index: usize, message: []const u8 }{ .{ .index = 9, .message = "uid must be a nonnegative 32-bit ID" }, .{ .index = 10, .message = "gid must be a nonnegative 32-bit ID" } }) |id| {
            if (args.optionalInt(id.index)) |value| if (std.math.cast(u32, value) == null) return self.processErrorValue(id.message, invalid, span);
        }
        if (mount_proc and !unshare_mnt) return self.processErrorValue("mount_proc mounts in the child's mount namespace, so mnt must be in unshare", invalid, span);
        if (!std.mem.eql(u8, propagation, "unchanged") and !unshare_mnt) return self.processErrorValue("propagation changes the mount tree of a new mount namespace, so mnt must be in unshare", invalid, span);
        if (map_root_user and !unshare_user) return self.processErrorValue("map_root_user maps a new user namespace, so user must be in unshare", invalid, span);
        if (builtin.os.tag == .linux) return self.fail(.{ .dynamic_unsupported = .{ .message = "`linux.run_in_namespaces` on Linux is not supported by zxsh yet", .span = span } });
        return self.processErrorValue("namespaces are only available on Linux", "unsupported-platform", span);
    }

    fn processErrorValue(self: *Machine, message: []const u8, kind: []const u8, span: u32) Error!Slot {
        const failure = try self.failureValue(message, kind, span);
        errdefer self.release(failure);
        for (self.p.types, 0..) |desc, family| {
            if (desc != .error_family or !@import("types.zig").isProcessErrorFamily(desc.error_family)) continue;
            failure.result_fail.typed = try self.messageErrorPayload(@enumFromInt(family), @import("types.zig").processErrorVariant(kind), message);
            break;
        }
        return failure;
    }

    fn identityFailure(self: *Machine, failure: host_identity.Failure, span: u32) Error!Slot {
        if (failure.code) |code| return self.hostFailure(failure.kind, null, code, span);
        return self.failureValue(failure.message, failure.kind, span);
    }

    fn userRecord(self: *Machine, lookup: host_identity.Lookup(host_identity.User), result_type: ir.Type, span: u32) Error!Slot {
        const user = switch (lookup) {
            .found => |found| found,
            .failure => |failure| return self.identityFailure(failure, span),
        };
        var values: [host_api.user_record_fields.len]Slot = @splat(.none);
        defer for (values) |value| self.release(value);
        values[0] = .{ .int = user.gid };
        values[1] = try self.ownPath(try self.heap.dupe(u8, user.home));
        values[2] = try self.ownStr(try self.heap.dupe(u8, user.name));
        values[3] = try self.ownStr(try self.heap.dupe(u8, user.shell));
        values[4] = .{ .int = user.uid };
        return self.rootObservationRecord(result_type, &values);
    }

    fn groupRecord(self: *Machine, lookup: host_identity.Lookup(host_identity.Group), result_type: ir.Type, span: u32) Error!Slot {
        const group = switch (lookup) {
            .found => |found| found,
            .failure => |failure| return self.identityFailure(failure, span),
        };
        const members = try self.newList(&.{}, group.members.len);
        defer self.release(.{ .list = members });
        for (group.members) |member| members.items.appendAssumeCapacity(try self.ownStr(try self.heap.dupe(u8, member)));
        const name = try self.ownStr(try self.heap.dupe(u8, group.name));
        defer self.release(name);
        return self.rootObservationRecord(result_type, &.{ .{ .int = group.gid }, .{ .list = members }, name });
    }

    fn flagWord(word: anytype) i64 {
        return @intCast(@as(@Int(.unsigned, @bitSizeOf(@TypeOf(word))), @bitCast(word)));
    }

    fn ttySpeed(code: SpeedCode) i64 {
        if (builtin.os.tag != .linux) return @intCast(code);
        const speeds = @typeInfo(std.c.speed_t).@"enum";
        inline for (speeds.field_names, speeds.field_values) |name, value| {
            if (code == value) return std.fmt.parseInt(i64, name[1..], 10) catch @intCast(code);
        }
        return @intCast(code);
    }

    fn pollDescriptor(self: *Machine, scratch: std.mem.Allocator, args: HostOperands, span: u32) (Error || error{Failed, WithinExpired, ShutdownPending})!Slot {
        const kind = "unix-poll-fd";
        const fd = switch (try self.hostDescriptor(args.int(0), kind, "fd must be non-negative", kind, span)) {
            .fd => |value| value,
            .failure => |failure| return failure,
        };
        const timeout = if (args.get(2)) |value| value.int else 0;
        if (timeout < -1) return self.failureValue("timeout_ms must be -1 or non-negative", kind, span);
        const poll = std.posix.POLL;
        var descriptor: std.posix.pollfd = .{ .fd = fd, .events = 0, .revents = 0 };
        for (args.get(1).?.list.items.items) |item| {
            const name = item.str.bytes;
            descriptor.events |= if (std.mem.eql(u8, name, "readable")) poll.IN else if (std.mem.eql(u8, name, "writable")) poll.OUT else {
                const message = try std.fmt.allocPrint(scratch, "unknown requested event {s}; expected readable or writable", .{name});
                return self.failureValue(message, kind, span);
            };
        }
        const io = self.host.io;
        const started = std.Io.Clock.Timestamp.now(io, .awake);
        const duration: i96 = @as(i96, timeout) * std.time.ns_per_ms;
        const invalid = std.c.errno(std.c.fcntl(fd, std.c.F.GETFD)) == .BADF;
        const fifo = if (builtin.os.tag == .macos) switch (hostStat(fd, null, false)) {
            .stat => |stat| stat.mode & std.posix.S.IFMT == std.posix.S.IFIFO,
            .errno => false,
        } else false;
        while (true) {
            try self.checkInputWait();
            const elapsed = started.durationTo(.now(io, .awake)).raw.nanoseconds;
            const left = @max(0, duration - elapsed);
            const slice: c_int = if (timeout < 0) 10 else @intCast(@min(10, @divTrunc(left + std.time.ns_per_ms - 1, std.time.ns_per_ms)));
            const pipe_error = fifo and descriptor.events & poll.IN == 0 and std.c.errno(std.c.write(fd, "", 0)) == .PIPE;
            const count = std.c.poll(@ptrCast(&descriptor), 1, if (invalid or pipe_error) 0 else slice);
            const code = std.c.errno(count);
            if (code == .INTR) continue;
            if (code != .SUCCESS) return self.hostFailure("unix-poll-fds", null, code, span);
            if (invalid) descriptor.revents |= poll.NVAL;
            if (pipe_error) descriptor.revents |= poll.ERR;
            if (fifo and descriptor.events & poll.IN != 0 and descriptor.revents == 0) descriptor.revents = host_process.darwinFifoReadiness(fd);
            if (descriptor.revents != 0 or (timeout >= 0 and elapsed >= duration)) break;
        }
        const names = .{ .{ poll.IN, "readable" }, .{ poll.OUT, "writable" }, .{ poll.ERR, "error" }, .{ poll.HUP, "hangup" }, .{ poll.NVAL, "invalid" } };
        const list = try self.newList(&.{}, names.len);
        inline for (names) |item| if (descriptor.revents & item[0] != 0) {
            list.items.appendAssumeCapacity(staticText(item[1]));
        };
        return self.successValue(.{ .list = list });
    }

    fn dnsCall(self: *Machine, scratch: std.mem.Allocator, call: host_api.Call, args: HostOperands, result_type: ir.Type, span: u32) Error!Slot {
        const text = struct {
            fn at(arguments: HostOperands, index: usize, default: []const u8) []const u8 {
                return if (arguments.get(index)) |value| value.str.bytes else default;
            }
        }.at;
        const mocked = switch (call) {
            .dns_lookup => try self.mockedCall(.dns_lookup, &.{ args.get(0).?, args.get(1) orelse staticText("A"), args.get(2) orelse staticText(""), .{ .int = if (args.get(3)) |value| @intCast(value.duration) else 5000 } }, span),
            .dns_resolve_host => try self.mockedCall(.dns_resolve_host, &.{ args.get(1) orelse staticText("any"), args.get(0).? }, span),
            .dns_reverse => try self.mockedCall(.dns_reverse, &.{args.get(0).?}, span),
            else => try self.mockedCall(.dns_nameservers, &.{}, span),
        };
        if (mocked) |reply| return reply;
        const answer = switch (call) {
            .dns_lookup => try host_dns.lookup(scratch, self.host.io, text(args, 0, ""), text(args, 1, "A"), text(args, 2, ""), if (args.get(3)) |value| value.duration else 5000),
            .dns_resolve_host => try host_dns.resolveHost(scratch, self.host.io, text(args, 0, ""), text(args, 1, "any")),
            .dns_reverse => try host_dns.reverse(scratch, text(args, 0, "")),
            else => try host_dns.nameservers(scratch),
        };
        const rows = switch (answer) {
            .rows => |rows| rows,
            .failure => |failure| return self.failureValue(failure.message, failure.kind, span),
        };
        const view: ir.types.View = .{ .descs = self.p.types };
        const item = view.desc(view.desc(result_type).result).list;
        const list = try self.newList(&.{}, rows.len);
        errdefer self.release(.{ .list = list });
        for (rows) |row| {
            var values: [4]Slot = undefined;
            var made: usize = 0;
            defer for (values[0..made]) |value| self.release(value);
            for (row) |cell| {
                values[made] = switch (cell) {
                    .text => |bytes| try self.ownStr(try self.heap.dupe(u8, bytes)),
                    .int => |number| .{ .int = number },
                };
                made += 1;
            }
            list.items.appendAssumeCapacity(if (item == .str) share(values[0]) else .{ .record = try self.newRecord(view.desc(item).record, values[0..made]) });
        }
        return self.successValue(.{ .list = list });
    }

    fn sshCall(self: *Machine, scratch: std.mem.Allocator, call: host_api.Call, args: HostOperands, result_type: ir.Type, span: u32) Error!Slot {
        const view: ir.types.View = .{ .descs = self.p.types };
        switch (call) {
            .ssh_certainty => {
                const typed = switch (args.get(0).?) {
                    .typed_error => |value| value,
                    .result_fail => |failure| failure.typed.?,
                    else => unreachable,
                };
                return share(typed.fields[1]);
            },
            .ssh_connect => return self.sshConnect(scratch, args.get(0).?.record, span),
            .ssh_connect_all => {
                const batch = args.get(0).?.record;
                const targets = for (batch.names, batch.values) |field, value| {
                    if (std.mem.eql(u8, field.name, "targets") and value == .list) break value.list;
                } else return self.sshFailure(.{ .variant = .Options, .message = "targets must be List[Record]" }, span);
                for (batch.names, batch.values) |field, value| if (std.mem.eql(u8, field.name, "jobs")) switch (value) {
                    .none => {},
                    .int => |jobs| if (jobs < 1 or jobs > 16) return self.sshFailure(.{ .variant = .Options, .message = "jobs must be 1..=16" }, span),
                    else => return self.sshFailure(.{ .variant = .Options, .message = "jobs must be Int" }, span),
                };
                const list = try self.newList(&.{}, targets.items.items.len);
                errdefer self.release(.{ .list = list });
                for (targets.items.items) |target| {
                    const opened = if (target == .record)
                        try self.sshConnect(scratch, target.record, span)
                    else
                        try self.sshFailure(.{ .variant = .Options, .message = "targets must be List[Record]" }, span);
                    list.items.appendAssumeCapacity(opened);
                }
                return self.successValue(.{ .list = list });
            },
            .ssh_info => {
                const session = args.get(0).?.ssh_session;
                const connection = session.connection orelse
                    return self.sshFailure(.{ .variant = .Session, .message = "session is closed or unknown" }, span);
                if (!session.acquire()) return self.sshFailure(.{ .variant = .Busy, .message = "session is already in use" }, span);
                defer session.releaseUse();
                const item = view.desc(result_type).typed_result.item;
                var values: [host_api.ssh_info_fields.len]Slot = undefined;
                var made: usize = 0;
                defer for (values[0..made]) |value| self.release(value);
                for (host_api.ssh_info_fields) |field| {
                    const text: ?[]const u8 = if (std.mem.eql(u8, field.name, "cipher_client_to_server")) connection.cipherClientToServer()
                        else if (std.mem.eql(u8, field.name, "cipher_server_to_client")) connection.cipherServerToClient()
                        else if (std.mem.eql(u8, field.name, "host")) connection.host
                        else if (std.mem.eql(u8, field.name, "host_key")) connection.fingerprint
                        else if (std.mem.eql(u8, field.name, "host_key_algorithm")) connection.hostKeyAlgorithm()
                        else if (std.mem.eql(u8, field.name, "kex")) connection.kex()
                        else if (std.mem.eql(u8, field.name, "user")) connection.user
                        else null;
                    values[made] = if (text) |bytes| try self.ownStr(try self.heap.dupe(u8, bytes))
                        else if (std.mem.eql(u8, field.name, "port")) .{ .int = connection.port }
                        else .{ .boolean = connection.usable };
                    made += 1;
                }
                return self.successValue(.{ .record = try self.newRecord(view.desc(item).record, &values) });
            },
            .ssh_exec => return self.sshExec(scratch, args, result_type, span),
            .ssh_close => {
                const session = args.get(0).?.ssh_session;
                const connection = session.connection orelse
                    return self.sshFailure(.{ .variant = .Session, .message = "session is already closed" }, span);
                if (!session.acquire()) return self.sshFailure(.{ .variant = .Busy, .message = "session is already in use" }, span);
                defer session.releaseUse();
                connection.destroy();
                session.connection = null;
                return .{ .result_ok = null };
            },
            else => unreachable,
        }
    }

    const SshInterrupt = struct {
        pending_at_start: bool,

        /// A signal that arrived before the command began, such as the one
        /// whose cleanup runs it, does not cancel it; a later or second one does.
        fn fired(context: *const anyopaque) bool {
            const self: *const SshInterrupt = @ptrCast(@alignCast(context));
            return shutdown.escalation.load(.acquire) != 0 or (!self.pending_at_start and shutdown.primary.load(.acquire) != 0);
        }
    };

    fn sshExec(self: *Machine, scratch: std.mem.Allocator, args: HostOperands, result_type: ir.Type, span: u32) Error!Slot {
        const command = args.get(1).?.str.bytes;
        if (std.mem.indexOfScalar(u8, command, 0) != null) return self.sshFailure(.{ .variant = .Options, .message = "command must not contain NUL" }, span);
        const session = args.get(0).?.ssh_session;
        const connection = session.connection orelse
            return self.sshFailure(.{ .variant = .Session, .message = "session is closed or unknown" }, span);
        if (!session.acquire()) return self.sshFailure(.{ .variant = .Busy, .message = "session is already in use" }, span);
        defer session.releaseUse();
        const record = args.get(2).?.record;
        const options = try scratch.alloc(ssh_exec.Option, record.values.len);
        for (record.names, record.values, options) |field, value, *option| option.* = .{ .name = field.name, .value = switch (value) {
            .none => .null,
            .str => |text| .{ .str = text.bytes },
            .path => |path| .{ .path = path.bytes },
            .bytes => |bytes| .{ .bytes = bytes.bytes },
            .int => |number| .{ .int = number },
            .record => |env| entries: {
                const entries = try scratch.alloc(ssh_exec.EnvEntry, env.values.len);
                for (env.names, env.values, entries) |name, entry_value, *entry| entry.* = .{ .name = name.name, .value = if (entry_value == .str) entry_value.str.bytes else null };
                break :entries .{ .record = entries };
            },
            else => .other,
        } };
        const interrupt: SshInterrupt = .{ .pending_at_start = shutdown.primary.load(.acquire) != 0 };
        const output = switch (try ssh_exec.exec(self.heap, scratch, connection, command, options, .{ .context = &interrupt, .check = SshInterrupt.fired })) {
            .output => |output| output,
            .failure => |failure| return self.sshFailure(failure, span),
        };
        var stdout: ?[]u8 = output.stdout;
        var stderr: ?[]u8 = output.stderr;
        defer if (stdout) |bytes| self.heap.free(bytes);
        defer if (stderr) |bytes| self.heap.free(bytes);
        var values: [host_api.ssh_exec_fields.len]Slot = undefined;
        var made: usize = 0;
        defer for (values[0..made]) |value| self.release(value);
        for (host_api.ssh_exec_fields) |field| {
            values[made] = if (std.mem.eql(u8, field.name, "exit_code"))
                .{ .int = if (output.status == .exited) output.status.exited else -1 }
            else if (std.mem.eql(u8, field.name, "missing"))
                .{ .boolean = output.status == .missing }
            else if (std.mem.eql(u8, field.name, "signal"))
                try self.ownStr(try self.heap.dupe(u8, if (output.status == .signaled) output.status.signaled else ""))
            else if (std.mem.eql(u8, field.name, "stderr")) taken: {
                const bytes = stderr.?;
                stderr = null;
                break :taken .{ .bytes = (try self.ownStr(bytes)).str };
            } else taken: {
                const bytes = stdout.?;
                stdout = null;
                break :taken .{ .bytes = (try self.ownStr(bytes)).str };
            };
            made += 1;
        }
        const view: ir.types.View = .{ .descs = self.p.types };
        const item = view.desc(result_type).typed_result.item;
        return self.successValue(.{ .record = try self.newRecord(view.desc(item).record, &values) });
    }

    fn sshConnect(self: *Machine, scratch: std.mem.Allocator, record: *const RecordObj, span: u32) Error!Slot {
        const options = try scratch.alloc(host_ssh.Option, record.values.len);
        for (record.names, record.values, options) |field, value, *option| option.* = .{ .name = field.name, .value = switch (value) {
            .none => .null,
            .str => |text| .{ .str = text.bytes },
            .path => |path| .{ .path = path.bytes },
            .int => |number| .{ .int = number },
            else => .other,
        } };
        const config = switch (try host_ssh.admit(scratch, options)) {
            .config => |config| config,
            .failure => |failure| return self.sshFailure(failure, span),
        };
        const connection = switch (try ssh_client.connect(self.heap, scratch, self.host.io, config)) {
            .connection => |connection| connection,
            .failure => |failure| return self.sshFailure(failure, span),
        };
        const session = self.heap.create(SshSession) catch |err| {
            connection.destroy();
            return err;
        };
        session.* = .{ .refs = .init(1), .connection = connection, .owner = self };
        return self.successValue(.{ .ssh_session = session });
    }

    fn sshFailure(self: *Machine, failure: host_ssh.Failure, span: u32) Error!Slot {
        const certainty_type = for (self.p.types, 0..) |desc, index| {
            if (desc == .enumeration and host_ssh.isCertainty(desc.enumeration.module, desc.enumeration.name)) break index;
        } else unreachable;
        const family = for (self.p.types, 0..) |desc, index| {
            if (desc == .error_family and host_ssh.isFamily(desc.error_family)) break index;
        } else unreachable;
        const typed = typed: {
            const text = try self.ownStr(try self.heap.dupe(u8, failure.message));
            errdefer self.release(text);
            const certainty: Slot = .{ .tag = .{ .declaration = @enumFromInt(certainty_type), .ordinal = @intFromEnum(failure.certainty) } };
            const fields = try self.heap.dupe(Slot, &.{ text, certainty });
            errdefer self.heap.free(fields);
            const payload = try self.heap.create(TypedError);
            payload.* = .{ .refs = 1, .family = @enumFromInt(family), .variant = @intFromEnum(failure.variant), .fields = fields };
            break :typed payload;
        };
        defer self.release(.{ .typed_error = typed });
        const result = try self.heap.create(ResultFailure);
        errdefer self.heap.destroy(result);
        result.* = try self.typedErrorFailure(typed);
        result.payload_span = span;
        return .{ .result_fail = result };
    }

    fn mockedCall(self: *Machine, call: test_mock.Args, values: []const Slot, span: u32) Error!?Slot {
        if (!self.test_mocks.mocked(call.op())) return null;
        const record: Slot = .{ .record = try self.newRecord(call.fields(), values) };
        defer self.release(record);
        return self.mockedReply(call.op(), record, span);
    }

    fn mockedReply(self: *Machine, op: []const u8, args: Slot, span: u32) Error!?Slot {
        if (!self.test_mocks.mocked(op)) return null;
        const record = share(args);
        const answer = self.test_mocks.answer(self.heap, op, record, valuesEqual) catch |err| {
            self.release(record);
            return err;
        };
        return switch (answer) {
            .result => |reply| share(reply),
            .unmatched => try self.failureValue(try std.fmt.allocPrint(self.arena, "no mock matched host operation `{s}`", .{op}), "test-unmatched-mock", span),
        };
    }

    fn installMock(self: *Machine, args: HostOperands, span: u32) Error!Slot {
        const op = args.get(1).?.str.bytes;
        const reply = args.get(3).?;
        const times = if (args.get(4)) |value| value.int else 1;
        if (times < 1) return self.failureValue(test_mock.times_message, "test-mock", span);
        if (test_mock.contract(op)) |contract| if (!test_mock.holds(reply, contract.expect)) {
            return self.failureValue(try std.fmt.allocPrint(self.arena, "mock result for `{s}` must match {s}", .{ op, contract.shown }), "test-mock", span);
        };
        const matcher = share(args.get(2).?);
        self.test_mocks.install(self.heap, op, matcher, share(reply), times) catch |err| {
            self.release(matcher);
            self.release(reply);
            return err;
        };
        return self.successValue(.unit);
    }

    fn recordedCalls(self: *Machine, op: []const u8, result_type: ir.Type) Error!Slot {
        const view: ir.types.View = .{ .descs = self.p.types };
        const fields = view.desc(view.desc(result_type).list).record;
        var count: usize = 0;
        for (self.test_mocks.calls.items) |call| count += @intFromBool(op.len == 0 or std.mem.eql(u8, call.op, op));
        const list = try self.newList(&.{}, count);
        errdefer self.release(.{ .list = list });
        for (self.test_mocks.calls.items) |call| {
            if (op.len != 0 and !std.mem.eql(u8, call.op, op)) continue;
            const name = try self.ownStr(try self.heap.dupe(u8, call.op));
            defer self.release(name);
            list.items.appendAssumeCapacity(.{ .record = try self.newRecord(fields, &.{ call.args, name }) });
        }
        return .{ .list = list };
    }

    fn envBool(self: *Machine, args: HostOperands, span: u32) Error!Slot {
        const name = args.get(0).?.str.bytes;
        if (name.len == 0 or std.mem.indexOfScalar(u8, name, 0) != null or std.mem.indexOfScalar(u8, name, '=') != null)
            return self.failureValue("environment names cannot be empty or contain NUL or `=`", "env-name", span);
        const value = self.activeEnv().get(name) orelse return self.successValue(.{ .boolean = args.flag(1, false) });
        if (!std.unicode.utf8ValidateSlice(value)) return self.failureValue("environment value is not valid UTF-8", "invalid-utf8", span);
        const word = std.mem.trim(u8, value, " \t\n\r\x0b\x0c");
        for ([_][]const u8{ "1", "true", "yes", "on" }) |truthy| {
            if (std.ascii.eqlIgnoreCase(word, truthy)) return self.successValue(.{ .boolean = true });
        }
        return self.successValue(.{ .boolean = false });
    }

    /// An optional archive count. XSH refuses a negative one before the
    /// operation starts.
    fn archiveCount(self: *Machine, value: ?Slot, operation: []const u8, span: u32) (Error || error{Failed})!?u64 {
        const given = value orelse return null;
        if (given != .int) return null;
        if (given.int < 0) return self.netAbort("type-error", "{s} expected a nonnegative Int", .{operation}, span);
        return @intCast(given.int);
    }

    fn archiveCodecCall(self: *Machine, call: host_api.Call, args: HostOperands, result_type: ir.Type, scratch: std.mem.Allocator, span: u32) (Error || error{Failed})!Slot {
        const io = self.host.io;
        const source = try self.hostPath(scratch, args.path(0));
        const compression_at: usize = if (call == .archive_decompress_bytes) 1 else 2;
        const codec: archive_codec.Compression = if (args.get(compression_at)) |value| @enumFromInt(value.tag.ordinal) else .Auto;
        const collision_at: usize = if (call == .archive_compress) 4 else 3;
        const collision: archive_codec.Collision = if (call != .archive_decompress_bytes) if (args.get(collision_at)) |value| @enumFromInt(value.tag.ordinal) else .Refuse else .Refuse;
        switch (call) {
            .archive_compress, .archive_decompress => {
                const dest = try self.hostPath(scratch, args.path(1));
                const outcome = if (call == .archive_compress)
                    try archive_codec.compressFile(io, self.heap, source, dest, codec, if (args.get(3)) |level| if (level == .int) level.int else null else null, collision, archiveCanceled)
                else
                    try archive_codec.decompressFile(io, self.heap, source, dest, codec, collision, archiveCanceled);
                return switch (outcome) {
                    .ok => self.successValue(.unit),
                    .failed => |failure| self.archiveCodecFailure(failure, result_type),
                };
            },
            .archive_decompress_bytes => {
                const limit = try self.archiveCount(args.get(2), "archive.decompress_bytes", span) orelse archive_codec.default_bytes_limit;
                return switch (try archive_codec.decompressBytes(self.heap, source, codec, limit, archiveCanceled)) {
                    .ok => |bytes| self.successValue(.{ .bytes = (try self.ownStr(bytes)).str }),
                    .failed => |failure| self.archiveCodecFailure(failure, result_type),
                };
            },
            else => unreachable,
        }
    }

    /// An `ArchiveError` shown as "Kind: detail", as XSH displays it; its
    /// message field holds the detail alone.
    fn archiveCodecFailure(self: *Machine, failure: archive_codec.Failure, result_type: ir.Type) Error!Slot {
        defer failure.deinit(self.heap);
        var buffer = std.heap.ArenaAllocator.init(self.heap);
        defer buffer.deinit();
        const detail = if (failure.os) |err| try fileErrorDetail(buffer.allocator(), err) else null;
        const raw = if (detail) |host_error| host_error.message else failure.message;
        const shown = try self.ownStr(try std.fmt.allocPrint(self.heap, "{s}: {s}", .{ @tagName(failure.kind), raw }));
        errdefer self.release(shown);
        const message = try self.ownStr(try self.heap.dupe(u8, raw));
        errdefer self.release(message);
        const view: ir.types.View = .{ .descs = self.p.types };
        const fields = try self.heap.dupe(Slot, &.{ message, .none, .none, .none });
        errdefer self.heap.free(fields);
        const typed = try self.heap.create(TypedError);
        typed.* = .{ .refs = 1, .family = view.desc(result_type).typed_result.failure, .variant = @intFromEnum(failure.kind), .fields = fields, .contextual_message = shown.str };
        defer self.release(.{ .typed_error = typed });
        const result = try self.heap.create(ResultFailure);
        errdefer self.heap.destroy(result);
        result.* = try self.typedErrorFailure(typed);
        result.facets = .empty;
        if (detail) |host_error| {
            result.errno = host_error.errno;
            if (host_error.errno == @intFromEnum(std.posix.E.NOENT)) result.facets.insert(.not_found);
        }
        result.plan_shutdown = failure.kind == .Canceled;
        return .{ .result_fail = result };
    }

    fn archiveCreate(self: *Machine, scratch: std.mem.Allocator, args: HostOperands, span: u32) (Error || error{Failed})!Slot {
        const items = args.get(2).?.list.items.items;
        const entries = try scratch.alloc([]const u8, items.len);
        for (items, entries) |item, *entry| entry.* = item.path.bytes;
        const outcome = try archive_create.create(scratch, .{
            .dest = try self.hostPath(scratch, args.path(0)),
            .root = try self.hostPath(scratch, args.path(1)),
            .entries = entries,
            .format = @enumFromInt(args.get(3).?.tag.ordinal),
            .compression = if (args.get(4)) |value| @enumFromInt(value.tag.ordinal) else .auto,
            .level = if (args.get(5)) |value| (if (value == .int) value.int else null) else null,
            .collision = if (args.get(6)) |value| @enumFromInt(value.tag.ordinal) else .refuse,
            .canceled = archiveCanceled,
        });
        return switch (outcome) {
            .created => self.successValue(.unit),
            .failed => |failure| {
                const value = try self.failureValue(try std.fmt.allocPrint(scratch, "{s}: {s}", .{ failure.kind.name(), failure.message }), failure.kind.label(), span);
                value.result_fail.plan_shutdown = failure.kind == .canceled;
                return value;
            },
        };
    }

    fn hostCall(self: *Machine, call: host_api.Call, args: HostOperands, result_type: ir.Type, span: u32) (Error || error{Failed, WithinExpired, ShutdownPending})!Slot {
        var buffer = std.heap.ArenaAllocator.init(self.heap);
        defer buffer.deinit();
        const scratch = buffer.allocator();
        switch (call) {
            .process_argv_words => return self.argvWords(args.get(0).?.str.bytes, span),
            .test_mock => return self.installMock(args, span),
            .test_calls => return self.recordedCalls(if (args.get(1)) |op| op.str.bytes else "", result_type),
            .archive_compress, .archive_decompress, .archive_decompress_bytes => return self.archiveCodecCall(call, args, result_type, scratch, span),
            .path_with_ext => return self.ownPath(try withExtension(self.heap, args.path(0), args.get(1).?.str.bytes)),
            .path_ext => {
                const extension = std.fs.path.extension(args.path(0));
                const text = if (extension.len == 0) "" else try lossyUtf8(scratch, extension[1..]);
                return self.ownStr(try self.heap.dupe(u8, text));
            },
            .archive_create => return self.archiveCreate(scratch, args, span),
            .fs_lock => return self.lockFile(scratch, args, span),
            .fs_unlock => return self.unlockFile(args.get(0).?.fs_lock, false, span),
            .fs_tempdir => return self.temporaryRoot(span, null),
            .root_close, .root_path, .root_exists, .root_open_root, .root_read_text, .root_read_bytes, .root_write, .root_mkdir, .root_symlink, .root_readlink => return self.rootedHostCall(call, args, span),
            .fs_stat => {
                const raw = args.path(0);
                const stat = switch (hostStat(-1, try self.hostPath(scratch, raw), args.flag(1, false))) {
                    .stat => |value| value,
                    .errno => |code| return self.hostFailure("fs-stat", try lossyUtf8(scratch, raw), code, span),
                };
                const values = [_]Slot{
                    .{ .int = stat.atime_ns },
                    if (stat.birth_ns) |birth| .{ .int = birth } else .none,
                    .{ .int = stat.blksize },
                    .{ .int = stat.blocks },
                    .{ .int = stat.ctime_ns },
                    .{ .int = stat.dev },
                    .{ .int = stat.gid },
                    .{ .int = stat.ino },
                    staticText(hostKind(stat.mode, true)),
                    .{ .int = stat.mode },
                    .{ .int = stat.mtime_ns },
                    .{ .int = stat.nlink },
                    .{ .int = stat.rdev },
                    .{ .int = stat.size },
                    .{ .int = stat.uid },
                };
                return self.rootObservationRecord(result_type, &values);
            },
            .fs_link => {
                const source = try self.hostPath(scratch, args.path(0));
                const dest = try self.hostPath(scratch, args.path(1));
                const flags: c_uint = if (args.flag(2, false)) std.c.AT.SYMLINK_FOLLOW else 0;
                return self.hostUnit(std.posix.errno(std.c.linkat(std.c.AT.FDCWD, source, std.c.AT.FDCWD, dest, flags)), "fs-hardlink", null, span);
            },
            .fs_set_times => return self.setTimes(scratch, args, span),
            .fs_xattr_list, .fs_xattr_get, .fs_xattr_set, .fs_xattr_remove => return self.xattrCall(call, scratch, args, span),
            .fs_access => {
                var mode: u32 = 0;
                if (args.flag(1, false)) mode |= std.posix.R_OK;
                if (args.flag(2, false)) mode |= std.posix.W_OK;
                if (args.flag(3, false)) mode |= std.posix.X_OK;
                const nofollow: u32 = if (args.flag(4, true)) 0 else std.c.AT.SYMLINK_NOFOLLOW;
                const eaccess: u32 = if (builtin.os.tag == .linux) 0x200 else std.c.AT.EACCESS;
                const flags: u32 = eaccess | nofollow;
                const path = try self.hostPath(scratch, args.path(0));
                return switch (std.posix.errno(std.c.faccessat(std.c.AT.FDCWD, path, mode, flags))) {
                    .SUCCESS => self.successValue(.{ .boolean = true }),
                    .ACCES, .PERM => self.successValue(.{ .boolean = false }),
                    else => |code| self.hostFailure("fs-access", try lossyUtf8(scratch, path), code, span),
                };
            },
            .fs_sync_path => return self.syncPath(scratch, args, span),
            .fs_mknod => return self.makeNode(scratch, args, span),
            .fs_copy_tree => return self.copyTree(scratch, args, result_type, span),
            .fs_copy_file => return self.copyFile(scratch, args, result_type, span),
            .fs_temp_sibling => {
                const kind = "fs-temp-sibling";
                const spelled = args.path(0);
                const host = try self.hostPath(scratch, spelled);
                const shown = try lossyUtf8(scratch, host);
                const leaf = rootLeaf(host) orelse return self.hostRefusal(kind, shown, "path has no final component", span);
                const spelled_leaf = rootLeaf(spelled);
                const alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";
                while (true) {
                    var random: [6]u8 = undefined;
                    self.host.io.random(&random);
                    for (&random) |*byte| byte.* = alphabet[byte.* % alphabet.len];
                    const name = try std.fmt.allocPrint(scratch, ".{s}.{s}.tmp", .{ leaf.name, &random });
                    const candidate = try std.mem.concatWithSentinel(scratch, u8, &.{ leaf.parent, name }, 0);
                    switch (hostStat(-1, candidate, false)) {
                        .stat => continue,
                        .errno => |code| if (code != .NOENT) return self.hostFailure(kind, shown, code, span),
                    }
                    const prefix = if (spelled_leaf) |found| (if (std.mem.eql(u8, found.parent, ".")) "" else found.parent) else "";
                    return self.successValue(try self.ownPath(try std.mem.concat(self.heap, u8, &.{ prefix, name })));
                }
            },
            .fs_mounts => return self.mountsCall(scratch, result_type, span),
            .fs_mount_for => return self.mountFor(scratch, args, result_type, span),
            .fs_tempfile => {
                const made = try self.temporaryRoot(span, null);
                if (made != .result_ok) return made;
                defer self.release(made);
                const root = made.result_ok.?.value;
                const file = std.c.openat(root.fs_root.root.?.fd, "file", .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true, .CLOEXEC = true }, @as(std.c.mode_t, 0o666));
                if (file < 0) return self.hostFailure("fs-temp-file", null, std.posix.errno(file), span);
                _ = std.c.close(file);
                const values = [_]Slot{ .{ .path = .{ .bytes = "file", .obj = null } }, root };
                return self.rootObservationRecord(result_type, &values);
            },
            .fs_statvfs => {
                const path = try self.hostPath(scratch, args.path(0));
                var stats: StatVfs = undefined;
                if (statvfs(path, &stats) != 0) return self.hostFailure("fs-statvfs", try lossyUtf8(scratch, path), std.posix.errno(-1), span);
                const type_magic: Slot = if (builtin.os.tag == .linux) magic: {
                    var fs: StatFs = undefined;
                    break :magic if (statfs(path, &fs) == 0) .{ .int = fs.f_type } else .none;
                } else .none;
                const flag = struct {
                    fn of(flags: c_ulong, bit: c_ulong) Slot {
                        return .{ .boolean = flags & bit != 0 };
                    }
                }.of;
                const linux = builtin.os.tag == .linux;
                const values = [_]Slot{
                    .{ .int = @intCast(stats.f_bsize) },
                    .{ .int = @intCast(stats.f_blocks) },
                    .{ .int = @intCast(stats.f_bavail) },
                    .{ .int = @intCast(stats.f_bfree) },
                    .{ .int = @intCast(stats.f_files) },
                    .{ .int = @intCast(stats.f_favail) },
                    .{ .int = @intCast(stats.f_ffree) },
                    .{ .int = @intCast(stats.f_flag) },
                    .{ .int = @intCast(stats.f_frsize) },
                    .{ .int = @bitCast(@as(u64, stats.f_fsid)) },
                    .{ .int = @intCast(stats.f_namemax) },
                    if (linux) flag(stats.f_flag, 4) else .{ .boolean = false },
                    if (linux) flag(stats.f_flag, 8) else .{ .boolean = false },
                    flag(stats.f_flag, 2),
                    flag(stats.f_flag, 1),
                    type_magic,
                };
                return self.rootObservationRecord(result_type, &values);
            },
            .fs_fsync => {
                const path = try self.hostPath(scratch, args.path(0));
                const fd = std.c.open(path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true });
                if (fd < 0) return self.hostFailure("fs-fsync", null, std.posix.errno(fd), span);
                defer _ = std.c.close(fd);
                return self.hostUnit(std.posix.errno(std.c.fsync(fd)), "fs-fsync", null, span);
            },
            .fs_sync => {
                std.c.sync();
                return self.successValue(.unit);
            },
            .fs_gitroot => {
                var current: []const u8 = self.cwd;
                while (true) {
                    const marker = try std.fs.path.joinZ(scratch, &.{ current, ".git" });
                    if (hostStat(-1, marker, true) == .stat) return self.successValue(try self.ownPath(try self.heap.dupe(u8, current)));
                    current = std.fs.path.dirname(current) orelse return self.failureValue("not a git repository", "not-a-git-repo", span);
                }
            },
            .fs_set_owner => {
                const kind = "fs-set-owner";
                var ids: [2]u32 = .{ std.math.maxInt(u32), std.math.maxInt(u32) };
                for (&ids, [_]usize{ 1, 2 }, [_][]const u8{ "uid is out of range", "gid is out of range" }) |*id, index, refusal| {
                    const requested = args.optionalInt(index) orelse continue;
                    if (requested < 0 or requested >= std.math.maxInt(u32)) return self.failureValue(refusal, kind, span);
                    id.* = @intCast(requested);
                }
                const path = try self.hostPath(scratch, args.path(0));
                const flags: u32 = if (args.flag(3, false)) 0 else std.c.AT.SYMLINK_NOFOLLOW;
                return self.hostUnit(std.posix.errno(std.c.fchownat(std.c.AT.FDCWD, path, ids[0], ids[1], flags)), kind, try lossyUtf8(scratch, path), span);
            },
            .fs_chown, .fs_chgrp => {
                const owner = call == .fs_chown;
                const kind = if (owner) "fs-chown" else "fs-chgrp";
                const requested = netField(args.get(1).?.record, if (owner) "uid" else "gid").?.int;
                if (requested < 0 or requested > std.math.maxInt(u32)) return self.failureValue(if (owner) "uid is out of range" else "gid is out of range", kind, span);
                const id: u32 = @intCast(requested);
                const follow = args.flag(2, false);
                const path = try self.hostPath(scratch, args.path(0));
                const current = switch (hostStat(-1, path, follow)) {
                    .stat => |stat| stat,
                    .errno => |code| return self.hostFailure(kind, null, code, span),
                };
                if ((if (owner) current.uid else current.gid) == id) return self.successValue(.unit);
                const unchanged = std.math.maxInt(u32);
                const flags: u32 = if (follow) 0 else std.c.AT.SYMLINK_NOFOLLOW;
                return self.hostUnit(std.posix.errno(std.c.fchownat(std.c.AT.FDCWD, path, if (owner) id else unchanged, if (owner) unchanged else id, flags)), kind, null, span);
            },
            .fs_makedev => return .{ .int = DeviceNumber.make(args.int(0), args.int(1)) },
            .fs_dev_major => return .{ .int = DeviceNumber.major(args.int(0)) },
            .fs_dev_minor => return .{ .int = DeviceNumber.minor(args.int(0)) },
            .fs_data_ranges => return self.dataRanges(scratch, args, result_type, span),
            .fs_rename_exchange, .fs_rename_noreplace => {
                const source = try self.hostPath(scratch, args.path(0));
                const dest = try self.hostPath(scratch, args.path(1));
                const exchange = call == .fs_rename_exchange;
                const shown = try std.fmt.allocPrint(scratch, "{s} {s} {s}", .{ try lossyUtf8(scratch, source), if (exchange) "<->" else "->", try lossyUtf8(scratch, dest) });
                return self.hostUnit(renameWith(source, dest, if (exchange) .exchange else .noreplace), if (exchange) "fs-rename-exchange" else "fs-rename", shown, span);
            },
            .fs_path_limits => {
                const path = try self.hostPath(scratch, args.path(0));
                const shown = try lossyUtf8(scratch, path);
                switch (hostStat(-1, path, true)) {
                    .stat => {},
                    .errno => |code| return self.hostFailure("fs-path-limits", shown, code, span),
                }
                var values: [2]Slot = undefined;
                for (&values, [_]c_int{ PathConf.name_max, PathConf.path_max }) |*value, selector| {
                    std.c._errno().* = 0;
                    const limit = pathconf(path, selector);
                    if (limit == -1) {
                        const code: std.posix.E = @enumFromInt(std.c._errno().*);
                        if (code == .SUCCESS) return self.hostRefusal("fs-path-limits", shown, "path limit is indeterminate", span);
                        return self.hostFailure("fs-path-limits", shown, code, span);
                    }
                    value.* = .{ .int = limit };
                }
                return self.rootObservationRecord(result_type, &values);
            },
            .fs_tempdir_in => return self.temporaryRoot(span, args.path(0)),
            .fs_mkfifo => {
                const mode = args.int(1);
                if (mode < 0 or mode > 0o7777) return self.failureValue("mode is out of range", "fs-mkfifo", span);
                const path = try self.hostPath(scratch, args.path(0));
                return self.hostUnit(std.posix.errno(mkfifo(path, @intCast(mode))), "fs-mkfifo", null, span);
            },
            .path_parse_bytes => {
                const data = args.get(0).?.bytes.bytes;
                if (std.mem.indexOfScalar(u8, data, 0) != null) return self.failureValue("paths cannot contain NUL bytes", "nul-path", span);
                return self.successValue(try self.ownPath(try self.heap.dupe(u8, data)));
            },
            .path_metadata, .path_is_file, .path_is_symlink => {
                const path = try self.hostPath(scratch, args.path(0));
                const stat = switch (hostStat(-1, path, false)) {
                    .stat => |value| value,
                    .errno => |code| return self.hostFailure("fs-metadata", try lossyUtf8(scratch, path), code, span),
                };
                const format = stat.mode & std.posix.S.IFMT;
                if (call == .path_is_file) return self.successValue(.{ .boolean = format == std.posix.S.IFREG });
                if (call == .path_is_symlink) return self.successValue(.{ .boolean = format == std.posix.S.IFLNK });
                const view: ir.types.View = .{ .descs = self.p.types };
                const fields = view.desc(view.desc(result_type).result).record;
                return self.successValue(try self.metadataEntry(fields, path, stat, hostKind(stat.mode, false)));
            },
            .fs_children, .fs_walk => |stream_call| {
                const view: ir.types.View = .{ .descs = self.p.types };
                const value = if (stream_call == .fs_children) try self.openDirectory(scratch, args, result_type, span) else try self.openWalk(scratch, args, result_type, span);
                if (view.desc(result_type) != .result and value == .result_fail) return self.failDirectory(value, span);
                return value;
            },
            .archive_list => return self.archiveList(scratch, args, result_type, span),
            .archive_extract => return self.archiveExtract(scratch, args, result_type, null, span),
            .root_extract => return self.archiveExtract(scratch, args, result_type, args.get(0).?.fs_root.root orelse return self.inactiveRoot(span), span),
            .bytes_write_at => return self.bytesWriteAt(scratch, args, span),
            .fs_files => {
                const view: ir.types.View = .{ .descs = self.p.types };
                const result = view.desc(result_type);
                const value = try self.openFiles(scratch, args, if (result == .result) result.result else result_type, span);
                if (result == .result) return if (value == .result_fail) value else self.successValue(value);
                if (value == .result_fail) return self.failDirectory(value, span);
                return value;
            },
            .time_seconds => {
                const seconds = args.int(0);
                return .{ .duration = if (seconds < 0) 0 else std.math.mul(u64, @intCast(seconds), 1000) catch std.math.maxInt(u64) };
            },
            .time_measure => return self.measureCommand(args, result_type, span),
            .status_signal_number => {
                const status = args.get(0).?;
                if (status == .result_fail) return self.failedStatusMethod("signal_number", span);
                return switch (status.process_status) {
                    .signal => |signal| self.successValue(.{ .int = signal }),
                    else => self.failureValue("status was not a signal", "status-kind", null),
                };
            },
            .path_readlink => {
                const path = try self.hostPath(scratch, args.path(0));
                return switch (try hostReadlink(scratch, path)) {
                    .target => |target| self.successValue(try self.ownPath(try self.heap.dupe(u8, target))),
                    .errno => |code| self.hostFailure("fs-readlink", try lossyUtf8(scratch, path), code, span),
                };
            },
            .path_symlink => {
                const link = try self.hostPath(scratch, args.path(0));
                const target = try scratch.dupeSentinel(u8, args.path(1), 0);
                return self.hostUnit(std.posix.errno(std.c.symlink(target, link)), "fs-symlink", null, span);
            },
            .path_chmod => {
                const mode = args.int(1);
                if (mode < 0 or mode > 0o7777) return self.failureValue("mode is out of range", "fs-chmod", span);
                const path = try self.hostPath(scratch, args.path(0));
                const rc = if (args.flag(2, true)) std.c.chmod(path, @intCast(mode)) else std.c.fchmodat(std.c.AT.FDCWD, path, @intCast(mode), std.c.AT.SYMLINK_NOFOLLOW);
                return self.hostUnit(std.posix.errno(rc), "fs-chmod", try lossyUtf8(scratch, path), span);
            },
            .path_remove => {
                const path = try self.hostPath(scratch, args.path(0));
                const shown = try lossyUtf8(scratch, path);
                const stat = switch (hostStat(-1, path, false)) {
                    .stat => |value| value,
                    .errno => |code| return if (code == .NOENT and args.flag(1, true)) self.successValue(.unit) else self.hostFailure("fs-remove", shown, code, span),
                };
                if (stat.mode & std.posix.S.IFMT != std.posix.S.IFDIR) return self.hostUnit(std.posix.errno(std.c.unlink(path)), "fs-remove", shown, span);
                std.Io.Dir.cwd().deleteTree(self.host.io, path) catch |problem| {
                    const err: anyerror = problem;
                    if (err == error.Canceled) return error.Canceled;
                    const detail = try fileErrorDetail(scratch, err);
                    const failure = try self.hostRefusal("fs-remove", shown, detail.message, span);
                    failure.result_fail.errno = detail.errno;
                    return failure;
                };
                return self.successValue(.unit);
            },
            .path_rename => {
                const source = try self.hostPath(scratch, args.path(0));
                const dest = try self.hostPath(scratch, args.path(1));
                const shown = try std.fmt.allocPrint(scratch, "{s} -> {s}", .{ try lossyUtf8(scratch, source), try lossyUtf8(scratch, dest) });
                switch (hostStat(-1, dest, false)) {
                    .stat => if (!args.flag(2, false)) return self.hostRefusal("fs-rename", shown, "destination exists", span),
                    .errno => |code| if (code != .NOENT) return self.hostFailure("fs-rename", shown, code, span),
                }
                return self.hostUnit(std.posix.errno(std.c.rename(source, dest)), "fs-rename", shown, span);
            },
            .path_remove_dir => {
                const path = try self.hostPath(scratch, args.path(0));
                return self.hostUnit(std.posix.errno(std.c.rmdir(path)), "fs-remove-dir", null, span);
            },
            .path_unlink => {
                const path = try self.hostPath(scratch, args.path(0));
                const shown = try lossyUtf8(scratch, path);
                switch (hostStat(-1, path, false)) {
                    .stat => |stat| if (stat.mode & std.posix.S.IFMT == std.posix.S.IFDIR) return self.hostRefusal("fs-unlink", shown, "path is a directory", span),
                    .errno => |code| return self.hostFailure("fs-unlink", shown, code, span),
                }
                return self.hostUnit(std.posix.errno(std.c.unlink(path)), "fs-unlink", shown, span);
            },
            .path_touch => {
                const path = try self.hostPath(scratch, args.path(0));
                const shown = try lossyUtf8(scratch, path);
                const fd = switch (hostOpen(path, .{ .ACCMODE = .WRONLY, .APPEND = true, .CREAT = args.flag(1, true), .CLOEXEC = true }, 0o666)) {
                    .fd => |fd| fd,
                    .errno => |code| return self.hostFailure("fs-touch", shown, code, span),
                };
                _ = std.c.close(fd);
                return self.hostUnit(std.posix.errno(std.c.utimensat(std.c.AT.FDCWD, path, null, 0)), "fs-touch", shown, span);
            },
            .path_relative_to => {
                const path = args.path(0);
                const relative = relativeTo(path, args.path(1)) orelse path;
                return self.ownPath(try self.heap.dupe(u8, if (relative.len == 0) "." else relative));
            },
            .path_hardlink => {
                const source = try self.hostPath(scratch, args.path(0));
                const dest = try self.hostPath(scratch, args.path(1));
                return self.hostUnit(std.posix.errno(std.c.linkat(std.c.AT.FDCWD, source, std.c.AT.FDCWD, dest, 0)), "fs-hardlink", null, span);
            },
            .path_components => {
                const list: Slot = .{ .list = try self.newList(&.{}, 0) };
                errdefer self.release(list);
                var components: PathComponents = .{ .path = args.path(0) };
                while (components.next()) |component| {
                    const value = try self.ownPath(try self.heap.dupe(u8, component));
                    errdefer self.release(value);
                    try list.list.items.append(self.heap, value);
                }
                return list;
            },
            .bytes_compare => {
                const left = args.get(0).?.bytes.bytes;
                const right = args.get(1).?.bytes.bytes;
                const at = std.mem.indexOfDiff(u8, left, right);
                const line: i64 = if (at) |index| @intCast(std.mem.countScalar(u8, left[0..index], '\n') + 1) else 0;
                const values = [host_api.bytes_comparison_fields.len]Slot{
                    .{ .int = if (at) |index| @intCast(index + 1) else 0 },
                    .{ .boolean = at == null },
                    .{ .int = if (at) |index| if (index < left.len) left[index] else -1 else -1 },
                    .{ .int = line },
                    .{ .int = if (at) |index| if (index < right.len) right[index] else -1 else -1 },
                };
                const view: ir.types.View = .{ .descs = self.p.types };
                return .{ .record = try self.newRecord(view.desc(result_type).record, &values) };
            },
            .bytes_strings => {
                const min_len = args.optionalInt(1) orelse 4;
                if (min_len <= 0) return self.fail(.{ .adapter_error = .{ .kind = "bytes-strings", .message = "min_len must be positive", .span = span } });
                const data = args.get(0).?.bytes.bytes;
                const list: Slot = .{ .list = try self.newList(&.{}, 0) };
                errdefer self.release(list);
                var start: usize = 0;
                while (start < data.len) {
                    while (start < data.len and !std.ascii.isPrint(data[start])) start += 1;
                    var end = start;
                    while (end < data.len and std.ascii.isPrint(data[end])) end += 1;
                    if (end > start and end - start >= min_len) try self.appendString(list.list, data[start..end]);
                    start = end;
                }
                return list;
            },
            .float_sqrt => return .{ .float = @sqrt(args.get(0).?.float) },
            .path_truncate => {
                const path = try self.hostPath(scratch, args.path(0));
                const shown = try lossyUtf8(scratch, path);
                const size = args.int(1);
                if (size < 0) return self.hostRefusal("fs-truncate", shown, "size cannot be negative", span);
                const fd = switch (hostOpen(path, .{ .ACCMODE = .WRONLY, .NONBLOCK = true, .CLOEXEC = true }, 0)) {
                    .fd => |fd| fd,
                    .errno => |code| return self.hostFailure("fs-truncate", shown, code, span),
                };
                defer _ = std.c.close(fd);
                while (true) {
                    const code = std.posix.errno(std.c.ftruncate(fd, size));
                    if (code != .INTR) return self.hostUnit(code, "fs-truncate", shown, span);
                }
            },
            .path_copy => {
                const source = try self.hostPath(scratch, args.path(0));
                const dest = try self.hostPath(scratch, args.path(1));
                const overwrite = args.flag(2, false);
                const shown = try std.fmt.allocPrint(scratch, "{s} -> {s}", .{ try lossyUtf8(scratch, source), try lossyUtf8(scratch, dest) });
                switch (hostStat(-1, source, false)) {
                    .stat => |stat| if (stat.mode & std.posix.S.IFMT != std.posix.S.IFREG) return self.hostRefusal("fs-copy", shown, "source is not a regular file", span),
                    .errno => |code| return self.hostFailure("fs-copy", shown, code, span),
                }
                switch (hostStat(-1, dest, false)) {
                    .stat => |stat| {
                        if (stat.mode & std.posix.S.IFMT == std.posix.S.IFLNK) return self.hostRefusal("fs-copy", shown, "destination is a symlink", span);
                        if (!overwrite) return self.hostRefusal("fs-copy", shown, "destination exists", span);
                    },
                    .errno => {},
                }
                const input = switch (hostOpen(source, .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0)) {
                    .fd => |fd| fd,
                    .errno => |code| return self.hostFailure("fs-copy", shown, code, span),
                };
                defer _ = std.c.close(input);
                const output = switch (hostOpen(dest, .{ .ACCMODE = .WRONLY, .CREAT = true, .CLOEXEC = true, .TRUNC = overwrite, .EXCL = !overwrite }, 0o666)) {
                    .fd => |fd| fd,
                    .errno => |code| return self.hostFailure("fs-copy", shown, code, span),
                };
                defer _ = std.c.close(output);
                var chunk: [65536]u8 = undefined;
                while (true) {
                    const count = std.c.read(input, &chunk, chunk.len);
                    const code = std.posix.errno(count);
                    if (code == .INTR) continue;
                    if (code != .SUCCESS) return self.hostFailure("fs-copy", shown, code, span);
                    if (count == 0) break;
                    var written: usize = 0;
                    const length: usize = @intCast(count);
                    while (written < length) {
                        const sent = std.c.write(output, chunk[written..].ptr, length - written);
                        const problem = std.posix.errno(sent);
                        if (problem == .INTR) continue;
                        if (problem != .SUCCESS) return self.hostFailure("fs-copy", shown, problem, span);
                        written += @intCast(sent);
                    }
                }
                return self.successValue(.unit);
            },
            .unix_open_fd => {
                var flags: u32 = @bitCast(std.c.O{ .ACCMODE = if (args.flag(1, false)) .RDWR else .RDONLY, .NONBLOCK = args.flag(2, true), .NOCTTY = true, .CLOEXEC = true });
                if (args.get(3)) |names| for (names.list.items.items) |item| {
                    flags |= openFlagBits(item.str.bytes) orelse return self.failureValue(try std.fmt.allocPrint(scratch, "open flag must be one of direct, noatime, nofollow, directory, dsync, sync, append, nonblock or noctty on this platform, found `{s}`", .{item.str.bytes}), "invalid-argument", span);
                };
                const path = try self.hostPath(scratch, args.path(0));
                const fd = std.c.open(path, @bitCast(flags), @as(c_uint, 0));
                const code = std.posix.errno(fd);
                if (code != .SUCCESS) return self.hostFailure("unix-open-fd", try lossyUtf8(scratch, path), code, span);
                return self.successValue(.{ .int = fd });
            },
            .unix_close_fd, .unix_fd_info => {
                const fd = switch (try self.hostDescriptor(args.int(0), "invalid-argument", "fd must be a non-negative descriptor number", "unix-fd", span)) {
                    .fd => |fd| fd,
                    .failure => |failure| return failure,
                };
                if (call == .unix_close_fd) {
                    if (fd <= 2) return self.failureValue("refusing to close a standard stream", "invalid-argument", span);
                    const code = std.posix.errno(std.c.fcntl(fd, std.c.F.GETFD));
                    if (code != .SUCCESS) return self.hostFailure("unix-close-fd", null, code, span);
                    _ = std.c.close(fd);
                    return self.successValue(.unit);
                }
                const status = std.c.fcntl(fd, std.c.F.GETFL);
                if (std.posix.errno(status) != .SUCCESS) return self.hostFailure("unix-fd-info", null, std.posix.errno(status), span);
                const stat = switch (hostStat(fd, null, false)) {
                    .stat => |value| value,
                    .errno => |code| return self.hostFailure("unix-fd-info", null, code, span),
                };
                const bits: u32 = @bitCast(status);
                const access = bits & 3;
                const names = try self.newList(&.{}, open_flag_names.len);
                defer self.release(.{ .list = names });
                for (open_flag_names) |name| if (openFlagBits(name)) |flag| {
                    if (bits & flag == flag) names.items.appendAssumeCapacity(staticText(name));
                };
                const values = [_]Slot{
                    staticText(if (access == @as(u32, @bitCast(std.c.O{ .ACCMODE = .WRONLY }))) "write" else if (access == @as(u32, @bitCast(std.c.O{ .ACCMODE = .RDWR }))) "read_write" else "read"),
                    .{ .int = stat.dev },
                    .{ .list = names },
                    .{ .int = stat.ino },
                };
                return self.rootObservationRecord(result_type, &values);
            },
            .unix_read_fd, .unix_write_fd, .unix_seek_fd => {
                const kind: []const u8 = switch (call) {
                    .unix_read_fd => "unix-read-fd",
                    .unix_write_fd => "unix-write-fd",
                    else => "unix-seek-fd",
                };
                const fd = switch (try self.hostDescriptor(args.int(0), kind, "fd must be non-negative", kind, span)) {
                    .fd => |fd| fd,
                    .failure => |failure| return failure,
                };
                switch (call) {
                    .unix_read_fd => {
                        const limit = args.int(1);
                        if (limit <= 0) return self.failureValue("max_bytes must be positive", kind, span);
                        const data = try scratch.alloc(u8, @intCast(limit));
                        while (true) {
                            const count = std.c.read(fd, data.ptr, data.len);
                            const code = std.posix.errno(count);
                            if (code == .INTR) continue;
                            if (code != .SUCCESS) return self.hostFailure(kind, null, code, span);
                            return self.hostBytes(data[0..@intCast(count)]);
                        }
                    },
                    .unix_write_fd => {
                        const data = args.get(1).?.bytes.bytes;
                        const length = @min(data.len, std.math.maxInt(isize));
                        while (true) {
                            const count = std.c.write(fd, data.ptr, length);
                            const code = std.posix.errno(count);
                            if (code == .INTR) continue;
                            if (code != .SUCCESS) return self.hostFailure(kind, null, code, span);
                            return self.successValue(.{ .int = count });
                        }
                    },
                    else => {
                        const offset = args.int(1);
                        const whence_name = if (args.get(2)) |value| value.str.bytes else "start";
                        const whence: c_int = if (std.mem.eql(u8, whence_name, "start")) blk: {
                            if (offset < 0) return self.failureValue("offset must be non-negative", kind, span);
                            break :blk std.c.SEEK.SET;
                        } else if (std.mem.eql(u8, whence_name, "current")) std.c.SEEK.CUR
                        else if (std.mem.eql(u8, whence_name, "end")) std.c.SEEK.END
                        else return self.failureValue("whence must be start, current, or end", kind, span);
                        while (true) {
                            const position = std.c.lseek(fd, offset, whence);
                            const code = std.posix.errno(position);
                            if (code == .INTR) continue;
                            if (code != .SUCCESS) return self.hostFailure(kind, null, code, span);
                            return self.successValue(.{ .int = position });
                        }
                    },
                }
            },
            .unix_redirect_fd => {
                if (std.math.cast(std.posix.fd_t, args.int(0))) |target| {
                    if (try self.flushDescriptor(target, span)) |failure| return failure;
                }
                return self.redirectDescriptor(scratch, args, span);
            },
            .unix_dup_fd => {
                const kind = "unix-dup-fd";
                const range_message = "fd must be between 0 and 2147483647";
                const target = std.math.cast(std.posix.fd_t, args.int(1)) orelse return self.failureValue(range_message, kind, span);
                if (try self.flushDescriptor(target, span)) |failure| return failure;
                const source = switch (try self.hostDescriptor(args.int(0), kind, range_message, kind, span)) {
                    .fd => |fd| fd,
                    .failure => |failure| return failure,
                };
                if (target < 0) return self.failureValue(range_message, kind, span);
                const code = duplicateDescriptor(source, target);
                if (code != .SUCCESS) return self.hostFailure(kind, null, code, span);
                self.replacedDescriptor(target);
                return self.successValue(.unit);
            },
            .unix_poll_fd => return self.pollDescriptor(scratch, args, span),
            .unix_isatty => {
                const number = if (args.get(0)) |value| value.int else 0;
                const fd = std.math.cast(std.posix.fd_t, number) orelse return .{ .boolean = false };
                return .{ .boolean = fd >= 0 and std.c.isatty(fd) == 1 };
            },
            .user_current, .user_lookup, .user_by_uid, .user_groups, .group_current, .group_lookup, .group_by_gid, .unix_id => return self.identityCall(scratch, call, args, result_type, span),
            .applet_current_euid => return .{ .int = std.c.geteuid() },
            .fs_umask => return self.successValue(.{ .int = host_identity.umask() }),
            .linux_file_attrs, .linux_set_file_attrs, .linux_file_version, .linux_set_file_version, .linux_file_project, .linux_set_file_project, .linux_partition_table, .linux_write_partition_table, .linux_open_files, .linux_chroot => return self.linuxUnavailable(call, "real linux.* primitives are only available on Linux", "linux-unsupported", span),
            .linux_posix_semaphore_value, .linux_posix_message_queue_messages, .linux_system_v_semaphore_element => return self.linuxUnavailable(call, "Linux IPC observation requires Linux", "unsupported-platform", span),
            .linux_sample => return self.linuxUnavailable(call, "Linux sampling requires Linux", "linux-unsupported", span),
            .linux_run_in_namespaces => return self.runInNamespaces(scratch, args, span),
            .linux_net_constants => {
                const view: ir.types.View = .{ .descs = self.p.types };
                var values: [linux_net_constants.constants.len]Slot = undefined;
                for (linux_net_constants.constants, &values) |constant, *value| value.* = .{ .int = constant.value };
                return .{ .record = try self.newRecord(view.desc(result_type).record, &values) };
            },
            .linux_socket, .linux_bind, .linux_listen, .linux_connect, .linux_sendto, .linux_shutdown, .linux_getsockname, .linux_accept => {
                const name = call.signature().name;
                const message = try std.fmt.allocPrint(scratch, "linux-{s} requires Linux", .{name});
                return self.linuxUnavailable(call, message, "unsupported", span);
            },
            .unix_tty => {
                var name: [1024]u8 = undefined;
                const code: std.posix.E = @enumFromInt(ttyname_r(0, &name, name.len));
                if (code != .SUCCESS) return self.hostFailure("unix-tty", null, code, span);
                const text = std.mem.sliceTo(&name, 0);
                if (text.len == 0) return self.failureValue("stdin is not a tty", "unix-tty", span);
                return self.successValue(try self.ownStr(try self.heap.dupe(u8, text)));
            },
            .dns_lookup, .dns_resolve_host, .dns_reverse, .dns_nameservers => return self.dnsCall(scratch, call, args, result_type, span),
            .ssh_connect, .ssh_connect_all, .ssh_info, .ssh_close, .ssh_certainty, .ssh_exec => return self.sshCall(scratch, call, args, result_type, span),
            .env_bool => return self.envBool(args, span),
            .unix_tty_attrs => return self.ttyAttrs(if (args.get(0)) |value| value.int else 0, result_type, span),
            .compression_transform => return self.compressionTransform(scratch, args, span),
            .compression_gzip_name => return self.compressionGzipName(scratch, args, span),
            .io_flush_stderr => return self.flushStderr(span),
            .regex_replace => return self.regexReplace(args.get(0).?.regex.bytes, args.get(1).?.str.bytes, args.get(2).?.str.bytes, span),
            .regex_find_bytes => return self.regexFindBytes(scratch, args, result_type, span),
            .regex_compile => return self.regexCompile(args.get(0).?.str.bytes, span),
            .regex_find => return self.regexFind(args.get(0).?.regex.bytes, args.get(1).?.str.bytes, result_type, span),
            .regex_captures_bytes, .regex_captures_host_bytes => return self.regexCapturesBytes(scratch, args, call == .regex_captures_host_bytes, result_type, span),
            .time_format => {
                const format = args.get(1).?.str.bytes;
                const bytes = datetime.time.format(self.heap, args.int(0), format, args.flag(2, false)) catch |err| {
                    const message = switch (err) {
                        error.FormatContainsNul, error.FormatTooLarge => "date format too large or contains NUL",
                        error.FormatWidthTooLarge => "date format width too large",
                        error.TimestampOutOfRange => "timestamp is outside the host time range",
                        error.FormatNotRepresentable => "formatted date too large",
                        error.OutOfMemory => return error.OutOfMemory,
                        else => @errorName(err),
                    };
                    return self.failureValue(message, "time-format", span);
                };
                return self.successValue(try self.ownStr(bytes));
            },
            .time_to_calendar => {
                const calendar = datetime.time.toCalendar(args.int(0), args.flag(1, false)) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    else => return self.failureValue("timestamp out of range", "time-calendar", span),
                };
                var values: [host_api.calendar_fields.len]Slot = undefined;
                inline for (host_api.calendar_fields, 0..) |field, i| values[i] = .{ .int = @field(calendar, field.name) };
                return self.rootObservationRecord(result_type, &values);
            },
            .time_monotonic => {
                const elapsed = monotonicNs(self.host.io) orelse return self.failureValue("monotonic clock exceeds the signed nanosecond range", "time-monotonic", span);
                return self.successValue(.{ .int = elapsed });
            },
            .system_long_double_precision => return .{ .int = std.math.floatFractionalBits(c_longdouble) + 1 },
            .net_validate_root_bundle => return self.validateRootBundle(args.get(0).?.bytes.bytes, span),
            .net_request, .net_download, .net_upload => return self.netCall(scratch, call, args, result_type, span),
            .net_start => return self.netStart(scratch, args, span),
            .net_request_many, .net_download_many => return self.netMany(scratch, call, args, result_type, span),
            .net_pool => return self.netPool(args, result_type, span),
            .net_close_pool => return self.netClosePool(args),
            .net_close_all_pools => return self.netCloseAllPools(),
            .net_job_wait, .net_job_cancel => return self.netJobFinish(call, args, span),
            .process_signal_action, .process_set_signal_action => {
                const signal = host_process.parseSignal(args.get(0).?.str.bytes) catch |err|
                    return self.failureValue(host_process.signalMessage(err), "invalid-signal", span);
                if (signal.number == 0) return self.failureValue("signal 0 has no disposition", "invalid-signal", span);
                const number: std.posix.SIG = @enumFromInt(signal.number);
                if (call == .process_signal_action) {
                    var current: std.posix.Sigaction = undefined;
                    const code = std.c.errno(std.c.sigaction(number, null, &current));
                    if (code != .SUCCESS) return self.hostFailure("process-signal-action", null, code, span);
                    const handler = current.handler.handler;
                    const name = if (handler == std.posix.SIG.IGN) "ignore" else if (handler == std.posix.SIG.DFL or number == .PIPE) "default" else "handler";
                    return self.successValue(staticText(name));
                }
                const action = args.get(1).?.str.bytes;
                const handler = if (std.mem.eql(u8, action, "ignore")) std.posix.SIG.IGN else if (std.mem.eql(u8, action, "default")) std.posix.SIG.DFL else {
                    const message = try std.fmt.allocPrint(scratch, "action must be `ignore` or `default`, found `{s}`", .{action});
                    return self.failureValue(message, "invalid-argument", span);
                };
                const disposition: std.posix.Sigaction = .{ .handler = .{ .handler = handler }, .mask = std.posix.sigemptyset(), .flags = 0 };
                return self.hostUnit(std.c.errno(std.c.sigaction(number, &disposition, null)), "process-set-signal-action", null, span);
            },
            .float_abs => return .{ .float = @abs(args.get(0).?.float) },
            .float_floor => return self.floatToInt(@floor(args.get(0).?.float), span),
            .float_round => return self.floatToInt(@round(args.get(0).?.float), span),
            .float_format => {
                const value = args.get(0).?.float;
                const precision = args.optionalInt(1) orelse 6;
                if (precision < 0 or precision > host_scalar.max_precision) return self.fail(.{ .runtime_error = .{ .kind = "float-format", .message = "precision must be between 0 and 100", .span = span } });
                var digits: [host_scalar.max_format_len + 1]u8 = undefined;
                const text = if (std.math.isFinite(value)) host_scalar.formatFixed(&digits, value, @intCast(precision)) else host_scalar.nonFinite(value);
                return self.ownStr(try self.heap.dupe(u8, text));
            },
            .str_words => {
                const list: Slot = .{ .list = try self.newList(&.{}, 0) };
                errdefer self.release(list);
                var words: host_scalar.Words = .{ .text = args.get(0).?.str.bytes };
                while (words.next()) |word| try self.appendString(list.list, word);
                return list;
            },
            .time_from_calendar => {
                const ns = datetime.time.fromCalendar(args.int(0), args.int(1), args.int(2), args.optionalInt(3) orelse 0, args.optionalInt(4) orelse 0, args.optionalInt(5) orelse 0, args.flag(6, false), args.flag(7, false)) catch |err| return self.failureValue(switch (err) {
                    error.InvalidCalendarDate => "invalid calendar date",
                    error.YearOutOfRange => "year out of range",
                    error.TimestampOutOfRange => "timestamp out of nanosecond range",
                    else => "timestamp out of range",
                }, "time-calendar", span);
                return self.successValue(.{ .int = ns });
            },
            .io_stdin_text, .io_stdin_line => return self.stdinText(call == .io_stdin_line, span),
            .float_log => return .{ .float = @log(args.get(0).?.float) / @log(args.get(1).?.float) },
            .bytes_chunks => return self.bytesChunks(args.get(0).?.bytes.bytes, args.int(1), span),
            .bytes_lower => {
                const text = try self.ownStr(try std.ascii.allocLowerString(self.heap, args.get(0).?.bytes.bytes));
                return .{ .bytes = text.str };
            },
            .bytes_zero => {
                const kind = "bytes-zero";
                const length = args.int(0);
                if (length < 0) return self.failureValue("length cannot be negative", kind, span);
                const size = std.math.cast(usize, length) orelse return self.hostFailure(kind, null, .NOMEM, span);
                const bytes = self.heap.alloc(u8, size) catch return self.hostFailure(kind, null, .NOMEM, span);
                @memset(bytes, 0);
                const text = try self.ownStr(bytes);
                return self.successValue(.{ .bytes = text.str });
            },
            .bytes_unpack_float => return self.unpackFloat(args, span),
            .bytes_squeeze => {
                const target = std.math.cast(u8, args.int(1)) orelse return self.failureValue("byte must be between 0 and 255", "bytes-squeeze", span);
                const data = args.get(0).?.bytes.bytes;
                var output = try std.ArrayList(u8).initCapacity(self.heap, data.len);
                defer output.deinit(self.heap);
                var previous: ?u8 = null;
                for (data) |byte| {
                    if (byte != target or previous != target) output.appendAssumeCapacity(byte);
                    previous = byte;
                }
                const value = try self.ownStr(try output.toOwnedSlice(self.heap));
                return self.successValue(.{ .bytes = value.str });
            },
            .bytes_read_at => {
                const kind = "bytes-read-at";
                const offset = args.int(1);
                const length = args.int(2);
                if (offset < 0) return self.failureValue("offset cannot be negative", kind, span);
                if (length < 0) return self.failureValue("length must fit a non-negative byte count", kind, span);
                const regular = args.flag(3, false);
                const fd = switch (hostOpen(try self.hostPath(scratch, args.path(0)), .{ .ACCMODE = .RDONLY, .NONBLOCK = regular, .CLOEXEC = true }, 0)) {
                    .fd => |fd| fd,
                    .errno => |code| return self.hostFailure(kind, null, code, span),
                };
                defer _ = std.c.close(fd);
                if (regular) switch (hostStat(fd, null, false)) {
                    .stat => |stat| if (stat.mode & std.posix.S.IFMT != std.posix.S.IFREG) return self.hostFailure(kind, null, host_unsupported, span),
                    .errno => |code| return self.hostFailure(kind, null, code, span),
                };
                const sought = std.posix.errno(std.c.lseek(fd, offset, std.c.SEEK.SET));
                if (sought != .SUCCESS) return self.hostFailure(kind, null, sought, span);
                const data = try scratch.alloc(u8, @intCast(length));
                var filled: usize = 0;
                while (filled < data.len) {
                    const count = std.c.read(fd, data[filled..].ptr, data.len - filled);
                    const code = std.posix.errno(count);
                    if (code == .INTR) continue;
                    if (code != .SUCCESS) return self.hostFailure(kind, null, code, span);
                    if (count == 0) return self.failureValue("failed to fill whole buffer", kind, span);
                    filled += @intCast(count);
                }
                return self.hostBytes(data);
            },
            .io_stdin_read => {
                const kind = "io.stdin_read";
                const limit = args.int(0);
                if (limit <= 0) return self.failureValue("max_bytes must be positive", "io-stdin-read", span);
                const data = scratch.alloc(u8, @intCast(limit)) catch return self.failureValue("memory allocation failed because the memory allocator returned an error", "io-stdin-read", span);
                if (self.host.stdin_closed) return self.hostFailure(kind, null, .BADF, span);
                const stdin: std.posix.fd_t = 0;
                var fds = [_]std.posix.pollfd{.{ .fd = stdin, .events = std.posix.POLL.IN, .revents = 0 }};
                const fifo = builtin.os.tag == .macos and switch (hostStat(stdin, null, false)) {
                    .stat => |stat| stat.mode & std.posix.S.IFMT == std.posix.S.IFIFO,
                    .errno => false,
                };
                while (true) {
                    try self.checkInputWait();
                    const ready = std.c.poll(&fds, fds.len, 10);
                    const polled = std.posix.errno(ready);
                    if (polled == .INTR) continue;
                    if (ready == 0 and !(fifo and host_process.darwinFifoReadiness(stdin) != 0)) continue;
                    if (polled != .SUCCESS) return self.hostFailure(kind, null, polled, span);
                    const count = std.c.read(stdin, data.ptr, data.len);
                    const code = std.posix.errno(count);
                    if (code == .INTR) continue;
                    if (code != .SUCCESS) return self.hostFailure(kind, null, code, span);
                    return self.hostBytes(data[0..@intCast(count)]);
                }
            },
            .env_entries => {
                const env = self.activeEnv();
                const sorted = try scratch.alloc(usize, env.keys().len);
                for (sorted, 0..) |*slot, index| slot.* = index;
                const keys = env.keys();
                std.mem.sortUnstable(usize, sorted, keys, struct {
                    fn lessThan(names: [][]const u8, a: usize, b: usize) bool {
                        return std.mem.lessThan(u8, names[a], names[b]);
                    }
                }.lessThan);
                const view: ir.types.View = .{ .descs = self.p.types };
                const fields = view.desc(view.desc(view.desc(result_type).result).list).record;
                const entries = try self.newList(&.{}, sorted.len);
                errdefer self.release(.{ .list = entries });
                for (sorted) |index| {
                    const name = try self.ownStr(try self.heap.dupe(u8, keys[index]));
                    defer self.release(name);
                    const value = try self.ownStr(try self.heap.dupe(u8, env.values()[index]));
                    defer self.release(value);
                    entries.items.appendAssumeCapacity(.{ .record = try self.newRecord(fields, &[_]Slot{ .{ .bytes = name.str }, .{ .bytes = value.str } }) });
                }
                return self.successValue(.{ .list = entries });
            },
            .unix_exec_env => {
                const result = try self.execEnv(scratch, args, span);
                result.result_fail.origin = null;
                return result;
            },
            .process_which => {
                const target = commandWord(args.get(0).?);
                if (target.len == 0 or std.mem.indexOfScalar(u8, target, 0) != null) return self.failureValue("command name cannot be empty or contain NUL", "process-which", span);
                const resolution = try self.resolveExec(scratch, self.cwd, target, self.activeEnv().get("PATH"));
                if (resolution != .path) return self.execResolutionFailure(scratch, resolution, target, span);
                return self.successValue(try self.ownPath(try self.heap.dupe(u8, resolution.path)));
            },
            .system_uname => {
                const uts = std.posix.uname();
                var values: [host_api.uname_fields.len]Slot = @splat(.none);
                defer for (values) |value| self.release(value);
                inline for (host_api.uname_fields, 0..) |field, i| {
                    const text = try lossyUtf8(scratch, std.mem.sliceTo(&@field(uts, field.name), 0));
                    values[i] = try self.ownStr(try self.heap.dupe(u8, text));
                }
                return self.rootObservationRecord(result_type, &values);
            },
            .system_hostname, .system_memory, .system_os_release, .system_execution_units, .cpu_count, .time_boottime, .time_clock_resolution, .time_duration_compact => return self.systemCall(scratch, call, args, result_type, span),
            .tui_reset, .tui_bold, .tui_dim, .tui_red, .tui_green, .tui_yellow, .tui_blue, .tui_magenta, .tui_cyan, .tui_white, .tui_gray, .tui_clear, .tui_home, .tui_erase_line, .tui_hide_cursor, .tui_show_cursor => return staticText(host_tui.escape(call.signature().name)),
            .system_locale_numeric_info, .system_locale_time_info, .system_parse_long_double, .system_format_long_double => return self.localeNumericCall(scratch, call, args, result_type, span),
            .process_signals, .process_group_id, .process_priority, .process_nice => return self.processControl(scratch, call, args, result_type, span),
            .process_rlimit, .process_rlimits, .process_set_rlimit => return self.resourceLimitCall(scratch, call, args, result_type, span),
            .io_write_stderr_bytes => {
                try self.host.err.writeAll(args.get(0).?.bytes.bytes);
                return self.successValue(.unit);
            },
            .tui_left_pad, .tui_right_pad => return self.ownStr(try host_tui.pad(self.heap, args.get(0).?.str.bytes, args.int(1), call == .tui_left_pad)),
            .applet_current_exe => {
                if (builtin.os.tag.isDarwin()) {
                    var size: u32 = 1024;
                    while (true) {
                        const path = try scratch.alloc(u8, size);
                        if (std.c._NSGetExecutablePath(path.ptr, &size) == 0) return self.successValue(try self.ownPath(try self.heap.dupe(u8, std.mem.sliceTo(path, 0))));
                    }
                }
                return switch (try hostReadlink(scratch, "/proc/self/exe")) {
                    .target => |target| self.successValue(try self.ownPath(try self.heap.dupe(u8, target))),
                    .errno => |code| self.hostFailure("applet.current_exe", null, code, span),
                };
            },
        }
    }

    fn systemCall(self: *Machine, scratch: std.mem.Allocator, call: host_api.Call, args: HostOperands, result_type: ir.Type, span: u32) Error!Slot {
        switch (call) {
            .cpu_count => return .{ .int = host_system.cpuCount() },
            .time_duration_compact => return self.ownStr(try host_system.durationCompact(self.heap, args.int(0))),
            .system_hostname => {
                const uts = std.posix.uname();
                const text = try lossyUtf8(scratch, std.mem.sliceTo(&uts.nodename, 0));
                return self.successValue(try self.ownStr(try self.heap.dupe(u8, text)));
            },
            .time_boottime => return self.systemObservation(i64, host_system.boottimeNs(), result_type, span),
            .time_clock_resolution => return self.systemObservation(i64, host_system.clockResolution(), result_type, span),
            .system_memory => return self.systemObservation(host_system.Memory, try host_system.memory(scratch), result_type, span),
            .system_os_release => return self.systemObservation(host_system.OsRelease, try host_system.osRelease(scratch), result_type, span),
            .system_execution_units => return self.systemObservation(host_system.ExecutionUnits, host_system.executionUnits(), result_type, span),
            else => unreachable,
        }
    }

    fn processControl(self: *Machine, scratch: std.mem.Allocator, call: host_api.Call, args: HostOperands, result_type: ir.Type, span: u32) Error!Slot {
        const outcome: host_process_control.Outcome, const kind: []const u8 = switch (call) {
            .process_signals => {
                const view: ir.types.View = .{ .descs = self.p.types };
                const fields = view.desc(view.desc(result_type).list).record;
                const signals = try host_process_control.signalTable(scratch);
                const entries = try self.newList(&.{}, signals.len);
                errdefer self.release(.{ .list = entries });
                for (signals) |signal| {
                    entries.items.appendAssumeCapacity(.{ .record = try self.newRecord(fields, &[_]Slot{ staticText(signal.name), .{ .int = signal.number } }) });
                }
                return .{ .list = entries };
            },
            .process_group_id => blk: {
                const pid = switch (try self.pidOperand(args.optionalInt(0) orelse 0, "process.group_id", span)) {
                    .pid => |pid| pid,
                    .failure => |failure| return failure,
                };
                break :blk .{ host_process_control.groupId(pid), "process-group-id" };
            },
            .process_priority => blk: {
                const id = args.optionalInt(0) orelse 0;
                const which_text = if (args.get(1)) |value| value.str.bytes else "process";
                const which = host_process_control.parseWhich(which_text) orelse {
                    const message = try std.fmt.allocPrint(scratch, "which must be `process`, `group`, or `user`, found `{s}`", .{which_text});
                    return self.failureValue(message, "invalid-argument", span);
                };
                const who: u32 = switch (which) {
                    .process, .group => switch (try self.pidOperand(id, "process.priority", span)) {
                        .pid => |pid| @intCast(pid),
                        .failure => |failure| return failure,
                    },
                    .user => if (id == 0) std.c.getuid() else std.math.cast(u32, id) orelse return self.failureValue("uid is out of range", "invalid-argument", span),
                };
                if (which == .user and who == std.math.maxInt(u32)) return self.failureValue("uid is out of range", "invalid-argument", span);
                break :blk .{ host_process_control.priority(which, who), "process-priority" };
            },
            .process_nice => blk: {
                const increment = std.math.cast(i32, args.int(0)) orelse return self.failureValue("priority is out of range", "invalid-argument", span);
                break :blk .{ host_process_control.niceBy(increment), "process-nice" };
            },
            else => unreachable,
        };
        return switch (outcome) {
            .value => |value| self.successValue(.{ .int = value }),
            .errno => |code| self.hostFailure(kind, null, code, span),
        };
    }

    fn localeNumericCall(self: *Machine, scratch: std.mem.Allocator, call: host_api.Call, args: HostOperands, result_type: ir.Type, span: u32) Error!Slot {
        const text = args.get(0).?.str.bytes;
        switch (call) {
            .system_locale_numeric_info, .system_locale_time_info => {
                if (call == .system_locale_numeric_info) {
                    const info = datetime.locale.numericInfo(scratch, text) catch |err| return self.localeFailure(scratch, err, text, span);
                    const decimal = try self.ownStr(try self.heap.dupe(u8, info.decimal_point));
                    defer self.release(decimal);
                    const thousands = try self.ownStr(try self.heap.dupe(u8, info.thousands_separator));
                    defer self.release(thousands);
                    return self.rootObservationRecord(result_type, &.{ .{ .bytes = decimal.str }, .{ .bytes = thousands.str } });
                }
                const info = datetime.locale.timeInfo(scratch, text) catch |err| return self.localeFailure(scratch, err, text, span);
                const months = try self.newList(&.{}, info.abbreviated_months.len);
                const list: Slot = .{ .list = months };
                defer self.release(list);
                for (info.abbreviated_months) |month| months.items.appendAssumeCapacity(.{ .bytes = (try self.ownStr(try self.heap.dupe(u8, month))).str });
                return self.rootObservationRecord(result_type, &.{list});
            },
            .system_parse_long_double => {
                const parsed = datetime.numeric.parse(scratch, text) catch |err| return self.numericFailure(err, false, span);
                const key = try self.ownStr(try self.heap.dupe(u8, parsed.order_key));
                defer self.release(key);
                const consumed = std.math.cast(i64, parsed.consumed) orelse return self.failureValue("consumed input exceeds Int", "numeric-long-double", span);
                return self.rootObservationRecord(result_type, &.{ .{ .int = consumed }, key, .{ .boolean = parsed.range_error } });
            },
            .system_format_long_double => {
                const conversion = args.get(1).?.str.bytes;
                if (conversion.len != 1) return self.numericFailure(error.InvalidConversion, false, span);
                const precision = args.optionalInt(2);
                const formatted = datetime.numeric.format(scratch, text, conversion[0], precision, args.flag(3, false)) catch |err| return self.numericFailure(err, precision != null and precision.? >= 0, span);
                const output = try self.ownStr(try self.heap.dupe(u8, formatted.text));
                defer self.release(output);
                const consumed = std.math.cast(i64, formatted.consumed) orelse return self.failureValue("consumed input exceeds Int", "numeric-long-double", span);
                return self.rootObservationRecord(result_type, &.{ .{ .int = consumed }, .{ .boolean = formatted.range_error }, output });
            },
            else => unreachable,
        }
    }

    fn localeFailure(self: *Machine, scratch: std.mem.Allocator, err: datetime.locale.LocaleError, name: []const u8, span: u32) Error!Slot {
        const code = std.posix.errno(@as(c_int, -1));
        switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidName => return self.failureValue("locale name must be explicit and contain no NUL", "locale-name", span),
            error.Unavailable => {
                var message: std.Io.Writer.Allocating = .init(scratch);
                message.writer.writeAll("cannot load locale ") catch return error.OutOfMemory;
                writeDebugString(&message.writer, name) catch return error.OutOfMemory;
                message.writer.print(": {s}", .{try osErrorMessage(scratch, code)}) catch return error.OutOfMemory;
                return self.failureValue(message.written(), "locale-unavailable", span);
            },
        }
    }

    fn numericFailure(self: *Machine, err: datetime.numeric.NumericError, precision_too_large: bool, span: u32) Error!Slot {
        const kind = "numeric-long-double";
        return switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            error.InvalidConversion => self.failureValue("conversion must be f, F, e, E, g, G, a, or A", kind, span),
            error.InvalidPrecision => self.failureValue(if (precision_too_large) "precision exceeds C int" else "precision must be nonnegative", kind, span),
            error.OutputUnstable => self.failureValue("numeric formatting length changed", kind, span),
            error.KeyTooLong => self.failureValue("numeric order key exceeds capacity", kind, span),
            error.HostFailure => {
                const message = try osErrorMessage(self.heap, std.posix.errno(@as(c_int, -1)));
                defer self.heap.free(message);
                return self.failureValue(message, kind, span);
            },
        };
    }

    const PidOperand = union(enum) { pid: std.posix.pid_t, failure: Slot };

    fn resourceLimitCall(self: *Machine, scratch: std.mem.Allocator, call: host_api.Call, args: HostOperands, result_type: ir.Type, span: u32) Error!Slot {
        const limits = host_process_control;
        const resource_index: ?usize = if (call == .process_rlimits) null else 0;
        const resource = if (resource_index) |index| blk: {
            const name = args.get(index).?.str.bytes;
            break :blk limits.resourceNamed(name) orelse {
                var expected: std.ArrayList(u8) = .empty;
                for (limits.resources, 0..) |entry, at| {
                    if (at != 0) try expected.appendSlice(scratch, ", ");
                    try expected.appendSlice(scratch, entry[0]);
                }
                const message = try std.fmt.allocPrint(scratch, "unknown resource `{s}`; expected one of {s}", .{ name, expected.items });
                return self.failureValue(message, "invalid-argument", span);
            };
        } else null;
        const pid_index: usize, const operation: []const u8 = switch (call) {
            .process_rlimit => .{ 1, "process.rlimit" },
            .process_rlimits => .{ 0, "process.rlimits" },
            else => .{ 3, "process.set_rlimit" },
        };
        const pid = switch (try self.pidOperand(args.optionalInt(pid_index) orelse 0, operation, span)) {
            .pid => |pid| pid,
            .failure => |failure| return failure,
        };
        const view: ir.types.View = .{ .descs = self.p.types };
        switch (call) {
            .process_rlimit => {
                const limit = switch (limits.prlimit(pid, resource.?, null)) {
                    .limit => |limit| limit,
                    .errno => |code| return self.hostFailure("process-rlimit", null, code, span),
                };
                const record = try self.limitRecord(view.desc(view.desc(result_type).result).record, args.get(0).?.str.bytes, limit);
                return self.successValue(.{ .record = record });
            },
            .process_rlimits => {
                const fields = view.desc(view.desc(view.desc(result_type).result).list).record;
                const entries = try self.newList(&.{}, limits.resources.len);
                errdefer self.release(.{ .list = entries });
                for (limits.resources) |entry| {
                    const limit = switch (limits.prlimit(pid, entry[1], null)) {
                        .limit => |limit| limit,
                        .errno => |code| {
                            self.release(.{ .list = entries });
                            return self.hostFailure("process-rlimit", null, code, span);
                        },
                    };
                    entries.items.appendAssumeCapacity(.{ .record = try self.limitRecord(fields, entry[0], limit) });
                }
                return self.successValue(.{ .list = entries });
            },
            else => {
                var limit = switch (limits.prlimit(pid, resource.?, null)) {
                    .limit => |limit| limit,
                    .errno => |code| return self.hostFailure("process-set-rlimit", null, code, span),
                };
                const soft = args.get(1);
                const hard = args.get(2);
                for ([_]?Slot{ soft, hard }, [_]*?u64{ &limit.soft, &limit.hard }) |operand, bound| {
                    const value = operand orelse continue;
                    if (value != .int) {
                        bound.* = null;
                        continue;
                    }
                    bound.* = std.math.cast(u64, value.int) orelse return self.failureValue("limit cannot be negative", "invalid-argument", span);
                }
                if (soft == null) if (limit.hard) |maximum| {
                    if (limit.soft == null or limit.soft.? > maximum) limit.soft = maximum;
                };
                return switch (limits.prlimit(pid, resource.?, limit)) {
                    .limit => self.successValue(.unit),
                    .errno => |code| self.hostFailure("process-set-rlimit", null, code, span),
                };
            },
        }
    }

    fn limitRecord(self: *Machine, fields: []const ir.types.Field, name: []const u8, limit: host_process_control.Limit) Error!*RecordObj {
        const bound = struct {
            fn slot(value: ?u64) Slot {
                const finite = value orelse return .none;
                return .{ .int = std.math.cast(i64, finite) orelse std.math.maxInt(i64) };
            }
        };
        return self.newRecord(fields, &[_]Slot{ bound.slot(limit.hard), staticText(name), bound.slot(limit.soft) });
    }

    fn pidOperand(self: *Machine, pid: i64, operation: []const u8, span: u32) Error!PidOperand {
        if (pid == 0) return .{ .pid = 0 };
        const value = std.math.cast(std.posix.pid_t, pid) orelse 0;
        if (value > 0) return .{ .pid = value };
        var message: [64]u8 = undefined;
        const text = std.fmt.bufPrint(&message, "{s}: pid is out of range", .{operation}) catch unreachable;
        return .{ .failure = try self.failureValue(text, "pid-range", span) };
    }

    fn systemObservation(self: *Machine, comptime T: type, observation: host_system.Observation(T), result_type: ir.Type, span: u32) Error!Slot {
        const value = switch (observation) {
            .value => |value| value,
            .failure => |failure| {
                if (failure.code) |code| {
                    const message = try osErrorMessage(self.heap, code);
                    defer self.heap.free(message);
                    return self.failureValue(message, failure.kind, span);
                }
                return self.failureValue(failure.message, failure.kind, span);
            },
        };
        if (T == i64) return self.successValue(.{ .int = value });
        const names = comptime std.meta.fieldNames(T);
        var values: [names.len]Slot = @splat(.none);
        defer for (values) |slot| self.release(slot);
        inline for (names, 0..) |name, i| {
            const field = @field(value, name);
            values[i] = if (@TypeOf(field) == i64) .{ .int = field } else try self.ownStr(try self.heap.dupe(u8, field));
        }
        return self.rootObservationRecord(result_type, &values);
    }

    fn argvWords(self: *Machine, text: []const u8, span: u32) Error!Slot {
        const syntax = "|<>;&$`*?[](){}";
        const list: Slot = .{ .list = try self.newList(&.{}, 0) };
        defer self.release(list);
        var word: std.ArrayList(u8) = .empty;
        defer word.deinit(self.heap);
        var input = std.unicode.Utf8View.initUnchecked(text).iterator();
        var quote: enum { none, single, double } = .none;
        var started = false;
        while (input.nextCodepointSlice()) |part| {
            const scalar = std.unicode.utf8Decode(part) catch unreachable;
            if (quote == .none and isWhiteSpace(scalar)) {
                if (started) try self.appendString(list.list, word.items);
                word.clearRetainingCapacity();
                started = false;
                continue;
            }
            started = true;
            if (quote != .double and scalar == '\'') {
                quote = if (quote == .single) .none else .single;
                continue;
            }
            if (quote != .single and scalar == '"') {
                quote = if (quote == .double) .none else .double;
                continue;
            }
            const escaped = quote != .single and scalar == '\\';
            const literal = if (escaped) input.nextCodepointSlice() orelse return self.failureValue("trailing escape", "argv-words", span) else part;
            const rejected = quote == .none or (quote == .double and !escaped);
            const rejected_chars: []const u8 = if (quote == .none) syntax else "$`";
            if (rejected and literal.len == 1 and std.mem.indexOfScalar(u8, rejected_chars, literal[0]) != null) {
                const message = try std.fmt.allocPrint(self.arena, "shell syntax character `{s}` is not accepted", .{literal});
                return self.failureValue(message, "argv-words", span);
            }
            try word.appendSlice(self.heap, literal);
        }
        switch (quote) {
            .single => return self.failureValue("unterminated single quote", "argv-words", span),
            .double => return self.failureValue("unterminated double quote", "argv-words", span),
            .none => {},
        }
        if (started) try self.appendString(list.list, word.items);
        return self.successValue(share(list));
    }

    fn execEnv(self: *Machine, scratch: std.mem.Allocator, args: HostOperands, span: u32) (Error || error{Failed})!Slot {
        const kind = "unix-exec-env";
        const plan = args.get(0).?.command.items.items;
        if (plan[3] == .record) for (plan[3].record.names, plan[3].record.values) |field, value| {
            if (field.name.len == 0 or std.mem.indexOfAny(u8, field.name, "=\x00") != null)
                return self.propagate("env-name", "environment names cannot be empty or contain NUL or `=`", span);
            const contains_nul = switch (value) {
                .str => std.mem.indexOfScalar(u8, value.str.bytes, 0) != null,
                .path, .list => false,
                else => unreachable,
            };
            if (contains_nul) return self.propagate("env-value", "environment values cannot contain NUL", span);
        };

        const entries = args.get(1).?.map.items.items;
        const sorted = try sortedMapIndices(scratch, entries);
        const envp = try scratch.allocSentinel(?[*:0]const u8, sorted.len + 1, null);
        envp[sorted.len] = null;
        var path: ?[]const u8 = null;
        var observation_index = sorted.len;
        var observation_value: ?[]const u8 = null;
        for (sorted, envp[0..sorted.len], 0..) |index, *entry, env_index| {
            const key = entries[2 * index].str.bytes;
            const value = switch (entries[2 * index + 1]) {
                .str => |str| str.bytes,
                .bytes => |bytes| bytes.bytes,
                else => unreachable,
            };
            if (key.len == 0 or std.mem.indexOfAny(u8, key, "=\x00") != null or std.mem.indexOfScalar(u8, value, 0) != null)
                return self.failureValue("invalid environment key or value", kind, span);
            entry.* = (try std.mem.concatWithSentinel(scratch, u8, &.{ key, "=", value }, 0)).ptr;
            if (std.mem.eql(u8, key, "PATH")) path = value;
            if (std.mem.eql(u8, key, preparation_observation_env)) {
                observation_index = env_index;
                observation_value = value;
            }
        }
        const argv0 = if (args.get(2)) |value| if (value == .str) value.str.bytes else null else null;
        if (argv0) |word| if (std.mem.indexOfScalar(u8, word, 0) != null)
            return self.failureValue("argv0 contains NUL", kind, span);

        var blocked = std.posix.sigemptyset();
        if (args.get(3)) |signals| for (signals.list.items.items) |value| {
            const number = execSignalNumber(value.str.bytes) catch |err| {
                const message = switch (err) {
                    error.Empty => "signal cannot be empty",
                    error.OutOfRange => "signal number is out of range",
                    error.Unknown => "unknown signal",
                };
                return self.failureValue(message, "invalid-signal", span);
            };
            if (number == 0) return self.failureValue(try std.fmt.allocPrint(scratch, "cannot block signal {s}", .{value.str.bytes}), kind, span);
            // XSH accepts signal numbers through 128 and lets libc omit numbers outside its signal set.
            _ = std.c.sigaddset(&blocked, @enumFromInt(number));
        };

        const cwd = if (plan[2] == .path) try self.hostPath(scratch, plan[2].path.bytes) else try scratch.dupeSentinel(u8, self.cwd, 0);
        const target = commandWord(plan[0]);
        const resolution = try self.resolveExec(scratch, cwd, target, path);
        const executable = if (resolution == .path) resolution.path else return self.execResolutionFailure(scratch, resolution, target, span);

        const words = plan[1].list.items.items;
        if (words.len == 0) return self.propagate("argv-empty", "argv must include argv[0], the child program name", span);
        const argv = try scratch.allocSentinel(?[*:0]const u8, words.len + 1, null);
        argv[0] = "/bin/sh";
        argv[1] = if (argv0) |word| (try scratch.dupeSentinel(u8, word, 0)).ptr else executable.ptr;
        for (words[1..], argv[2..]) |word, *arg| {
            const bytes = commandWord(word);
            if (std.mem.indexOfScalar(u8, bytes, 0) != null) return self.failureValue("nul byte found in provided data", kind, span);
            arg.* = (try scratch.dupeSentinel(u8, bytes, 0)).ptr;
        }

        const observation = observation: {
            const file = self.host.preparation_observation orelse break :observation null;
            const value = observation_value orelse "";
            if (value.len > preparation_observation_env_limit or !try self.execStartsSelf(scratch, executable, words[1..])) break :observation null;
            const header = readPreparationHeader(self.host.io, file) orelse break :observation null;
            const saved = try std.mem.concat(scratch, u8, &.{
                PreparationHeader.prefix(header.brief),
                if (observation_value != null) "1" else "0",
                value,
            });
            file.writePositionalAll(self.host.io, saved, 0) catch return self.propagate("test-observation", "failed to write preparation observation", span);
            file.setLength(self.host.io, saved.len) catch return self.propagate("test-observation", "failed to size preparation observation", span);
            break :observation file;
        };

        // Rust XSH discards pending output even when its pre-exec flush fails.
        for ([_]*std.Io.Writer{ self.host.out, self.host.err }) |writer| {
            writer.flush() catch writer.undo(writer.buffered().len);
        }

        var opened: [3]?std.posix.fd_t = @splat(null);
        defer for (opened) |fd| {
            if (fd) |file| _ = std.c.close(file);
        };
        const stdout_append = plan[7] == .boolean and plan[7].boolean;
        const stderr_append = plan[8] == .boolean and plan[8].boolean;
        const shared_output = plan[5] == .path and plan[6] == .path and stdout_append == stderr_append and
            std.mem.eql(u8, plan[5].path.bytes, plan[6].path.bytes);
        for (plan[4..7], &opened, [_]std.c.O{ .{ .ACCMODE = .RDONLY }, redirectionFlags(stdout_append), redirectionFlags(stderr_append) }, 0..) |value, *fd, flags, index| {
            if (index == 2 and shared_output) continue;
            const redirection = switch (value) {
                .path => openPlanRedirection(try self.hostPath(scratch, value.path.bytes), flags),
                .bytes => execInput(value.bytes.bytes),
                else => continue,
            };
            fd.* = switch (ownExecDescriptor(redirection)) {
                .fd => |file| file,
                .errno => |code| if (value == .bytes)
                    return self.hostFailure("unix-exec", null, code, span)
                else
                    return self.failureValue(try osErrorMessage(scratch, code), "redirection", span),
            };
        }
        const saved_cwd: ?std.posix.fd_t = if (plan[2] == .path or self.childCwd() != null) saved: {
            const flags: std.c.O = if (builtin.os.tag == .linux)
                .{ .PATH = true, .DIRECTORY = true, .CLOEXEC = true }
            else
                .{ .EVTONLY = true, .DIRECTORY = true, .CLOEXEC = true };
            break :saved switch (ownExecDescriptor(hostOpen(".", flags, 0))) {
                .fd => |fd| fd,
                .errno => |code| return self.hostFailure(kind, null, code, span),
            };
        } else null;
        defer if (saved_cwd) |fd| {
            _ = std.c.close(fd);
        };
        for (opened, 0..) |file, index| {
            const fd = (if (index == 2 and shared_output) opened[1] else file) orelse continue;
            const code = std.c.errno(std.c.dup2(fd, @intCast(index)));
            if (code != .SUCCESS) return self.hostFailure(kind, null, code, span);
        }
        if (saved_cwd != null) {
            const code = std.c.errno(std.c.chdir(cwd));
            if (code != .SUCCESS) return self.hostFailure(kind, null, code, span);
        }
        std.posix.sigprocmask(std.posix.SIG.SETMASK, &blocked, null);
        var code = if (observation) |file| attempt: {
            const fd = std.c.fcntl(file.handle, std.c.F.DUPFD, @as(c_int, 3));
            if (fd < 0) break :attempt std.c.errno(fd);
            defer _ = std.c.close(fd);
            const original_entry = envp[observation_index];
            defer envp[observation_index] = original_entry;
            const format = preparation_observation_env ++ "=fd:{d}";
            var entry: [std.fmt.count(format, .{std.math.maxInt(std.posix.fd_t)}) + 1]u8 = undefined;
            envp[observation_index] = (std.mem.printSentinel(&entry, format, .{fd}, 0) catch unreachable).ptr;
            break :attempt std.c.errno(std.c.execve(executable, argv[1..argv.len :null], envp));
        } else std.c.errno(std.c.execve(executable, argv[1..argv.len :null], envp));
        if (code == .NOEXEC) {
            argv[1] = executable.ptr;
            code = std.c.errno(std.c.execve("/bin/sh", argv, envp));
        }
        // Rust XSH continues relative operations in the caller's directory on failure.
        const restore = if (saved_cwd) |fd| std.c.errno(std.c.fchdir(fd)) else .SUCCESS;
        const failure = try self.hostFailure(kind, null, code, span);
        if (restore == .SUCCESS) return failure;
        defer self.release(failure);
        const detail = try self.ownStr(try self.heap.dupe(u8, try osErrorMessage(scratch, restore)));
        defer self.release(detail);
        return .{ .result_fail = try self.annotateFailure(failure.result_fail, null, staticText("restore working directory").str, detail.str) };
    }

    fn execStartsSelf(self: *const Machine, scratch: std.mem.Allocator, executable: [:0]const u8, words: []const Slot) Error!bool {
        if (try self.isSelfExecutable(scratch, executable)) return true;
        for (words) |word| {
            const bytes = commandWord(word);
            if (!std.fs.path.isAbsolute(bytes) or std.mem.indexOfScalar(u8, bytes, 0) != null) continue;
            if (try self.isSelfExecutable(scratch, try scratch.dupeSentinel(u8, bytes, 0))) return true;
        }
        return false;
    }

    fn isSelfExecutable(self: *const Machine, scratch: std.mem.Allocator, path: [:0]const u8) Error!bool {
        return sameExecutable(scratch, self.host.executable, path);
    }

    fn sameExecutable(scratch: std.mem.Allocator, reference: []const u8, path: [:0]const u8) Error!bool {
        if (std.mem.eql(u8, reference, path)) return true;
        const own_path = try scratch.dupeSentinel(u8, reference, 0);
        const own = hostStat(std.c.AT.FDCWD, own_path, true);
        const target = hostStat(std.c.AT.FDCWD, path, true);
        return own == .stat and target == .stat and own.stat.dev == target.stat.dev and own.stat.ino == target.stat.ino;
    }

    const ExecResolution = union(enum) {
        path: [:0]const u8,
        not_found,
        not_executable: Failure.NotExecutable,
        errno: std.posix.E,
    };

    fn executableNotFound(scratch: std.mem.Allocator, target: []const u8) error{OutOfMemory}![]const u8 {
        var message: std.Io.Writer.Allocating = .init(scratch);
        message.writer.writeAll("executable not found: ") catch return error.OutOfMemory;
        writeDebugString(&message.writer, try lossyUtf8(scratch, target)) catch return error.OutOfMemory;
        return message.written();
    }

    fn execResolutionError(scratch: std.mem.Allocator, resolution: ExecResolution, target: []const u8) Error!struct { kind: []const u8, message: []const u8 } {
        return switch (resolution) {
            .path => unreachable,
            .not_found => .{ .kind = "not-found", .message = try executableNotFound(scratch, target) },
            .not_executable => |reason| .{ .kind = "not-executable", .message = reason.message() },
            .errno => |code| switch (code) {
                .ACCES, .PERM => .{ .kind = "permission-denied", .message = "permission denied resolving executable" },
                else => .{ .kind = "spawn", .message = try osErrorMessage(scratch, code) },
            },
        };
    }

    fn execResolutionFailure(self: *Machine, scratch: std.mem.Allocator, resolution: ExecResolution, target: []const u8, span: u32) Error!Slot {
        const failure = try execResolutionError(scratch, resolution, target);
        return self.failureValue(failure.message, failure.kind, span);
    }

    /// A native test that runs the reference's `xsh-test-helper` beside `xsh`
    /// reaches a tool zxsh does not ship.
    fn refuseTestHelper(self: *Machine, target: []const u8, span: u32) (Error || error{Failed})!void {
        if (self.host.scripts == null) return;
        const directory = std.fs.path.dirname(self.host.executable) orelse return;
        if (!std.mem.eql(u8, std.fs.path.basename(target), "xsh-test-helper")) return;
        const parent = std.fs.path.dirname(target) orelse return;
        if (!std.mem.eql(u8, parent, directory)) return;
        return self.fail(.{ .dynamic_unsupported = .{ .message = "the reference `xsh-test-helper` is not supported by zxsh yet", .span = span } });
    }

    fn resolveExec(self: *Machine, scratch: std.mem.Allocator, cwd: []const u8, target: []const u8, path: ?[]const u8) Error!ExecResolution {
        if (std.mem.indexOfScalar(u8, target, 0) != null) return .not_found;
        if (std.mem.indexOfScalar(u8, target, '/') != null) {
            const executable = try absoluteHostPath(scratch, cwd, target);
            return switch (executableStatus(executable)) {
                .SUCCESS => .{ .path = executable },
                .NOENT => .not_found,
                .NOEXEC => .{ .not_executable = .path },
                else => |code| .{ .errno = code },
            };
        }
        // Rust XSH keys successful PATH lookups by PATH and target and reuses them without validating the file again.
        const key = try std.mem.concat(scratch, u8, &.{ path orelse "", "\x00", target });
        if (self.executable_cache.get(key)) |executable| return .{ .path = executable };
        var found_unusable = false;
        if (path) |value| {
            var directories = std.mem.splitScalar(u8, value, ':');
            while (directories.next()) |directory| {
                const base = if (directory.len == 0) cwd else try absoluteHostPath(scratch, cwd, directory);
                const executable = try absoluteHostPath(scratch, base, target);
                switch (executableStatus(executable)) {
                    .SUCCESS => {
                        const cached = try self.arena.dupeSentinel(u8, executable, 0);
                        try self.executable_cache.put(self.arena, try self.arena.dupe(u8, key), cached);
                        return .{ .path = cached };
                    },
                    .ACCES, .PERM, .NOEXEC => found_unusable = true,
                    else => {},
                }
            }
        }
        return if (found_unusable) .{ .not_executable = .search } else .not_found;
    }

    fn executableStatus(path: [:0]const u8) std.posix.E {
        return switch (hostStat(-1, path, true)) {
            .stat => |stat| if (std.c.S.ISREG(stat.mode) and stat.mode & 0o111 != 0) .SUCCESS else .NOEXEC,
            .errno => |code| code,
        };
    }

    fn commandWord(value: Slot) []const u8 {
        return switch (value) {
            .str => |word| word.bytes,
            .path => |word| word.bytes,
            else => unreachable,
        };
    }

    fn absoluteHostPath(scratch: std.mem.Allocator, base: []const u8, path: []const u8) Error![:0]const u8 {
        if (std.fs.path.isAbsolute(path)) return scratch.dupeSentinel(u8, path, 0);
        const separator: []const u8 = if (std.mem.endsWith(u8, base, "/")) "" else "/";
        return std.mem.concatWithSentinel(scratch, u8, &.{ base, separator, path }, 0);
    }

    fn execInput(bytes: []const u8) HostOpened {
        const file = tmpfile() orelse return .{ .errno = std.c.errno(@as(c_int, -1)) };
        defer _ = std.c.fclose(file);
        const copy = std.c.fcntl(fileno(file), std.c.F.DUPFD_CLOEXEC, @as(c_int, 3));
        const dup_errno = std.c.errno(copy);
        if (dup_errno != .SUCCESS) return .{ .errno = dup_errno };
        const result = writeExecInput(copy, bytes);
        if (result != .SUCCESS) {
            _ = std.c.close(copy);
            return .{ .errno = result };
        }
        return .{ .fd = copy };
    }

    fn ownExecDescriptor(opened: HostOpened) HostOpened {
        if (opened != .fd or opened.fd >= 3) return opened;
        const copy = std.c.fcntl(opened.fd, std.c.F.DUPFD_CLOEXEC, @as(c_int, 3));
        const code = std.c.errno(copy);
        _ = std.c.close(opened.fd);
        return if (code == .SUCCESS) .{ .fd = copy } else .{ .errno = code };
    }

    fn writeExecInput(fd: std.posix.fd_t, bytes: []const u8) std.posix.E {
        var remaining = bytes;
        while (remaining.len != 0) {
            const written = std.c.write(fd, remaining.ptr, @min(remaining.len, std.math.maxInt(i32)));
            switch (std.c.errno(written)) {
                .INTR => continue,
                .SUCCESS => if (written == 0) return .IO,
                else => |code| return code,
            }
            remaining = remaining[@intCast(written)..];
        }
        return std.c.errno(std.c.lseek(fd, 0, std.c.SEEK.SET));
    }

    fn execSignalNumber(text: []const u8) error{ Empty, OutOfRange, Unknown }!u32 {
        const input = trimWhitespace(text);
        if (input.len == 0) return error.Empty;
        if (std.mem.indexOfScalar(u8, input, '_') == null) {
            if (std.fmt.parseInt(i32, input, 10)) |number| {
                if (number < 0 or number > 128) return error.OutOfRange;
                return @intCast(number);
            } else |_| {}
        }
        const name = if (input.len >= 3 and std.ascii.eqlIgnoreCase(input[0..3], "SIG")) input[3..] else input;
        if (std.ascii.eqlIgnoreCase(name, "EXIT")) return 0;
        if (std.ascii.eqlIgnoreCase(name, "CLD")) return @intFromEnum(std.posix.SIG.CHLD);
        if (std.ascii.eqlIgnoreCase(name, "IOT")) return @intFromEnum(std.posix.SIG.ABRT);
        if (std.ascii.eqlIgnoreCase(name, "POLL")) return @intFromEnum(std.posix.SIG.IO);
        const common = .{ "HUP", "INT", "QUIT", "ILL", "TRAP", "ABRT", "FPE", "KILL", "BUS", "SEGV", "SYS",
            "PIPE", "ALRM", "TERM", "URG", "STOP", "TSTP", "CONT", "CHLD", "TTIN", "TTOU", "IO", "XCPU",
            "XFSZ", "VTALRM", "PROF", "WINCH", "USR1", "USR2" };
        inline for (common ++ if (builtin.os.tag == .linux) .{ "STKFLT", "PWR" } else .{}) |candidate| {
            if (std.ascii.eqlIgnoreCase(candidate, name)) return @intFromEnum(@field(std.posix.SIG, candidate));
        }
        if (builtin.os.tag == .linux and name.len >= 5) {
            const from_min = std.ascii.eqlIgnoreCase(name[0..5], "RTMIN");
            if (from_min or std.ascii.eqlIgnoreCase(name[0..5], "RTMAX")) {
                const min = __libc_current_sigrtmin();
                const max = __libc_current_sigrtmax();
                const base = if (from_min) min else max;
                if (name.len == 5) return @intCast(base);
                if (name.len < 7 or name[5] != @as(u8, if (from_min) '+' else '-')) return error.Unknown;
                const offset = parseUnsignedDecimal(name[6..]) catch return error.Unknown;
                if (offset > max - min) return error.Unknown;
                return @intCast(if (from_min) base + offset else base - offset);
            }
        }
        return error.Unknown;
    }

    fn redirectDescriptor(self: *Machine, scratch: std.mem.Allocator, args: HostOperands, span: u32) Error!Slot {
        const kind = "unix-redirect-fd";
        const target_number = args.int(0);
        if (target_number < 0 or target_number > std.math.maxInt(c_int)) return self.failureValue("fd must be between 0 and 2147483647", kind, span);
        const target: std.posix.fd_t = @intCast(target_number);
        const write = args.flag(2, false);
        const append = args.flag(3, false);
        const mode = if (args.get(4)) |value| value.int else 438;
        const exact = args.flag(5, false);
        if (exact and !write) return self.failureValue("exact_create_mode requires write: true", kind, span);
        if (append and !write) return self.failureValue("append requires write: true", kind, span);
        if (mode < 0 or mode > 4095) return self.failureValue("mode must be between 0 and 4095", kind, span);
        const path = try self.hostPath(scratch, args.path(1));
        const shown = try lossyUtf8(scratch, path);
        const permissions: std.c.mode_t = @intCast(mode);
        const opened = if (!write)
            hostOpen(path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, permissions)
        else if (!exact)
            hostOpen(path, .{ .ACCMODE = .WRONLY, .CREAT = true, .APPEND = append, .TRUNC = !append, .CLOEXEC = true }, permissions)
        else switch (hostOpen(path, .{ .ACCMODE = .WRONLY, .CREAT = true, .EXCL = true, .APPEND = append, .CLOEXEC = true }, permissions)) {
            .fd => |fd| created: {
                const code = std.posix.errno(std.c.fchmod(fd, permissions));
                if (code == .SUCCESS) break :created HostOpened{ .fd = fd };
                _ = std.c.close(fd);
                break :created HostOpened{ .errno = code };
            },
            .errno => |code| if (code == .EXIST) hostOpen(path, .{ .ACCMODE = .WRONLY, .APPEND = append, .TRUNC = !append, .CLOEXEC = true }, permissions) else HostOpened{ .errno = code },
        };
        const source = switch (opened) {
            .fd => |fd| fd,
            .errno => |code| return self.hostFailure(kind, shown, code, span),
        };
        const code = duplicateDescriptor(source, target);
        if (source != target or code != .SUCCESS) _ = std.c.close(source);
        if (code != .SUCCESS) return self.hostFailure(kind, null, code, span);
        self.replacedDescriptor(target);
        return self.successValue(.unit);
    }

    fn replacedDescriptor(self: *Machine, target: std.posix.fd_t) void {
        if (target == 0) self.host.stdin_closed = false;
        if (target == 1) {
            if (self.host.checked_stdout) |output| output.absent = false;
        }
    }

    const HostOpened = union(enum) { fd: std.posix.fd_t, errno: std.posix.E };

    /// Makes `target` refer to `source`'s open file and survive exec.
    fn duplicateDescriptor(source: std.posix.fd_t, target: std.posix.fd_t) std.posix.E {
        const flags = std.c.fcntl(source, std.c.F.GETFD);
        if (std.posix.errno(flags) != .SUCCESS) return std.posix.errno(flags);
        if (source == target) return std.posix.errno(std.c.fcntl(source, std.c.F.SETFD, flags & ~@as(c_int, std.c.FD_CLOEXEC)));
        const probe = std.c.fcntl(target, std.c.F.GETFD);
        if (probe != -1) return std.posix.errno(std.c.dup2(source, target));
        const missing = std.posix.errno(probe);
        if (missing != .BADF) return missing;
        const duplicated = std.c.fcntl(source, std.c.F.DUPFD_CLOEXEC, target);
        if (std.posix.errno(duplicated) != .SUCCESS) return std.posix.errno(duplicated);
        if (duplicated != target) {
            _ = std.c.close(duplicated);
            return .BUSY;
        }
        const cleared = std.posix.errno(std.c.fcntl(duplicated, std.c.F.SETFD, @as(c_int, 0)));
        if (cleared != .SUCCESS) _ = std.c.close(duplicated);
        return cleared;
    }

    fn openDatabase(self: *Machine, slots: []Slot, inst: ir.Inst) (Error || error{WithinExpired})!void {
        const operation: []const u8 = if (inst.b == ir.none) "memory" else "open";
        var diagnostic: sqlite.Diagnostic = .{};
        const options = sqlite_adapter.openOptions(if (inst.c == ir.none) null else slots[inst.c].tag.ordinal, if (inst.d == ir.none) null else slots[inst.d].duration, &diagnostic) orelse {
            self.store(&slots[inst.a], try self.sqliteFailure(operation, .sqlite_invalid_argument, sqlite_adapter.busy_timeout_limit));
            return;
        };
        const host = if (inst.b == ir.none) null else try self.scopedPath(slots[inst.b].path.bytes);
        defer if (host) |path| path.deinit(self.heap);
        var connection = (if (host) |path| sqlite.Connection.open(path.bytes, options) else sqlite.Connection.openMemory(options)) catch |err| {
            const owned_detail = if (diagnostic.code != sqlite.c.OK) try self.sqliteErrorDetail(diagnostic.code) else null;
            defer if (owned_detail) |detail| self.heap.free(detail);
            const detail = owned_detail orelse @errorName(err);
            self.store(&slots[inst.a], try self.sqliteCodedFailure(operation, sqliteFailureKind(err), detail, if (diagnostic.code != sqlite.c.OK) diagnostic.code else null));
            return;
        };
        errdefer connection.close() catch unreachable;
        connection.exec("PRAGMA foreign_keys = ON") catch |err| {
            const failure = try self.databaseEngineFailure(operation, err, &connection);
            connection.close() catch unreachable;
            self.store(&slots[inst.a], failure);
            return;
        };
        const db = try self.heap.create(Database);
        errdefer self.heap.destroy(db);
        db.* = .{ .refs = 1, .connection = connection };
        const result = try self.heap.create(ResultSuccess);
        result.* = .{ .refs = 1, .value = .{ .database = db } };
        self.store(&slots[inst.a], .{ .result_ok = result });
    }

    fn closeDatabase(self: *Machine, slots: []Slot, inst: ir.Inst) Error!void {
        const db = slots[inst.b].database;
        if (db.connection) |*connection| {
            connection.close() catch |err| {
                self.store(&slots[inst.a], try self.sqliteFailure("close", .sqlite_closed, @errorName(err)));
                return;
            };
            db.connection = null;
            self.store(&slots[inst.a], .{ .result_ok = null });
        } else self.store(&slots[inst.a], try self.sqliteFailure("close", .sqlite_closed, "database handle is closed or belongs to another evaluator"));
    }

    fn sqliteDeadline(self: *Machine) ?std.Io.Clock.Timestamp {
        const within = if (self.nearestWithin()) |scope| scope.when else null;
        const clock = if (self.host.scripts) |scripts| scripts.clock else null;
        const limit = if (clock) |active| switch (active.deadline()) {
            .deadline => |deadline| deadline,
            .none, .duration => null,
        } else null;
        return sqlite_adapter.earlier(within, limit);
    }

    fn sqliteFailureKind(err: anyerror) ResultFailureKind {
        return switch (err) {
            error.Busy, error.Locked => .sqlite_busy,
            error.Constraint => .sqlite_constraint,
            error.ReadOnly, error.CantOpen, error.Permission => .sqlite_open,
            error.Corrupt, error.NotADatabase, error.Mismatch => .sqlite_invalid_data,
            error.TooBig => .sqlite_limit,
            error.Interrupted, error.Canceled, error.DeadlineExceeded => .sqlite_canceled,
            error.EmptyStatement, error.MultipleStatements, error.StatementTooLong, error.BindingCountMismatch, error.ParameterIndex, error.ValueTooLong, error.InvalidPath => .sqlite_invalid_argument,
            else => .sqlite_engine,
        };
    }

    fn databaseEngineFailure(self: *Machine, operation: []const u8, err: anyerror, connection: *sqlite.Connection) (Error || error{WithinExpired})!Slot {
        if (err == error.DeadlineExceeded) try self.checkWithin();
        const kind = sqliteFailureKind(err);
        const detail: []const u8 = switch (err) {
            error.EmptyStatement => "SQL contains no statement",
            error.MultipleStatements => "SQL contains multiple statements",
            error.StatementTooLong, error.ValueTooLong => "SQLite wrapper error",
            error.BindingCountMismatch => "parameter count does not match statement",
            error.ParameterIndex => "SQLite wrapper error",
            else => {
                const owned_detail = if (connection.diagnostic.code != sqlite.c.OK) try self.sqliteErrorDetail(connection.diagnostic.code) else null;
                defer if (owned_detail) |message| self.heap.free(message);
                return self.sqliteCodedFailure(operation, kind, owned_detail orelse @errorName(err), if (connection.diagnostic.code != sqlite.c.OK) connection.diagnostic.code else null);
            },
        };
        return self.sqliteFailure(operation, kind, detail);
    }

    fn sqliteErrorDetail(self: *Machine, code: c_int) Error![]u8 {
        const primary = code & 255;
        return std.fmt.allocPrint(self.heap, "Error code {d}: {s}", .{ code, std.mem.span(sqlite.c.sqlite3_errstr(primary)) });
    }

    fn emptyStreamResult(self: *Machine) Error!Slot {
        const message: Str = .{ .bytes = "stream was empty", .obj = null };
        const failure = try self.heap.create(ResultFailure);
        failure.* = .{ .kind = .empty_stream, .detail = .{ .text = message }, .refs = 1 };
        return .{ .result_fail = failure };
    }

    fn formatNumber(self: *Machine, value: f64, conversion: []const u8, precision: i64, span: u32) Error!Slot {
        const kind = "text-format-number";
        if (precision < 0 or precision > 1_000_000) return self.failureValue("precision must be between zero and 1000000", kind, span);
        if (conversion.len != 1 or std.mem.indexOfScalar(u8, "diouxXgGeEfF", conversion[0]) == null) return self.failureValue("unsupported numeric conversion", kind, span);
        const op = conversion[0];
        if (std.mem.indexOfScalar(u8, "diouxX", op) != null and (!std.math.isFinite(value) or value < -9223372036854775808.0 or value >= 9223372036854775808.0)) {
            return self.failureValue("integer conversion requires a finite signed 64-bit value", kind, span);
        }
        const digits: c_int = @intCast(precision);
        const length = renderNumber(null, 0, op, digits, value);
        if (length < 0 or length > 1_000_000) return self.failureValue("numeric conversion failed or exceeded the output limit", kind, span);
        const count: usize = @intCast(length);
        const buffer = try self.heap.alloc(u8, count + 1);
        defer self.heap.free(buffer);
        if (renderNumber(buffer.ptr, buffer.len, op, digits, value) != length) return self.failureValue("numeric conversion changed between sizing and rendering", kind, span);
        if (!std.unicode.utf8ValidateSlice(buffer[0..count])) return self.failureValue("numeric conversion produced invalid UTF-8", kind, span);
        return self.successValue(try self.ownStr(try self.heap.dupe(u8, buffer[0..count])));
    }

    fn randomBytes(self: *Machine, count: i64, span: u32) Error!Slot {
        if (count < 0) return self.failureValue("count cannot be negative", "random-bytes", span);
        const length = std.math.cast(usize, count) orelse return self.randomAllocationFailure(span);
        const bytes = self.heap.alloc(u8, length) catch return self.randomAllocationFailure(span);
        self.host.io.random(bytes);
        const owned = try self.ownStr(bytes);
        return self.successValue(.{ .bytes = owned.str });
    }

    fn randomAllocationFailure(self: *Machine, span: u32) Error!Slot {
        const message = try osErrorMessage(self.heap, .NOMEM);
        defer self.heap.free(message);
        const failure = try self.failureValue(message, "random-bytes", span);
        failure.result_fail.errno = @intFromEnum(std.posix.E.NOMEM);
        return failure;
    }

    fn cliCall(self: *Machine, slots: []Slot, inst: ir.Inst, result_type: ir.Type) (Error || error{Failed})!void {
        const operation: cli_schema.Operation = @enumFromInt(inst.c);
        const slots_used = self.operands(inst.b);
        var reader: cli_schema.Reader = .{ .arena = self.arena };
        const view: ir.types.View = .{ .descs = self.p.types };
        const success = view.desc(result_type).result;
        const parsed = self.cliRun(&reader, operation, slots, slots_used, success) catch |err| switch (err) {
            error.OutOfMemory, error.WriteFailed, error.Canceled => |other| return other,
            error.Unsupported => return self.fail(.{ .dynamic_unsupported = .{ .message = try std.fmt.allocPrint(self.arena, "{s} is not supported by zxsh yet", .{reader.problem.message}), .span = inst.span } }),
            error.Rejected => {
                const failure = try self.failureValue(reader.problem.message, reader.problem.kind.label(), inst.span);
                failure.result_fail.cli_stop = if (reader.problem.kind == .help) .help else if (reader.problem.usage_status) |status| .{ .usage = status } else null;
                self.store(&slots[inst.a], failure);
                return;
            },
        };
        self.store(&slots[inst.a], try self.successValue(parsed));
    }

    fn cliRun(self: *Machine, reader: *cli_schema.Reader, operation: cli_schema.Operation, slots: []const Slot, slots_used: []const u32, success: ir.Type) (Error || cli_schema.Error)!Slot {
        const arguments = slots[slots_used[0]].list.items.items;
        const argv = try self.arena.alloc([]const u8, arguments.len);
        for (arguments, argv) |argument, *word| word.* = argument.str.bytes;
        const schema = try self.cliPairs(slots[slots_used[1]].record, 0);
        if (operation == .commands) {
            const rootless = if (slots_used[2] == ir.none) "" else slots[slots_used[2]].str.bytes;
            const fallback = if (slots_used[3] == ir.none) null else try self.cliPairs(slots[slots_used[3]].record, 0);
            const set = try reader.commands(schema, fallback);
            return self.cliRecord(try reader.dispatch(argv, rootless, set), success, null);
        }
        const descriptor = try reader.schema(schema, operation.policy());
        const environment: []const cli_schema.Pair = if (operation == .parse_full and slots_used[2] != ir.none) try self.cliPairs(slots[slots_used[2]].record, 0) else &.{};
        const command_operand = slots_used[if (operation == .parse_full) 3 else 2];
        const base = std.fs.path.basename(self.host.source.path);
        const stem = if (std.mem.endsWith(u8, base, ".xsh")) base[0 .. base.len - 4] else base;
        const command = if (command_operand == ir.none) stem else slots[command_operand].str.bytes;
        const parsed = try reader.parse(argv, descriptor, environment, operation.policy(), command, self.activeEnv());
        if (operation != .parse_full) return self.cliRecord(parsed.values, success, descriptor);
        const view: ir.types.View = .{ .descs = self.p.types };
        const fields = view.desc(success).record;
        const sources = try self.cliRecord(parsed.sources, fields[0].ty, null);
        defer self.release(sources);
        const values = try self.cliRecord(parsed.values, fields[1].ty, descriptor);
        defer self.release(values);
        const warnings = try self.newList(&.{}, parsed.warnings.len);
        defer self.release(.{ .list = warnings });
        for (parsed.warnings) |warning| try self.appendString(warnings, warning);
        return .{ .record = try self.newRecord(fields, &.{ sources, values, .{ .list = warnings } }) };
    }

    fn cliPairs(self: *Machine, record: *const RecordObj, depth: usize) (Error || cli_schema.Error)![]const cli_schema.Pair {
        const pairs = try self.arena.alloc(cli_schema.Pair, record.names.len);
        for (record.names, record.values, pairs) |field, value, *pair| pair.* = .{ .name = field.name, .value = try self.cliDatum(value, depth) };
        return pairs;
    }

    fn cliDatum(self: *Machine, value: Slot, depth: usize) (Error || cli_schema.Error)!cli_schema.Datum {
        if (depth > @import("types.zig").max_type_depth) return .{ .other = slotTypeName(value) };
        return switch (value) {
            .none => .null,
            .boolean => |item| .{ .boolean = item },
            .int => |item| .{ .int = item },
            .duration => |item| .{ .duration = item },
            .str => |item| .{ .str = item.bytes },
            .path => |item| .{ .path = item.bytes },
            .record => |record| .{ .record = try self.cliPairs(record, depth + 1) },
            .list => |list| list: {
                const items = try self.arena.alloc(cli_schema.Datum, list.items.items.len);
                for (list.items.items, items) |item, *datum| datum.* = try self.cliDatum(item, depth + 1);
                break :list .{ .list = items };
            },
            else => .{ .other = slotTypeName(value) },
        };
    }

    fn cliValue(self: *Machine, datum: cli_schema.Datum, ty: ir.Type) Error!Slot {
        return switch (datum) {
            .null => .none,
            .boolean => |item| .{ .boolean = item },
            .int => |item| .{ .int = item },
            .duration => |item| .{ .duration = item },
            .str => |item| try self.ownStr(try self.heap.dupe(u8, item)),
            .path => |item| try self.ownPath(try self.heap.dupe(u8, item)),
            .record => |pairs| try self.cliRecord(pairs, ty, null),
            .list => |items| list: {
                const view: ir.types.View = .{ .descs = self.p.types };
                const item_type: ir.Type = if (ty != .any and ty != .erased_record and view.desc(ty) == .list) view.desc(ty).list else .any;
                const list = try self.newList(&.{}, items.len);
                errdefer self.release(.{ .list = list });
                for (items) |item| list.items.appendAssumeCapacity(try self.cliValue(item, item_type));
                break :list .{ .list = list };
            },
            .other => unreachable,
        };
    }

    fn cliRecord(self: *Machine, pairs: []const cli_schema.Pair, ty: ir.Type, schema: ?cli_schema.Schema) Error!Slot {
        const sorted = try self.arena.dupe(cli_schema.Pair, pairs);
        std.mem.sort(cli_schema.Pair, sorted, {}, cli_schema.Pair.less);
        const view: ir.types.View = .{ .descs = self.p.types };
        const declared: []const ir.types.Field = if (ty != .any and ty != .erased_record and view.isRecord(ty)) view.desc(ty).record else &.{};
        const record = try self.heap.create(RecordObj);
        errdefer self.heap.destroy(record);
        const names = try self.heap.create(RecordNames);
        errdefer self.heap.destroy(names);
        const fields = try self.heap.alloc(ir.types.Field, sorted.len);
        errdefer self.heap.free(fields);
        const values = try self.heap.alloc(Slot, sorted.len);
        errdefer self.heap.free(values);
        var populated: usize = 0;
        errdefer for (fields[0..populated], values[0..populated]) |field, value| {
            self.heap.free(field.name);
            self.release(value);
        };
        for (sorted, fields, values) |pair, *field, *value| {
            const field_type: ir.Type = for (declared) |candidate| {
                if (std.mem.eql(u8, candidate.name, pair.name)) break candidate.ty;
            } else .any;
            const name = try self.heap.dupe(u8, pair.name);
            errdefer self.heap.free(name);
            value.* = try self.cliValue(pair.value, field_type);
            field.* = .{ .name = name, .ty = field_type };
            populated += 1;
        }
        for (declared) |candidate| {
            const index = for (fields, 0..) |field, i| {
                if (std.mem.eql(u8, field.name, candidate.name)) break i;
            } else {
                std.debug.assert(schema.?.mayOmit(candidate.name));
                continue;
            };
            std.debug.assert(self.holds(values[index], candidate.ty));
        }
        names.* = .{ .fields = fields };
        record.* = .{ .refs = 1, .names = fields, .owned_names = names, .values = values };
        return .{ .record = record };
    }

    fn successValue(self: *Machine, value: Slot) Error!Slot {
        errdefer self.release(value);
        const result = self.spare_success orelse try self.heap.create(ResultSuccess);
        self.spare_success = null;
        result.* = .{ .refs = 1, .value = value };
        return .{ .result_ok = result };
    }

    fn sqliteTransaction(self: *Machine, slots: []Slot, inst: ir.Inst) (Error || error{WithinExpired})!void {
        const operation: []const u8 = switch (inst.op) { .sqlite_begin => "begin", .sqlite_commit => "commit", .sqlite_rollback => "rollback", .sqlite_in_transaction => "in_transaction", else => unreachable };
        const db = slots[inst.b].database;
        const connection = if (db.connection) |*value| value else {
            self.store(&slots[inst.a], try self.sqliteFailure(operation, .sqlite_closed, "database handle is closed or belongs to another evaluator"));
            return;
        };
        if (inst.op == .sqlite_in_transaction) {
            self.store(&slots[inst.a], try self.successValue(.{ .boolean = connection.inTransaction() }));
            return;
        }
        var watch: sqlite.Watch = .{ .io = self.host.io, .deadline = self.sqliteDeadline() };
        if (watch.deadline != null) connection.setWatch(&watch);
        defer if (watch.deadline != null) connection.unwatch();
        const result = switch (inst.op) {
            .sqlite_begin => connection.begin(if (inst.c == ir.none) .deferred else switch (slots[inst.c].tag.ordinal) { 0 => .deferred, 1 => .immediate, 2 => .exclusive, else => unreachable }),
            .sqlite_commit => connection.commit(),
            .sqlite_rollback => connection.rollback(),
            else => unreachable,
        };
        result catch |err| {
            self.store(&slots[inst.a], try self.databaseEngineFailure(operation, err, connection));
            return;
        };
        self.store(&slots[inst.a], .{ .result_ok = null });
    }

    fn sqliteStatement(self: *Machine, slots: []Slot, inst: ir.Inst) (Error || error{WithinExpired})!void {
        const operation = if (inst.op == .sqlite_query) "query" else "execute";
        const args = self.operands(inst.c);
        const db = slots[inst.b].database;
        const connection = if (db.connection) |*value| value else {
            self.store(&slots[inst.a], try self.sqliteFailure(operation, .sqlite_closed, "database handle is closed or belongs to another evaluator"));
            return;
        };
        if (std.mem.indexOfScalar(u8, slots[args[0]].str.bytes, 0) != null) {
            self.store(&slots[inst.a], try self.sqliteFailure(operation, .sqlite_invalid_argument, "SQL or path contains NUL"));
            return;
        }
        var watch: sqlite.Watch = .{ .io = self.host.io, .deadline = self.sqliteDeadline() };
        if (watch.deadline != null) connection.setWatch(&watch);
        defer if (watch.deadline != null) connection.unwatch();
        var statement = connection.prepare(slots[args[0]].str.bytes) catch |err| {
            self.store(&slots[inst.a], try self.databaseEngineFailure(operation, err, connection));
            return;
        };
        defer statement.finalize();
        const count = statement.columnCount();
        if ((inst.op == .sqlite_execute and count != 0) or (inst.op == .sqlite_query and count == 0)) {
            const detail = if (inst.op == .sqlite_query) "query requires a statement with result columns" else "execute requires a statement without result columns";
            self.store(&slots[inst.a], try self.sqliteFailure(operation, .sqlite_invalid_argument, detail));
            return;
        }
        const params: []const Slot = if (args[1] == ir.none) &.{} else slots[args[1]].list.items.items;
        if (params.len != statement.parameterCount()) {
            self.store(&slots[inst.a], try self.sqliteFailure(operation, .sqlite_invalid_argument, "parameter count does not match statement"));
            return;
        }
        for (params, 1..) |param, index| {
            if (statement.parameterName(index)) |name| if (name.len != 0 and name[0] != '?') {
                self.store(&slots[inst.a], try self.sqliteFailure(operation, .sqlite_invalid_argument, "named parameters are not supported"));
                return;
            };
            const value: sqlite.Value = switch (param) {
                .none => .null,
                .int => |n| .{ .integer = n },
                .float => |n| .{ .real = n },
                .boolean => |b| .{ .integer = @intFromBool(b) },
                .str => |text| .{ .text = text.bytes },
                .bytes => |bytes| .{ .blob = bytes.bytes },
                else => {
                    self.store(&slots[inst.a], try self.sqliteFailure(operation, .sqlite_invalid_argument, "unsupported parameter type"));
                    return;
                },
            };
            statement.bind(index, value) catch |err| {
                self.store(&slots[inst.a], try self.databaseEngineFailure(operation, err, connection));
                return;
            };
        }
        if (inst.op == .sqlite_execute) {
            _ = statement.step() catch |err| {
                self.store(&slots[inst.a], try self.databaseEngineFailure(operation, err, connection));
                return;
            };
            self.store(&slots[inst.a], try self.successValue(.{ .int = connection.changes() }));
            return;
        }
        const frame = self.frames.items[self.frames.items.len - 1];
        const result_type = self.p.slot_types[self.p.functions[frame.func].slots.start + inst.a];
        const view: ir.types.View = .{ .descs = self.p.types };
        const fields = view.desc(sqlite_adapter.resultItem(view, result_type).?).record;
        const value = try self.sqliteRows(&statement, connection, operation, fields);
        self.store(&slots[inst.a], value);
    }

    fn sqliteRows(self: *Machine, statement: *sqlite.Statement, connection: *sqlite.Connection, operation: []const u8, fields: []const ir.types.Field) (Error || error{WithinExpired})!Slot {
        const max_bytes = 16 * 1024 * 1024;
        const max_cells = 1_000_000;
        var size: usize = 0;
        var cells: usize = 0;
        const columns = try self.newList(&.{}, 0);
        defer self.release(.{ .list = columns });
        const rows = try self.newList(&.{}, 0);
        defer self.release(.{ .list = rows });
        const flat = try self.newList(&.{}, 0);
        defer self.release(.{ .list = flat });
        for (0..statement.columnCount()) |index| {
            const name = statement.columnName(index) orelse return self.sqliteFailure(operation, .sqlite_invalid_data, "column name is unavailable");
            size = std.math.add(usize, size, name.len) catch return self.sqliteFailure(operation, .sqlite_limit, "query result exceeds its materialization limit");
            if (size > max_bytes) return self.sqliteFailure(operation, .sqlite_limit, "query result exceeds its materialization limit");
            const text = try self.ownStr(try self.heap.dupe(u8, name));
            errdefer self.release(text);
            try columns.items.append(self.heap, text);
        }
        while (true) {
            const row = (statement.step() catch |err| return self.databaseEngineFailure(operation, err, connection)) orelse break;
            cells = std.math.add(usize, cells, row.len()) catch return self.sqliteFailure(operation, .sqlite_limit, "query result exceeds its materialization limit");
            if (cells > max_cells) return self.sqliteFailure(operation, .sqlite_limit, "query result exceeds its materialization limit");
            for (0..row.len()) |index| {
                const value = row.column(index) catch |err| return self.databaseEngineFailure(operation, err, connection);
                const slot: Slot = switch (value) {
                    .null => .none,
                    .integer => |n| .{ .int = n },
                    .real => |n| if (std.math.isFinite(n)) .{ .float = n } else return self.sqliteFailure(operation, .sqlite_invalid_data, "non-finite REAL"),
                    .text, .blob => |bytes| blk: {
                        size = std.math.add(usize, size, bytes.len) catch return self.sqliteFailure(operation, .sqlite_limit, "query result exceeds its materialization limit");
                        if (size > max_bytes) return self.sqliteFailure(operation, .sqlite_limit, "query result exceeds its materialization limit");
                        if (value == .text and !std.unicode.utf8ValidateSlice(bytes)) return self.sqliteFailure(operation, .sqlite_invalid_data, "TEXT is not UTF-8");
                        const text = try self.ownStr(try self.heap.dupe(u8, bytes));
                        break :blk if (value == .blob) .{ .bytes = text.str } else text;
                    },
                };
                errdefer self.release(slot);
                try flat.items.append(self.heap, slot);
            }
        }
        const width = statement.columnCount();
        const row_count = flat.items.items.len / width;
        try rows.items.ensureUnusedCapacity(self.heap, row_count);
        for (0..row_count) |index| {
            const values = try self.newList(&.{flat.items.items[index * width ..][0..width]}, 0);
            rows.items.appendAssumeCapacity(.{ .list = values });
        }
        const result = try self.heap.create(ResultSuccess);
        errdefer self.heap.destroy(result);
        const record = try self.heap.create(RecordObj);
        errdefer self.heap.destroy(record);
        const values = try self.heap.alloc(Slot, 2);
        values[0] = share(.{ .list = columns });
        values[1] = share(.{ .list = rows });
        record.* = .{ .refs = 1, .names = fields, .values = values };
        result.* = .{ .refs = 1, .value = .{ .record = record } };
        return .{ .result_ok = result };
    }

    fn slotsOf(self: *Machine, frame: Frame) []Slot {
        return self.stack.items[frame.base..][0..self.p.functions[frame.func].slots.len];
    }

    fn catchesImplicitFailure(self: *const Machine, frame: Frame, recovery: Recovery, failure: Failure) bool {
        if (!recovery.retry) return true;
        const function = self.p.functions[frame.func];
        const ty = self.p.slot_types[function.slots.start + recovery.slot];
        const view: ir.types.View = .{ .descs = self.p.types };
        if (view.desc(ty) == .result) return true;
        return (failure == .command or failure == .process) and view.isProcessResult(ty);
    }

    fn fail(self: *Machine, failure: Failure) error{Failed} {
        self.failure = failure;
        return error.Failed;
    }

    fn reduceSum(self: *Machine, left: Slot, right: Slot, span: u32, level: enum { group, field }) (Error || error{Failed})!Slot {
        if (std.meta.activeTag(left) == std.meta.activeTag(right)) switch (left) {
            .int => {
                const sum = @addWithOverflow(left.int, right.int);
                if (sum[1] != 0) return self.fail(.{ .arithmetic = .{ .kind = .overflow, .span = span } });
                return .{ .int = sum[0] };
            },
            .float => return .{ .float = left.float + right.float },
            .list => {
                if (level == .field) return .{ .list = try self.newList(&.{ left.list.items.items, right.list.items.items }, 0) };
            },
            .record => |record| {
                if (record.names.len != right.record.names.len or record.names.ptr != right.record.names.ptr) {
                    return self.reduceRecordFields(record, right.record, span);
                }
                const combined = try self.heap.create(RecordObj);
                errdefer self.heap.destroy(combined);
                const values = try self.heap.alloc(Slot, record.values.len);
                errdefer self.heap.free(values);
                var populated: usize = 0;
                errdefer for (values[0..populated]) |value| self.release(value);
                for (record.values, right.record.values, values) |a, b, *value| {
                    value.* = try self.reduceSum(a, b, span, .field);
                    populated += 1;
                }
                combined.* = .{ .refs = 1, .names = record.names, .values = values };
                if (record.owned_names) |names| {
                    names.refs += 1;
                    combined.owned_names = names;
                }
                return .{ .record = combined };
            },
            else => {},
        };
        if (level == .field) return share(left);
        const message = try std.fmt.allocPrint(self.arena, "reduce-by --sum cannot add {s} and {s}", .{ slotTypeName(left), slotTypeName(right) });
        return self.fail(.{ .reduce_type = .{ .span = span, .message = message } });
    }

    fn reduceRecordFields(self: *Machine, left: *const RecordObj, right: *const RecordObj, span: u32) (Error || error{Failed})!Slot {
        var fields: std.ArrayList(ir.types.Field) = .empty;
        defer fields.deinit(self.heap);
        errdefer for (fields.items) |field| self.heap.free(field.name);
        var values: std.ArrayList(Slot) = .empty;
        defer values.deinit(self.heap);
        errdefer for (values.items) |value| self.release(value);

        var a: usize = 0;
        var b: usize = 0;
        while (a < left.names.len or b < right.names.len) {
            const field_order: std.math.Order = if (a == left.names.len) .gt else if (b == right.names.len) .lt else
                std.mem.order(u8, left.names[a].name, right.names[b].name);
            const field = if (field_order == .gt) right.names[b] else left.names[a];
            const name = try self.heap.dupe(u8, field.name);
            errdefer self.heap.free(name);
            const value = switch (field_order) {
                .lt => share(left.values[a]),
                .eq => try self.reduceSum(left.values[a], right.values[b], span, .field),
                .gt => share(right.values[b]),
            };
            errdefer self.release(value);
            try fields.ensureUnusedCapacity(self.heap, 1);
            try values.ensureUnusedCapacity(self.heap, 1);
            fields.appendAssumeCapacity(.{ .name = name, .ty = field.ty });
            values.appendAssumeCapacity(value);
            if (field_order != .gt) a += 1;
            if (field_order != .lt) b += 1;
        }

        const record = try self.heap.create(RecordObj);
        errdefer self.heap.destroy(record);
        const names = try self.heap.create(RecordNames);
        errdefer self.heap.destroy(names);
        const owned_fields = try fields.toOwnedSlice(self.heap);
        errdefer {
            for (owned_fields) |field| self.heap.free(field.name);
            self.heap.free(owned_fields);
        }
        const owned_values = try values.toOwnedSlice(self.heap);
        names.* = .{ .fields = owned_fields };
        record.* = .{ .refs = 1, .names = owned_fields, .owned_names = names, .values = owned_values };
        return .{ .record = record };
    }

    fn propagate(self: *Machine, kind: []const u8, message: []const u8, span: u32) error{Failed} {
        return self.fail(.{ .propagated = .{ .kind = .{ .runtime = kind }, .message = message, .span = span } });
    }

    fn propagateOrdinary(self: *Machine, kind: ResultFailureKind, message: []const u8, span: u32) error{Failed} {
        return self.fail(.{ .propagated = .{ .kind = .{ .ordinary = kind }, .message = message, .span = span } });
    }

    fn byteSlice(self: *Machine, value: Slot, start: i64, length: ?i64, span: u32) error{Failed}!Slot {
        const is_text = value == .str;
        const bytes = if (is_text) value.str.bytes else value.bytes.bytes;
        const kind = if (is_text) "text-byte-slice" else "bytes-slice";
        if (start < 0) return self.fail(.{ .runtime_error = .{ .kind = kind, .message = "offset cannot be negative", .span = span } });
        const offset: usize = @intCast(start);
        if (offset > bytes.len) return self.fail(.{ .runtime_error = .{ .kind = kind, .message = if (is_text) "offset is past end of text" else "offset is past end of byte data", .span = span } });
        const end = if (length) |count| blk: {
            if (count < 0) return self.fail(.{ .runtime_error = .{ .kind = kind, .message = "length cannot be negative", .span = span } });
            break :blk @min(offset +| @as(usize, @intCast(count)), bytes.len);
        } else bytes.len;
        if (is_text and (!textBoundary(bytes, offset) or !textBoundary(bytes, end))) {
            return self.fail(.{ .runtime_error = .{ .kind = kind, .message = "slice must align to UTF-8 boundaries", .span = span } });
        }
        const result: Str = .{ .bytes = bytes[offset..end], .obj = if (is_text) share(value).str.obj else share(value).bytes.obj };
        return if (is_text) .{ .str = result } else .{ .bytes = result };
    }

    const ModuleLoad = union(enum) { child: *ChildModule, failure: ResultFailure };

    fn boxFailure(self: *Machine, failure: ResultFailure) Error!Slot {
        if (failure.refs != 0) {
            errdefer {
                if (failure.detail == .text) self.release(.{ .str = failure.detail.text });
                if (failure.owned_module_path) |path| self.release(.{ .str = path });
                if (failure.owned_module_context) |context| self.release(.{ .str = context });
            }
            const result = try self.heap.create(ResultFailure);
            result.* = failure;
            return .{ .result_fail = result };
        }
        const result = try self.heap.create(ResultFailure);
        errdefer self.heap.destroy(result);
        result.* = failure;
        result.refs = 1;
        switch (failure.detail) {
            .text => |text| result.detail = .{ .text = (try self.ownStr(try self.heap.dupe(u8, text.bytes))).str },
            .module_read => |read| {
                const path = try self.ownStr(try self.heap.dupe(u8, read.path));
                errdefer self.release(path);
                const context = if (read.contextual_message) |message| try self.ownStr(try self.heap.dupe(u8, message)) else null;
                result.owned_module_path = path.str;
                result.owned_module_context = if (context) |value| value.str else null;
                result.detail.module_read.path = path.str.bytes;
                result.detail.module_read.contextual_message = if (context) |value| value.str.bytes else null;
            },
        }
        return .{ .result_fail = result };
    }

    fn loadChild(self: *Machine, path: []const u8, span: u32) (Error || error{Failed})!ModuleLoad {
        const compiler = self.host.compile_module orelse return .{ .failure = .{ .kind = .module_load, .detail = .fromText("module compilation is unavailable") } };
        var temporary: std.heap.ArenaAllocator = .init(self.heap);
        defer temporary.deinit();
        const scratch = temporary.allocator();
        const text = std.Io.Dir.cwd().readFileAlloc(self.host.io, path, scratch, .limited(64 * 1024 * 1024)) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {
                const owned = try self.ownStr(try self.heap.dupe(u8, path));
                return .{ .failure = .{
                    .kind = .module_load,
                    .detail = .{ .module_read = .{ .path = owned.str.bytes, .cause = err } },
                    .owned_module_path = owned.str,
                    .refs = 1,
                } };
            },
        };
        const cwd = std.process.currentPathAlloc(self.host.io, scratch) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => ".",
        };
        const absolute = try std.fs.path.resolve(scratch, &.{ cwd, path });
        const child = try self.heap.create(ChildModule);
        child.refs = 1;
        child.arena_state = .init(self.heap);
        var retained = false;
        defer if (!retained) {
            child.arena_state.deinit();
            self.heap.destroy(child);
        };
        const arena = child.arena_state.allocator();
        child.path = try arena.dupe(u8, absolute);
        const source_text = try arena.dupe(u8, text);
        const load_result = loader.load(arena, self.host.io, cwd, child.path, source_text, self.activeEnv().get("XSH_MODULE_PATH")) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return self.fail(.{ .dynamic_unsupported = .{ .message = "this dynamic module source is not supported by zxsh yet", .span = span } }),
        };
        const loaded = switch (load_result) {
            .loaded => |loaded| loaded,
            .project_error => |message| {
                const owned = try self.ownStr(try self.heap.dupe(u8, message));
                return .{ .failure = .{ .kind = .module_load, .detail = .{ .text = owned.str }, .refs = 1 } };
            },
        };
        const fingerprint = loader.fingerprint(loaded);
        for (self.children.items) |existing| {
            if (std.mem.eql(u8, existing.path, absolute) and std.mem.eql(u8, &existing.fingerprint, &fingerprint)) {
                return .{ .child = existing };
            }
        }
        const prepared = compiler(arena, loaded) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.VerificationFailed => return self.fail(.{ .rendered = "error: dynamically loaded module failed verification\n" }),
            error.SourceTooLarge => return self.fail(.{ .dynamic_unsupported = .{ .message = "this dynamic module source is not supported by zxsh yet", .span = span } }),
        };
        const program = switch (prepared) {
            .program => |program| program,
            .rejected => |rejected| {
                for (rejected.diagnostics) |entry| {
                    if (std.mem.eql(u8, entry.code, "zxsh.unsupported")) {
                        return self.fail(.{ .dynamic_unsupported = .{ .message = "a rejected dynamically loaded module is not supported by zxsh yet", .span = span } });
                    }
                }
                return .{ .failure = try self.modulePreparationFailure(child.path, rejected.source, rejected.diagnostics) };
            },
        };
        child.fingerprint = fingerprint;
        child.machine = try self.heap.create(Machine);
        errdefer self.heap.destroy(child.machine);
        var host = self.host;
        host.source = program.source;
        host.args = &.{};
        child.machine.* = .{ .arena = arena, .heap = self.heap, .host = host, .p = program.ir };
        errdefer child.machine.deinit();
        _ = child.machine.execute() catch |err| switch (err) {
            error.Failed => return self.fail(.{ .rendered = try self.arena.dupe(u8, try child.machine.renderFailure()) }),
            else => |other| return other,
        };
        try self.children.append(self.heap, child);
        retained = true;
        var i: usize = 0;
        while (i + 1 < self.children.items.len) {
            if (std.mem.eql(u8, self.children.items[i].path, child.path)) {
                const stale = self.children.orderedRemove(i);
                self.release(.{ .module_handle = stale });
            } else i += 1;
        }
        while (self.children.items.len > module_cache_limit) {
            const evicted = self.children.orderedRemove(0);
            self.release(.{ .module_handle = evicted });
        }
        return .{ .child = child };
    }

    fn modulePreparationFailure(self: *Machine, path: []const u8, source: Source, diagnostics: []const diag.Diagnostic) Error!ResultFailure {
        const first = diagnostics[0];
        if (std.mem.eql(u8, first.code, "check.module-top-level")) {
            const message = try self.ownStr(try std.fmt.allocPrint(self.heap, "{s}: {s}: {s}", .{ path, first.code, first.message }));
            return .{ .kind = .module_check, .detail = .{ .text = message.str }, .refs = 1 };
        }
        for (diagnostics) |entry| {
            if (source.fileAt(entry.span.start).start != source.files[0].start) continue;
            if (!std.mem.eql(u8, entry.code, "check.missing-module-doc") and !std.mem.eql(u8, entry.code, "check.missing-public-doc")) continue;
            const message = try self.ownStr(try std.fmt.allocPrint(self.heap, "loaded module has undocumented exports: {s}", .{entry.message}));
            return .{ .kind = .module_load, .detail = .{ .text = message.str }, .refs = 1 };
        }
        var output: std.Io.Writer.Allocating = .init(self.heap);
        defer output.deinit();
        const writer = &output.writer;
        const stage = if (std.mem.startsWith(u8, first.code, "lex.") or std.mem.startsWith(u8, first.code, "parse.")) "failed to parse" else "failed to check";
        try writer.print("module `{s}` {s}: ", .{ path, stage });
        const shown = @min(3, diagnostics.len);
        for (diagnostics[0..shown], 0..) |entry, index| {
            if (index != 0) try writer.writeAll("; ");
            const pos = source.position(entry.span.start);
            try writer.print("{s}:{d}:{d}: {s}: {s}", .{ source.pathAt(entry.span.start), pos.line, pos.column, entry.code, entry.message });
            if (entry.label.len != 0) try writer.print(" ({s})", .{entry.label});
        }
        if (diagnostics.len > shown) try writer.print("; and {d} more", .{diagnostics.len - shown});
        const message = try self.ownStr(try output.toOwnedSlice());
        return .{ .kind = .module_load, .detail = .{ .text = message.str }, .refs = 1 };
    }

    fn methodSignature(self: *Machine, arena: std.mem.Allocator, method: ir.ModuleMethod) Error![]const u8 {
        var output: std.Io.Writer.Allocating = .init(arena);
        const w = &output.writer;
        const view: ir.types.View = .{ .descs = self.p.types };
        if (method.let_type) |ty| {
            try w.print("export let {s}: ", .{method.name});
            try view.format(w, ty);
            return output.written();
        }
        try w.print("export {s} {s}(", .{ if (method.kind == .pure) "pure" else "proc", method.name });
        for (method.params, method.parameter_names, 0..) |ty, name, i| {
            if (i != 0) try w.writeAll(", ");
            try w.print("{s}: ", .{name});
            try view.format(w, ty);
            if (method.parameter_defaults[i]) try w.writeAll(" = ...");
        }
        try w.writeAll(") -> ");
        try view.format(w, method.ret);
        return output.written();
    }

    fn exportSignature(_: *Machine, arena: std.mem.Allocator, program: ir.Program, exported: ir.ModuleExport) Error![]const u8 {
        const function = program.functions[exported.function.?];
        var output: std.Io.Writer.Allocating = .init(arena);
        const w = &output.writer;
        try w.print("export {s} {s}(", .{ if (function.kind == .pure) "pure" else "proc", exported.name });
        const view: ir.types.View = .{ .descs = program.types };
        for (exported.parameter_names, 0..) |name, i| {
            if (i != 0) try w.writeAll(", ");
            try w.print("{s}: ", .{name});
            try view.format(w, program.slot_types[function.slots.start + i]);
            if (exported.parameter_defaults[i]) try w.writeAll(" = ...");
        }
        try w.writeAll(")");
        if (function.kind == .proc) {
            try w.writeAll(" [");
            const names = [_][]const u8{ "fs", "net", "process", "env", "time", "io", "error" };
            var first = true;
            for (names, 0..) |name, i| if ((exported.effects orelse 0) & (@as(u8, 1) << @intCast(i)) != 0) {
                if (!first) try w.writeAll(", ");
                try w.writeAll(name);
                first = false;
            };
            try w.writeAll("]");
        }
        try w.writeAll(" -> ");
        try view.format(w, function.ret);
        return output.written();
    }

    const ContractViolations = struct {
        messages: std.ArrayList([]const u8) = .empty,
        facets: std.EnumSet(ir.ErrorFacet) = .empty,

        fn add(self: *ContractViolations, arena: std.mem.Allocator, facet: ir.ErrorFacet, comptime format: []const u8, args: anytype) Error!void {
            try self.messages.append(arena, try std.fmt.allocPrint(arena, format, args));
            self.facets.insert(facet);
        }
    };

    fn checkChildContract(self: *Machine, child: *ChildModule, index: u32, span: u32) (Error || error{Failed})!?ResultFailure {
        const contract = self.p.module_contracts[index];
        const program = child.machine.p;
        var temporary: std.heap.ArenaAllocator = .init(self.heap);
        defer temporary.deinit();
        const arena = temporary.allocator();
        var reasons: ContractViolations = .{};
        const methods = try arena.dupe(ir.ModuleMethod, contract.methods);
        std.mem.sort(ir.ModuleMethod, methods, {}, struct {
            fn less(_: void, left: ir.ModuleMethod, right: ir.ModuleMethod) bool {
                return std.mem.order(u8, left.name, right.name) == .lt;
            }
        }.less);
        const values = try arena.dupe(ir.ModuleValue, contract.values);
        std.mem.sort(ir.ModuleValue, values, {}, struct {
            fn less(_: void, left: ir.ModuleValue, right: ir.ModuleValue) bool {
                return std.mem.order(u8, left.name, right.name) == .lt;
            }
        }.less);
        const exports = try arena.dupe(ir.ModuleExport, program.exports);
        std.mem.sort(ir.ModuleExport, exports, {}, struct {
            fn less(_: void, left: ir.ModuleExport, right: ir.ModuleExport) bool {
                return std.mem.order(u8, left.name, right.name) == .lt;
            }
        }.less);
        var value_index: usize = 0;
        for (methods) |method| {
            while (value_index < values.len and std.mem.order(u8, values[value_index].name, method.name) == .lt) : (value_index += 1) {
                try self.checkChildContractValue(program, values[value_index], arena, &reasons, span);
            }
            const expected = self.methodSignature(arena, method) catch return error.OutOfMemory;
            const found = for (program.exports) |exported| {
                if (std.mem.eql(u8, exported.name, method.name)) break exported;
            } else {
                try reasons.add(arena, .missing_export, "missing export `{s}`: expected `{s}`", .{ method.name, expected });
                continue;
            };
            if (found.kind != .callable) {
                if (found.kind == .unsupported) return self.fail(.{ .dynamic_unsupported = .{ .message = "an inferred dynamic module export is not supported by zxsh yet", .span = span } });
                if (found.kind == .value) {
                    const value_type = try (ir.types.View{ .descs = program.types }).name(arena, found.value_type.?);
                    const detail = if (method.let_type == null) "the contract declares a callable, the module exports a value" else "the value type differs";
                    try reasons.add(arena, .mismatched_export, "mismatched export `{s}`: expected `{s}`, found `export let {s}: {s}` ({s})", .{ method.name, expected, found.name, value_type, detail });
                } else {
                    try reasons.add(arena, .mismatched_export, "mismatched export `{s}`: expected `{s}`", .{ method.name, expected });
                }
                continue;
            }
            const function = program.functions[found.function.?];
            const signature = self.exportSignature(arena, program, found) catch return error.OutOfMemory;
            var difference: ?[]const u8 = null;
            if (function.kind != method.kind) {
                difference = "the contract declares a pure function, the module exports a proc";
            } else if (function.params != method.params.len) {
                difference = try std.fmt.allocPrint(arena, "the contract declares {d} parameters, the export takes {d} parameter{s}", .{ method.params.len, function.params, if (function.params == 1) "" else "s" });
            } else {
                for (method.params, 0..) |wanted, i| {
                    if (!std.mem.eql(u8, found.parameter_names[i], method.parameter_names[i])) {
                        difference = try std.fmt.allocPrint(arena, "parameter {d} is named `{s}`, expected `{s}`", .{ i + 1, found.parameter_names[i], method.parameter_names[i] });
                        break;
                    }
                    const got = program.slot_types[function.slots.start + i];
                    if (got == .uint and wanted == .int) return self.fail(.{ .dynamic_unsupported = .{ .message = "a UInt dynamic module parameter is not supported by zxsh yet", .span = span } });
                    if (got != wanted) {
                        const got_name = try (ir.types.View{ .descs = program.types }).name(arena, got);
                        const want_name = try (ir.types.View{ .descs = self.p.types }).name(arena, wanted);
                        difference = try std.fmt.allocPrint(arena, "parameter {d} has type {s}, the contract declares {s}", .{ i + 1, got_name, want_name });
                        break;
                    }
                    if (found.parameter_defaults[i] != method.parameter_defaults[i]) {
                        difference = try std.fmt.allocPrint(arena, "parameter {d} {s}", .{ i + 1, if (method.parameter_defaults[i]) "has a default in the contract, the export has none" else "has a default in the export, the contract declares none" });
                        break;
                    }
                }
                if (difference == null and function.ret == .uint and method.ret == .int) return self.fail(.{ .dynamic_unsupported = .{ .message = "a UInt dynamic module return is not supported by zxsh yet", .span = span } });
                if (difference == null and function.ret != method.ret) {
                    const got_name = try (ir.types.View{ .descs = program.types }).name(arena, function.ret);
                    const want_name = try (ir.types.View{ .descs = self.p.types }).name(arena, method.ret);
                    difference = try std.fmt.allocPrint(arena, "the return type is {s}, the contract declares {s}", .{ got_name, want_name });
                }
            }
            if (difference) |detail| try reasons.add(arena, .mismatched_export, "mismatched export `{s}`: expected `{s}`, found `{s}` ({s})", .{ method.name, expected, signature, detail });
        }
        for (values[value_index..]) |value| try self.checkChildContractValue(program, value, arena, &reasons, span);
        if (contract.exact) for (exports) |exported| {
            const found = for (contract.methods) |method| {
                if (std.mem.eql(u8, method.name, exported.name)) break true;
            } else for (contract.values) |value| {
                if (std.mem.eql(u8, value.name, exported.name)) break true;
            } else false;
            if (!found and exported.kind == .callable) {
                const signature = self.exportSignature(arena, program, exported) catch return error.OutOfMemory;
                try reasons.add(arena, .unexpected_export, "unexpected export `{s}`: `{s}` is not in the exact contract", .{ exported.name, signature });
            } else if (!found and exported.kind == .value) {
                const value_type = try (ir.types.View{ .descs = program.types }).name(arena, exported.value_type.?);
                try reasons.add(arena, .unexpected_export, "unexpected export `{s}`: `export let {s}: {s}` is not in the exact contract", .{ exported.name, exported.name, value_type });
            } else if (!found) {
                return self.fail(.{ .dynamic_unsupported = .{ .message = "an inferred dynamic module export is not supported by zxsh yet", .span = span } });
            }
        };
        if (reasons.messages.items.len == 0) return null;
        const message = try std.fmt.allocPrint(self.arena, "schema check failed at $: module does not satisfy its contract: {s}", .{try std.mem.join(arena, "; ", reasons.messages.items)});
        return .{ .kind = .schema, .detail = .fromText(message), .facets = reasons.facets };
    }

    fn checkChildContractValue(self: *Machine, program: ir.Program, value: ir.ModuleValue, arena: std.mem.Allocator, reasons: *ContractViolations, span: u32) (Error || error{Failed})!void {
        const expected: ir.types.View = .{ .descs = self.p.types };
        const actual: ir.types.View = .{ .descs = program.types };
        const wanted = try expected.name(arena, value.ty);
        const declaration = try std.fmt.allocPrint(arena, "export let {s}: {s}", .{ value.name, wanted });
        const found = for (program.exports) |exported| {
            if (std.mem.eql(u8, exported.name, value.name)) break exported;
        } else {
            if (!value.optional) try reasons.add(arena, .missing_export, "missing export `{s}`: expected `{s}`", .{ value.name, declaration });
            return;
        };
        if (found.kind == .value) {
            const ty = found.value_type.?;
            if ((expected.isOptional(value.ty) or !actual.isOptional(ty)) and expected.present(value.ty) == actual.present(ty)) return;
            const type_name = try actual.name(arena, ty);
            try reasons.add(arena, .mismatched_export, "mismatched export `{s}`: expected `{s}`, found `export let {s}: {s}` (the value type differs)", .{ value.name, declaration, found.name, type_name });
            return;
        }
        if (found.kind == .unsupported) return self.fail(.{ .dynamic_unsupported = .{ .message = "an inferred dynamic module export is not supported by zxsh yet", .span = span } });
        const signature = try self.exportSignature(arena, program, found);
        try reasons.add(arena, .mismatched_export, "mismatched export `{s}`: expected `{s}`, found `{s}` (the contract declares a value, the module exports a callable)", .{ value.name, declaration, signature });
    }

    fn readModuleValue(
        self: *Machine,
        child: *ChildModule,
        name: []const u8,
        mode: enum { direct, checked_result, erased_result },
        span: u32,
    ) (Error || error{Failed})!Slot {
        const index = child.exportIndex(name) orelse {
            if (mode == .direct) return self.fail(.{ .missing_field = .{ .name = name, .span = span } });
            const failure = try self.arena.create(ResultFailure);
            failure.* = .{ .detail = .fromText(try std.fmt.allocPrint(self.arena, "missing field `{s}`", .{name})), .kind = .missing_field };
            return .{ .result_fail = failure };
        };
        const exported = child.machine.p.exports[index];
        if (mode == .erased_result) {
            if (exported.kind == .callable) {
                return self.successValue(share(.{ .module_callable = .{ .child = child, .ty = .any, .export_index = index } }));
            }
            const ty = exported.value_type orelse .poison;
            const view: ir.types.View = .{ .descs = child.machine.p.types };
            if (ty != .null and !view.supportsModuleValue(ty)) {
                return self.fail(.{ .dynamic_unsupported = .{ .message = "this dynamic module value type is not supported by zxsh yet", .span = span } });
            }
        }
        child.machine.capture_return = true;
        defer child.machine.capture_return = false;
        try child.machine.newFrame(exported.function.?, ir.none, ir.none);
        _ = child.machine.drive() catch |err| switch (err) {
            error.Failed => return self.fail(.{ .rendered = try self.arena.dupe(u8, try child.machine.renderFailure()) }),
            else => |other| return other,
        };
        const value_slot = child.machine.returned orelse return self.fail(.{ .rendered = "err: dynamic module getter returned no value\n" });
        child.machine.returned = null;
        const detached = switch (value_slot) {
            .str => |str| if (str.obj == null) try self.ownStr(try self.heap.dupe(u8, str.bytes)) else value_slot,
            .path => |path| if (path.obj == null) try self.ownPath(try self.heap.dupe(u8, path.bytes)) else value_slot,
            else => value_slot,
        };
        return if (mode == .direct) detached else self.successValue(detached);
    }

    fn propagatePath(self: *Machine, kind: []const u8, message: []const u8, path: []const u8, span: u32) (Error || error{Failed})!noreturn {
        const shown = if (std.fs.path.isAbsolute(path)) path else try std.fs.path.resolve(self.arena, &.{ self.cwd, path });
        const contextual = try std.fmt.allocPrint(self.arena, "{s}: {s}", .{ shown, message });
        self.failure = .{ .propagated = .{ .kind = .{ .runtime = kind }, .message = contextual, .span = span } };
        return error.Failed;
    }

    // Execution ---------------------------------------------------------

    fn execute(self: *Machine) (Error || error{Failed})!u8 {
        try self.setUp();
        try self.newFrame(0, ir.none, ir.none);
        return self.drive();
    }

    fn setUp(self: *Machine) Error!void {
        self.cwd = std.process.currentPathAlloc(self.host.io, self.arena) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => ".",
        };
        self.process_cwd = self.cwd;
        self.globals = try self.heap.alloc(Slot, self.p.global_types.len);
        @memset(self.globals, .none);
        self.initialized = try self.heap.alloc(bool, self.p.global_types.len);
        @memset(self.initialized, false);
        self.globals[0] = try self.argsList();
        self.initialized[0] = true;
    }

    /// Runs the module's top level, then test function `test_fn` with a
    /// context naming it.
    fn executeTest(self: *Machine, test_fn: u32, name: []const u8) (Error || error{Failed})!void {
        try self.setUp();
        try self.newFrame(0, ir.none, ir.none);
        _ = try self.drive();
        while (self.frames.items.len != 0) self.popFrame();
        const f = self.p.functions[test_fn];
        try self.newFrame(test_fn, ir.none, ir.none);
        if (f.params == 1) {
            const view: ir.types.View = .{ .descs = self.p.types };
            const context = view.desc(self.p.slot_types[f.slots.start]).record;
            const r = try self.heap.create(RecordObj);
            errdefer self.heap.destroy(r);
            r.* = .{ .refs = 1, .names = context, .values = try self.heap.alloc(Slot, context.len) };
            for (context, r.values) |field, *value| {
                value.* = if (std.mem.eql(u8, field.name, "file"))
                    .{ .path = .{ .bytes = self.host.source.path, .obj = null } }
                else if (std.mem.eql(u8, field.name, "xsh_bin"))
                    .{ .path = .{ .bytes = if (self.host.scripts) |scripts| scripts.xsh_bin else self.host.executable, .obj = null } }
                else if (std.mem.eql(u8, field.name, "core_dir"))
                    .{ .path = .{ .bytes = try std.fs.path.resolve(self.arena, &.{ self.cwd, std.fs.path.dirname(std.fs.path.dirname(self.host.source.path) orelse ".") orelse "." }), .obj = null } }
                else if (std.mem.eql(u8, field.name, "temp_root"))
                    .{ .path = .{ .bytes = if (self.host.scripts) |scripts| scripts.temp_root else "", .obj = null } }
                else
                    .{ .str = .{ .bytes = name, .obj = null } };
            }
            self.stack.items[self.frames.items[0].base] = .{ .record = r };
        }
        _ = try self.drive();
    }

    fn crossedFailureCall(self: *const Machine) bool {
        const view: ir.types.View = .{ .descs = self.p.types };
        for (self.frames.items[@min(1, self.frames.items.len)..]) |frame| {
            const f = self.p.functions[frame.func];
            if (frame.ret_slot != ir.none and !frame.completes_as_result and !view.observesFailure(f.ret)) return true;
        }
        return false;
    }

    fn resultFailureCallSpan(self: *const Machine) ?u32 {
        var frames = std.mem.reverseIterator(self.frames.items[@min(1, self.frames.items.len)..]);
        while (frames.next()) |frame| {
            if (frame.call_span == ir.none) continue;
            const f = self.p.functions[frame.func];
            if (f.kind == .proc and !self.returnsResult(frame) and (f.ret != .unit or f.explicit_plain_return)) return frame.call_span;
        }
        return null;
    }

    fn handlesCliStop(self: *const Machine) bool {
        if (self.resultFailureCallSpan() == null) return true;
        const first_call_span = self.frames.items[1].call_span;
        return first_call_span != ir.none and self.p.spans[first_call_span].end == 0;
    }

    fn captureWorkerFault(self: *Machine, worker: *const ParallelWorker, primary: Failure, identity: []const u8) error{OutOfMemory}!Failure {
        const fault = try self.arena.create(WorkerFault);
        fault.* = .{
            .failure = try WorkerFault.copyFailure(primary, self.arena),
            .item = worker.index,
            .source = self.host.source,
            .crossed_call = self.crossedFailureCall() or self.activeAction() != null,
            .call_span = self.frames.items[self.frames.items.len - 1].call_span,
            .identity = identity,
        };
        switch (fault.failure) {
            .assertion => |assertion| fault.assertion_body = self.assertionBody(self.arena, assertion.info) catch return error.OutOfMemory,
            .stack_overflow => {
                const open = self.frames.items[1..];
                const calls = try self.arena.alloc(u32, @min(open.len, overflow_path_calls));
                for (calls, open[open.len - calls.len ..]) |*func, frame| func.* = frame.func;
                fault.overflow_calls = calls;
            },
            else => {},
        }
        return .{ .worker_fault = fault };
    }

    fn recoverWorkerFailure(self: *Machine, fault: *const WorkerFault, base: usize) error{OutOfMemory}!?RecoverableError {
        return switch (fault.failure) {
            .command => |command| blk: {
                var summary = try self.commandSummary(command.argv, command.kind);
                summary.payload_span = command.span;
                break :blk summary;
            },
            .assertion => try self.captureOrdinary(.assertion_failed, std.mem.trimEnd(u8, fault.assertion_body, "\n"), base),
            else => null,
        };
    }

    fn captureProcessFailure(self: *Machine, failure: Failure, base: usize) error{OutOfMemory}!RecoverableError {
        const types = @import("types.zig");
        var captured: RecoverableError = switch (failure) {
            .command => |command| captured: {
                var summary = try self.commandSummary(command.argv, command.kind);
                summary.payload_span = command.span;
                break :captured summary;
            },
            .process => |process_failure| .{
                .label = process_failure.kind,
                .detail = .fromText(process_failure.message),
                .payload_span = process_failure.span,
            },
            else => unreachable,
        };
        captured.detail = .fromText(try self.contextMessage(captured.detail.text.bytes, base));
        const kind = captured.label.?;
        if (std.mem.eql(u8, kind, "not-found")) captured.facets.insert(.not_found);
        if (std.mem.eql(u8, kind, "timeout")) captured.facets.insert(.timeout);
        for (self.p.types, 0..) |desc, family| {
            if (desc != .error_family or !types.isProcessErrorFamily(desc.error_family)) continue;
            captured.error_variant = .{ .family = @enumFromInt(family), .variant = types.processErrorVariant(kind) };
            break;
        }
        return captured;
    }

    fn captureFailure(self: *Machine) error{OutOfMemory}!CleanupFailure {
        const primary = self.failure.?;
        const worker = if (primary == .dynamic_unsupported or primary == .null_unwrapped) null else self.parallel_worker;
        const rendered = if (worker == null and primary != .worker_fault) try self.renderFailure() else null;
        var frames = std.mem.reverseIterator(self.frames.items);
        const recovery: ?usize = recovery: {
            while (frames.next()) |frame| {
                if (frame.recovery) |scope| {
                    if (self.catchesImplicitFailure(frame, scope, primary)) break :recovery scope.cleanup_base;
                }
            }
            break :recovery null;
        };
        const recoverable: ?RecoverableError = if (recovery) |base| switch (primary) {
            .worker_fault => |fault| try self.recoverWorkerFailure(fault, base),
            .propagated => |failure| switch (failure.kind) {
                .ordinary => |kind| try self.captureOrdinary(kind, failure.message, base),
                .runtime => |label| .{ .detail = .fromText(try self.contextMessage(failure.message, base)), .label = label },
            },
            .shape_capacity => |capacity| .{ .detail = .fromText(try self.contextMessage(try osErrorMessage(self.arena, .NOMEM), base)), .label = @tagName(capacity.kind), .errno = @intFromEnum(std.posix.E.NOMEM) },
            .command, .process => try self.captureProcessFailure(primary, base),
            .assertion => |failure| try self.captureAssertion(failure.info, base),
            .stream_producer => |failure| .{
                .detail = .fromText(try self.contextMessage(failure.message orelse failure.kind, base)), .label = failure.kind, .origin = failure.span + 1,
                .error_variant = failure.variant,
                .typed = if (failure.typed) |typed| share(.{ .typed_error = typed }).typed_error else null,
            },
            .result_failure => |failure| .{
                .detail = switch (failure.detail) {
                    .text => |source| .fromText(try self.arena.dupe(u8, try self.contextMessage(source.bytes, base))),
                    .module_read => |read| preserve: {
                        const message = (try failure.detail.display(self.arena)).bytes;
                        const contextual = try self.contextMessage(message, base);
                        var preserved = try read.copy(self.arena);
                        if (contextual.ptr != message.ptr) preserved.contextual_message = contextual;
                        break :preserve .{ .module_read = preserved };
                    },
                },
                .error_variant = failure.errorVariant(),
                .typed = null,
                .facets = failure.facets,
                .cli_stop = failure.cli_stop,
                .kind = failure.kind,
                .label = failure.kind_label,
                .origin = if (failure.typed != null) null else failure.origin,
                .payload_span = failure.payload_span,
                .cleanup_rendered = failure.cleanup_rendered,
            },
            else => null,
        } else null;
        var candidates = std.mem.reverseIterator(self.frames.items);
        const observer: ?usize = observer: {
            while (candidates.next()) |frame| {
                if (frame.observes_result) break :observer frame.cleanup_base;
            }
            break :observer null;
        };
        const observed_error: ?RecoverableError = if (observer) |base| switch (primary) {
            .worker_fault => |fault| try self.recoverWorkerFailure(fault, base),
            .command, .process => if (self.returnsResult(self.frames.items[self.frames.items.len - 1]))
                if (recovery == observer) recoverable else try self.captureProcessFailure(primary, base)
            else
                null,
            .assertion => |failure| try self.captureAssertion(failure.info, base),
            .propagated => |failure| if (failure.kind == .ordinary)
                try self.captureOrdinary(failure.kind.ordinary, failure.message, base)
            else
                null,
            else => null,
        } else null;
        const secondary = self.renderCleanupFailure() catch return error.OutOfMemory;
        const identity = self.failureIdentity() catch return error.OutOfMemory;
        var captured: CleanupFailure = .{
            .failure = if (worker) |active_worker|
                try self.captureWorkerFault(active_worker, primary, identity)
            else if (primary == .result_failure and primary.result_failure.cli_stop != null and self.handlesCliStop())
                .{ .cli_stop = try CliStop.of(self.arena, primary.result_failure.cli_stop.?, primary.result_failure, rendered.?) }
            else if (primary == .result_failure and std.mem.eql(u8, primary.result_failure.kindName(), "test-skip"))
                .{ .test_stop = .{ .skip = true, .message = try self.arena.dupe(u8, (try primary.result_failure.detail.display(self.arena)).bytes) } }
            else if (primary == .result_failure)
                .{ .rendered = rendered.? }
            else
                primary,
            .rendered = rendered,
            .secondary = secondary,
            .identity = identity,
            .recoverable = recoverable,
            .observed_error = observed_error,
        };
        if (self.failure.? == .result_failure) if (self.failure.?.result_failure.typed) |typed| {
            if (captured.recoverable) |*error_value| error_value.typed = share(.{ .typed_error = typed }).typed_error;
        };
        if (self.failure.? == .result_failure) if (self.failure.?.result_failure.annotations) |annotations| {
            if (captured.recoverable) |*error_value| {
                annotations.refs += 1;
                error_value.annotations = annotations;
            }
        };
        if (self.failure.? == .result_failure) self.release(.{ .result_fail = self.failure.?.result_failure });
        self.failure = null;
        self.failure_rendered = null;
        self.failure_secondary = null;
        self.failure_identity = null;
        return captured;
    }

    fn captureOrdinary(self: *Machine, kind: ResultFailureKind, message: []const u8, base: usize) error{OutOfMemory}!RecoverableError {
        // The caught error is data. A later `?` supplies a new propagation span.
        return .{ .detail = .fromText(try self.contextMessage(message, base)), .kind = kind };
    }

    fn captureAssertion(self: *Machine, index: u32, base: usize) error{OutOfMemory}!RecoverableError {
        const body = self.assertionBody(self.arena, index) catch return error.OutOfMemory;
        return self.captureOrdinary(.assertion_failed, std.mem.trimEnd(u8, body, "\n"), base);
    }

    fn capturedResult(self: *Machine, captured: RecoverableError) Error!*ResultFailure {
        const result = try self.heap.create(ResultFailure);
        errdefer self.heap.destroy(result);
        const typed = if (captured.typed) |payload|
            share(.{ .typed_error = payload }).typed_error
        else if (captured.kind == .assertion_failed) assertion: {
            // A broad Result can be inspected against the built-in family
            // even when the callee's assertion had no lexical try block.
            for (self.p.types, 0..) |desc, index| {
                if (desc == .error_family and @import("types.zig").isAssertionErrorFamily(desc.error_family)) {
                    break :assertion try self.messageErrorPayload(@enumFromInt(index), 0, captured.detail.text.bytes);
                }
            }
            break :assertion null;
        } else if (captured.error_variant) |variant| process_error: {
            const family = self.p.types[@intFromEnum(variant.family)].error_family;
            if (!@import("types.zig").isProcessErrorFamily(family)) break :process_error null;
            break :process_error try self.messageErrorPayload(variant.family, variant.variant, captured.detail.text.bytes);
        } else null;
        if (captured.annotations) |annotations| annotations.refs += 1;
        result.* = .{
            .detail = captured.detail,
            .annotations = captured.annotations,
            .recovered_variant = captured.error_variant,
            .typed = typed,
            .facets = captured.facets,
            .cli_stop = captured.cli_stop,
            .kind = captured.kind,
            .kind_label = captured.label,
            .errno = captured.errno,
            .origin = captured.origin,
            .payload_span = captured.payload_span,
            .cleanup_rendered = captured.cleanup_rendered,
            .refs = 1,
        };
        return result;
    }

    fn capturedActionSpan(self: *Machine) ?u32 {
        const index = self.activeAction() orelse return null;
        const job = self.unwinds.items[index];
        return switch (job.mode) {
            .captured_result => |span| span,
            .recovered => blk: {
                const frame = self.frames.items[job.owner];
                const scope = frame.recovery.?;
                break :blk if (scope.retry) null else if (frame.call_span != ir.none) frame.call_span else if (scope.span != ir.none) scope.span else null;
            },
            else => null,
        };
    }

    fn cleanupResultFailure(self: *Machine, result: *ResultFailure, call_span: u32) Error!CleanupFailure {
        const message = (try result.detail.display(self.arena)).bytes;
        const captured_at = self.capturedActionSpan();
        const rendered = if (captured_at) |span| try self.cleanupDiagnostic(null, result.kindName(), message, span) else result.cleanup_rendered orelse try self.cleanupDiagnostic(
            null,
            result.kindName(),
            message,
            if (call_span != ir.none) call_span else result.origin orelse result.payload_span orelse 0,
        );
        const identity = try std.fmt.allocPrint(self.arena, "{s}:{s}", .{ result.kindName(), message });
        if (self.parallel_worker) |worker| {
            var fault_result = result.*;
            fault_result.cleanup_rendered = rendered;
            return .{
                .failure = try self.captureWorkerFault(worker, .{ .result_failure = &fault_result }, identity),
                .rendered = null,
                .secondary = rendered,
                .identity = identity,
            };
        }
        return .{
            .failure = .{ .rendered = rendered },
            .rendered = rendered,
            .secondary = rendered,
            .identity = identity,
            .result = share(.{ .result_fail = result }).result_fail,
        };
    }

    fn finishAction(self: *Machine, index: usize) void {
        const job = &self.unwinds.items[index];
        const frame = &self.frames.items[job.owner];
        const slots = self.slotsOf(frame.*);
        for (slots[job.action_temps.start..job.action_temps.end()]) |*slot| self.store(slot, .none);
        job.action_temps = .{ .start = 0, .len = 0 };
        frame.pc = job.saved_pc;
        job.active = false;
        job.cleanup = false;
    }

    fn inCleanup(self: *const Machine) bool {
        for (self.unwinds.items) |job| if (job.cleanup) return true;
        return false;
    }

    fn activeAction(self: *Machine) ?usize {
        var i = self.unwinds.items.len;
        while (i > 0) {
            i -= 1;
            if (self.unwinds.items[i].active) return i;
        }
        return null;
    }

    fn returnPropagatedResult(self: *Machine, failure: *ResultFailure, cleanup_base: usize) Error!Step {
        errdefer self.release(.{ .result_fail = failure });
        // The cleanup dispatcher reports action errors with all live labels.
        const action = if (self.activeAction()) |index| self.unwinds.items[index].owner + 1 == self.frames.items.len else false;
        if (!action) try self.contextualizeResult(failure, cleanup_base);
        return .{ .returned = .{ .result_fail = failure } };
    }

    fn beginFailure(self: *Machine, failure: CleanupFailure) Error!void {
        const owner = self.frames.items.len - 1;
        if (self.activeAction()) |target| {
            const action = self.unwinds.items[target];
            // A try entered during cleanup can handle this failure before it
            // escapes the action. A try already being unwound cannot.
            for (self.frames.items[action.owner..], action.owner..) |frame, index| {
                if (failure.recoverable != null) if (frame.recovery) |recovery| {
                    if (self.catchesImplicitFailure(frame, recovery, failure.failure) and (index > action.owner or recovery.cleanup_base > action.action_base)) return self.routeFailure(failure);
                };
                if (failure.observed_error != null and index > action.owner and frame.observes_result) return self.routeFailure(failure);
            }
            const base = if (owner == action.owner) action.action_base else self.frames.items[owner].cleanup_base;
            try self.unwinds.append(self.heap, .{ .owner = owner, .base = base, .mode = .{ .action_failure = .{ .target = target, .failure = failure } } });
        } else {
            try self.routeFailure(failure);
        }
    }

    fn routeFailure(self: *Machine, failure: CleanupFailure) Error!void {
        const frame = self.frames.items[self.frames.items.len - 1];
        if (frame.recovery) |recovery| {
            if (failure.recoverable != null and self.catchesImplicitFailure(frame, recovery, failure.failure)) return self.beginUnwind(.{ .recovered = failure }, recovery.cleanup_base);
        }
        if (frame.observes_result) {
            if (failure.observed_error) |observed| {
                return self.beginUnwind(.{ .convert = .{ .failure = failure, .observed = observed } }, frame.cleanup_base);
            }
        }
        return self.beginUnwind(.{ .fatal = failure }, frame.cleanup_base);
    }

    fn addCleanupFailure(self: *Machine, index: usize, failure: CleanupFailure) Error!void {
        const job = &self.unwinds.items[index];
        if (job.failure) |first| {
            const producer = self.frames.items[job.owner].stream != null;
            if (producer and (first.from_stream_close or failure.from_stream_close)) {
                self.releaseCapturedPayload(failure);
                return;
            }
            try self.host.err.writeAll(failure.secondary);
            self.releaseCapturedPayload(failure);
        } else job.failure = failure;
    }

    // Move a fresh cursor's cleanup below any inner scope markers. The caller
    // can then take ownership by advancing the returning frame's cleanup base.
    fn promoteStreamCleanup(self: *Machine, stream: *StreamCursor, base: usize) bool {
        if (stream.source != .producer or stream.finished or stream.source.producer.pc != 0) return false;
        const entries = self.cleanups.items;
        const index = for (entries[base..], base..) |cleanup, i| {
            if (cleanup == .stream and cleanup.stream == stream) break i;
        } else return false;
        const cleanup = entries[index];
        std.mem.copyBackwards(Cleanup, entries[base + 1 .. index + 1], entries[base..index]);
        entries[base] = cleanup;
        return true;
    }

    fn exitsWithError(self: *const Machine, job: Unwind) bool {
        if (job.failure != null) return true;
        return switch (job.mode) {
            .scope => false,
            .returned => |value| value == .result_fail and self.returnsResult(self.frames.items[job.owner]),
            .convert, .fatal, .recovered, .captured_result, .timed_out, .action_failure => true,
            .halt, .exit => |status| status != 0,
        };
    }

    fn beginUnwind(self: *Machine, mode: @FieldType(Unwind, "mode"), base: usize) Error!void {
        try self.unwinds.append(self.heap, .{ .owner = self.frames.items.len - 1, .base = base, .mode = mode });
    }

    fn returnsResult(self: *const Machine, frame: Frame) bool {
        const ret = self.p.types[@intFromEnum(self.p.functions[frame.func].ret)];
        return ret == .result or ret == .typed_result or frame.completes_as_result;
    }

    // Observation turns the failure into data. Re-raising it later starts a
    // new diagnostic path without changing any aliases of the original Err.
    fn returnResult(self: *Machine, frame: Frame, value: Slot) Error!void {
        const result = if (frame.observes_result and value == .result_fail and value.result_fail.traced_completion) observed: {
            const copy = try self.propagatedFailure(value.result_fail, 0, null);
            copy.origin = null;
            copy.traced_completion = false;
            if (copy.calls.len != 0) self.heap.free(copy.calls);
            copy.calls = &.{};
            self.release(value);
            break :observed Slot{ .result_fail = copy };
        } else value;
        if (frame.stream) |stream| {
            stream.finished = true;
            self.release(result);
            if (frame.stream_close_action) |action| {
                self.popFrame();
                self.unwinds.items[action].active = false;
                return;
            }
            self.popFrame();
            const caller = self.frames.items[self.frames.items.len - 1];
            self.store(&self.slotsOf(caller)[frame.ret_slot], .none);
            return;
        }
        self.popFrame();
        if (self.frames.items.len != 0 and frame.ret_slot != ir.none) {
            const caller = self.frames.items[self.frames.items.len - 1];
            const completed: Slot = if ((frame.completes_as_result or frame.wraps_proc_result) and (result == .none or result == .unit)) .{ .result_ok = null } else if (frame.wraps_proc_result and result != .result_ok and result != .result_fail) blk: {
                const wrapped = try self.successValue(share(result));
                self.release(result);
                break :blk wrapped;
            } else result;
            self.store(&self.slotsOf(caller)[frame.ret_slot], completed);
        } else if (self.capture_return) {
            self.returned = result;
        } else {
            self.release(result);
        }
    }

    fn fileErrorDetail(allocator: std.mem.Allocator, err: anyerror) Error!struct { message: []const u8, errno: ?i64 } {
        const detail: struct { message: []const u8, errno: std.posix.E } = switch (err) {
            error.NotOpenForReading => .{ .message = "Bad file descriptor", .errno = .BADF },
            error.InputOutput => .{ .message = "Input/output error", .errno = .IO },
            error.FileNotFound => .{ .message = "No such file or directory", .errno = .NOENT },
            error.AccessDenied => .{ .message = "Permission denied", .errno = .ACCES },
            error.NotDir => .{ .message = "Not a directory", .errno = .NOTDIR },
            error.IsDir => .{ .message = "Is a directory", .errno = .ISDIR },
            error.SymLinkLoop => .{ .message = "Too many levels of symbolic links", .errno = .LOOP },
            error.NameTooLong => .{ .message = "File name too long", .errno = .NAMETOOLONG },
            error.BadPathName => .{ .message = std.mem.span(strerror(@intFromEnum(std.posix.E.ILSEQ))), .errno = .ILSEQ },
            else => return .{ .message = @errorName(err), .errno = null },
        };
        const errno = @intFromEnum(detail.errno);
        const message = try std.fmt.allocPrint(allocator, "{s} (os error {d})", .{ detail.message, errno });
        return .{ .message = message, .errno = errno };
    }

    fn stdinFailure(self: *Machine, err: anyerror, span: u32) Error!Slot {
        return self.stdinFailureAs(err, "io.stdin_bytes", span);
    }

    fn stdinFailureAs(self: *Machine, err: anyerror, kind: []const u8, span: u32) Error!Slot {
        var scratch = std.heap.ArenaAllocator.init(self.heap);
        defer scratch.deinit();
        const detail = try fileErrorDetail(scratch.allocator(), err);
        const failure = try self.failureValue(detail.message, kind, span);
        failure.result_fail.errno = detail.errno;
        return failure;
    }

    fn checkInputWait(self: *Machine) error{Failed, WithinExpired, ShutdownPending}!void {
        if (self.shutdownRequested()) return error.ShutdownPending;
        if (self.hook_frame != null) {
            self.forwardOverdueHook();
            if (!self.hook_escalated and shutdown.escalation.load(.acquire) != 0) return error.ShutdownPending;
        }
        try self.checkWorkerStop();
        try self.checkWithin();
        try self.checkTestDeadline();
    }

    fn stdinBytes(self: *Machine, span: u32) (Error || error{Failed, WithinExpired, ShutdownPending})!Slot {
        if (self.host.stdin_closed) return self.stdinFailure(error.NotOpenForReading, span);
        const fs = @import("zio").os.fs;
        var input: std.ArrayList(u8) = .empty;
        defer input.deinit(self.heap);
        var buffer: [8192]u8 = undefined;
        var fds = [_]std.posix.pollfd{.{ .fd = fs.stdin(), .events = std.posix.POLL.IN, .revents = 0 }};
        while (true) {
            try self.checkInputWait();
            const ready = std.posix.poll(&fds, 10) catch |err| return self.stdinFailure(err, span);
            if (ready == 0) continue;
            const count = fs.read(fds[0].fd, &buffer) catch |err| switch (err) {
                error.WouldBlock => continue,
                else => return self.stdinFailure(err, span),
            };
            if (count == 0) break;
            try input.appendSlice(self.heap, buffer[0..count]);
        }
        const value = try self.ownStr(try input.toOwnedSlice(self.heap));
        return self.successValue(.{ .bytes = value.str });
    }

    /// `io.stdin_text` reads to end of input; `io.stdin_line` reads one byte at a
    /// time through LF so nothing past the line is consumed, and drops a CR before it.
    fn stdinText(self: *Machine, line: bool, span: u32) (Error || error{Failed, WithinExpired, ShutdownPending})!Slot {
        const kind = if (line) "io.stdin_line" else "io.stdin_text";
        if (self.host.stdin_closed) return self.stdinFailureAs(error.NotOpenForReading, kind, span);
        const fs = @import("zio").os.fs;
        var input: std.ArrayList(u8) = .empty;
        defer input.deinit(self.heap);
        var buffer: [8192]u8 = undefined;
        const chunk = if (line) buffer[0..1] else buffer[0..];
        var fds = [_]std.posix.pollfd{.{ .fd = fs.stdin(), .events = std.posix.POLL.IN, .revents = 0 }};
        while (true) {
            try self.checkInputWait();
            const ready = std.posix.poll(&fds, 10) catch |err| return self.stdinFailureAs(err, kind, span);
            if (ready == 0) continue;
            const count = fs.read(fds[0].fd, chunk) catch |err| switch (err) {
                error.WouldBlock => continue,
                else => return self.stdinFailureAs(err, kind, span),
            };
            if (count == 0) break;
            if (line and chunk[0] == '\n') {
                if (input.items.len != 0 and input.items[input.items.len - 1] == '\r') input.items.len -= 1;
                break;
            }
            try input.appendSlice(self.heap, chunk[0..count]);
        }
        if (host_scalar.utf8Failure(input.items)) |failure| {
            var message: [host_scalar.utf8_message_len]u8 = undefined;
            return self.failureValue(host_scalar.utf8Message(&message, failure), kind, span);
        }
        const value = try self.ownStr(try input.toOwnedSlice(self.heap));
        return self.successValue(value);
    }

    fn capturedWrite(self: *Machine, message: []const u8, span: u32) (Error || error{Failed}) {
        const detail = if (self.parallel_worker == null) blk: {
            for (self.cleanups.items) |item| if (item == .parallel_item) {
                break :blk try std.fmt.allocPrint(self.arena, "stream stage `par-map` item {d} failed: {s}", .{ item.parallel_item, message });
            };
            break :blk message;
        } else message;
        return self.fail(.{ .runtime_error = .{ .kind = "par-map-captured-write", .message = detail, .span = span } });
    }

    fn checkGlobalWrite(self: *Machine, global: u32, span: u32) (Error || error{Failed})!void {
        if (self.parallel_depth == 0) return;
        const message = try std.fmt.allocPrint(self.arena, "a par-map callback cannot assign to captured binding `{s}`", .{self.p.global_names[global]});
        return self.capturedWrite(message, span);
    }

    fn checkEnvironmentWrite(self: *Machine, span: u32) (Error || error{Failed})!void {
        if (self.parallel_depth > self.host.environment.?.parallel_depth) return self.capturedWrite("a par-map callback cannot write its caller's environment", span);
    }

    fn environmentBytes(self: *Machine, value: Slot, joined: *std.ArrayList(u8), span: u32, use: enum { assignment, overlay }) (Error || error{Failed})![]const u8 {
        const text = switch (value) {
            .str => |v| v.bytes,
            .path => |v| v.bytes,
            .list => |list| blk: {
                for (list.items.items, 0..) |entry, i| {
                    if (std.mem.indexOfScalar(u8, entry.path.bytes, ':') != null) {
                        const message = try std.fmt.allocPrint(self.arena, "environment path list entry {d} contains the separator `:`", .{i});
                        if (use == .assignment) return self.fail(.{ .runtime_error = .{ .kind = "env-value", .message = message, .span = span } });
                        return self.propagateOrdinary(.env_value, message, span);
                    }
                    if (i != 0) try joined.append(self.heap, ':');
                    try joined.appendSlice(self.heap, entry.path.bytes);
                }
                break :blk joined.items;
            },
            else => unreachable,
        };
        if (std.mem.indexOfScalar(u8, text, 0) != null) {
            const message = "argv items cannot contain NUL bytes";
            if (use == .assignment) return self.fail(.{ .runtime_error = .{ .kind = "nul-argv", .message = message, .span = span } });
            return self.propagateOrdinary(.nul_argv, message, span);
        }
        return text;
    }

    fn enterEnvironment(self: *Machine, value: Slot, key: []const u8, span: u32) (Error || error{Failed})!void {
        const state = self.host.environment.?;
        var joined: std.ArrayList(u8) = .empty;
        defer joined.deinit(self.heap);
        const text = try self.environmentBytes(value, &joined, span, .overlay);
        if (!validEnvName(key)) return self.propagateOrdinary(.env_name, "environment names must be identifiers", span);
        try self.cleanups.ensureUnusedCapacity(self.heap, 1);
        var next = try state.get().clone(self.heap);
        errdefer next.deinit();
        try next.put(key, text);
        const saved = try self.heap.create(SavedEnvironment);
        saved.* = .{ .previous = state.current, .parallel_depth = state.parallel_depth };
        state.current = next;
        state.parallel_depth = self.parallel_depth;
        self.cleanups.appendAssumeCapacity(.{ .environment = saved });
    }

    fn enterCwd(self: *Machine, target: Slot, span: u32) (Error || error{Failed})!void {
        const path = switch (target) {
            .str, .path => |value| value.bytes,
            else => unreachable,
        };
        try self.cleanups.ensureUnusedCapacity(self.heap, 1);
        const next = if (std.fs.path.isAbsolute(path)) try self.heap.dupe(u8, path) else try joinCwd(self.heap, self.cwd, path);
        errdefer self.heap.free(next);
        const stat = std.Io.Dir.cwd().statFile(self.host.io, next, .{}) catch |err| {
            if (err == error.Canceled) return error.Canceled;
            const detail = try fileErrorDetail(self.arena, err);
            return self.propagateOrdinary(.cwd, detail.message, span);
        };
        if (stat.kind != .directory) return self.propagateOrdinary(.cwd_not_directory, "cwd target is not a directory", span);
        const saved = try self.heap.create(SavedCwd);
        saved.* = .{ .previous = self.cwd };
        self.cwd = next;
        self.cleanups.appendAssumeCapacity(.{ .cwd = saved });
    }

    fn makeTemporaryDirectory(self: *Machine, span: u32, directory: ?[]const u8) Error!Slot {
        const alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";
        var scratch = std.heap.ArenaAllocator.init(self.heap);
        defer scratch.deinit();
        const parent = if (directory) |within| try self.hostPath(scratch.allocator(), within) else self.host.env.get("TMPDIR") orelse "/tmp";
        const mode: std.posix.mode_t = if (directory == null) 0o777 else 0o700;
        const io = self.host.io;
        for (0..32) |_| {
            var name: [10]u8 = undefined;
            @memcpy(name[0..4], ".tmp");
            io.random(name[4..]);
            for (name[4..]) |*byte| byte.* = alphabet[byte.* % alphabet.len];
            const path = try joinCwd(self.heap, parent, &name);
            const value = try self.ownPath(path);
            errdefer self.release(value);
            std.Io.Dir.cwd().createDir(io, path, .fromMode(mode)) catch |err| {
                if (err == error.Canceled) return error.Canceled;
                if (err == error.PathAlreadyExists) {
                    self.release(value);
                    continue;
                }
                const detail = try fileErrorDetail(self.arena, err);
                const message = try std.fmt.allocPrint(self.arena, "{s} at path \"{s}\"", .{ detail.message, path });
                const failure = try self.failureValue(message, "fs-temp-dir", span);
                if (err == error.FileNotFound) failure.result_fail.facets.insert(.not_found);
                self.release(value);
                return failure;
            };
            return value;
        }
        return self.failureValue("could not reserve a unique temporary directory", "fs-temp-dir", span);
    }

    fn rollbackTemporaryDirectory(self: *Machine, path: []const u8, span: u32) void {
        std.Io.Dir.cwd().deleteTree(self.host.io, path) catch |err| {
            if (err == error.Canceled) return;
            const detail = fileErrorDetail(self.arena, err) catch return;
            const message = std.fmt.allocPrint(self.arena, "{s}: {s}", .{ path, detail.message }) catch return;
            const secondary = self.cleanupDiagnostic(null, "fs-remove", message, span) catch return;
            self.host.err.writeAll(secondary) catch return;
        };
    }

    fn temporaryRoot(self: *Machine, span: u32, directory: ?[]const u8) Error!Slot {
        const result = try self.makeTemporaryDirectory(span, directory);
        if (result == .result_fail) return result;
        defer self.release(result);
        const path = result.path.bytes;
        var transferred = false;
        defer if (!transferred) self.rollbackTemporaryDirectory(path, span);
        const root = Root.open(path) catch |err| return self.rootFileFailure("fs-root", err, span);
        var owns_root = true;
        defer if (owns_root) root.close();
        const owned = try self.heap.dupe(u8, path);
        defer if (owns_root) self.heap.free(owned);
        const resource = try self.heap.create(FsRoot);
        resource.* = .{ .root = root, .temporary_path = owned };
        transferred = true;
        owns_root = false;
        const value: Slot = .{ .fs_root = resource };
        errdefer self.release(value);
        try self.ownHost(value);
        return self.successValue(value);
    }

    fn enterTempdir(self: *Machine, s: []Slot, inst: ir.Inst) (Error || error{Failed})!void {
        if (self.parallel_worker != null) return self.fail(.{ .dynamic_unsupported = .{ .message = "a `tempdir` scope in a parallel worker is not supported by zxsh yet", .span = inst.span } });
        try self.cleanups.ensureUnusedCapacity(self.heap, 1);
        const io = self.host.io;
        var fresh_value: Slot = .none;
        defer self.release(fresh_value);
        const named: []const u8, const host: []u8 = if (inst.b == ir.none) fresh: {
            fresh_value = try self.makeTemporaryDirectory(inst.span, null);
            if (fresh_value == .result_fail) {
                const detail = try fresh_value.result_fail.detail.display(self.arena);
                return self.propagateOrdinary(.fs_temp_dir, try self.arena.dupe(u8, detail.bytes), inst.span);
            }
            const path = fresh_value.path.bytes;
            const acquired = self.heap.dupe(u8, path) catch |err| {
                self.rollbackTemporaryDirectory(path, inst.span);
                return err;
            };
            break :fresh .{ path, acquired };
        } else at: {
            const path = switch (s[inst.b]) {
                .str, .path => |value| value.bytes,
                else => unreachable,
            };
            const resolved = try self.scopedPath(path);
            const host = if (resolved.owned) |owned| owned else try self.heap.dupe(u8, resolved.bytes);
            errdefer self.heap.free(host);
            const existing = std.Io.Dir.cwd().statFile(io, host, .{ .follow_symlinks = false }) catch |err| switch (err) {
                error.FileNotFound => null,
                else => return self.tempdirPathFailure(.fs_remove, err, path, inst.span),
            };
            if (existing) |stat| {
                const removed = if (stat.kind == .directory) std.Io.Dir.cwd().deleteTree(io, host) else std.Io.Dir.cwd().deleteFile(io, host);
                removed catch |err| return self.tempdirPathFailure(.fs_remove, err, path, inst.span);
            }
            std.Io.Dir.cwd().createDirPath(io, host) catch |err| return self.tempdirPathFailure(.fs_mkdir, err, path, inst.span);
            break :at .{ path, host };
        };
        const scoped = self.heap.create(ScopedTempdir) catch |err| {
            defer self.heap.free(host);
            self.rollbackTemporaryDirectory(host, inst.span);
            return err;
        };
        scoped.* = .{ .path = host, .span = inst.span };
        self.cleanups.appendAssumeCapacity(.{ .tempdir = scoped });
        self.store(&s[inst.a], try self.ownPath(try self.heap.dupe(u8, named)));
    }

    fn captureScopeFailure(self: *Machine, err: (Error || error{Failed}), inst: ir.Inst) (Error || error{Failed})!void {
        if (err != error.Failed or inst.d != 1) return err;
        const failure = self.failure.?;
        if (failure != .propagated or failure.propagated.kind != .ordinary) return err;
        self.scope_failure = .{ .kind = failure.propagated.kind.ordinary, .message = failure.propagated.message };
        self.failure = null;
    }

    fn scopeFailureValue(self: *Machine, entry: ScopeFailure) Error!Slot {
        return self.unlocatedFailureValue(entry.message, entry.kind.name());
    }

    fn unlocatedFailureValue(self: *Machine, text: []const u8, kind: []const u8) Error!Slot {
        const message = try self.ownStr(try self.heap.dupe(u8, text));
        errdefer self.release(message);
        const failure = try self.heap.create(ResultFailure);
        failure.* = .{ .detail = .{ .text = message.str }, .kind_label = kind, .refs = 1 };
        return .{ .result_fail = failure };
    }

    fn tempdirPathFailure(self: *Machine, kind: ResultFailureKind, err: anyerror, path: []const u8, span: u32) (Error || error{Failed}) {
        if (err == error.Canceled) return error.Canceled;
        if (err == error.OutOfMemory) return error.OutOfMemory;
        const shown = if (std.fs.path.isAbsolute(path)) path else try std.fs.path.resolve(self.arena, &.{ self.cwd, path });
        const detail = try fileErrorDetail(self.arena, err);
        return self.propagateOrdinary(kind, try std.fmt.allocPrint(self.arena, "{s}: {s}", .{ shown, detail.message }), span);
    }

    fn removeTempdir(self: *Machine, scoped: *ScopedTempdir) Error!?Slot {
        defer {
            self.heap.free(scoped.path);
            self.heap.destroy(scoped);
        }
        std.Io.Dir.cwd().deleteTree(self.host.io, scoped.path) catch |err| {
            if (err == error.Canceled) return error.Canceled;
            const detail = try fileErrorDetail(self.arena, err);
            const path = if (std.fs.path.isAbsolute(scoped.path)) scoped.path else try joinCwd(self.arena, self.process_cwd, scoped.path);
            const message = try std.fmt.allocPrint(self.arena, "{s}: {s}", .{ path, detail.message });
            const failure = try self.failureValue(message, "fs-remove", null);
            failure.result_fail.errno = detail.errno;
            return failure;
        };
        return null;
    }

    fn reportReleaseFailure(self: *Machine, result: *ResultFailure, span: u32) Error!void {
        const detail = try result.detail.display(self.arena);
        try self.host.err.writeAll(try self.cleanupDiagnostic(null, result.kindName(), detail.bytes, span));
    }

    fn recordReleaseFailure(self: *Machine, index: usize, result: *ResultFailure, span: u32) Error!void {
        const job = self.unwinds.items[index];
        if (job.mode != .scope or job.mode.scope.transfer or job.failure != null) return self.reportReleaseFailure(result, span);
        const rendered = try self.propagatedFailure(result, 0, null);
        rendered.origin = span;
        self.failure = .{ .result_failure = rendered };
        var captured = try self.captureFailure();
        if (captured.recoverable) |*recoverable| recoverable.origin = null;
        captured.result = share(.{ .result_fail = result }).result_fail;
        try self.addCleanupFailure(index, captured);
    }

    fn restoreCwd(self: *Machine, saved: *SavedCwd) void {
        self.heap.free(self.cwd);
        self.cwd = saved.previous;
        self.heap.destroy(saved);
    }

    /// A FIFO's whole contents, read until its writers close it; null for any
    /// other file. `readFileAlloc` does not return from a FIFO on macOS.
    fn readFifo(self: *Machine, path: []const u8) anyerror!?[]u8 {
        const path_z = try self.heap.dupeSentinel(u8, path, 0);
        defer self.heap.free(path_z);
        switch (hostStat(std.c.AT.FDCWD, path_z, true)) {
            .stat => |stat| if (stat.mode & std.posix.S.IFMT != std.posix.S.IFIFO) return null,
            .errno => return null,
        }
        const fd = std.c.open(path_z, .{ .ACCMODE = .RDONLY, .CLOEXEC = true });
        if (fd < 0) return switch (std.posix.errno(fd)) {
            .NOENT => error.FileNotFound,
            .ACCES, .PERM => error.AccessDenied,
            else => error.InputOutput,
        };
        defer _ = std.c.close(fd);
        var data: std.ArrayList(u8) = .empty;
        errdefer data.deinit(self.heap);
        var chunk: [65536]u8 = undefined;
        while (true) {
            const count = std.c.read(fd, &chunk, chunk.len);
            if (count < 0) {
                if (std.posix.errno(count) == .INTR) continue;
                return error.InputOutput;
            }
            if (count == 0) break;
            try data.appendSlice(self.heap, chunk[0..@intCast(count)]);
        }
        const value = try data.toOwnedSlice(self.heap);
        return value;
    }

    fn scopedPath(self: *const Machine, path: []const u8) error{OutOfMemory}!HostPath {
        if (std.fs.path.isAbsolute(path) or std.mem.eql(u8, self.cwd, self.process_cwd)) return .{ .bytes = path };
        const joined = try joinCwd(self.heap, self.cwd, path);
        return .{ .bytes = joined, .owned = joined };
    }

    fn restoreEnvironment(self: *Machine, saved: *SavedEnvironment) void {
        const state = self.host.environment.?;
        if (state.current) |*map| map.deinit();
        state.current = saved.previous;
        state.parallel_depth = saved.parallel_depth;
        self.heap.destroy(saved);
    }

    fn envTypedRead(self: *Machine, read: ir.EnvRead, name: []const u8, span: u32) Error!Slot {
        const value = self.activeEnv().get(name);
        switch (read) {
            .path => return self.successValue(try self.ownPath(try self.heap.dupe(u8, value orelse ""))),
            .path_list => {
                const bytes = value orelse return self.failureValue("environment value is unset", "env-missing", span);
                const list = try self.newList(&.{}, 0);
                errdefer self.release(.{ .list = list });
                var entries = std.mem.splitScalar(u8, bytes, ':');
                while (entries.next()) |entry| {
                    const item = try self.ownPath(try self.heap.dupe(u8, entry));
                    errdefer self.release(item);
                    try list.items.append(self.heap, item);
                }
                return self.successValue(.{ .list = list });
            },
        }
    }

    fn envPathSnapshot(self: *Machine) Error!Slot {
        const list = try self.newList(&.{}, 0);
        errdefer self.release(.{ .list = list });
        var entries = std.mem.splitScalar(u8, self.activeEnv().get("PATH") orelse "", ':');
        while (entries.next()) |entry| {
            const value = try self.ownPath(try self.heap.dupe(u8, entry));
            errdefer self.release(value);
            try list.items.append(self.heap, value);
        }
        return .{ .list = list };
    }

    fn changeEnvPath(self: *Machine, inst: ir.Inst, slots: []Slot) (Error || error{Failed})!Slot {
        const state = self.host.environment.?;
        const current = state.get().get("PATH") orelse "";
        var next: []u8 = undefined;
        var popped: ?Slot = null;
        errdefer if (popped) |value| self.release(value);
        if (inst.d == 2) {
            const split = std.mem.lastIndexOfScalar(u8, current, ':');
            const item = if (split) |at| current[at + 1 ..] else current;
            popped = try self.ownPath(try self.heap.dupe(u8, item));
            next = try self.heap.dupe(u8, if (split) |at| current[0..at] else "");
        } else {
            const arg = slots[inst.c].path.bytes;
            if (std.mem.indexOfScalar(u8, arg, ':') != null or std.mem.indexOfScalar(u8, arg, 0) != null) return self.fail(.{ .adapter_error = .{ .kind = "invalid-path", .message = "PATH entry contains invalid bytes", .span = inst.span + 1 } });
            next = if (inst.d == 0) try std.mem.concat(self.heap, u8, &.{ arg, ":", current }) else try std.mem.concat(self.heap, u8, &.{ current, ":", arg });
        }
        defer self.heap.free(next);
        try self.checkEnvironmentWrite(inst.span);
        try (try state.mutable(self.heap)).put("PATH", next);
        const value = popped orelse Slot.unit;
        popped = null;
        return self.successValue(value);
    }

    fn pathErrnoFailure(self: *Machine, kind: []const u8, code: std.posix.E, path: []const u8, span: u32) Error!Slot {
        var buffer = std.heap.ArenaAllocator.init(self.heap);
        defer buffer.deinit();
        const scratch = buffer.allocator();
        const shown = if (std.fs.path.isAbsolute(path)) path else try std.fs.path.resolve(scratch, &.{ self.cwd, path });
        const failure = try self.failureValue(try std.fmt.allocPrint(scratch, "{s}: {s}", .{ try lossyUtf8(scratch, shown), try osErrorMessage(scratch, code) }), kind, span);
        failure.result_fail.errno = @intFromEnum(code);
        return failure;
    }

    fn pathFailure(self: *Machine, kind: []const u8, err: anyerror, path: []const u8, span: u32) Error!Slot {
        if (err == error.Canceled) return error.Canceled;
        if (err == error.OutOfMemory) return error.OutOfMemory;
        var buffer = std.heap.ArenaAllocator.init(self.heap);
        defer buffer.deinit();
        const scratch = buffer.allocator();
        const shown = if (std.fs.path.isAbsolute(path)) path else try std.fs.path.resolve(scratch, &.{ self.cwd, path });
        const detail = try fileErrorDetail(scratch, err);
        const failure = try self.failureValue(try std.fmt.allocPrint(scratch, "{s}: {s}", .{ try lossyUtf8(scratch, shown), detail.message }), kind, span);
        failure.result_fail.errno = detail.errno;
        return failure;
    }

    fn writePath(self: *Machine, path: []const u8, data: []const u8, mode: ?i64, atomic: bool, span: u32) (Error || error{ Failed, WithinExpired, ShutdownPending })!Slot {
        const io = self.host.io;
        const host = try self.scopedPath(path);
        defer host.deinit(self.heap);
        if (mode) |raw_mode| {
            if (raw_mode < 0 or raw_mode > 0o7777) {
                var buffer = std.heap.ArenaAllocator.init(self.heap);
                defer buffer.deinit();
                const scratch = buffer.allocator();
                const shown = if (std.fs.path.isAbsolute(path)) path else try std.fs.path.resolve(scratch, &.{ self.cwd, path });
                const message = try std.fmt.allocPrint(scratch, "{s}: mode is out of range", .{shown});
                return self.failureValue(message, "fs-chmod", span);
            }
            const permissions: std.posix.mode_t = @intCast(raw_mode);
            var file = std.Io.Dir.cwd().createFile(io, host.bytes, .{ .truncate = false, .permissions = .fromMode(permissions) }) catch |err| return self.pathFailure("fs-write", err, path, span);
            defer file.close(io);
            file.setPermissions(io, .fromMode(permissions)) catch |err| return self.pathFailure("fs-chmod", err, path, span);
            file.setLength(io, 0) catch |err| return self.pathFailure("fs-write", err, path, span);
            file.writeStreamingAll(io, data) catch |err| return self.pathFailure("fs-write", err, path, span);
            if (permissions & 0o6000 != 0) file.setPermissions(io, .fromMode(permissions)) catch |err| return self.pathFailure("fs-chmod", err, path, span);
            return self.successValue(.unit);
        }
        if (!atomic) {
            if (try self.awaitFifoReader(host.bytes, span)) |fd| {
                const file: std.Io.File = .{ .handle = fd, .flags = .{ .nonblocking = false } };
                defer file.close(io);
                file.writeStreamingAll(io, data) catch |err| return self.pathFailure("fs-write", err, path, span);
                return self.successValue(.unit);
            }
            std.Io.Dir.cwd().writeFile(io, .{ .sub_path = host.bytes, .data = data }) catch |err| return self.pathFailure("fs-write", err, path, span);
            return self.successValue(.unit);
        }
        var file = std.Io.Dir.cwd().createFileAtomic(io, host.bytes, .{ .replace = true }) catch |err| return self.pathFailure("fs-write", err, path, span);
        defer file.deinit(io);
        file.file.writeStreamingAll(io, data) catch |err| return self.pathFailure("fs-write", err, path, span);
        file.replace(io) catch |err| return self.pathFailure("fs-write", err, path, span);
        return self.successValue(.unit);
    }

    /// A write to a FIFO waits for its reader, as a blocking open does, while
    /// still honoring the test deadline and a spawned child's refusal; null
    /// leaves any other path, or a failed open, to the ordinary write.
    fn awaitFifoReader(self: *Machine, host_path: []const u8, span: u32) (Error || error{ Failed, WithinExpired, ShutdownPending })!?std.posix.fd_t {
        const path_z = try self.heap.dupeSentinel(u8, host_path, 0);
        defer self.heap.free(path_z);
        const fifo = switch (hostStat(-1, path_z, true)) {
            .stat => |stat| stat.mode & std.posix.S.IFMT == std.posix.S.IFIFO,
            .errno => false,
        };
        if (!fifo) return null;
        while (true) {
            const fd = std.c.open(path_z, .{ .ACCMODE = .WRONLY, .NONBLOCK = true, .CLOEXEC = true });
            if (fd >= 0) {
                const flags = std.c.fcntl(fd, std.c.F.GETFL);
                const nonblocking: c_int = @bitCast(std.posix.O{ .NONBLOCK = true });
                if (flags >= 0 and std.c.fcntl(fd, std.c.F.SETFL, flags & ~nonblocking) >= 0) return fd;
                _ = std.c.close(fd);
                return null;
            }
            if (std.posix.errno(fd) != .NXIO) return null;
            try self.checkInputWait();
            try self.checkSpawnRefusals(span);
            try self.host.io.sleep(.fromMilliseconds(10), .awake);
        }
    }

    /// Under `--stop-on-unsupported`, a spawned child that refused its script
    /// ends the test before it is waited on.
    fn checkSpawnRefusals(self: *Machine, span: u32) (Error || error{Failed})!void {
        const host = self.host.scripts orelse return;
        if (!host.stop_on_refusal) return;
        var cursor = self.live_handles.first;
        while (cursor) |node| : (cursor = node.next) {
            const handle: *ProcessHandle = @alignCast(@fieldParentPtr("node", node));
            const observed = handle.observation orelse continue;
            var marker: [refusal_marker.len]u8 = undefined;
            const size = observed.file.readPositionalAll(self.host.io, &marker, 0) catch continue;
            if (size != marker.len or !std.mem.eql(u8, &marker, refusal_marker)) continue;
            handle.observation = null;
            defer observed.file.close(self.host.io);
            try self.notePreparationRefusal(observed.file, &.{ "", observed.source }, span);
        }
    }

    fn pathTouchFailure(self: *Machine, err: anyerror, span: u32) Error!Slot {
        if (err == error.Canceled) return error.Canceled;
        const detail = try fileErrorDetail(self.arena, err);
        const failure = try self.failureValue(detail.message, "fs-touch", span);
        failure.result_fail.errno = detail.errno;
        return failure;
    }

    fn openFileLinesResult(self: *Machine, path: []const u8, binary: bool, span: u32) Error!Slot {
        const host = try self.scopedPath(path);
        defer host.deinit(self.heap);
        const file = std.Io.Dir.cwd().openFile(self.host.io, host.bytes, .{}) catch |err| {
            if (err == error.Canceled) return error.Canceled;
            const host_path = if (std.fs.path.isAbsolute(path)) path else try std.fs.path.join(self.arena, &.{ self.cwd, path });
            const detail = try fileErrorDetail(self.arena, err);
            const message = try std.fmt.allocPrint(self.arena, "{s}: {s}", .{ host_path, detail.message });
            const failure = try self.failureValue(message, "fs-read", span);
            failure.result_fail.errno = detail.errno;
            return failure;
        };
        const value: Slot = block: {
            errdefer file.close(self.host.io);
            const cursor = try self.heap.create(StreamCursor);
            errdefer self.heap.destroy(cursor);
            const lines = try self.heap.create(FileLines);
            errdefer self.heap.destroy(lines);
            lines.binary = binary;
            lines.reader = std.Io.File.Reader.initStreaming(file, self.host.io, &lines.buffer);
            cursor.* = .{ .refs = 1, .origin = span, .source = .{ .file_lines = lines } };
            break :block .{ .stream = cursor };
        };
        return self.successValue(value);
    }

    fn openFileLines(self: *Machine, path: []const u8, span: u32) (Error || error{Failed})!Slot {
        const host = try self.scopedPath(path);
        defer host.deinit(self.heap);
        const file = std.Io.Dir.cwd().openFile(self.host.io, host.bytes, .{}) catch |err| {
            if (err == error.Canceled) return error.Canceled;
            const host_path = if (std.fs.path.isAbsolute(path)) path else try std.fs.path.join(self.arena, &.{ self.cwd, path });
            const detail = try fileErrorDetail(self.arena, err);
            const message = try std.fmt.allocPrint(self.arena, "{s}: {s}", .{ host_path, detail.message });
            return self.propagate("fs-read", message, span);
        };
        errdefer file.close(self.host.io);
        const cursor = try self.heap.create(StreamCursor);
        errdefer self.heap.destroy(cursor);
        const lines = try self.heap.create(FileLines);
        errdefer self.heap.destroy(lines);
        lines.binary = false;
        lines.reader = std.Io.File.Reader.initStreaming(file, self.host.io, &lines.buffer);
        cursor.* = .{ .refs = 2, .origin = span, .source = .{ .file_lines = lines } };
        try self.cleanups.append(self.heap, .{ .stream = cursor });
        return .{ .stream = cursor };
    }

    fn closeFileLines(self: *Machine, cursor: *StreamCursor) void {
        if (cursor.finished) return;
        cursor.source.file_lines.reader.file.close(self.host.io);
        cursor.finished = true;
    }

    fn metadataEntry(self: *Machine, fields: []const ir.types.Field, path: []const u8, stat: ?HostStat, kind: []const u8) Error!Slot {
        const leaf = if (rootLeaf(path)) |entry| entry.name else "";
        const name = try self.ownStr(try lossyUtf8(self.heap, leaf));
        defer self.release(name);
        const dot = std.mem.lastIndexOfScalar(u8, leaf, '.') orelse 0;
        const ext = try self.ownStr(try lossyUtf8(self.heap, if (dot == 0) "" else leaf[dot + 1 ..]));
        defer self.release(ext);
        const shown = try self.ownPath(try self.heap.dupe(u8, path));
        defer self.release(shown);
        var values: std.enums.EnumArray(fs_root_contract.MetadataField, Slot) = .initFill(.none);
        if (stat) |info| {
            const mode = info.mode;
            values.set(.accessed, .{ .int = info.atime });
            values.set(.blocks_512, .{ .int = info.blocks });
            values.set(.executable, .{ .boolean = mode & 0o111 != 0 });
            values.set(.gid, .{ .int = info.gid });
            values.set(.group_executable, .{ .boolean = mode & 0o010 != 0 });
            values.set(.mode, .{ .int = mode });
            values.set(.modified, .{ .int = info.mtime });
            values.set(.other_executable, .{ .boolean = mode & 0o001 != 0 });
            values.set(.owner_executable, .{ .boolean = mode & 0o100 != 0 });
            values.set(.setgid, .{ .boolean = mode & 0o2000 != 0 });
            values.set(.setuid, .{ .boolean = mode & 0o4000 != 0 });
            values.set(.size, .{ .int = info.size });
            values.set(.sticky, .{ .boolean = mode & 0o1000 != 0 });
            values.set(.uid, .{ .int = info.uid });
            values.set(.world_writable, .{ .boolean = mode & 0o002 != 0 });
        }
        values.set(.ext, ext);
        values.set(.kind, staticText(kind));
        values.set(.name, name);
        values.set(.path, shown);
        const record = try self.newRecord(fields, &values.values);
        record.without_metadata = stat == null;
        return .{ .record = record };
    }

    fn directoryRecordPath(record: *const RecordObj) []const u8 {
        return record.values[@intFromEnum(fs_root_contract.MetadataField.path)].path.bytes;
    }

    fn openDirectory(self: *Machine, scratch: std.mem.Allocator, args: HostOperands, result_type: ir.Type, span: u32) (Error || error{Failed, WithinExpired, ShutdownPending})!Slot {
        const path = try self.hostPath(scratch, args.path(0));
        const value: Slot = directory: {
            const handle = std.c.opendir(path) orelse {
                const code: std.posix.E = @enumFromInt(std.c._errno().*);
                return self.hostFailure("fs-ls", try lossyUtf8(scratch, path), code, span);
            };
            errdefer _ = std.c.closedir(handle);
            const entries = try self.heap.create(DirectoryEntries);
            errdefer self.heap.destroy(entries);
            const cursor = try self.heap.create(StreamCursor);
            errdefer self.heap.destroy(cursor);
            const copied = try self.heap.dupe(u8, path);
            const view: ir.types.View = .{ .descs = self.p.types };
            const fields = view.desc(view.desc(directoryStreamType(view, result_type)).stream).record;
            entries.* = .{ .source = .{ .children = handle }, .path = copied, .fields = fields, .stat = args.flag(1, true) };
            cursor.* = .{ .refs = 1, .origin = span, .source = .{ .directory = entries } };
            break :directory .{ .stream = cursor };
        };
        const cursor = value.stream;
        if (!args.flag(2, true)) return self.directoryValue(result_type, value);
        defer self.release(value);
        const records = try self.newList(&.{}, 0);
        var own_records = true;
        defer if (own_records) self.release(.{ .list = records });
        while (true) {
            try self.checkInputWait();
            const entry = try self.readDirectoryEntry(scratch, cursor);
            switch (entry) {
                .none => break,
                .result_fail => return entry,
                else => {
                    errdefer self.release(entry);
                    try records.items.append(self.heap, entry);
                },
            }
        }
        std.mem.sort(Slot, records.items.items, {}, struct {
            fn lessThan(_: void, left: Slot, right: Slot) bool {
                return std.mem.lessThan(u8, directoryRecordPath(left.record), directoryRecordPath(right.record));
            }
        }.lessThan);
        const snapshot = try self.heap.create(StreamCursor);
        snapshot.* = .{ .refs = 1, .origin = span, .source = .{ .directory_snapshot = .{ .entries = records } } };
        own_records = false;
        return self.directoryValue(result_type, .{ .stream = snapshot });
    }

    fn directoryStreamType(view: ir.types.View, result_type: ir.Type) ir.Type {
        return switch (view.desc(result_type)) {
            .result => |item| item,
            else => result_type,
        };
    }

    fn directoryValue(self: *Machine, result_type: ir.Type, value: Slot) Error!Slot {
        const view: ir.types.View = .{ .descs = self.p.types };
        if (view.desc(result_type) != .result) return value;
        return self.successValue(value);
    }

    fn openFiles(self: *Machine, scratch: std.mem.Allocator, args: HostOperands, stream_type: ir.Type, span: u32) Error!Slot {
        const path = try self.hostPath(scratch, args.path(0));
        const stat = switch (hostStat(-1, path, false)) {
            .stat => |value| value,
            .errno => |code| return self.hostFailure("fs-walk", null, code, span),
        };
        const value: Slot = directory: {
            const entries = try self.heap.create(DirectoryEntries);
            errdefer self.heap.destroy(entries);
            const cursor = try self.heap.create(StreamCursor);
            errdefer self.heap.destroy(cursor);
            const copied = try self.heap.dupe(u8, path);
            const extensions = args.get(3);
            const view: ir.types.View = .{ .descs = self.p.types };
            const fields = view.desc(view.desc(stream_type).stream).record;
            entries.* = .{
                .source = .closed,
                .path = copied,
                .fields = fields,
                .stat = args.flag(2, true),
                .extensions = if (extensions) |list| share(list).list else null,
            };
            cursor.* = .{ .refs = 1, .origin = span, .source = .{ .directory = entries } };
            break :directory .{ .stream = cursor };
        };
        defer self.release(value);
        value.stream.source.directory.source = switch (stat.mode & std.posix.S.IFMT) {
            std.posix.S.IFDIR => directory: {
                var root = Root.open(path) catch |err| return self.rootFileFailure("fs-walk", err, span);
                const ignore = args.flag(1, true);
                const walker = file_walk.Walker.init(self.heap, self.host.io, root, path, .{
                    .sources = .{ .gitignore = ignore, .fdignore = ignore, .dot_ignore = ignore },
                    .hidden = args.flag(4, false),
                    .emit = .files,
                }) catch |err| {
                    root.close();
                    return self.rootFileFailure("fs-walk", err, span);
                };
                break :directory .{ .walk = .{ .root = root, .walker = walker } };
            },
            std.posix.S.IFREG => .{ .single = stat },
            else => .closed,
        };
        return share(value);
    }

    fn openWalk(self: *Machine, scratch: std.mem.Allocator, args: HostOperands, result_type: ir.Type, span: u32) (Error || error{ Failed, WithinExpired, ShutdownPending })!Slot {
        const path = try self.hostPath(scratch, args.path(0));
        const stat = switch (hostStat(-1, path, false)) {
            .stat => |value| value,
            .errno => |code| return self.hostFailure("fs-walk", null, code, span),
        };
        const format = stat.mode & std.posix.S.IFMT;
        const directory = format == std.posix.S.IFDIR or (format == std.posix.S.IFLNK and switch (hostStat(-1, path, true)) {
            .stat => |target| target.mode & std.posix.S.IFMT == std.posix.S.IFDIR,
            .errno => false,
        });
        const value: Slot = directory: {
            const entries = try self.heap.create(DirectoryEntries);
            errdefer self.heap.destroy(entries);
            const cursor = try self.heap.create(StreamCursor);
            errdefer self.heap.destroy(cursor);
            const copied = try self.heap.dupe(u8, path);
            const view: ir.types.View = .{ .descs = self.p.types };
            const fields = view.desc(view.desc(directoryStreamType(view, result_type)).stream).record;
            entries.* = .{ .source = .closed, .path = copied, .fields = fields, .stat = args.flag(2, true), .every_kind = true };
            cursor.* = .{ .refs = 1, .origin = span, .source = .{ .directory = entries } };
            break :directory .{ .stream = cursor };
        };
        defer self.release(value);
        value.stream.source.directory.source = if (directory) walk: {
            var root = Root.open(path) catch |err| return self.rootFileFailure("fs-walk", err, span);
            const ignore = args.flag(1, true);
            const walker = file_walk.Walker.init(self.heap, self.host.io, root, path, .{
                .sources = .{ .gitignore = ignore, .fdignore = ignore, .dot_ignore = ignore },
                .hidden = args.flag(3, false),
                .emit = .all,
            }) catch |err| {
                root.close();
                return self.rootFileFailure("fs-walk", err, span);
            };
            break :walk .{ .walk = .{ .root = root, .walker = walker, .pending_root = stat } };
        } else .{ .single = stat };
        return self.directoryValue(result_type, share(value));
    }

    fn closeDirectory(self: *Machine, cursor: *StreamCursor) void {
        const entries = cursor.source.directory;
        switch (entries.source) {
            .children => |handle| _ = std.c.closedir(handle),
            .walk => |*tree| {
                tree.walker.deinit(self.heap, self.host.io);
                tree.root.close();
            },
            .single, .closed => {},
        }
        entries.source = .closed;
        cursor.finished = true;
    }

    fn matchesFileExtension(entries: *const DirectoryEntries, path: []const u8) bool {
        const extensions = entries.extensions orelse return true;
        if (extensions.items.items.len == 0) return true;
        const suffix = std.fs.path.extension(path);
        for (extensions.items.items) |item| {
            const extension = item.str.bytes;
            if (extension.len == 0) {
                if (suffix.len == 0) return true;
            } else if (suffix.len > 1 and std.mem.eql(u8, suffix[1..], extension)) return true;
        }
        return false;
    }

    fn readFileTree(self: *Machine, scratch: std.mem.Allocator, cursor: *StreamCursor) (Error || error{Failed, WithinExpired, ShutdownPending})!Slot {
        const entries = cursor.source.directory;
        switch (entries.source) {
            .single => |stat| {
                self.closeDirectory(cursor);
                return if (matchesFileExtension(entries, entries.path))
                    self.metadataEntry(entries.fields, entries.path, if (entries.stat) stat else null, hostKind(stat.mode, false))
                else
                    .none;
            },
            .walk => |*tree| {
                if (tree.pending_root) |stat| {
                    tree.pending_root = null;
                    return self.metadataEntry(entries.fields, entries.path, if (entries.stat) stat else null, hostKind(stat.mode, false));
                }
                while (true) {
                    try self.checkInputWait();
                    const entry = (tree.walker.next(self.heap, self.host.io) catch |err| {
                        if (err == error.OutOfMemory) return error.OutOfMemory;
                        return self.failureValue(tree.walker.diagnostic.message, "fs-walk", cursor.origin);
                    }) orelse {
                        self.closeDirectory(cursor);
                        return .none;
                    };
                    if (!entries.every_kind and (entry.kind != .file or !matchesFileExtension(entries, entry.name))) continue;
                    const path = try std.fs.path.joinZ(scratch, &.{ entries.path, entry.path });
                    const stat = if (entries.stat) switch (hostStat(-1, path, false)) {
                        .stat => |value| value,
                        .errno => |code| return self.hostFailure("fs-walk", null, code, cursor.origin),
                    } else null;
                    const kind = if (stat) |info| hostKind(info.mode, false) else switch (entry.kind) {
                        .directory => "dir",
                        .file => "file",
                        .sym_link => "symlink",
                        else => "other",
                    };
                    return self.metadataEntry(entries.fields, path, stat, kind);
                }
            },
            .closed, .children => unreachable,
        }
    }

    fn readDirectoryEntry(self: *Machine, scratch: std.mem.Allocator, cursor: *StreamCursor) Error!Slot {
        const entries = cursor.source.directory;
        const handle = entries.source.children;
        while (true) {
            std.c._errno().* = 0;
            const entry = std.c.readdir(handle) orelse {
                const code: std.posix.E = @enumFromInt(std.c._errno().*);
                self.closeDirectory(cursor);
                if (code == .SUCCESS) return .none;
                return self.hostFailure("fs-ls", null, code, cursor.origin);
            };
            const name = std.mem.sliceTo(&entry.name, 0);
            if (std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) continue;
            const separator = if (std.mem.endsWith(u8, entries.path, "/")) "" else "/";
            const path = try std.fmt.allocPrintSentinel(scratch, "{s}{s}{s}", .{ entries.path, separator, name }, 0);
            defer scratch.free(path);
            const stat = if (entries.stat or entry.type == std.c.DT.UNKNOWN) switch (hostStat(-1, path, false)) {
                .stat => |info| info,
                .errno => |code| return self.hostFailure("fs-ls", null, code, cursor.origin),
            } else null;
            const kind = if (stat) |info| hostKind(info.mode, false) else switch (entry.type) {
                std.c.DT.DIR => "dir",
                std.c.DT.REG => "file",
                std.c.DT.LNK => "symlink",
                else => "other",
            };
            return self.metadataEntry(entries.fields, path, if (entries.stat) stat else null, kind);
        }
    }

    /// A path, bytes, or a process's byte stream read to its end in scratch.
    fn archiveSource(self: *Machine, scratch: std.mem.Allocator, operand: Slot) (Error || error{ Failed, WithinExpired, ShutdownPending })!union(enum) { source: archive_list.Source, failure: Slot } {
        switch (operand) {
            .path => |path| return .{ .source = .{ .path = try self.hostPath(scratch, path.bytes) } },
            .bytes => |bytes| return .{ .source = .{ .bytes = bytes.bytes } },
            .stream => |cursor| {
                if (cursor.source != .process_lines) return self.fail(.{ .dynamic_unsupported = .{ .message = "an archive read from a byte stream other than a process's is not supported by zxsh yet", .span = cursor.origin } });
                var contents: std.ArrayList(u8) = .empty;
                while (true) {
                    const item = try self.nextProcessLine(cursor);
                    switch (item) {
                        .none => break,
                        .bytes => |chunk| {
                            defer self.release(item);
                            try contents.appendSlice(scratch, chunk.bytes);
                        },
                        else => return .{ .failure = item },
                    }
                }
                return .{ .source = .{ .stream = contents.items } };
            },
            else => unreachable,
        }
    }

    fn archiveList(self: *Machine, scratch: std.mem.Allocator, args: HostOperands, result_type: ir.Type, span: u32) (Error || error{ Failed, WithinExpired, ShutdownPending })!Slot {
        const view: ir.types.View = .{ .descs = self.p.types };
        const typed = view.desc(result_type).typed_result;
        const source: archive_list.Source = switch (try self.archiveSource(scratch, args.get(0).?)) {
            .source => |found| found,
            .failure => |failure| return failure,
        };
        const format: archive_list.Format = @enumFromInt(args.get(1).?.tag.ordinal);
        const codec: archive_list.Compression = if (args.get(2)) |value| @enumFromInt(value.tag.ordinal) else .auto;
        const members: []const []const u8 = if (args.get(3)) |list| members: {
            const names = try scratch.alloc([]const u8, list.list.items.items.len);
            for (names, list.list.items.items) |*name, item| name.* = item.path.bytes;
            break :members names;
        } else &.{};
        var limits: archive_list.Limits = .{ .canceled = archiveCanceled };
        inline for (.{ "total_output", "entry_output", "entries" }, 4..) |field, index| {
            if (try self.archiveCount(args.get(index), "archive.list", span)) |count| @field(limits, field) = count;
        }
        const entries = try self.heap.create(ArchiveEntries);
        errdefer self.heap.destroy(entries);
        const record = view.desc(typed.item).stream;
        entries.* = .{ .listing = undefined, .fields = view.desc(record).record, .kind = view.desc(record).record[3].ty, .failure = typed.failure, .format = format };
        entries.listing.open(self.heap, source, format, codec, members, limits) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Failed => {
                defer self.heap.destroy(entries);
                defer entries.listing.deinit();
                return self.archiveFailure(entries);
            },
        };
        errdefer entries.listing.deinit();
        if (source == .stream) {
            defer self.heap.destroy(entries);
            defer entries.listing.deinit();
            const records = try self.newList(&.{}, 0);
            var own_records = true;
            defer if (own_records) self.release(.{ .list = records });
            while (true) {
                const meta = entries.listing.next() catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    error.Failed => return self.archiveFailure(entries),
                } orelse break;
                const entry = try self.archiveRecord(entries, meta);
                errdefer self.release(entry);
                try records.items.append(self.heap, entry);
            }
            const snapshot = try self.heap.create(StreamCursor);
            snapshot.* = .{ .refs = 1, .origin = span, .source = .{ .directory_snapshot = .{ .entries = records } } };
            own_records = false;
            return self.successValue(.{ .stream = snapshot });
        }
        const cursor = try self.heap.create(StreamCursor);
        cursor.* = .{ .refs = 1, .origin = span, .source = .{ .archive = entries } };
        return self.successValue(.{ .stream = cursor });
    }

    fn archiveExtract(self: *Machine, scratch: std.mem.Allocator, args: HostOperands, result_type: ir.Type, beneath: ?Root, span: u32) (Error || error{ Failed, WithinExpired, ShutdownPending })!Slot {
        const operation = if (beneath == null) "archive.extract" else "FsRoot.extract";
        const view: ir.types.View = .{ .descs = self.p.types };
        const o: usize = @intFromBool(beneath != null);
        const format: archive_list.Format = @enumFromInt(args.get(o + 2).?.tag.ordinal);
        var request: archive_extract.Request = .{
            .source = switch (try self.archiveSource(scratch, args.get(o).?)) {
                .source => |found| found,
                .failure => |failure| return failure,
            },
            .dest = if (beneath == null) try self.hostPath(scratch, args.path(o + 1)) else args.path(o + 1),
            .beneath = if (beneath) |root| root.fd else null,
            .format = format,
            .limits = .{ .canceled = archiveCanceled },
        };
        if (args.get(o + 3)) |value| request.compression = @enumFromInt(value.tag.ordinal);
        if (args.get(o + 4)) |list| {
            const names = try scratch.alloc([]const u8, list.list.items.items.len);
            for (names, list.list.items.items) |*name, item| name.* = item.path.bytes;
            request.members = names;
        }
        if (try self.archiveCount(args.get(o + 5), operation, span)) |count| request.strip_components = std.math.cast(usize, count) orelse return self.netAbort("type-error", "{s} strip_components is too large", .{operation}, span);
        if (args.get(o + 6)) |value| request.collision = @enumFromInt(value.tag.ordinal);
        if (args.get(o + 7)) |value| request.links = @enumFromInt(value.tag.ordinal);
        if (args.get(o + 8)) |value| request.special = @enumFromInt(value.tag.ordinal);
        if (args.get(o + 9)) |value| request.modes = @enumFromInt(value.tag.ordinal);
        if (args.get(o + 10)) |value| request.ownership = @enumFromInt(value.tag.ordinal);
        inline for (.{ "total_output", "entry_output", "entries" }, 11..) |field, index| {
            if (try self.archiveCount(args.get(o + index), operation, span)) |count| @field(request.limits, field) = count;
        }
        const failure = try archive_extract.extract(self.heap, scratch, request) orelse return self.successValue(.unit);
        return self.archiveError(.{ .kind = failure.kind, .message = failure.message, .errno = failure.errno, .entry = failure.entry, .offset = failure.offset }, view.desc(result_type).typed_result.failure, format);
    }

    /// The listing's failure as an ArchiveError. Its fields carry the
    /// archive's own message; a propagated failure shows the variant too.
    fn archiveFailure(self: *Machine, entries: *ArchiveEntries) Error!Slot {
        const failure = entries.listing.failure;
        if (failure.errno) |code| {
            const text = try osErrorMessage(self.heap, code);
            defer self.heap.free(text);
            var named = failure;
            named.message = text;
            return self.archiveError(named, entries.failure, entries.format);
        }
        return self.archiveError(failure, entries.failure, entries.format);
    }

    /// An ArchiveError. Its message field holds the archive's own message;
    /// the error itself shows "Kind: message" and the offset, as
    /// archive_codec's failures do. errno selects the facets of an Open or Io
    /// failure.
    fn archiveError(self: *Machine, failure: archive_list.Failure, family_type: ir.Type, format: archive_list.Format) Error!Slot {
        const view: ir.types.View = .{ .descs = self.p.types };
        const family = view.desc(family_type).error_family;
        const shown = try std.fmt.allocPrint(self.heap, "{s}: {s}", .{ @tagName(failure.kind), failure.message });
        const display = if (failure.offset) |offset| with_offset: {
            defer self.heap.free(shown);
            break :with_offset try std.fmt.allocPrint(self.heap, "{s} (offset {d})", .{ shown, offset });
        } else shown;
        const contextual = try self.ownStr(display);
        errdefer self.release(contextual);
        const text = try self.ownStr(try self.heap.dupe(u8, failure.message));
        errdefer self.release(text);
        const format_type = view.present(family.variants[0].fields[1].ty);
        const entry: Slot = if (failure.entry) |bytes| .{ .path = (try self.ownStr(try self.heap.dupe(u8, bytes))).str } else .none;
        errdefer self.release(entry);
        const fields = try self.heap.dupe(Slot, &.{ text, .{ .tag = .{ .declaration = format_type, .ordinal = @intFromEnum(format) } }, entry, if (failure.offset) |offset| .{ .int = @intCast(offset) } else .none });
        errdefer self.heap.free(fields);
        const value = try self.heap.create(TypedError);
        value.* = .{ .refs = 1, .family = family_type, .variant = @intFromEnum(failure.kind), .fields = fields, .contextual_message = contextual.str };
        defer self.release(.{ .typed_error = value });
        const result = try self.heap.create(ResultFailure);
        errdefer self.heap.destroy(result);
        result.* = try self.typedErrorFailure(value);
        if (failure.kind == .Open or failure.kind == .Io) {
            result.facets = .empty;
            if (failure.errno == .NOENT) result.facets.insert(.not_found);
        }
        result.plan_shutdown = failure.kind == .Canceled;
        return .{ .result_fail = result };
    }

    fn nextArchiveEntry(self: *Machine, cursor: *StreamCursor) (Error || error{Failed})!Slot {
        const entries = cursor.source.archive;
        if (cursor.finished or cursor.remaining == 0) return .none;
        const meta = entries.listing.next() catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Failed => {
                cursor.finished = true;
                const failure = entries.listing.failure;
                const message = if (failure.errno) |code| try osErrorMessage(self.arena, code) else failure.message;
                const shown = if (failure.offset) |offset|
                    try std.fmt.allocPrint(self.arena, "{s}: {s} (offset {d})", .{ @tagName(failure.kind), message, offset })
                else
                    try std.fmt.allocPrint(self.arena, "{s}: {s}", .{ @tagName(failure.kind), message });
                const kind = try std.fmt.allocPrint(self.arena, "ArchiveError.{s}", .{@tagName(failure.kind)});
                return self.fail(.{ .adapter_error = .{ .kind = kind, .message = shown, .span = cursor.origin } });
            },
        } orelse {
            cursor.finished = true;
            return .none;
        };
        if (cursor.remaining) |*remaining| remaining.* -= 1;
        return self.archiveRecord(entries, meta);
    }

    fn archiveRecord(self: *Machine, entries: *const ArchiveEntries, meta: archive_list.Meta) Error!Slot {
        const uint = struct {
            fn of(value: anytype) Slot {
                return if (value) |number| .{ .int = @intCast(number) } else .none;
            }
        }.of;
        const values = try self.heap.alloc(Slot, 10);
        @memset(values, .none);
        errdefer {
            for (values) |value| self.release(value);
            self.heap.free(values);
        }
        values[0] = uint(if (meta.device) |device| device[0] else null);
        values[1] = uint(if (meta.device) |device| device[1] else null);
        values[2] = uint(meta.gid);
        values[3] = .{ .tag = .{ .declaration = entries.kind, .ordinal = @intFromEnum(meta.kind) } };
        if (meta.link) |link| values[4] = .{ .path = (try self.ownStr(try self.heap.dupe(u8, link))).str };
        values[5] = uint(meta.mode);
        values[6] = if (meta.modified) |seconds| .{ .int = seconds } else .none;
        values[7] = .{ .path = (try self.ownStr(try self.heap.dupe(u8, meta.name))).str };
        values[8] = uint(meta.size);
        values[9] = uint(meta.uid);
        const record = try self.heap.create(RecordObj);
        record.* = .{ .refs = 1, .names = entries.fields, .values = values };
        return .{ .record = record };
    }

    fn bytesWriteAt(self: *Machine, scratch: std.mem.Allocator, args: HostOperands, span: u32) Error!Slot {
        const kind = "bytes-write-at";
        const offset = args.int(1);
        if (offset < 0) return self.failureValue("offset cannot be negative", kind, span);
        const regular = args.flag(4, false);
        const fd = switch (hostOpen(try self.hostPath(scratch, args.path(0)), .{ .ACCMODE = .WRONLY, .CREAT = args.flag(3, false), .NOFOLLOW = true, .NONBLOCK = regular, .CLOEXEC = true }, 0o666)) {
            .fd => |fd| fd,
            .errno => |code| return self.hostFailure(kind, null, code, span),
        };
        defer _ = std.c.close(fd);
        if (regular) switch (hostStat(fd, null, false)) {
            .stat => |stat| if (stat.mode & std.posix.S.IFMT != std.posix.S.IFREG) return self.hostFailure(kind, null, host_unsupported, span),
            .errno => |code| return self.hostFailure(kind, null, code, span),
        };
        const sought = std.posix.errno(std.c.lseek(fd, offset, std.c.SEEK.SET));
        if (sought != .SUCCESS) return self.hostFailure(kind, null, sought, span);
        const data = args.get(2).?.bytes.bytes;
        var written: usize = 0;
        while (written < data.len) {
            const count = std.c.write(fd, data[written..].ptr, data.len - written);
            const code = std.posix.errno(count);
            if (code == .INTR) continue;
            if (code != .SUCCESS) return self.hostFailure(kind, null, code, span);
            if (count == 0) return self.failureValue("failed to write whole buffer", kind, span);
            written += @intCast(count);
        }
        return self.successValue(.{ .int = @intCast(data.len) });
    }

    fn nextDirectoryEntry(self: *Machine, cursor: *StreamCursor, span: u32) (Error || error{Failed, WithinExpired, ShutdownPending})!Slot {
        if (cursor.finished or cursor.remaining == 0) {
            if (cursor.source == .directory) self.closeDirectory(cursor);
            return .none;
        }
        const value = if (cursor.source == .directory) direct: {
            try self.checkInputWait();
            var buffer = std.heap.ArenaAllocator.init(self.heap);
            defer buffer.deinit();
            const scratch = buffer.allocator();
            break :direct switch (cursor.source.directory.source) {
                .children => try self.readDirectoryEntry(scratch, cursor),
                .single, .walk => try self.readFileTree(scratch, cursor),
                .closed => .none,
            };
        } else snapshot: {
            const snapshot = &cursor.source.directory_snapshot;
            if (snapshot.next == snapshot.entries.items.items.len) {
                cursor.finished = true;
                return .none;
            }
            const entry = share(snapshot.entries.items.items[snapshot.next]);
            snapshot.next += 1;
            break :snapshot entry;
        };
        if (value == .result_fail) {
            const failure_span = if (cursor.source.directory.source == .walk) cursor.origin else span;
            self.closeDirectory(cursor);
            return self.failDirectory(value, failure_span);
        }
        if (value != .none) if (cursor.remaining) |*remaining| {
            remaining.* -= 1;
        };
        return value;
    }

    fn failDirectory(self: *Machine, value: Slot, span: u32) (Error || error{Failed}) {
        defer self.release(value);
        const message = try self.arena.dupe(u8, value.result_fail.detail.text.bytes);
        return self.fail(.{ .adapter_error = .{ .kind = value.result_fail.kindName(), .message = message, .span = span } });
    }

    fn nextFileLine(self: *Machine, cursor: *StreamCursor, span: u32) (Error || error{Failed})!Slot {
        if (cursor.finished or cursor.remaining == 0) {
            self.closeFileLines(cursor);
            return .none;
        }
        const file = &cursor.source.file_lines.reader;
        const reader = &file.interface;
        var line = std.Io.Writer.Allocating.init(self.heap);
        defer line.deinit();
        _ = reader.streamDelimiterEnding(&line.writer, '\n') catch |err| switch (err) {
            error.WriteFailed => return error.OutOfMemory,
            error.ReadFailed => {
                self.closeFileLines(cursor);
                if (file.err.? == error.Canceled) return error.Canceled;
                const detail = try fileErrorDetail(self.arena, file.err.?);
                const message = detail.message;
                return self.fail(.{ .adapter_error = .{ .kind = "fs-read", .message = message, .span = span } });
            },
        };
        if (reader.bufferedLen() != 0) {
            reader.toss(1);
            if (std.mem.endsWith(u8, line.written(), "\r")) line.writer.end -= 1;
        } else {
            self.closeFileLines(cursor);
            if (line.written().len == 0) return .none;
        }
        if (!cursor.source.file_lines.binary and !std.unicode.utf8ValidateSlice(line.written())) {
            self.closeFileLines(cursor);
            return self.fail(.{ .adapter_error = .{ .kind = "invalid-utf8", .message = "stream did not contain valid UTF-8", .span = span } });
        }
        if (cursor.remaining) |*remaining| remaining.* -= 1;
        const value = try self.ownStr(try line.toOwnedSlice());
        return if (cursor.source.file_lines.binary) .{ .bytes = value.str } else value;
    }

    fn machineDepthFailure(self: *Machine, span: u32) error{Failed} {
        return self.fail(.{ .runtime_error = .{
            .kind = "stack-overflow",
            .message = std.fmt.comptimePrint("more than {d} frame machines are open", .{max_machine_depth}),
            .span = span,
        } });
    }

    fn resumeStream(self: *Machine, stream: *StreamCursor, ret_slot: u32, span: u32, close_action: ?usize, machine_depth: u32) Error!void {
        const state = &stream.source.producer;
        try self.cleanups.ensureUnusedCapacity(self.heap, state.cleanups.items.len);
        try self.newFrame(state.function, ret_slot, span);
        const producer = &self.frames.items[self.frames.items.len - 1];
        if (state.pc != 0) _ = self.cleanups.pop();
        producer.stream = stream;
        producer.machine_depth = machine_depth;
        producer.stream_close_action = close_action;
        producer.pc = state.pc;
        @memcpy(self.slotsOf(producer.*), state.slots);
        @memset(state.slots, .none);
        self.swapSuspendedEnvironments(state.cleanups.items, .resuming);
        self.cleanups.appendSliceAssumeCapacity(state.cleanups.items);
        state.cleanups.clearRetainingCapacity();
    }

    fn swapSuspendedEnvironments(self: *Machine, cleanups: []const Cleanup, direction: enum { suspending, resuming }) void {
        const state = self.host.environment orelse return;
        var index: usize = 0;
        while (index < cleanups.len) : (index += 1) {
            const position = if (direction == .suspending) cleanups.len - 1 - index else index;
            const saved = switch (cleanups[position]) {
                .environment => |saved| saved,
                else => continue,
            };
            const active = state.current;
            const depth = state.parallel_depth;
            state.current = saved.previous;
            state.parallel_depth = saved.parallel_depth;
            saved.previous = active;
            saved.parallel_depth = depth;
        }
    }

    fn checkContextExit(self: *Machine, index: usize, span: u32) Error!void {
        const job = &self.unwinds.items[index];
        const frame = self.frames.items[job.owner];
        const slots = self.slotsOf(frame);
        const escape = switch (job.mode) {
            .fatal, .recovered => |failure| cleanupCarriesResource(failure),
            .convert => |conversion| cleanupCarriesResource(conversion.failure),
            .action_failure => |action| cleanupCarriesResource(action.failure),
            .captured_result => frame.recovery != null and carriesResource(slots[frame.recovery.?.slot]),
            .returned => |value| carriesResource(value) or (value != .result_fail and job.failure != null and cleanupCarriesResource(job.failure.?)),
            .scope => |leave| if (job.failure) |failure| cleanupCarriesResource(failure) else leave.value != ir.none and carriesResource(slots[leave.value]),
            .halt, .exit => job.failure != null and cleanupCarriesResource(job.failure.?),
            .timed_out => false,
        };
        if (!escape) return;
        const failing = job.mode != .returned and job.mode != .scope and job.mode != .captured_result;
        const pull = if (failing and frame.stream != null and frame.pc != 0) self.p.code[self.p.functions[frame.func].code.start + frame.pc - 1] else null;
        const delegated = if (pull) |delegation| delegation.op == .stream_next and delegation.d == ir.stream_delegate_pull and delegation.c != 0 else false;
        const location = if (delegated) pull.?.c - 1 else if (frame.call_span != ir.none) frame.call_span else if (frame.recovery) |scope| if (scope.span != ir.none) scope.span + 1 else span else span;
        const message = if (delegated) "a delegated resource-bearing error cannot escape a context" else "a live producer or host handle cannot escape a restored context";
        self.failure = .{ .runtime_error = .{ .kind = "context-scope-escape", .message = message, .span = location } };
        const fatal = try self.captureFailure();
        if (job.failure) |failure| self.releaseCapturedPayload(failure);
        switch (job.mode) {
            .returned => |v| self.release(v),
            .fatal, .recovered => |failure| self.releaseCapturedPayload(failure),
            .convert => |conversion| self.releaseCapturedPayload(conversion.failure),
            .action_failure => |action| self.releaseCapturedPayload(action.failure),
            else => {},
        }
        job.* = .{ .owner = job.owner, .base = frame.cleanup_base, .mode = .{ .fatal = fatal } };
    }

    fn transferFailureHosts(self: *Machine, failure: CleanupFailure, parent: usize) Error!void {
        if (failure.result) |result| try self.transferHosts(.{ .result_fail = result }, parent);
        if (failure.recoverable) |captured| {
            if (captured.typed) |typed| try self.transferHosts(.{ .typed_error = typed }, parent);
            if (captured.annotations) |notes| if (notes.cause) |cause| try self.transferHosts(cause, parent);
        }
    }

    fn transferLeavingHosts(self: *Machine, job: Unwind, parent: usize) Error!void {
        const frame = self.frames.items[job.owner];
        switch (job.mode) {
            .returned => |value| {
                if (value != .result_fail) if (job.failure) |failure| return self.transferFailureHosts(failure, parent);
                try self.transferHosts(value, parent);
            },
            .scope => |leave| {
                if (job.failure) |failure| return self.transferFailureHosts(failure, parent);
                if (leave.value != ir.none) try self.transferHosts(self.slotsOf(frame)[leave.value], parent);
            },
            .fatal, .recovered => |failure| try self.transferFailureHosts(failure, parent),
            .action_failure => |action| try self.transferFailureHosts(action.failure, parent),
            .convert => |conversion| try self.transferFailureHosts(conversion.failure, parent),
            .captured_result => try self.transferHosts(self.slotsOf(frame)[frame.recovery.?.slot], parent),
            .halt, .exit, .timed_out => {},
        }
    }

    fn drive(self: *Machine) (Error || error{Failed})!u8 {
        while (true) {
            if (self.unwinds.items.len != 0 and !self.unwinds.items[self.unwinds.items.len - 1].active) {
                const index = self.unwinds.items.len - 1;
                const job = self.unwinds.items[index];
                var done = self.cleanups.items.len == job.base;
                if (!done) {
                    if (!job.scope_prepared) {
                        if (self.owned_hosts != 0) {
                            if (self.scopeBefore(self.cleanups.items.len)) |owner| if (owner >= job.base) {
                                if (self.scopeBefore(owner)) |parent| try self.transferLeavingHosts(job, parent);
                                self.releaseActivities(&self.cleanups.items[owner].scope);
                            };
                        }
                        self.unwinds.items[index].scope_prepared = true;
                    }
                    if (self.owned_hosts != 0 and self.cleanups.items[self.cleanups.items.len - 1] == .scope and job.failure != null) {
                        if (self.scopeBefore(self.cleanups.items.len - 1)) |parent| try self.transferLeavingHosts(job, parent);
                    }
                    const item = self.cleanups.pop().?;
                    switch (item) {
                        .context => |span| try self.checkContextExit(index, span),
                        .within => {
                            const deadline = self.deadlines.pop().?;
                            try self.checkContextExit(index, deadline.scope.?.span);
                        },
                        .resource => |resource| {
                            defer self.release(resource.value);
                            const result = try self.closeResource(resource.value, resource.span);
                            defer self.release(result);
                            if (result == .result_fail) try self.recordReleaseFailure(index, result.result_fail, resource.span);
                        },
                        .environment => |saved| self.restoreEnvironment(saved),
                        .parallel_item => self.releaseCleanup(item),
                        .cwd => |saved| self.restoreCwd(saved),
                        .tempdir => |scoped| {
                            const span = scoped.span;
                            if (try self.removeTempdir(scoped)) |failure| {
                                defer self.release(failure);
                                try self.recordReleaseFailure(index, failure.result_fail, span + 1);
                            }
                        },
                        .scope => {
                            self.unwinds.items[index].scope_prepared = false;
                            self.releaseCleanup(item);
                            if (job.mode == .scope) done = true;
                        },
                        .action, .error_action => |pc| if (item == .action or self.exitsWithError(job)) {
                            const code = self.p.functions[self.frames.items[job.owner].func].code.start;
                            const registration = self.p.code[code + pc];
                            if (registration.d != ir.none) self.unwinds.items[index].action_temps = .{ .start = registration.d, .len = self.p.code[code + registration.b].a - registration.d };
                            self.unwinds.items[index].active = true;
                            self.unwinds.items[index].cleanup = true;
                            self.unwinds.items[index].saved_pc = self.frames.items[job.owner].pc;
                            self.unwinds.items[index].action_base = self.cleanups.items.len;
                            self.frames.items[job.owner].pc = registration.a;
                        },
                        .stream => |stream| {
                            var owned = true;
                            errdefer if (owned) self.release(.{ .stream = stream });
                            if (stream.source == .file_lines) self.closeFileLines(stream);
                            if (stream.source == .process_lines) self.closeProcessLines(stream);
                            if (stream.source == .directory) self.closeDirectory(stream);
                            if (stream.source == .directory_snapshot or stream.source == .archive or stream.source == .foreign) stream.finished = true;
                            if (stream.finished or stream.source.producer.pc == 0) {
                                self.release(.{ .stream = stream });
                                owned = false;
                            } else {
                                const machine_depth = self.frames.items[job.owner].machine_depth +
                                    @intFromBool(!stream.source.producer.delegated);
                                if (machine_depth > max_machine_depth) return self.machineDepthFailure(stream.origin);
                                self.unwinds.items[index].active = true;
                                self.unwinds.items[index].saved_pc = self.frames.items[job.owner].pc;
                                self.unwinds.items[index].action_base = self.cleanups.items.len;
                                try self.resumeStream(stream, ir.none, ir.none, index, machine_depth);
                                owned = false;
                                const producer = self.frames.items[self.frames.items.len - 1];
                                try self.beginUnwind(.{ .returned = .none }, producer.cleanup_base);
                            }
                        },
                    }
                    if (!done) continue;
                }
                _ = self.unwinds.pop();
                switch (job.mode) {
                    .scope => |leave| {
                        if (job.failure) |failure| {
                            if (leave.result != ir.none) if (failure.result) |result| {
                                const frame = self.frames.items[job.owner];
                                self.store(&self.slotsOf(frame)[leave.result], share(.{ .result_fail = result }));
                                self.releaseCapturedPayload(failure);
                                continue;
                            };
                            const owner = self.frames.items.len - 1;
                            const inside_action = if (self.activeAction()) |action| self.unwinds.items[action].owner == owner else false;
                            const frame = self.frames.items[owner];
                            const function = self.p.functions[frame.func];
                            const expired = if (self.host.scripts) |scripts| if (scripts.clock) |clock| clock.expired.load(.acquire) else false else false;
                            const recovered = if (frame.recovery) |recovery| failure.recoverable != null and self.catchesImplicitFailure(frame, recovery, failure.failure) else false;
                            if (!expired and !inside_action and !recovered and function.worker_slots == null and function.kind == .proc and (frame.completes_as_result or self.p.types[@intFromEnum(function.ret)] == .result)) {
                                try self.beginUnwind(.{ .convert = .{ .failure = failure } }, frame.cleanup_base);
                            } else try self.beginFailure(failure);
                        }
                    },
                    .returned => |value| {
                        var owned = true;
                        errdefer if (owned) self.release(value);
                        const frame = self.frames.items[self.frames.items.len - 1];
                        if (job.failure) |failure| {
                            const expired = if (self.host.scripts) |scripts| if (scripts.clock) |clock| clock.expired.load(.acquire) else false else false;
                            if (expired) {
                                self.release(value);
                                owned = false;
                                try self.beginFailure(failure);
                                continue;
                            }
                            if (frame.stream_close_action) |action| {
                                try self.returnResult(frame, value);
                                owned = false;
                                var closed = failure;
                                closed.from_stream_close = true;
                                try self.addCleanupFailure(action, closed);
                                continue;
                            }
                            if (value == .result_fail and (self.returnsResult(frame) or self.p.functions[frame.func].worker_slots != null)) {
                                try self.host.err.writeAll(failure.secondary);
                                self.releaseCapturedPayload(failure);
                                try self.returnResult(frame, value);
                                owned = false;
                                if (self.frames.items.len == 0) return 0;
                                continue;
                            }
                            self.release(value);
                            owned = false;
                            const function = self.p.functions[frame.func];
                            if (function.worker_slots == null and function.kind == .proc and self.p.types[@intFromEnum(function.ret)] == .result) {
                                try self.beginUnwind(.{ .convert = .{ .failure = failure } }, frame.cleanup_base);
                            } else try self.beginFailure(failure);
                        } else {
                            try self.returnResult(frame, value);
                            owned = false;
                            if (self.frames.items.len == 0) return self.shutdown_exit orelse 0;
                        }
                    },
                    .convert => |conversion| {
                        errdefer self.releaseCapturedPayload(conversion.failure);
                        if (job.failure) |secondary| {
                            try self.host.err.writeAll(secondary.secondary);
                            self.releaseCapturedPayload(secondary);
                        }
                        const failure = conversion.failure;
                        const result = if (conversion.observed) |observed|
                            try self.capturedResult(observed)
                        else if (failure.result) |own|
                            share(.{ .result_fail = own }).result_fail
                        else cleanup: {
                            const result = try self.arena.create(ResultFailure);
                            result.* = .{
                                .detail = .fromText(failure.identity),
                                .kind = .cleanup,
                                .cleanup_rendered = failure.rendered orelse try self.renderCapturedWorkerFault(failure.failure.worker_fault),
                            };
                            break :cleanup result;
                        };
                        const frame = self.frames.items[self.frames.items.len - 1];
                        self.returnResult(frame, .{ .result_fail = result }) catch |err| {
                            self.release(.{ .result_fail = result });
                            return err;
                        };
                        self.releaseCapturedPayload(conversion.failure);
                    },
                    .fatal => |failure| {
                        if (job.failure) |secondary| {
                            try self.host.err.writeAll(secondary.secondary);
                            self.releaseCapturedPayload(secondary);
                        }
                        if (self.frames.items[job.owner].stream) |stream| stream.finished = true;
                        self.popFrame();
                        if (self.frames.items.len == 0) {
                            self.releaseCapturedPayload(failure);
                            self.failure = failure.failure;
                            self.failure_rendered = failure.rendered;
                            self.failure_secondary = failure.secondary;
                            self.failure_identity = failure.identity;
                            return error.Failed;
                        }
                        try self.routeFailure(failure);
                    },
                    .recovered => |failure| {
                        errdefer self.releaseCapturedPayload(failure);
                        if (job.failure) |secondary| {
                            try self.host.err.writeAll(secondary.secondary);
                            self.releaseCapturedPayload(secondary);
                        }
                        const result = try self.capturedResult(failure.recoverable.?);
                        self.releaseCapturedPayload(failure);
                        const frame = &self.frames.items[job.owner];
                        const recovery = frame.recovery.?;
                        self.store(&self.slotsOf(frame.*)[recovery.slot], .{ .result_fail = result });
                        frame.pc = recovery.end;
                    },
                    .timed_out => |scope| {
                        if (job.failure) |secondary| {
                            try self.host.err.writeAll(secondary.secondary);
                            self.releaseCapturedPayload(secondary);
                        }
                        if (scope == null or job.owner != scope.?.owner) {
                            self.popFrame();
                            if (self.frames.items.len == 0) {
                                self.parallel_worker.?.canceled = true;
                                return 0;
                            }
                            try self.unwindWithin(scope);
                        } else {
                            const frame = &self.frames.items[job.owner];
                            const seconds = scope.?.millis % 1000 == 0;
                            var buffer: [80]u8 = undefined;
                            const message = std.fmt.bufPrint(&buffer, "the block did not finish within {d}{s}", .{ if (seconds) scope.?.millis / 1000 else scope.?.millis, if (seconds) "s" else "ms" }) catch unreachable;
                            const failure = try self.failureValue(message, "timeout", scope.?.span);
                            failure.result_fail.origin = null;
                            failure.result_fail.facets.insert(.timeout);
                            self.store(&self.slotsOf(frame.*)[scope.?.slot], failure);
                            frame.pc = scope.?.end;
                            self.outer_recoveries.shrinkRetainingCapacity(scope.?.recovery_depth);
                            frame.recovery = scope.?.recovery;
                        }
                    },
                    .captured_result => {
                        if (job.failure) |secondary| {
                            try self.host.err.writeAll(secondary.secondary);
                            self.releaseCapturedPayload(secondary);
                        }
                        const frame = &self.frames.items[job.owner];
                        frame.pc = frame.recovery.?.end;
                    },
                    .action_failure => |context| {
                        if (job.failure) |secondary| {
                            try self.host.err.writeAll(secondary.secondary);
                            self.releaseCapturedPayload(secondary);
                        }
                        const action = self.unwinds.items[context.target];
                        if (job.owner > action.owner) {
                            self.popFrame();
                            const owner = self.frames.items.len - 1;
                            const base = if (owner == action.owner) action.action_base else self.frames.items[owner].cleanup_base;
                            try self.beginUnwind(.{ .action_failure = context }, base);
                        } else {
                            self.finishAction(context.target);
                            try self.addCleanupFailure(context.target, context.failure);
                        }
                    },
                    .halt, .exit => |status| {
                        if (job.failure) |secondary| {
                            try self.host.err.writeAll(secondary.secondary);
                            self.releaseCapturedPayload(secondary);
                        }
                        const stream = if (self.hook_frame == self.frames.items.len) self.interrupted_stream else null;
                        const cleanup_hook = self.hook_in_cleanup and self.hook_frame == self.frames.items.len;
                        self.popFrame();
                        if (cleanup_hook) {
                            self.shutdown_exit = status;
                            continue;
                        }
                        if (stream) |origin| {
                            self.interrupted_stream = null;
                            try self.beginFailure(try self.captureFailureSignal(origin));
                            continue;
                        }
                        if (self.frames.items.len == 0) return if (job.mode == .halt) self.shutdown_exit orelse status else status;
                        const frame = self.frames.items[self.frames.items.len - 1];
                        try self.beginUnwind(.{ .exit = status }, frame.cleanup_base);
                    },
                }
                continue;
            }
            const event = self.step() catch |err| switch (err) {
                error.ShutdownPending => continue,
                error.WithinExpired => {
                    try self.unwindWithin(self.nearestWithin().?.scope);
                    continue;
                },
                error.Failed => {
                    if (self.nearestWithin()) |scope| if (deadlineReached(self.host.io, scope.when)) {
                        if (self.failure) |failure| if (failure == .result_failure) self.release(.{ .result_fail = failure.result_failure });
                        self.failure = null;
                        try self.unwindWithin(scope.scope);
                        continue;
                    };
                    try self.beginFailure(try self.captureFailure());
                    continue;
                },
                else => |other| return other,
            };
            switch (event) {
                .next => {},
                .scope => |leave| {
                    const frame = self.frames.items[self.frames.items.len - 1];
                    try self.beginUnwind(.{ .scope = leave }, frame.cleanup_base);
                },
                .returned => |value| {
                    var owned = true;
                    errdefer if (owned) self.release(value);
                    const frame = self.frames.items[self.frames.items.len - 1];
                    if (value == .result_fail) if (self.activeAction()) |action_index| {
                        const action = self.unwinds.items[action_index];
                        if (action.owner == self.frames.items.len - 1) {
                            const failure = try self.cleanupResultFailure(value.result_fail, self.frames.items[action.owner].call_span);
                            self.release(value);
                            owned = false;
                            try self.beginUnwind(.{ .action_failure = .{ .target = action_index, .failure = failure } }, action.action_base);
                            continue;
                        }
                    };
                    var cleanup_base = frame.cleanup_base;
                    if (value == .result_ok and value.result_ok != null and value.result_ok.?.value == .stream) {
                        const stream = value.result_ok.?.value.stream;
                        if (self.frames.items.len < 2 or !self.promoteStreamCleanup(stream, cleanup_base)) {
                            return self.fail(.{ .runtime_error = .{ .kind = "invalid-stream-ownership", .message = "returned stream has no transferable cleanup", .span = frame.call_span } });
                        }
                        cleanup_base += 1;
                        self.frames.items[self.frames.items.len - 1].cleanup_base = cleanup_base;
                    }
                    try self.beginUnwind(.{ .returned = value }, cleanup_base);
                    owned = false;
                },
                .halt => |status| {
                    const frame = self.frames.items[self.frames.items.len - 1];
                    try self.beginUnwind(.{ .halt = status }, frame.cleanup_base);
                },
                .exit => |exit| {
                    if (self.hook_in_cleanup) {
                        const hook_index = self.hook_frame.? - 1;
                        var kept = self.unwinds.items.len;
                        while (kept > 0 and self.unwinds.items[kept - 1].owner >= hook_index) {
                            kept -= 1;
                            const old = self.unwinds.items[kept];
                            if (old.mode == .returned) self.release(old.mode.returned);
                        }
                        self.unwinds.shrinkRetainingCapacity(kept);
                        const frame = self.frames.items[self.frames.items.len - 1];
                        try self.beginUnwind(.{ .exit = exit.status }, frame.cleanup_base);
                        continue;
                    }
                    const primary = for (self.unwinds.items) |old| {
                        if (old.failure != null or old.mode == .exit or old.mode == .fatal or old.mode == .recovered or old.mode == .convert or old.mode == .action_failure or (old.mode == .returned and old.mode.returned == .result_fail)) break true;
                    } else false;
                    if (primary and self.activeAction() != null) {
                        const message = try std.fmt.allocPrint(self.arena, "script aborted with status {d}", .{exit.status});
                        const secondary = try self.cleanupDiagnostic(null, "abort", message, exit.span);
                        try self.beginFailure(.{ .failure = .{ .abort = .{ .status = exit.status, .span = exit.span } }, .rendered = secondary, .secondary = secondary, .identity = message });
                    } else {
                        for (self.unwinds.items) |old| if (old.mode == .returned) self.release(old.mode.returned);
                        self.unwinds.clearRetainingCapacity();
                        const frame = self.frames.items[self.frames.items.len - 1];
                        try self.beginUnwind(.{ .exit = exit.status }, frame.cleanup_base);
                    }
                },
                .action_end => |span| {
                    const action = self.activeAction() orelse return self.fail(.{ .null_unwrapped = .{ .span = span } });
                    if (self.unwinds.items[action].owner + 1 != self.frames.items.len) return self.fail(.{ .null_unwrapped = .{ .span = span } });
                    self.finishAction(action);
                },
                .yielded => |value| {
                    errdefer self.release(value);
                    const frame = self.frames.items[self.frames.items.len - 1];
                    const stream = frame.stream.?;
                    if (self.owned_hosts != 0) if (self.scopeBefore(frame.cleanup_base)) |caller| try self.transferHosts(value, caller);
                    try stream.source.producer.cleanups.appendSlice(self.heap, self.cleanups.items[frame.cleanup_base..]);
                    self.cleanups.shrinkRetainingCapacity(frame.cleanup_base);
                    self.swapSuspendedEnvironments(stream.source.producer.cleanups.items, .suspending);
                    _ = self.frames.pop();
                    stream.source.producer.pc = frame.pc;
                    @memcpy(stream.source.producer.slots, self.slotsOf(frame));
                    self.stack.shrinkRetainingCapacity(frame.base);
                    const caller = self.frames.items[self.frames.items.len - 1];
                    self.store(&self.slotsOf(caller)[frame.ret_slot], value);
                },
            }
        }
    }

    fn nearestWithin(self: *Machine) ?Deadline {
        if (self.deadlines.items.len == 0 and self.inherited_deadline == null) return null;
        const action = self.activeAction();
        var nearest: ?Deadline = null;
        if (action == null) if (self.inherited_deadline) |when| {
            nearest = .{ .when = when, .scope = null };
        };
        for (self.deadlines.items) |scope| {
            if (scope.scope.?.action == action and (nearest == null or scope.when.compare(.lt, nearest.?.when))) nearest = scope;
        }
        return nearest;
    }

    fn unwindWithin(self: *Machine, scope: ?Within) Error!void {
        const owner = self.frames.items.len - 1;
        const base = if (scope != null and scope.?.owner == owner) scope.?.base else self.frames.items[owner].cleanup_base;
        try self.beginUnwind(.{ .timed_out = scope }, base);
    }

    fn unwindingDeadline(self: *const Machine) bool {
        for (self.unwinds.items) |job| if (job.mode == .timed_out) return true;
        return false;
    }

    fn checkWithin(self: *Machine) error{WithinExpired}!void {
        if (self.nearestWithin()) |scope| if (deadlineReached(self.host.io, scope.when)) return error.WithinExpired;
    }

    fn sleepDuration(self: *Machine, millis: u64, span: u32) error{Failed, WithinExpired}!void {
        if (millis == 0) return;
        const io = self.host.io;
        const delay: std.Io.Clock.Duration = .{
            .raw = .fromNanoseconds(@as(i96, millis) * std.time.ns_per_ms),
            .clock = .awake,
        };
        var wake = std.Io.Clock.Timestamp.now(io, .awake).addDuration(delay);
        const frame = &self.frames.items[self.frames.items.len - 1];
        if (self.sleep_resume) |resume_at| if (resume_at.frame == self.frames.items.len and resume_at.pc + 1 == frame.pc) {
            wake = resume_at.wake;
        };
        self.sleep_resume = null;
        if (self.nearestWithin()) |scope| if (scope.when.compare(.lt, wake)) { wake = scope.when; };
        const test_clock = if (self.host.scripts) |scripts| scripts.clock else null;
        if (test_clock) |clock| {
            switch (clock.deadline()) {
                .deadline => |deadline| if (deadline.compare(.lt, wake)) { wake = deadline; },
                .none => {},
                .duration => unreachable,
            }
        }
        while (true) {
            if (self.shutdownRequested() or (self.hook_frame != null and !self.hook_escalated and shutdown.escalation.load(.acquire) != 0)) return;
            if (self.hook_frame != null) self.forwardOverdueHook();
            if (self.cleanupShutdownPending() and self.pendingHook() != null and !self.propagatingInterruptedPlan()) {
                frame.pc -= 1;
                self.sleep_resume = .{ .frame = self.frames.items.len, .pc = frame.pc, .wake = wake };
                return;
            }
            const next = earlierDeadline(io, timeoutDeadline(io, 10), .{ .deadline = wake }).deadline;
            next.wait(io) catch return self.fail(.{ .runtime_error = .{ .kind = "canceled", .message = "retry delay was canceled", .span = span } });
            try self.checkWorkerStop();
            if (next.compare(.eq, wake)) break;
        }
        try self.checkWithin();
        // The exact wake time can precede the supervisor's next poll.
        if (test_clock) |clock| {
            if (clock.supervised and !clock.expired.load(.acquire) and clock.elapsed(io)) {
                clock.expired.store(true, .release);
            }
        }
        try self.checkTestDeadline();
    }

    fn checkTestDeadline(self: *Machine) error{Failed}!void {
        const scripts = self.host.scripts orelse return;
        const clock = scripts.clock orelse return;
        if (clock.supervised and !clock.expired.load(.acquire)) return;
        if (!clock.expired.load(.acquire) and !clock.elapsed(self.host.io)) return;
        if (clock.expired.load(.acquire) and self.test_cancel_delivered and !clock.elapsed(self.host.io)) return;
        self.test_cancel_delivered = true;
        return self.failTestDeadline(clock);
    }

    fn failTestDeadline(self: *Machine, clock: *TestClock) error{Failed} {
        clock.expired.store(true, .release);
        if (self.parallel_worker) |worker| return self.fail(.{ .dynamic_unsupported = .{ .message = "test timed out", .span = worker.stage.span } });
        return self.fail(.{ .test_stop = .{ .skip = false, .message = "test timed out" } });
    }

    fn checkWorkerStop(self: *Machine) error{Failed}!void {
        const worker = self.parallel_worker orelse return;
        if (worker.canceled or !worker.stage.stop.canceled.load(.acquire)) return;
        worker.canceled = true;
        const call_span = self.frames.items[self.frames.items.len - 1].call_span;
        return self.fail(.{ .runtime_error = .{ .kind = "canceled", .message = "the parallel stage that started this worker was stopped", .span = if (call_span != ir.none) call_span else worker.stage.span } });
    }

    fn forwardOverdueHook(self: *Machine) void {
        if (!deadlineReached(self.host.io, self.hook_deadline) and shutdown.escalation.load(.acquire) == 0) return;
        var cursor = self.live_handles.first;
        while (cursor) |node| : (cursor = node.next) {
            const handle: *ProcessHandle = @alignCast(@fieldParentPtr("node", node));
            if (!handle.hook_owned) Relay.relay(&handle.relay, handle.child.?.status);
        }
        cursor = self.live_process_lines.first;
        while (cursor) |node| : (cursor = node.next) {
            const lines: *ProcessLines = @alignCast(@fieldParentPtr("node", node));
            if (!lines.hook_owned) Relay.relay(&lines.relay, lines.child.?.status);
        }
    }

    fn swapHookCaptures(self: *Machine, signal: ir.HookSignal) void {
        const hook = self.signal_hooks[@intFromEnum(signal)].?;
        const captures = self.p.functions[hook.target].captures;
        for (self.p.captures[captures.start..captures.end()], hook.captures) |index, *slot| std.mem.swap(Slot, &self.globals[index], slot);
    }

    fn shutdownRequested(self: *const Machine) bool {
        return !self.shutdown_handled and self.parallel_worker == null and shutdown.requested() and !self.unwindingDeadline() and !self.inCleanup();
    }

    fn cleanupShutdownPending(self: *const Machine) bool {
        return !self.shutdown_handled and self.parallel_worker == null and shutdown.requested() and !self.unwindingDeadline() and self.inCleanup();
    }

    fn startHook(self: *Machine, signal: ir.HookSignal) Error!void {
        const hook = self.signal_hooks[@intFromEnum(signal)].?;
        try self.newFrame(hook.target, ir.none, hook.span);
        self.running_hook = signal;
        self.hook_deadline = timeoutDeadline(self.host.io, 150);
        self.swapHookCaptures(signal);
        self.hook_frame = self.frames.items.len;
    }

    fn pendingHook(self: *const Machine) ?ir.HookSignal {
        if (self.parallel_worker != null or self.shutdown_handled or self.unwindingDeadline()) return null;
        const signal: ir.HookSignal = switch (shutdown.primary.load(.acquire)) {
            @intFromEnum(std.posix.SIG.INT) => .interrupt,
            @intFromEnum(std.posix.SIG.TERM) => .terminate,
            else => return null,
        };
        return if (self.signal_hooks[@intFromEnum(signal)] != null) signal else null;
    }

    fn propagatingInterruptedPlan(self: *Machine) bool {
        return self.propagatingFailure(true);
    }

    fn propagatingFailure(self: *Machine, interrupted_plan: bool) bool {
        for (self.unwinds.items) |job| {
            if (job.mode == .returned) {
                const value = job.mode.returned;
                if (value == .result_fail and (!interrupted_plan or value.result_fail.plan_shutdown)) return true;
            }
        }
        const frame = self.frames.items[self.frames.items.len - 1];
        const code = self.p.functions[frame.func].code;
        if (frame.pc >= code.len) return false;
        const next = self.p.code[code.start + frame.pc];
        const operand = switch (next.op) {
            .result_propagate => next.a,
            .result_unwrap, .result_value => next.b,
            else => return false,
        };
        const value = self.slotsOf(frame)[operand];
        return value == .result_fail and (!interrupted_plan or value.result_fail.plan_shutdown);
    }

    fn shutdownSpan(self: *const Machine) u32 {
        var frames = std.mem.reverseIterator(self.frames.items);
        while (frames.next()) |frame| {
            const code = self.p.functions[frame.func].code;
            var instructions = std.mem.reverseIterator(self.p.code[code.start..][0..frame.pc]);
            while (instructions.next()) |inst| {
                if (inst.span == ir.none) continue;
                if (inst.op == .process_call) switch (@as(ir.ProcessCall, @enumFromInt(inst.c))) {
                    .kill, .kill_group, .wait_timeout, .wait_any, .wait_ready => return inst.span + 1,
                    else => {},
                };
                return inst.span;
            }
            if (frame.call_span != ir.none) return frame.call_span;
        }
        return 0;
    }

    fn step(self: *Machine) (Error || error{Failed, WithinExpired, ShutdownPending})!Step {
        const event = try self.runInstructions();
        if (event != .returned or self.hook_frame != self.frames.items.len) return event;
        const value = event.returned;
        defer self.release(value);
        const frame = self.frames.items[self.frames.items.len - 1];
        if (value == .result_fail) {
            const prior = value.result_fail;
            const inst = self.p.code[self.p.functions[frame.func].code.start + frame.pc - 1];
            const site = if (inst.span == ir.none) frame.call_span else inst.span;
            const failure = try self.propagatedFailure(prior, site, null);
            failure.origin = prior.origin orelse site;
            failure.payload_span = frame.call_span;
            return self.fail(.{ .result_failure = failure });
        }
        return .{ .exit = .{ .status = 3, .span = frame.call_span } };
    }

    fn runInstructions(self: *Machine) (Error || error{Failed, WithinExpired, ShutdownPending})!Step {
        while (true) {
            if (self.shutdownRequested() and !self.propagatingInterruptedPlan()) {
                try self.checkWithin();
                const pending = self.pendingHook();
                self.shutdown_handled = true;
                if (pending) |signal| {
                    try self.startHook(signal);
                    continue;
                }
                const span = self.shutdownSpan();
                if (self.live_handles.first != null or self.live_process_lines.first != null) {
                    self.stopLiveHandles();
                    self.closeLiveProcessLines();
                    return self.fail(try self.signalFailure(shutdown.primary.load(.acquire), span));
                }
                return .{ .exit = .{ .status = 3, .span = span } };
            }
            if (self.cleanupShutdownPending() and !self.propagatingInterruptedPlan()) {
                const pending = self.pendingHook();
                self.shutdown_handled = true;
                if (pending) |signal| {
                    self.shutdown_exit = 3;
                    try self.startHook(signal);
                    self.hook_in_cleanup = true;
                    continue;
                }
                if (self.live_handles.first != null or self.live_process_lines.first != null) {
                    self.stopLiveHandles();
                    self.closeLiveProcessLines();
                    return self.fail(try self.signalFailure(shutdown.primary.load(.acquire), self.shutdownSpan()));
                }
                self.shutdown_exit = 3;
            }
            if (self.shutdown_exit) |status| if (self.hook_frame == null and !self.inCleanup() and !self.propagatingFailure(false)) {
                self.shutdown_exit = null;
                return .{ .exit = .{ .status = status, .span = self.shutdownSpan() } };
            };
            if (self.hook_frame != null) {
                self.forwardOverdueHook();
                if (!self.hook_escalated and shutdown.escalation.load(.acquire) != 0) {
                    self.hook_escalated = true;
                    return .{ .exit = .{ .status = 3, .span = self.frames.items[self.frames.items.len - 1].call_span } };
                }
            }
            try self.checkWorkerStop();
            const frame = &self.frames.items[self.frames.items.len - 1];
            const f = self.p.functions[frame.func];
            const inst = self.p.code[f.code.start + frame.pc];
            if (inst.checkpoint or inst.op == .scope_enter or inst.op == .stream_next or (inst.op == .jump and inst.a <= frame.pc)) try self.checkWithin();
            frame.pc += 1;
            const s = self.slotsOf(frame.*);
            switch (inst.op) {
                .register_hook => {
                    const captures = self.p.functions[inst.b].captures;
                    const saved = try self.arena.alloc(Slot, captures.len);
                    for (self.p.captures[captures.start..captures.end()], saved) |index, *slot| slot.* = share(self.globals[index]);
                    if (self.signal_hooks[inst.a]) |previous| for (previous.captures) |value| self.release(value);
                    self.signal_hooks[inst.a] = .{ .target = inst.b, .span = inst.span, .captures = saved };
                },
                .cli_call => try self.cliCall(s, inst, self.p.slot_types[f.slots.start + inst.a]),
                .cli_present => s[inst.a] = .{ .boolean = self.cli_values[inst.b] != .missing },
                .cli_selected => s[inst.a] = .{ .boolean = self.cli_selected == inst.b },
                .cli_validate => {
                    const param = self.p.cli.?[inst.b];
                    const minimum = param.minimum.?;
                    const invalid = if (param.item != null) for (s[inst.a].list.items.items) |item| {
                        if (item.int < minimum) break true;
                    } else false else s[inst.a].int < minimum;
                    if (invalid) {
                        const entry = self.p.cli_entries[self.cli_selected];
                        try cli.reportMinimum(self.arena, param, entry, self.p.cli.?[entry.params.start..entry.params.end()], self.host.source.path, self.host.err);
                        return .{ .halt = 2 };
                    }
                },
                .cli_value => {
                    const value = self.cli_values[inst.b];
                    const ty = self.p.cli.?[inst.b].ty;
                    const slot: Slot = switch (value) {
                        .missing => if (self.p.cli.?[inst.b].item != null) .{ .list = try self.newList(&.{}, 0) } else switch (ty) {
                            .str => .{ .str = .{ .bytes = "", .obj = null } },
                            .path => .{ .path = .{ .bytes = "", .obj = null } },
                            .int, .uint => .{ .int = 0 },
                            .duration => .{ .duration = 0 },
                            .bool => .{ .boolean = false },
                            else => unreachable,
                        },
                        .text => |text| if (ty == .path) .{ .path = .{ .bytes = text, .obj = null } } else .{ .str = .{ .bytes = text, .obj = null } },
                        .list => |items| blk: {
                            const list = try self.newList(&.{}, items.len);
                            for (items) |item| {
                                const element: Slot = switch (item) {
                                    .text => |text| if (self.p.cli.?[inst.b].item.? == .path) .{ .path = .{ .bytes = text, .obj = null } } else .{ .str = .{ .bytes = text, .obj = null } },
                                    .int => |number| .{ .int = number },
                                    .boolean => |boolean| .{ .boolean = boolean },
                                    .missing, .list, .duration => unreachable,
                                };
                                list.items.appendAssumeCapacity(element);
                            }
                            break :blk .{ .list = list };
                        },
                        .int => |number| .{ .int = number },
                        .duration => |number| .{ .duration = number },
                        .boolean => |boolean| .{ .boolean = boolean },
                    };
                    self.store(&s[inst.a], slot);
                },
                .enum_new => {
                    const sources = self.operands(inst.c);
                    const payload = try self.newList(&.{}, sources.len);
                    for (sources) |operand| payload.items.appendAssumeCapacity(share(s[operand]));
                    self.store(&s[inst.a], .{ .tag = .{ .declaration = self.p.slot_types[f.slots.start + inst.a], .ordinal = @intCast(inst.b), .payload = payload } });
                },
                .enum_is => self.store(&s[inst.a], .{ .boolean = s[inst.b].tag.ordinal == inst.c }),
                .enum_field => {
                    const value = s[inst.b].tag;
                    if (value.ordinal != inst.c or value.payload == null) return self.fail(.{ .rendered = "zxsh internal error: enum field projection used the wrong variant\n" });
                    self.store(&s[inst.a], share(value.payload.?.items.items[inst.d]));
                },
                .match_no_arm => return self.fail(.{ .runtime_error = .{ .kind = "match-no-arm", .message = "match did not match any arm", .span = inst.span } }),
                .const_int => {
                    const ty = self.p.slot_types[f.slots.start + inst.a];
                    const view: ir.types.View = .{ .descs = self.p.types };
                    const integer = self.p.ints[inst.b];
                    const value: Slot = if (view.desc(ty) == .enumeration)
                        .{ .tag = .{ .declaration = ty, .ordinal = integer } }
                    else
                        .{ .int = integer };
                    self.store(&s[inst.a], value);
                },
                .const_float => s[inst.a] = .{ .float = @bitCast(self.p.ints[inst.b]) },
                .const_unsigned => {
                    const value: u64 = @bitCast(self.p.ints[inst.b]);
                    s[inst.a] = if (self.p.slot_types[f.slots.start + inst.a] == .duration) .{ .duration = value } else .{ .int = @intCast(value) };
                },
                .require_uint => {
                    if (s[inst.b].int < 0) return self.fail(.{ .uint_conversion = .{ .span = if (inst.c == ir.none or (inst.d == ir.constraint_caller_span and frame.call_span != ir.none)) frame.call_span else inst.span, .mode = inst.c } });
                    s[inst.a] = s[inst.b];
                },
                .require_uint_schema => {
                    if (s[inst.b].int < 0) {
                        if (inst.c == 3) return self.fail(.{ .membership_key = inst.span });
                        if (inst.c != 0) return self.propagateOrdinary(.schema, "schema check failed: expected UInt, found Int", inst.span);
                        return self.fail(.{ .uint_schema = inst.span });
                    }
                    s[inst.a] = s[inst.b];
                },
                .require_uint_list => {
                    for (s[inst.b].list.items.items) |value| if (value != .none and value.int < 0) return self.fail(.{ .uint_list = .{ .span = inst.span, .optional = inst.c == 1 } });
                    self.store(&s[inst.a], share(s[inst.b]));
                },
                .require_uint_record => {
                    const wanted = self.p.slot_types[f.slots.start + inst.a];
                    const input = self.p.slot_types[f.slots.start + inst.b];
                    if (!self.uintRecordHolds(s[inst.b], input, wanted, 0)) return self.fail(.{ .uint_record = .{ .span = if (inst.c == ir.none or (inst.d == ir.constraint_caller_span and frame.call_span != ir.none)) frame.call_span else inst.span, .message = inst.c } });
                    self.store(&s[inst.a], share(s[inst.b]));
                },
                .const_str => {
                    const text: Str = .{ .bytes = self.p.strings[inst.b], .obj = null };
                    const slot_type = self.p.slot_types[f.slots.start + inst.a];
                    self.store(&s[inst.a], switch (slot_type) {
                        .path, .rel_path => .{ .path = text },
                        .bytes => .{ .bytes = text },
                        .regex => .{ .regex = text },
                        else => .{ .str = text },
                    });
                },
                .glob_literal => self.store(&s[inst.a], try self.expandGlobLiteral(self.p.strings[inst.b], inst.span)),
                .regex_matches, .regex_captures => {
                    const result = try self.regexSearch(if (inst.op == .regex_matches) .matches else .captures, s[inst.b].regex.bytes, s[inst.c].str.bytes, inst.span);
                    self.store(&s[inst.a], result);
                },
                .const_unit => self.store(&s[inst.a], .unit),
                .const_function_ref => self.store(&s[inst.a], .{ .function_ref = inst.b }),
                .const_pure_handle => self.store(&s[inst.a], .{ .pure_handle = inst.b }),
                .const_closed_callable => {
                    const value: Slot = if (self.p.functions[inst.b].kind == .proc) .{ .proc_handle = inst.b } else .{ .pure_handle = inst.b };
                    self.store(&s[inst.a], value);
                },
                .const_proc_handle => self.store(&s[inst.a], .{ .proc_handle = inst.b }),
                .bytes_from_text => {
                    const shared = share(s[inst.b]);
                    self.store(&s[inst.a], .{ .bytes = shared.str });
                },
                .bytes_from_ints => {
                    const items = s[inst.b].list.items.items;
                    const value: Slot = conversion: {
                        const data = try self.heap.alloc(u8, items.len);
                        for (items, data) |item, *byte| {
                            byte.* = std.math.cast(u8, item.int) orelse {
                                self.heap.free(data);
                                break :conversion try self.failureValue("byte values must be between 0 and 255", "bytes-from-ints", inst.span);
                            };
                        }
                        const buffer = try self.ownStr(data);
                        break :conversion try self.successValue(.{ .bytes = buffer.str });
                    };
                    self.store(&s[inst.a], value);
                },
                .bytes_unpack_be => {
                    const bytes = s[inst.b].bytes.bytes;
                    const width = s[inst.c].int;
                    const offset = if (inst.d == ir.none) 0 else s[inst.d].int;
                    const value: Slot = unpack: {
                        if (offset < 0) break :unpack try self.failureValue("offset cannot be negative", "bytes-unpack", inst.span);
                        if (width != 1 and width != 2 and width != 4 and width != 8) break :unpack try self.failureValue("width must be 1, 2, 4, or 8", "bytes-unpack", inst.span);
                        const start: usize = @intCast(offset);
                        const count: usize = @intCast(width);
                        if (start > bytes.len or count > bytes.len - start) break :unpack try self.failureValue("requested integer extends past end of byte data", "bytes-unpack", inst.span);
                        var number: u64 = 0;
                        for (bytes[start..][0..count]) |byte| number = (number << 8) | byte;
                        break :unpack try self.successValue(.{ .int = @bitCast(number) });
                    };
                    self.store(&s[inst.a], value);
                },
                .bytes_utf8 => {
                    const bytes = s[inst.b].bytes.bytes;
                    if (!std.unicode.utf8ValidateSlice(bytes)) {
                        const message = try std.fmt.allocPrint(self.arena, "byte data is not valid UTF-8 at byte {d}", .{invalidUtf8Offset(bytes)});
                        if (inst.d != ir.none) {
                            const result = try self.failureValue(message, "invalid-utf8", inst.span);
                            defer self.release(result);
                            const returns_result = inst.d == 2 and self.returnsResult(frame.*);
                            const call: ?ResultCall = if (returns_result and (f.kind == .proc or f.kind == .pure)) .{ .func = frame.func, .span = frame.call_span } else null;
                            const failure = try self.propagatedFailure(result.result_fail, inst.span, call);
                            if (returns_result) return self.returnPropagatedResult(failure, frame.cleanup_base);
                            return self.fail(.{ .result_failure = failure });
                        }
                        self.store(&s[inst.a], try self.failureValue(message, "invalid-utf8", inst.span));
                    } else {
                        const text: Slot = .{ .str = share(s[inst.b]).bytes };
                        self.store(&s[inst.a], if (inst.d != ir.none) text else try self.successValue(text));
                    }
                },
                .str_parse_int, .str_parse_uint => {
                    const text = s[inst.b].str.bytes;
                    const trimmed = trimWhitespace(text);
                    const kind: ResultFailureKind = if (inst.op == .str_parse_int) .parse_int else .parse_uint;
                    const decimal = inst.c == ir.parse_decimal;
                    const number = (if (decimal) parseDecimalDigits(text) else if (kind == .parse_int) parseSignedInteger(self.heap, trimmed) else parseUnsignedDecimal(trimmed)) catch |err| {
                        if (err == error.OutOfMemory) return error.OutOfMemory;
                        const signed = trimmed.len != 0 and (trimmed[0] == '+' or trimmed[0] == '-');
                        const specific: ?[]const u8 = if (decimal) null else if (err == error.ExpectedDigits) "expected integer" else if (kind == .parse_uint and signed) "expected unsigned integer" else null;
                        if (inst.span != ir.none and (f.worker_slots == null or frame.recovery != null)) {
                            const message = specific orelse try allocNumberError(self.arena, kind, text);
                            return self.propagateOrdinary(kind, message, inst.span);
                        }
                        const message = if (specific) |bytes| Slot{ .str = .{ .bytes = bytes, .obj = null } } else try self.ownStr(try allocNumberError(self.heap, kind, text));
                        errdefer self.release(message);
                        const failure = try self.heap.create(ResultFailure);
                        failure.* = .{ .kind = kind, .detail = .{ .text = message.str }, .refs = 1 };
                        if (inst.span != ir.none) {
                            defer self.release(.{ .result_fail = failure });
                            const propagated = try self.propagatedFailure(failure, inst.span, null);
                            self.parallel_worker.?.transferred = true;
                            self.parallel_worker.?.propagated = true;
                            return self.returnPropagatedResult(propagated, frame.cleanup_base);
                        }
                        self.store(&s[inst.a], .{ .result_fail = failure });
                        continue;
                    };
                    const value: Slot = .{ .int = number };
                    self.store(&s[inst.a], if (inst.span == ir.none) try self.successValue(value) else value);
                },
                .any_require => {
                    const wanted = self.p.slot_types[f.slots.start + inst.a];
                    const view: ir.types.View = .{ .descs = self.p.types };
                    const destination_desc = view.desc(wanted);
                    const returns_result = destination_desc == .result;
                    const schema_type = if (returns_result) destination_desc.result else wanted;
                    if (schema_type == .pure_handle and s[inst.b] == .function_ref and s[inst.b].function_ref == 0) {
                        return self.fail(.{ .dynamic_unsupported = .{ .message = "a Pure handle without a concrete signature is not supported by zxsh yet", .span = inst.span } });
                    }
                    var path: SchemaPath = .{};
                    var replacement: ?Slot = null;
                    defer if (replacement) |value| self.release(value);
                    if (try self.checkSchema(s[inst.b], schema_type, &path, 0, &replacement)) |failure| {
                        const message = try failure.render(self.arena, view);
                        if (!returns_result) return self.propagateOrdinary(.schema, message, inst.span);
                        self.store(&s[inst.a], try self.failureValue(message, "schema", inst.span));
                    } else {
                        const value = share(replacement orelse s[inst.b]);
                        self.store(&s[inst.a], if (returns_result) try self.successValue(value) else value);
                    }
                },
                .bytes_base64 => {
                    const bytes = s[inst.b].bytes.bytes;
                    const buffer = try self.heap.alloc(u8, std.base64.standard.Encoder.calcSize(bytes.len));
                    _ = std.base64.standard.Encoder.encode(buffer, bytes);
                    self.store(&s[inst.a], try self.ownStr(buffer));
                },
                .str_byte_len => s[inst.a] = .{ .int = @intCast(textBytes(s[inst.b]).len) },
                .str_count_chars => s[inst.a] = .{ .int = @intCast(@import("source.zig").scalarCount(s[inst.b].str.bytes)) },
                .str_count_lines => {
                    const bytes = textBytes(s[inst.b]);
                    var count: i64 = 0;
                    for (bytes) |byte| if (byte == '\n') { count += 1; };
                    if (bytes.len != 0 and bytes[bytes.len - 1] != '\n') count += 1;
                    s[inst.a] = .{ .int = count };
                },
                .str_lines, .text_lines => {
                    const bytes = textBytes(s[inst.b]);
                    const list = try self.newList(&.{}, 0);
                    errdefer self.release(.{ .list = list });
                    var start: usize = 0;
                    while (start < bytes.len) {
                        const end = std.mem.indexOfScalarPos(u8, bytes, start, '\n') orelse bytes.len;
                        const trim_cr = end < bytes.len or inst.op == .text_lines or s[inst.b] == .bytes;
                        const line_end = if (trim_cr and end > start and bytes[end - 1] == '\r') end - 1 else end;
                        const text = try self.ownStr(try self.heap.dupe(u8, bytes[start..line_end]));
                        errdefer self.release(text);
                        try list.items.append(self.heap, if (s[inst.b] == .bytes) .{ .bytes = text.str } else text);
                        start = if (end < bytes.len) end + 1 else end;
                    }
                    self.store(&s[inst.a], .{ .list = list });
                },
                .json_lines => self.store(&s[inst.a], try self.parseJsonLines(s[inst.b].str.bytes, inst.span)),
                .json_encode => self.store(&s[inst.a], try self.encodeJson(s[inst.b], s[inst.c].boolean, inst.span)),
                .json_decode => self.store(&s[inst.a], try self.decodeJson(s[inst.b].str.bytes, inst.span)),
                .json_get => self.store(&s[inst.a], try self.jsonPathGet(s[inst.b], s[inst.c].list.items.items, if (inst.d == ir.none) null else s[inst.d])),
                .json_edit => self.store(&s[inst.a], try self.editJson(s[inst.b], s[inst.c].list.items.items, if (inst.d == ir.none) null else s[inst.d], inst.span)),
                .bytes_chunks => self.store(&s[inst.a], try self.bytesChunks(textBytes(s[inst.b]), s[inst.c].int, inst.span)),
                .int_float => s[inst.a] = .{ .float = @floatFromInt(s[inst.b].int) },
                .float_pow => s[inst.a] = .{ .float = std.math.pow(f64, s[inst.b].float, s[inst.c].float) },
                .float_ceil => {
                    self.store(&s[inst.a], try self.floatToInt(@ceil(s[inst.b].float), inst.span));
                },
                .str_parse_float => {
                    const text = s[inst.b].str.bytes;
                    const trimmed = trimWhitespace(text);
                    const cleaned = if (std.mem.indexOfScalar(u8, trimmed, '_') != null)
                        try std.mem.replaceOwned(u8, self.heap, trimmed, "_", "") else trimmed;
                    defer if (cleaned.ptr != trimmed.ptr) self.heap.free(cleaned);
                    const value = parseDecimalFloat(cleaned);
                    const result = if (value) |number| try self.successValue(.{ .float = number })
                        else if (cleaned.len == 0) try self.failureValue("expected number", "parse-float", inst.span)
                        else invalid: {
                            const message = try std.fmt.allocPrint(self.heap, "invalid float `{s}`", .{text});
                            defer self.heap.free(message);
                            break :invalid try self.failureValue(message, "parse-float", inst.span);
                        };
                    self.store(&s[inst.a], result);
                },
                .float_atan2 => s[inst.a] = .{ .float = std.math.atan2(s[inst.b].float, s[inst.c].float) },
                .int_bitset => {
                    const value = s[inst.b].int;
                    const mask = s[inst.c].int;
                    // The pinned XSH pure-function route uses signed bitwise operations.
                    if (f.kind != .pure and (value < 0 or mask < 0)) return self.fail(.{ .runtime_error = .{
                        .kind = "integer-bitset",
                        .message = "bitset methods require non-negative Int operands",
                        .span = inst.span,
                    } });
                    const operation: ir.IntBitset = @enumFromInt(inst.d);
                    self.store(&s[inst.a], .{ .int = switch (operation) {
                        .bit_and => value & mask,
                        .bit_or => value | mask,
                        .clear_bits => value & ~mask,
                    } });
                },
                .float_format_number => {
                    const args = self.operands(inst.c);
                    const precision: i64 = if (args[1] == ir.none) 6 else s[args[1]].int;
                    const value = try self.formatNumber(s[inst.b].float, textBytes(s[args[0]]), precision, inst.span);
                    self.store(&s[inst.a], value);
                },
                .str_transform => {
                    const op: ir.TextTransform = @enumFromInt(inst.d);
                    const input = textBytes(s[inst.b]);
                    const args = self.operands(inst.c);
                    if (op == .count_words) {
                        var count: i64 = 0;
                        var in_word = false;
                        var offset: usize = 0;
                        while (offset < input.len) {
                            const scalar = unicode_text.xsh.scalarAt(input, offset);
                            offset += scalar.len;
                            if (unicode_text.unicode.isWhiteSpace(scalar.cp)) {
                                in_word = false;
                            } else if (!in_word) {
                                count += 1;
                                in_word = true;
                            }
                        }
                        s[inst.a] = .{ .int = count };
                    } else {
                        var output: std.ArrayList(u8) = .empty;
                        defer output.deinit(self.heap);
                        if (op == .reverse) {
                            var end = input.len;
                            while (end > 0) {
                                var start = end - 1;
                                while (start > 0 and input[start] & 0xc0 == 0x80) : (start -= 1) {}
                                try output.appendSlice(self.heap, input[start..end]);
                                end = start;
                            }
                        } else {
                            const first = if (args[0] == ir.none) "" else textBytes(s[args[0]]);
                            const second = if (op == .translate) textBytes(s[args[1]]) else "";
                            var offset: usize = 0;
                            var previous: ?u21 = null;
                            while (offset < input.len) {
                                const scalar = unicode_text.xsh.scalarAt(input, offset);
                                const chunk = input[offset .. offset + scalar.len];
                                offset += scalar.len;
                                const position = scalarPosition(first, scalar.cp);
                                switch (op) {
                                    .translate => if (position) |index| {
                                        if (scalarSlice(second, index)) |replacement| try output.appendSlice(self.heap, replacement);
                                    } else try output.appendSlice(self.heap, chunk),
                                    .delete => if (position == null) try output.appendSlice(self.heap, chunk),
                                    .squeeze => if (previous == null or previous.? != scalar.cp or (first.len != 0 and position == null)) {
                                        try output.appendSlice(self.heap, chunk);
                                        previous = scalar.cp;
                                    },
                                    else => unreachable,
                                }
                            }
                        }
                        self.store(&s[inst.a], try self.ownStr(try output.toOwnedSlice(self.heap)));
                    }
                },
                .str_fields, .str_wrap => {
                    const input = textBytes(s[inst.b]);
                    const width: usize = if (inst.op == .str_wrap) width: {
                        const value = s[inst.c].int;
                        if (value <= 0) return self.fail(.{ .runtime_error = .{ .kind = "text-wrap", .message = "width must be positive", .span = inst.span } });
                        break :width std.math.cast(usize, value) orelse std.math.maxInt(usize);
                    } else 0;
                    const list = try self.newList(&.{}, 0);
                    errdefer self.release(.{ .list = list });
                    if (inst.op == .str_fields) {
                        const delimiter = if (inst.c == ir.none) "" else textBytes(s[inst.c]);
                        const fields = try unicode_text.xsh.fields(self.heap, input, delimiter, .{});
                        defer self.heap.free(fields);
                        for (fields) |field| try self.appendString(list, field);
                    } else {
                        const lines = unicode_text.xsh.wrap(self.heap, input, width, .{}) catch |err| switch (err) {
                            error.OutOfMemory => return error.OutOfMemory,
                            error.NonPositiveWidth => unreachable,
                        };
                        defer {
                            for (lines) |line| self.heap.free(line);
                            self.heap.free(lines);
                        }
                        for (lines) |line| try self.appendString(list, line);
                    }
                    self.store(&s[inst.a], .{ .list = list });
                },
                .str_split => {
                    const args = self.operands(inst.c);
                    const input = textBytes(s[inst.b]);
                    const separator = textBytes(s[args[0]]);
                    const limit: i64 = if (args[1] == ir.none) -1 else s[args[1]].int;
                    const list = try self.newList(&.{}, 0);
                    errdefer self.release(.{ .list = list });
                    var start: usize = 0;
                    var count: u64 = 0;
                    if (separator.len == 0) {
                        while (start < input.len and (limit < 0 or count < @as(u64, @intCast(limit)))) {
                            var end = start + 1;
                            while (end < input.len and input[end] & 0xc0 == 0x80) : (end += 1) {}
                            try self.appendString(list, input[start..end]);
                            start = end;
                            count += 1;
                        }
                        if (start < input.len or limit == 0) try self.appendString(list, input[start..]);
                    } else {
                        while (limit < 0 or count < @as(u64, @intCast(limit))) {
                            const end = std.mem.indexOfPos(u8, input, start, separator) orelse break;
                            try self.appendString(list, input[start..end]);
                            start = end + separator.len;
                            count += 1;
                        }
                        try self.appendString(list, input[start..]);
                    }
                    self.store(&s[inst.a], .{ .list = list });
                },
                .bytes_get => {
                    const bytes = s[inst.b].bytes.bytes;
                    const index = s[inst.c].int;
                    if (index < 0 or index >= bytes.len) return self.fail(.{ .index = .{ .index = index, .span = inst.span } });
                    self.store(&s[inst.a], .{ .int = bytes[@intCast(index)] });
                },
                .str_scalar_at => {
                    const input = s[inst.b].str;
                    const index = s[inst.c].int;
                    if (index < 0 or index >= input.bytes.len) return self.fail(.{ .index = .{ .index = index, .span = inst.span } });
                    const offset: usize = @intCast(index);
                    const scalar = unicode_text.xsh.scalarAt(input.bytes, offset);
                    if (scalar.len == 1 and input.bytes[offset] >= 0x80) return self.fail(.{ .index = .{ .index = index, .span = inst.span } });
                    const retained = share(s[inst.b]).str;
                    self.store(&s[inst.a], .{ .str = .{ .bytes = input.bytes[offset .. offset + scalar.len], .obj = retained.obj } });
                },
                .str_byte_at => {
                    const bytes = textBytes(s[inst.b]);
                    const index = s[inst.c].int;
                    s[inst.a] = if (index >= 0 and @as(u64, @intCast(index)) < bytes.len) .{ .int = bytes[@intCast(index)] } else .none;
                },
                .str_byte_slice, .bytes_slice => {
                    const length = if (inst.d == ir.none) null else s[inst.d].int;
                    self.store(&s[inst.a], try self.byteSlice(s[inst.b], s[inst.c].int, length, inst.span));
                },
                .str_starts_with => s[inst.a] = .{ .boolean = std.mem.startsWith(u8, textBytes(s[inst.b]), textBytes(s[inst.c])) },
                .str_ends_with => s[inst.a] = .{ .boolean = std.mem.endsWith(u8, textBytes(s[inst.b]), textBytes(s[inst.c])) },
                .str_find => {
                    const args = self.operands(inst.c);
                    const receiver = s[inst.b].str.bytes;
                    const needle = s[args[0]].str.bytes;
                    const start_value = if (args[1] == ir.none) 0 else s[args[1]].int;
                    s[inst.a] = found: {
                        const start = std.math.cast(usize, start_value) orelse break :found .none;
                        if (start > receiver.len) break :found .none;
                        const offset = std.mem.indexOf(u8, receiver[start..], needle) orelse break :found .none;
                        break :found .{ .int = std.math.cast(i64, start + offset) orelse break :found .none };
                    };
                },
                .str_replace => {
                    const args = self.operands(inst.c);
                    const input = textBytes(s[inst.b]);
                    const from = textBytes(s[args[0]]);
                    const with = textBytes(s[args[1]]);
                    var result: std.ArrayList(u8) = .empty;
                    defer result.deinit(self.heap);
                    if (from.len == 0) {
                        try result.appendSlice(self.heap, with);
                        var pos: usize = 0;
                        for (input, 0..) |byte, index| {
                            if (index != 0 and byte & 0xc0 != 0x80) {
                                try result.appendSlice(self.heap, input[pos..index]);
                                try result.appendSlice(self.heap, with);
                                pos = index;
                            }
                        }
                        if (input.len != 0) {
                            try result.appendSlice(self.heap, input[pos..]);
                            try result.appendSlice(self.heap, with);
                        }
                    } else {
                        var pos: usize = 0;
                        while (std.mem.indexOfPos(u8, input, pos, from)) |match| {
                            try result.appendSlice(self.heap, input[pos..match]);
                            try result.appendSlice(self.heap, with);
                            pos = match + from.len;
                        }
                        try result.appendSlice(self.heap, input[pos..]);
                    }
                    self.store(&s[inst.a], try self.ownStr(try result.toOwnedSlice(self.heap)));
                },
                .str_trim => {
                    const bytes = textBytes(s[inst.b]);
                    const trimmed = if (s[inst.b] == .bytes) trimBytes(bytes) else trimWhitespace(bytes);
                    const text = try self.ownStr(try self.heap.dupe(u8, trimmed));
                    self.store(&s[inst.a], if (s[inst.b] == .bytes) .{ .bytes = text.str } else text);
                },
                .str_pad => {
                    const shown = s[inst.b].str.bytes;
                    const width: usize = @intCast(self.p.ints[inst.c]);
                    const length = std.unicode.utf8CountCodepoints(shown) catch shown.len;
                    if (length >= width) {
                        self.store(&s[inst.a], share(s[inst.b]));
                        continue;
                    }
                    const fill = width - length;
                    const kind: @FieldType(@import("ast.zig").Pad, "kind") = @enumFromInt(inst.d);
                    const padded = try self.heap.alloc(u8, shown.len + fill);
                    switch (kind) {
                        .right => {
                            @memset(padded[0..fill], ' ');
                            @memcpy(padded[fill..], shown);
                        },
                        .left => {
                            @memcpy(padded[0..shown.len], shown);
                            @memset(padded[shown.len..], ' ');
                        },
                        .zero => {
                            const sign: usize = @intFromBool(shown.len != 0 and shown[0] == '-');
                            @memcpy(padded[0..sign], shown[0..sign]);
                            @memset(padded[sign..][0..fill], '0');
                            @memcpy(padded[sign + fill ..], shown[sign..]);
                        },
                    }
                    self.store(&s[inst.a], try self.ownStr(padded));
                },
                .str_upper => {
                    const bytes = unicode_text.xsh.upper(self.heap, s[inst.b].str.bytes, .{}) catch |err| switch (err) {
                        error.OutOfMemory => return error.OutOfMemory,
                        else => unreachable,
                    };
                    self.store(&s[inst.a], try self.ownStr(bytes));
                },
                .str_lower => {
                    const bytes = unicode_text.xsh.lower(self.heap, s[inst.b].str.bytes, .{}) catch |err| switch (err) {
                        error.OutOfMemory => return error.OutOfMemory,
                        else => unreachable,
                    };
                    self.store(&s[inst.a], try self.ownStr(bytes));
                },
                .text_convert => {
                    const bytes = s[inst.b].bytes.bytes;
                    if (!std.unicode.utf8ValidateSlice(bytes)) {
                        const message = try std.fmt.allocPrint(self.arena, "byte data is not valid UTF-8 at byte {d}", .{invalidUtf8Offset(bytes)});
                        const result = try self.failureValue(message, "invalid-utf8", inst.span);
                        defer self.release(result);
                        const returns_result = inst.d == ir.none and self.returnsResult(frame.*);
                        const call: ?ResultCall = if (returns_result and (f.kind == .proc or f.kind == .pure)) .{ .func = frame.func, .span = frame.call_span } else null;
                        const failure = try self.propagatedFailure(result.result_fail, inst.span, call);
                        if (returns_result) return self.returnPropagatedResult(failure, frame.cleanup_base);
                        return self.fail(.{ .result_failure = failure });
                    }
                    self.store(&s[inst.a], .{ .str = share(s[inst.b]).bytes });
                },
                .path_convert => {
                    const text = switch (s[inst.b]) {
                        .str, .bytes => |value| value,
                        else => unreachable,
                    };
                    const bytes = text.bytes;
                    if (std.mem.indexOfScalar(u8, bytes, 0) != null) {
                        const result = try self.failureValue("paths cannot contain NUL bytes", "nul-path", inst.span);
                        defer self.release(result);
                        const returns_result = inst.d == ir.none and self.returnsResult(frame.*);
                        const call: ?ResultCall = if (returns_result and (f.kind == .proc or f.kind == .pure)) .{ .func = frame.func, .span = frame.call_span } else null;
                        const failure = try self.propagatedFailure(result.result_fail, inst.span, call);
                        if (returns_result) return self.returnPropagatedResult(failure, frame.cleanup_base);
                        return self.fail(.{ .result_failure = failure });
                    }
                    self.store(&s[inst.a], share(.{ .path = text }));
                },
                .path_interpolate => {
                    const fragments = self.operands(inst.b);
                    var joined: std.ArrayList(u8) = .empty;
                    defer joined.deinit(self.heap);
                    var single: ?Str = null;
                    for (fragments) |arg| {
                        const fragment = switch (s[arg]) {
                            .str, .path => |value| value,
                            else => unreachable,
                        };
                        if (fragments.len == 1) single = fragment else try joined.appendSlice(self.heap, fragment.bytes);
                    }
                    const bytes = if (single) |fragment| fragment.bytes else joined.items;
                    if (std.mem.indexOfScalar(u8, bytes, 0) != null) return self.fail(.{ .nul_path = .{ .span = inst.span } });
                    if (self.p.slot_types[f.slots.start + inst.a] == .rel_path and @import("types.zig").relativePathProblem(bytes) != null) {
                        return self.fail(.{ .call_argument_type = .{ .span = inst.span, .found = "Path", .expected = .rel_path } });
                    }
                    self.store(&s[inst.a], if (single) |fragment| share(.{ .path = fragment }) else try self.ownPath(try joined.toOwnedSlice(self.heap)));
                },
                .path_bytes => {
                    const path = share(s[inst.b]).path;
                    self.store(&s[inst.a], .{ .bytes = path });
                },
                .path_strip_prefix => {
                    const path = s[inst.b].path.bytes;
                    const prefix = s[inst.c].path.bytes;
                    const remainder = if (prefix.len != 0) pathPrefixRemainder(path, prefix) else null;
                    if (remainder) |suffix| {
                        if (@import("types.zig").relativePathProblem(suffix) == null) {
                            const value = try self.ownPath(try self.heap.dupe(u8, suffix));
                            self.store(&s[inst.a], try self.successValue(value));
                            continue;
                        }
                    }
                    const message = if (prefix.len == 0) "prefix is empty" else if (remainder != null)
                        "remainder climbs above the prefix"
                    else
                        "path does not start with prefix";
                    const failure = try self.failureValue(message, "path-prefix", null);
                    self.store(&s[inst.a], failure);
                },
                .path_parent => {
                    const parent = pathParent(s[inst.b].path.bytes);
                    self.store(&s[inst.a], try self.ownPath(try self.heap.dupe(u8, parent)));
                },
                .path_normalize => {
                    const normalized = try normalizePath(self.heap, s[inst.b].path.bytes);
                    self.store(&s[inst.a], try self.ownPath(normalized));
                },
                .path_basename => {
                    const name = pathBasename(s[inst.b].path.bytes);
                    self.store(&s[inst.a], try self.ownStr(try lossyUtf8(self.heap, name)));
                },
                .path_name => {
                    const name = pathName(s[inst.b].path.bytes);
                    self.store(&s[inst.a], try self.ownStr(try lossyUtf8(self.heap, name)));
                },
                .random_bytes => self.store(&s[inst.a], try self.randomBytes(s[inst.b].int, inst.span)),
                .io_stdin_bytes => self.store(&s[inst.a], try self.stdinBytes(inst.span)),
                .path_read_text, .path_read_bytes, .path_read_lines => {
                    const path = s[inst.b].path.bytes;
                    const wraps = self.p.types[@intFromEnum(self.p.slot_types[f.slots.start + inst.a])] == .result;
                    const host = try self.scopedPath(path);
                    defer host.deinit(self.heap);
                    const read: anyerror![]u8 = read: {
                        const fifo = self.readFifo(host.bytes) catch |err| break :read err;
                        if (fifo) |bytes| break :read bytes;
                        break :read std.Io.Dir.cwd().readFileAlloc(self.host.io, host.bytes, self.heap, .unlimited);
                    };
                    const data = read catch |err| {
                        if (err == error.OutOfMemory) return error.OutOfMemory;
                        if (err == error.Canceled) return error.Canceled;
                        if (!wraps) return self.propagate("fs-read", @errorName(err), inst.span);
                        var buffer = std.heap.ArenaAllocator.init(self.heap);
                        defer buffer.deinit();
                        const scratch = buffer.allocator();
                        const shown = if (std.fs.path.isAbsolute(path)) path else try std.fs.path.resolve(scratch, &.{ self.cwd, path });
                        const detail = try fileErrorDetail(scratch, err);
                        const message = try std.fmt.allocPrint(scratch, "{s}: {s}", .{ try lossyUtf8(scratch, shown), detail.message });
                        const failure = try self.failureValue(message, "fs-read", inst.span);
                        failure.result_fail.errno = detail.errno;
                        self.store(&s[inst.a], failure);
                        continue;
                    };
                    if (inst.op != .path_read_bytes and !std.unicode.utf8ValidateSlice(data)) {
                        defer self.heap.free(data);
                        if (!wraps) return self.propagate("fs-read", "file is not valid UTF-8", inst.span);
                        var message_buffer: [96]u8 = undefined;
                        const offset = invalidUtf8Offset(data);
                        const message = std.fmt.bufPrint(&message_buffer, "file is not valid UTF-8 at byte {d}", .{offset}) catch unreachable;
                        self.store(&s[inst.a], try self.failureValue(message, "fs-read", inst.span));
                        continue;
                    }
                    const value: Slot = if (inst.op == .path_read_lines) lines: {
                        defer self.heap.free(data);
                        const list = try self.newList(&.{}, 0);
                        errdefer self.release(.{ .list = list });
                        var start: usize = 0;
                        while (start < data.len) {
                            const end = std.mem.indexOfScalarPos(u8, data, start, '\n') orelse data.len;
                            const line_end = if (end < data.len and end > start and data[end - 1] == '\r') end - 1 else end;
                            const line = try self.ownStr(try self.heap.dupe(u8, data[start..line_end]));
                            errdefer self.release(line);
                            try list.items.append(self.heap, line);
                            start = if (end < data.len) end + 1 else end;
                        }
                        break :lines .{ .list = list };
                    } else text: {
                        const owned = try self.ownStr(data);
                        break :text if (inst.op == .path_read_text) owned else .{ .bytes = owned.str };
                    };
                    self.store(&s[inst.a], if (wraps) try self.successValue(value) else value);
                },
                .path_resolve => {
                    var buffer: [std.fs.max_path_bytes]u8 = undefined;
                    const host = try self.scopedPath(s[inst.b].path.bytes);
                    defer host.deinit(self.heap);
                    const size = std.Io.Dir.cwd().realPathFile(self.host.io, host.bytes, &buffer) catch |err| {
                        if (err == error.Canceled) return error.Canceled;
                        var scratch = std.heap.ArenaAllocator.init(self.heap);
                        defer scratch.deinit();
                        const detail = try fileErrorDetail(scratch.allocator(), err);
                        const failure = try self.failureValue(detail.message, "path-resolve", inst.span);
                        failure.result_fail.errno = detail.errno;
                        self.store(&s[inst.a], failure);
                        continue;
                    };
                    const path = try self.ownPath(try self.heap.dupe(u8, buffer[0..size]));
                    self.store(&s[inst.a], try self.successValue(path));
                },
                .path_stream => self.store(&s[inst.a], try self.openFileLinesResult(s[inst.b].path.bytes, inst.c != 0, inst.span)),
                .path_touch_from => {
                    const dir = std.Io.Dir.cwd();
                    const destination_host = try self.scopedPath(s[inst.b].path.bytes);
                    defer destination_host.deinit(self.heap);
                    const destination = destination_host.bytes;
                    const reference_host = try self.scopedPath(switch (s[inst.c]) { .path => |value| value.bytes, .str, .bytes => |value| value.bytes, else => unreachable });
                    defer reference_host.deinit(self.heap);
                    const reference = reference_host.bytes;
                    const file = dir.createFile(self.host.io, destination, .{ .truncate = false }) catch |err| {
                        self.store(&s[inst.a], try self.pathTouchFailure(err, inst.span));
                        continue;
                    };
                    file.close(self.host.io);
                    const stat = dir.statFile(self.host.io, reference, .{}) catch |err| {
                        self.store(&s[inst.a], try self.pathTouchFailure(err, inst.span));
                        continue;
                    };
                    dir.setTimestamps(self.host.io, destination, .{ .access_timestamp = .init(stat.atime), .modify_timestamp = .{ .new = stat.mtime } }) catch |err| {
                        self.store(&s[inst.a], try self.pathTouchFailure(err, inst.span));
                        continue;
                    };
                    self.store(&s[inst.a], try self.successValue(.unit));
                },
                .path_exists, .path_is_dir => {
                    const path = s[inst.b].path.bytes;
                    const wraps = self.p.types[@intFromEnum(self.p.slot_types[f.slots.start + inst.a])] == .result;
                    const predicate = blk: {
                        const host = try self.scopedPath(path);
                        defer host.deinit(self.heap);
                        const stat = std.Io.Dir.cwd().statFile(self.host.io, host.bytes, .{ .follow_symlinks = false }) catch |err| {
                            if (inst.op == .path_exists and err == error.FileNotFound) break :blk false;
                            const kind = if (inst.op == .path_exists) "fs-exists" else "fs-metadata";
                            var scratch = std.heap.ArenaAllocator.init(self.heap);
                            defer scratch.deinit();
                            const allocator = scratch.allocator();
                            const detail = try fileErrorDetail(allocator, err);
                            if (!wraps) try self.propagatePath(kind, detail.message, path, inst.span);
                            const shown = if (std.fs.path.isAbsolute(path)) path else try std.fs.path.resolve(allocator, &.{ self.cwd, path });
                            const failure = try self.failureValue(try std.fmt.allocPrint(allocator, "{s}: {s}", .{ try lossyUtf8(allocator, shown), detail.message }), kind, inst.span);
                            failure.result_fail.errno = detail.errno;
                            self.store(&s[inst.a], failure);
                            continue;
                        };
                        break :blk inst.op == .path_exists or stat.kind == .directory;
                    };
                    const value: Slot = .{ .boolean = predicate };
                    self.store(&s[inst.a], if (wraps) try self.successValue(value) else value);
                },
                .path_write, .path_write_atomic => {
                    const data = switch (s[inst.c]) { .str => |v| v.bytes, .bytes => |v| v.bytes, else => unreachable };
                    const mode: ?i64 = if (inst.d != ir.none) s[inst.d].int else null;
                    self.store(&s[inst.a], try self.writePath(s[inst.b].path.bytes, data, mode, inst.op == .path_write_atomic, inst.span));
                },
                .path_mkdir => {
                    const path = s[inst.b].path.bytes;
                    const host = try self.scopedPath(path);
                    defer host.deinit(self.heap);
                    const code = try makeDirectory(self.heap, host.bytes, inst.c == ir.none or s[inst.c].boolean);
                    if (code != .SUCCESS) {
                        self.store(&s[inst.a], try self.pathErrnoFailure("fs-mkdir", code, path, inst.span));
                        continue;
                    }
                    self.store(&s[inst.a], try self.successValue(.unit));
                },
                .const_bool => s[inst.a] = .{ .boolean = inst.b == 1 },
                .copy, .stream_copy, .record_view => {
                    if (inst.op != .record_view) try self.transferOutward(s[inst.b], inst.c);
                    self.store(&s[inst.a], share(s[inst.b]));
                },
                .load_global => {
                    // Calls check their captures, so this holds unless the
                    // entry reads a global out of order.
                    const owner = if (self.parallel_worker) |worker| worker.stage.parent else self;
                    if (!owner.initialized[inst.b]) return self.fail(.{ .uninitialized = .{ .global = inst.b, .span = inst.span } });
                    const value = owner.globals[inst.b];
                    self.store(&s[inst.a], if (self.parallel_worker != null) try self.transferSlot(value, inst.span) else share(value));
                },
                .store_global => {
                    if (self.parallel_worker) |worker| try self.checkGlobalWrite(inst.a, worker.stage.span);
                    try self.transferToGlobal(s[inst.b]);
                    self.store(&self.globals[inst.a], share(s[inst.b]));
                    self.initialized[inst.a] = true;
                },
                .check_global_write => try self.checkGlobalWrite(inst.a, inst.span),
                .add, .sub, .mul, .div, .rem => {
                    if (s[inst.b] == .duration or s[inst.c] == .duration) {
                        const lhs = s[inst.b];
                        const rhs = s[inst.c];
                        const kind = struct {
                            fn failure(machine: *Machine, value: @FieldType(@FieldType(Failure, "arithmetic"), "kind"), at: u32) error{Failed} {
                                return machine.fail(.{ .arithmetic = .{ .kind = value, .span = at } });
                            }
                        }.failure;
                        if (inst.op == .add or inst.op == .sub) {
                            const result = if (inst.op == .add) std.math.add(u64, lhs.duration, rhs.duration) catch return kind(self, .duration_overflow, inst.span) else std.math.sub(u64, lhs.duration, rhs.duration) catch return kind(self, .duration_underflow, inst.span);
                            s[inst.a] = .{ .duration = result };
                        } else if (inst.op == .mul) {
                            const value = if (lhs == .duration) lhs.duration else rhs.duration;
                            const factor = if (lhs == .int) lhs.int else rhs.int;
                            if (factor < 0) return kind(self, .duration_negative_factor, inst.span);
                            const result = std.math.mul(u64, value, @intCast(factor)) catch return kind(self, .duration_overflow, inst.span);
                            s[inst.a] = .{ .duration = result };
                        } else if (rhs == .duration) {
                            if (rhs.duration == 0) return kind(self, .duration_divisor, inst.span);
                            const result = lhs.duration / rhs.duration;
                            if (result > std.math.maxInt(i64)) return kind(self, .duration_quotient, inst.span);
                            s[inst.a] = .{ .int = @intCast(result) };
                        } else {
                            if (rhs.int <= 0) return kind(self, .duration_divisor, inst.span);
                            s[inst.a] = .{ .duration = lhs.duration / @as(u64, @intCast(rhs.int)) };
                        }
                        return .next;
                    }
                    if (s[inst.b] == .float) {
                        const lhs = s[inst.b].float;
                        const rhs = s[inst.c].float;
                        s[inst.a] = .{ .float = switch (inst.op) {
                            .add => lhs + rhs,
                            .sub => lhs - rhs,
                            .mul => lhs * rhs,
                            .div => lhs / rhs,
                            else => unreachable,
                        } };
                        return .next;
                    }
                    const lhs = s[inst.b].int;
                    const rhs = s[inst.c].int;
                    const result = switch (inst.op) {
                        .add => std.math.add(i64, lhs, rhs),
                        .sub => std.math.sub(i64, lhs, rhs),
                        .mul => std.math.mul(i64, lhs, rhs),
                        .div => if (rhs == 0) error.DivisionByZero else std.math.divTrunc(i64, lhs, rhs),
                        // `%` truncates toward zero like `/`, and overflows
                        // exactly where `/` would.
                        .rem => if (rhs == 0) error.DivisionByZero else if (lhs == std.math.minInt(i64) and rhs == -1) error.Overflow else @as(i64, @rem(lhs, rhs)),
                        else => unreachable,
                    } catch |err| return self.fail(.{ .arithmetic = .{
                        .kind = if (err == error.DivisionByZero) .division_by_zero else .overflow,
                        .span = inst.span,
                    } });
                    s[inst.a] = .{ .int = result };
                },
                .neg => if (s[inst.b] == .float) {
                    s[inst.a] = .{ .float = -s[inst.b].float };
                } else {
                    s[inst.a] = .{ .int = std.math.negate(s[inst.b].int) catch
                        return self.fail(.{ .arithmetic = .{ .kind = .overflow, .span = inst.span } }) };
                },
                .inc => s[inst.a] = .{ .int = std.math.add(i64, s[inst.b].int, 1) catch
                    return self.fail(.{ .arithmetic = .{ .kind = .overflow, .span = inst.span } }) },
                .range_bounds => {
                    const length = @abs(@as(i128, s[inst.b].int) - s[inst.c].int);
                    if (length > max_shape_items) return self.fail(.{ .shape_capacity = .{ .kind = .range, .span = inst.span } });
                },
                .concat => {
                    const joined = try std.mem.concat(self.heap, u8, &.{ s[inst.b].str.bytes, s[inst.c].str.bytes });
                    self.store(&s[inst.a], try self.ownStr(joined));
                },
                .not => s[inst.a] = .{ .boolean = !s[inst.b].boolean },
                .eq, .ne => {
                    const same = self.equal(frame.*, inst.b, inst.c);
                    s[inst.a] = .{ .boolean = if (inst.op == .eq) same else !same };
                },
                .lt, .le, .gt, .ge => {
                    if (s[inst.b] == .float) {
                        const lhs = s[inst.b].float;
                        const rhs = s[inst.c].float;
                        s[inst.a] = .{ .boolean = switch (inst.op) {
                            .lt => lhs < rhs,
                            .le => lhs <= rhs,
                            .gt => lhs > rhs,
                            .ge => lhs >= rhs,
                            else => unreachable,
                        } };
                        return .next;
                    }
                    const ordering = self.order(frame.*, inst.b, inst.c);
                    s[inst.a] = .{ .boolean = switch (inst.op) {
                        .lt => ordering == .lt,
                        .le => ordering != .gt,
                        .gt => ordering == .gt,
                        .ge => ordering != .lt,
                        else => unreachable,
                    } };
                },
                .display => {
                    const shown: Slot = switch (s[inst.b]) {
                        .int => |v| blk: {
                            const ty = self.p.slot_types[f.slots.start + inst.b];
                            const text = if (ty == .uint)
                                try std.fmt.allocPrint(self.heap, "{d}", .{@as(u64, @bitCast(v))})
                            else
                                try std.fmt.allocPrint(self.heap, "{d}", .{v});
                            break :blk try self.ownStr(text);
                        },
                        .float => |v| try self.ownStr(try floatText(self.heap, v)),
                        .duration => |v| try self.ownStr(try durationText(self.heap, v)),
                        .boolean => |v| .{ .str = .{ .bytes = if (v) "true" else "false", .obj = null } },
                        .str => share(s[inst.b]),
                        .path => |value| blk: {
                            if (!std.unicode.utf8ValidateSlice(value.bytes))
                                break :blk try self.ownStr(try lossyUtf8(self.heap, value.bytes));
                            const shared = share(.{ .path = value });
                            break :blk .{ .str = shared.path };
                        },
                        .tag => |tag| blk: {
                            const view: ir.types.View = .{ .descs = self.p.types };
                            const wire = view.desc(tag.declaration).enumeration.wire_values.?;
                            break :blk .{ .str = .{ .bytes = wire[@intCast(tag.ordinal)], .obj = null } };
                        },
                        .none, .unit, .result_ok, .result_fail, .typed_error, .bytes, .regex, .database, .ssh_session, .net_job, .fs_root, .fs_lock, .command, .process_status, .module_handle, .module_callable, .function_ref, .pure_handle, .proc_handle, .stream, .list, .set, .map, .record, .process_handle => unreachable,
                    };
                    self.store(&s[inst.a], shown);
                },
                .const_null => self.store(&s[inst.a], .none),
                .contains => s[inst.a] = .{ .boolean = switch (s[inst.c]) {
                    .str => |haystack| std.mem.indexOf(u8, haystack.bytes, s[inst.b].str.bytes) != null,
                    .bytes => |haystack| std.mem.indexOf(u8, haystack.bytes, s[inst.b].bytes.bytes) != null,
                    .path => |haystack| std.mem.indexOf(u8, haystack.bytes, switch (s[inst.b]) { .str => |needle| needle.bytes, .path => |needle| needle.bytes, else => unreachable }) != null,
                    .record => |record| for (record.names) |field| {
                        if (std.mem.eql(u8, field.name, s[inst.b].str.bytes)) break true;
                    } else false,
                    .list, .set => |l| for (l.items.items) |item| {
                        if (valuesEqual(item, s[inst.b])) break true;
                    } else false,
                    .map => |map| blk: {
                        var i: usize = 0;
                        while (i < map.items.items.len) : (i += 2) {
                            if (valuesEqual(map.items.items[i], s[inst.b])) break :blk true;
                        }
                        break :blk false;
                    },
                    else => unreachable,
                } },
                .is_null => s[inst.a] = .{ .boolean = s[inst.b] == .none },
                .is_result_fail => s[inst.a] = .{ .boolean = s[inst.b] == .result_fail },
                .process_script_path => {
                    const value = if (self.host.script_path) |path|
                        try self.successValue(.{ .path = .{ .bytes = path, .obj = null } })
                    else
                        try self.failureValue("this process was not started from a script", "script-path", inst.span);
                    self.store(&s[inst.a], value);
                },
                .env_path_value => self.store(&s[inst.a], try self.envPathSnapshot()),
                .env_path_change => self.store(&s[inst.a], try self.changeEnvPath(inst, s)),
                .env_get => if (inst.d != ir.none) {
                    self.store(&s[inst.a], try self.envTypedRead(@enumFromInt(inst.d), s[inst.b].str.bytes, inst.span));
                } else {
                    const name = s[inst.b].str.bytes;
                    const fallback: ?[]const u8 = if (inst.c == ir.none) null else s[inst.c].str.bytes;
                    const result = if (name.len == 0 or std.mem.indexOfScalar(u8, name, 0) != null or std.mem.indexOfScalar(u8, name, '=') != null)
                        try self.failureValue("environment names cannot be empty or contain NUL or `=`", "env-name", inst.span)
                    else if (self.activeEnv().get(name)) |value| blk: {
                        if (!std.unicode.utf8ValidateSlice(value)) break :blk try self.failureValue("environment value is not valid UTF-8", "invalid-utf8", inst.span);
                        break :blk try self.successValue(try self.ownStr(try self.heap.dupe(u8, value)));
                    } else if (fallback) |value|
                        try self.successValue(try self.ownStr(try self.heap.dupe(u8, value)))
                    else
                        try self.failureValue("environment value is unset", "env-missing", inst.span);
                    self.store(&s[inst.a], result);
                },
                .fs_cwd => self.store(&s[inst.a], try self.successValue(if (std.mem.eql(u8, self.cwd, self.process_cwd))
                    .{ .path = .{ .bytes = self.cwd, .obj = null } }
                else
                    try self.ownPath(try self.heap.dupe(u8, self.cwd)))),
                .fs_lock_field => {
                    const lock = s[inst.b].fs_lock;
                    const ty = self.p.slot_types[f.slots.start + inst.a];
                    self.store(&s[inst.a], if (ty == .path) share(.{ .path = lock.path }) else .{ .boolean = lock.shared });
                },
                .fs_open_root => self.store(&s[inst.a], try self.openFsRoot(s[inst.b].path.bytes, inst.span)),
                .fs_root_read => {
                    const max_bytes = if (inst.d == ir.none) fs_root_contract.default_read_limit else s[inst.d].int;
                    const result_type = self.p.slot_types[f.slots.start + inst.a];
                    self.store(&s[inst.a], try self.rootedRead(s[inst.b].fs_root, s[inst.c].path.bytes, max_bytes, result_type, inst.span));
                },
                .host_call => {
                    const result_type = self.p.slot_types[f.slots.start + inst.a];
                    const result = try self.hostCall(@enumFromInt(inst.c), .{ .slots = s, .indexes = self.operands(inst.b) }, result_type, inst.span);
                    self.store(&s[inst.a], result);
                },
                .fs_root_metadata, .fs_root_readlink => {
                    const result_type = self.p.slot_types[f.slots.start + inst.a];
                    const root = s[inst.b].fs_root;
                    const path = s[inst.c];
                    const result = if (inst.op == .fs_root_metadata)
                        try self.rootedMetadata(root, path, result_type, inst.span)
                    else
                        try self.rootedReadlink(root, path.path.bytes, result_type, inst.span);
                    self.store(&s[inst.a], result);
                },
                .sqlite_open => try self.openDatabase(s, inst),
                .sqlite_close => try self.closeDatabase(s, inst),
                .sqlite_execute, .sqlite_query => try self.sqliteStatement(s, inst),
                .sqlite_begin, .sqlite_commit, .sqlite_rollback, .sqlite_in_transaction => try self.sqliteTransaction(s, inst),
                .within_begin => {
                    try self.cleanups.ensureUnusedCapacity(self.heap, 1);
                    const millis = s[inst.c].duration;
                    try self.deadlines.append(self.heap, .{
                        .when = timeoutDeadline(self.host.io, millis).?,
                        .scope = .{
                            .millis = millis,
                            .owner = self.frames.items.len - 1,
                            .base = self.cleanups.items.len,
                            .action = self.activeAction(),
                            .recovery = frame.recovery,
                            .recovery_depth = self.outer_recoveries.items.len,
                            .end = inst.b,
                            .slot = inst.a,
                            .span = inst.span,
                        },
                    });
                    self.cleanups.appendAssumeCapacity(.within);
                },
                .scope_enter => {
                    if (inst.c == ir.frame_scope) continue;
                    try self.cleanups.ensureUnusedCapacity(self.heap, 1 + @as(usize, inst.b));
                    const label = if (inst.d != ir.none) share(s[inst.d]).str else null;
                    self.cleanups.appendAssumeCapacity(.{ .scope = .{ .label = label } });
                    if (inst.b != 0) {
                        self.parallel_depth += 1;
                        self.cleanups.appendAssumeCapacity(.{ .parallel_item = s[inst.a].int });
                    }
                },
                .scope_leave => return .{ .scope = .{
                    .value = inst.d,
                    .result = if (inst.b == ir.scope_value) ir.none else inst.d,
                    .transfer = inst.c == ir.scope_transfer,
                } },
                .defer_register => try self.cleanups.append(self.heap, if (inst.c == ir.defer_on_error) .{ .error_action = frame.pc - 1 } else .{ .action = frame.pc - 1 }),
                .defer_end => return .{ .action_end = inst.span },
                .env_enter => self.enterEnvironment(s[inst.a], s[inst.b].str.bytes, inst.span) catch |err| try self.captureScopeFailure(err, inst),
                .env_set => {
                    var joined: std.ArrayList(u8) = .empty;
                    defer joined.deinit(self.heap);
                    const key = s[inst.b].str.bytes;
                    if (!validEnvName(key)) return self.fail(.{ .runtime_error = .{ .kind = "env-name", .message = "environment names must be identifiers", .span = inst.span } });
                    const value = try self.environmentBytes(s[inst.a], &joined, inst.span, .assignment);
                    try self.checkEnvironmentWrite(inst.span);
                    const state = self.host.environment.?;
                    try (try state.mutable(self.heap)).put(key, value);
                },
                .cwd_enter => self.enterCwd(s[inst.a], inst.span) catch |err| try self.captureScopeFailure(err, inst),
                .tempdir_enter => self.enterTempdir(s, inst) catch |err| try self.captureScopeFailure(err, inst),
                .context_register => try self.cleanups.append(self.heap, .{ .context = inst.span }),
                .scope_entered => {
                    const failure = self.scope_failure;
                    self.scope_failure = null;
                    self.store(&s[inst.a], if (failure) |entry| try self.scopeFailureValue(entry) else .{ .result_ok = null });
                },
                .resource_enter => {
                    try self.cleanups.ensureUnusedCapacity(self.heap, 1);
                    self.cleanups.appendAssumeCapacity(.{ .resource = .{ .value = share(s[inst.a]), .span = inst.span } });
                },
                .unwrap => {
                    const to = self.p.slot_types[f.slots.start + inst.a];
                    if (!self.holds(s[inst.b], to)) {
                        if (inst.c == ir.unwrap_method_receiver) return self.fail(.{ .runtime_error = .{ .kind = "type-error", .message = "unsupported lowered method", .span = inst.span } });
                        return self.fail(.{ .null_unwrapped = .{ .span = inst.span } });
                    }
                    self.store(&s[inst.a], share(s[inst.b]));
                },
                .test_script => try self.testScript(s, inst),
                .test_script_io => try self.testScript(s, inst),
                .test_temp => try self.testTemp(s, inst),
                .result_ok => {
                    if (inst.b != ir.none and s[inst.b] == .stream and !self.promoteStreamCleanup(s[inst.b].stream, frame.cleanup_base)) {
                        return self.fail(.{ .runtime_error = .{ .kind = "invalid-stream-ownership", .message = "stream result must own a fresh producer", .span = inst.span } });
                    }
                    const result = if (inst.b == ir.none) Slot{ .result_ok = null } else try self.successValue(share(s[inst.b]));
                    self.store(&s[inst.a], result);
                },
                .result_fail => {
                    const source = s[inst.b];
                    if (source == .result_fail) {
                        self.store(&s[inst.a], share(source));
                        continue;
                    }
                    const failure = try self.heap.create(ResultFailure);
                    errdefer self.heap.destroy(failure);
                    if (source == .typed_error) {
                        failure.* = try self.typedErrorFailure(source.typed_error);
                    } else {
                        const message = share(source).str;
                        failure.* = .{ .detail = .{ .text = message }, .kind_label = if (inst.c == ir.test_skip_failure) "test-skip" else null, .origin = if (inst.span != ir.none) inst.span else null, .traced_completion = inst.span != ir.none, .refs = 1 };
                    }
                    self.store(&s[inst.a], .{ .result_fail = failure });
                },
                .result_cause => {
                    const source = s[inst.b].result_fail;
                    const copy = try self.annotateFailure(source, s[inst.c], null, null);
                    self.store(&s[inst.a], .{ .result_fail = copy });
                },
                .result_context => {
                    const source = s[inst.b];
                    if (source == .result_fail) {
                        const copy = try self.annotateFailure(source.result_fail, null, s[inst.c].str, if (inst.d == ir.none) null else s[inst.d].str);
                        self.store(&s[inst.a], .{ .result_fail = copy });
                    } else self.store(&s[inst.a], share(source));
                },
                .typed_error_new => {
                    const sources = self.operands(inst.b);
                    const value = try self.heap.create(TypedError);
                    errdefer self.heap.destroy(value);
                    const fields = try self.heap.alloc(Slot, sources.len);
                    for (sources, fields) |source, *field| field.* = share(s[source]);
                    value.* = .{ .refs = 1, .family = self.p.slot_types[f.slots.start + inst.a], .variant = inst.c, .fields = fields };
                    self.store(&s[inst.a], .{ .typed_error = value });
                },
                .result_error => {
                    const failure = try self.heap.create(ResultFailure);
                    errdefer self.heap.destroy(failure);
                    failure.* = if (s[inst.b] == .none) .{ .detail = .{ .text = .{ .bytes = "", .obj = null } }, .typed_string = true, .typed_null = true, .refs = 1 } else if (s[inst.b] == .str) blk: {
                        const message = share(s[inst.b]).str;
                        break :blk .{ .detail = .{ .text = message }, .typed_string = true, .refs = 1 };
                    } else try self.typedErrorFailure(s[inst.b].typed_error);
                    self.store(&s[inst.a], .{ .result_fail = failure });
                },
                .result_error_value => {
                    if (s[inst.b] == .typed_error) {
                        const ty = self.p.slot_types[f.slots.start + inst.a];
                        const view: ir.types.View = .{ .descs = self.p.types };
                        if (view.desc(ty) != .failure and s[inst.b].typed_error.family != ty) return self.fail(.{ .null_unwrapped = .{ .span = inst.span } });
                        self.store(&s[inst.a], share(s[inst.b]));
                        continue;
                    }
                    if (s[inst.b] != .result_fail) return self.fail(.{ .null_unwrapped = .{ .span = inst.span } });
                    const failure = s[inst.b].result_fail;
                    const ty = self.p.slot_types[f.slots.start + inst.a];
                    const view: ir.types.View = .{ .descs = self.p.types };
                    const value: Slot = if (view.present(ty) == .str)
                        if (failure.typed_null) .none else .{ .str = failure.detail.text }
                    else if (view.desc(ty) == .failure)
                        .{ .result_fail = failure }
                    else blk: {
                        const typed = failure.typed orelse return self.fail(.{ .null_unwrapped = .{ .span = inst.span } });
                        if (typed.family != ty) return self.fail(.{ .null_unwrapped = .{ .span = inst.span } });
                        break :blk .{ .typed_error = typed };
                    };
                    self.store(&s[inst.a], share(value));
                },
                .failure_errno => {
                    const source = s[inst.b];
                    if (source == .typed_error) {
                        const errno = self.typedErrorErrno(source.typed_error);
                        self.store(&s[inst.a], if (errno) |number| .{ .int = number } else .none);
                    } else {
                        const errno = source.result_fail.errno;
                        self.store(&s[inst.a], if (errno) |number| .{ .int = number } else .none);
                    }
                },
                .failure_message => {
                    const source = s[inst.b];
                    if (source == .typed_error) {
                        const value = source.typed_error;
                        const family = self.p.types[@intFromEnum(value.family)].error_family;
                        const variant = family.variants[value.variant];
                        const message = if (value.contextual_message) |text| share(.{ .str = text }) else if (@import("types.zig").streamErrorMessageField(variant)) |index|
                            share(value.fields[index])
                        else
                            Slot{ .str = .{ .bytes = try self.namedFailureLabel(value), .obj = null } };
                        self.store(&s[inst.a], message);
                    } else {
                        const failure = source.result_fail;
                        const message = try failure.detail.display(self.arena);
                        self.store(&s[inst.a], share(.{ .str = message }));
                    }
                },
                .is_error_variant => self.store(&s[inst.a], .{ .boolean = s[inst.b].typed_error.variant == inst.c }),
                .error_field => {
                    const error_value = s[inst.b].typed_error;
                    if (error_value.variant != inst.d) return self.fail(.{ .rendered = "zxsh internal error: typed error field projection used the wrong variant\n" });
                    self.store(&s[inst.a], share(error_value.fields[inst.c]));
                },
                .recovery_begin => {
                    const outer: ?u32 = if (frame.recovery) |active| outer: {
                        try self.outer_recoveries.append(self.heap, active);
                        break :outer @intCast(self.outer_recoveries.items.len - 1);
                    } else null;
                    frame.recovery = .{
                        .slot = inst.a, .end = inst.b, .cleanup_base = self.cleanups.items.len, .span = inst.span, .retry = inst.c == ir.retry_recovery, .preserve_origin = inst.d == 1, .outer = outer,
                    };
                },
                .recovery_end => {
                    frame.recovery = if (frame.recovery.?.outer) |index| outer: {
                        const restored = self.outer_recoveries.items[index];
                        self.outer_recoveries.shrinkRetainingCapacity(index);
                        break :outer restored;
                    } else null;
                },
                .is_result_error_variant => {
                    const value = s[inst.b];
                    const variant: ?ErrorVariantIdentity = switch (value) {
                        .result_fail => |failure| failure.errorVariant(),
                        .typed_error => |typed| .{ .family = typed.family, .variant = typed.variant },
                        else => null,
                    };
                    s[inst.a] = .{ .boolean = if (variant) |tag| @intFromEnum(tag.family) == inst.c and tag.variant == inst.d else false };
                },
                .is_result_error_facet => {
                    const value = s[inst.b];
                    const facet: ir.ErrorFacet = @enumFromInt(inst.c);
                    s[inst.a] = .{ .boolean = value == .result_fail and value.result_fail.facets.contains(facet) };
                },
                .observer_propagate => {
                    if (s[inst.a] != .result_fail) continue;
                    var observed = s[inst.a].result_fail.*;
                    if (observed.typed) |error_value| {
                        const family = self.p.types[@intFromEnum(error_value.family)].error_family;
                        const variant = family.variants[error_value.variant];
                        if (observed.annotations == null) {
                            const message_index = @import("types.zig").streamErrorMessageField(variant).?;
                            const message = error_value.fields[message_index].str;
                            observed.detail = .{ .text = message };
                        }
                        observed.kind_label = try self.namedFailureLabel(error_value);
                    }
                    const returns_result = self.returnsResult(frame.*);
                    const call: ?ResultCall = if (returns_result and (f.kind == .proc or f.kind == .pure)) .{ .func = frame.func, .span = frame.call_span } else null;
                    const failure = try self.propagatedFailure(&observed, inst.span, call);
                    if (returns_result) return self.returnPropagatedResult(failure, frame.cleanup_base);
                    return self.fail(.{ .result_failure = failure });
                },
                .result_propagate, .result_unwrap, .result_value => {
                    const result = if (inst.op == .result_propagate) s[inst.a] else s[inst.b];
                    if (result == .result_fail) {
                        const prior = result.result_fail;
                        const worker_transfer = f.worker_slots != null and inst.d == ir.none;
                        const returns_result = worker_transfer or (inst.d == ir.none and
                            self.returnsResult(frame.*));
                        const returns_text = returns_result and prior.typed_string and self.p.types[@intFromEnum(f.ret)] == .typed_result;
                        const call: ?ResultCall = if (returns_result and !returns_text and !worker_transfer and (f.kind == .proc or f.kind == .pure)) .{ .func = frame.func, .span = frame.call_span } else null;
                        const failure = try self.propagatedFailure(prior, inst.span, call);
                        if (returns_text) failure.origin = null;
                        if (inst.op == .result_propagate and prior.typed_string and self.p.types[@intFromEnum(f.ret)] == .result) {
                            failure.kind_label = "propagated";
                            failure.typed_string = false;
                        }
                        if (inst.d == ir.retry_propagation and inst.op != .result_value) {
                            const recovery = frame.recovery.?;
                            {
                                errdefer self.release(.{ .result_fail = failure });
                                try self.contextualizeResult(failure, recovery.cleanup_base);
                                try self.contextualizeRetryNominal(failure);
                            }
                            if (!recovery.preserve_origin) {
                                failure.origin = null;
                                failure.traced_completion = false;
                                if (failure.calls.len != 0) self.heap.free(failure.calls);
                                failure.calls = &.{};
                            }
                            self.store(&s[recovery.slot], .{ .result_fail = failure });
                            try self.beginUnwind(.{ .captured_result = null }, recovery.cleanup_base);
                            return .next;
                        }
                        if (worker_transfer) {
                            self.parallel_worker.?.transferred = true;
                            self.parallel_worker.?.propagated = true;
                        }
                        if (returns_result) return self.returnPropagatedResult(failure, frame.cleanup_base);
                        if (prior.plan_shutdown) self.shutdown_handled = true;
                        return self.fail(.{ .result_failure = failure });
                    } else if (inst.op == .result_unwrap or inst.op == .result_value) {
                        self.store(&s[inst.a], if (result.result_ok) |ok| share(ok.value) else .unit);
                    }
                },
                .test_eq, .test_ne => {
                    if (self.equal(frame.*, inst.b, inst.c) == (inst.op == .test_eq)) {
                        self.store(&s[inst.a], .{ .result_ok = null });
                    } else {
                        const custom = if (inst.d == ir.none) "" else s[inst.d].str.bytes;
                        const message = if (custom.len != 0) custom else blk: {
                            const left = try self.comparisonDisplay(s[inst.b], inst.span);
                            if (inst.op == .test_ne) break :blk try std.fmt.allocPrint(self.arena, "expected inequality, both={s}", .{left});
                            const right = try self.comparisonDisplay(s[inst.c], inst.span);
                            break :blk try std.fmt.allocPrint(self.arena, "expected equality, left={s}, right={s}", .{ left, right });
                        };
                        const family = self.p.types[@intFromEnum(self.p.slot_types[f.slots.start + inst.a])].typed_result.failure;
                        self.store(&s[inst.a], try self.comparisonFailure(family, message));
                    }
                },
                .test_ok => {
                    if (s[inst.b].boolean) {
                        self.store(&s[inst.a], .{ .result_ok = null });
                    } else {
                        const message = if (inst.c == ir.none) "condition was false" else s[inst.c].str.bytes;
                        const family = self.p.types[@intFromEnum(self.p.slot_types[f.slots.start + inst.a])].typed_result.failure;
                        self.store(&s[inst.a], try self.comparisonFailure(family, message));
                    }
                },
                .test_error_kind => {
                    var value = s[inst.b];
                    while (value == .result_ok and value.result_ok != null) value = value.result_ok.?.value;
                    const actual: ?[]const u8 = switch (value) {
                        .result_fail => |failure| failure.kindName(),
                        .typed_error => |failure| try self.namedFailureLabel(failure),
                        else => null,
                    };
                    const expected = s[inst.c].str.bytes;
                    if (actual != null and std.mem.eql(u8, actual.?, expected)) {
                        self.store(&s[inst.a], .{ .result_ok = null });
                    } else {
                        const custom = if (inst.d == ir.none) "" else s[inst.d].str.bytes;
                        const message = if (custom.len != 0) custom else try std.fmt.allocPrint(self.arena, "expected error kind `{s}`, found `{s}`", .{ expected, actual orelse "none" });
                        const failure = try self.failureValue(message, "AssertionError.Failed", null);
                        self.store(&s[inst.a], failure);
                    }
                },
                .test_stop => {
                    const message = if (inst.a != ir.none) try self.arena.dupe(u8, s[inst.a].str.bytes) else "";
                    return self.fail(.{ .test_stop = .{ .skip = inst.b == 0, .message = message } });
                },
                .is_type => {
                    const tested: ir.Type = @enumFromInt(inst.c);
                    const contract = if (tested == .any) null else switch (self.p.types[@intFromEnum(tested)]) {
                        .module_handle => |index| index,
                        else => null,
                    };
                    s[inst.a] = .{ .boolean = if (contract) |index|
                        s[inst.b] == .module_handle and try self.checkChildContract(s[inst.b].module_handle, index, inst.span) == null
                    else
                        self.holds(s[inst.b], tested) };
                },
                .test_timeout => if (self.host.scripts) |scripts| if (scripts.clock) |clock| {
                    if (clock.enabled and !clock.expired.load(.acquire)) clock.limit_ms.store(s[inst.b].duration, .release);
                },
                .jump => {
                    if (inst.a < frame.pc) try self.checkTestDeadline();
                    frame.pc = inst.a;
                },
                .branch => {
                    const target = if (s[inst.a].boolean) inst.b else inst.c;
                    if (target < frame.pc) try self.checkTestDeadline();
                    frame.pc = target;
                },
                .pure_call => {
                    try self.checkTestDeadline();
                    try self.callPureHandle(frame.*, inst);
                },
                .proc_call => {
                    try self.checkTestDeadline();
                    try self.callProcHandle(frame.*, inst);
                },
                .closed_call => {
                    try self.checkTestDeadline();
                    const args = self.operands(inst.b);
                    const target = switch (s[args[0]]) {
                        .pure_handle, .proc_handle => |callee| callee,
                        else => unreachable,
                    };
                    try self.checkCallTarget(target, inst.span);
                    const caller = frame.*;
                    try self.newFrame(target, inst.a, inst.span);
                    const callee = &self.frames.items[self.frames.items.len - 1];
                    callee.observes_result = inst.d == ir.call_observe_result;
                    callee.completes_as_result = self.p.functions[target].ret == .unit and inst.a != ir.none;
                    const from = self.slotsOf(caller);
                    const to = self.slotsOf(self.frames.items[self.frames.items.len - 1]);
                    for (args[1..], 0..) |arg, i| to[i] = share(from[arg]);
                },
                .call => {
                    try self.checkTestDeadline();
                    try self.checkCallTarget(inst.b, inst.span);
                    const caller = frame.*;
                    try self.newFrame(inst.b, inst.a, inst.span);
                    const callee = &self.frames.items[self.frames.items.len - 1];
                    callee.observes_result = inst.d == ir.call_observe_result;
                    callee.completes_as_result = self.p.functions[inst.b].ret == .unit and inst.a != ir.none;
                    const from = self.slotsOf(caller);
                    const to = self.slotsOf(self.frames.items[self.frames.items.len - 1]);
                    for (self.operands(inst.c), 0..) |arg, i| {
                        to[i] = share(from[arg]);
                    }
                },
                .module_load => {
                    const value = switch (try self.loadChild(s[inst.b].path.bytes, inst.span)) {
                        .child => |child| try self.successValue(share(.{ .module_handle = child })),
                        .failure => |failure| try self.boxFailure(failure),
                    };
                    self.store(&s[inst.a], value);
                },
                .module_check => {
                    const child = s[inst.b].module_handle;
                    const value = if (try self.checkChildContract(child, inst.c, inst.span)) |failure|
                        try self.boxFailure(failure)
                    else
                        try self.successValue(share(.{ .module_handle = child }));
                    self.store(&s[inst.a], value);
                },
                .module_value => {
                    const function = self.p.functions[frame.func];
                    const slots = self.p.slot_types[function.slots.start..function.slots.end()];
                    const contract = self.p.types[@intFromEnum(slots[inst.b])].module_handle;
                    const value = self.p.module_contracts[contract].values[inst.c];
                    const result = try self.readModuleValue(s[inst.b].module_handle, value.name, if (slots[inst.a] == value.ty) .direct else .checked_result, inst.span);
                    self.store(&s[inst.a], result);
                },
                .module_get => {
                    const result = try self.readModuleValue(s[inst.b].module_handle, self.p.strings[inst.c], .erased_result, inst.span);
                    self.store(&s[inst.a], result);
                },
                .module_callable => {
                    const ty = self.p.slot_types[self.p.functions[frame.func].slots.start + inst.a];
                    const method = self.p.types[@intFromEnum(ty)].module_callable;
                    const name = self.p.module_contracts[method.contract].methods[method.index].name;
                    const child = s[inst.b].module_handle;
                    const export_index = child.exportIndex(name).?;
                    self.store(&s[inst.a], share(.{ .module_callable = .{ .child = child, .ty = ty, .export_index = export_index } }));
                },
                .module_call => {
                    // The pinned XSH bridge checks the caller's captured script arguments,
                    // not the converted rest arguments passed to `main`. An empty list fits
                    // either element type; nonempty host arguments do not fit List[Bytes].
                    if (self.scriptArgumentItem() == .bytes and self.host.args.len != 0) return self.fail(.{ .runtime_error = .{
                        .kind = "type-error",
                        .message = "script arguments do not match their checked type",
                        .span = inst.span,
                    } });
                    const args = self.operands(inst.c);
                    const contract = self.p.module_contracts[args[0]];
                    const method = contract.methods[args[1]];
                    const child, const export_index = switch (s[inst.b]) {
                        .module_handle => |handle| .{ handle, handle.exportIndex(method.name).? },
                        .module_callable => |callable| .{ callable.child, callable.export_index },
                        else => unreachable,
                    };
                    const exported = child.machine.p.exports[export_index];
                    const target = exported.function.?;
                    var resolved: [8]Slot = @splat(.none);
                    defer for (&resolved) |*value| self.release(value.*);
                    child.machine.capture_return = true;
                    defer child.machine.capture_return = false;
                    for (args[3..], 0..) |arg, i| {
                        if (arg != ir.none) {
                            resolved[i] = share(s[arg]);
                            continue;
                        }
                        const thunk = exported.parameter_thunks[i];
                        if (thunk == ir.none) return self.fail(.{ .rendered = "err: dynamic module default is unavailable\n" });
                        try child.machine.newFrame(thunk, ir.none, ir.none);
                        _ = child.machine.drive() catch |err| switch (err) {
                            error.Failed => return self.fail(.{ .rendered = try self.arena.dupe(u8, try child.machine.renderFailure()) }),
                            else => |other| return other,
                        };
                        resolved[i] = child.machine.returned orelse return self.fail(.{ .rendered = "err: dynamic module default returned no value\n" });
                        child.machine.returned = null;
                    }
                    try child.machine.newFrame(target, ir.none, ir.none);
                    const slots = child.machine.slotsOf(child.machine.frames.items[0]);
                    for (args[3..], 0..) |_, i| {
                        slots[i] = resolved[i];
                        resolved[i] = .none;
                    }
                    _ = child.machine.drive() catch |err| switch (err) {
                        error.Failed => return self.fail(.{ .rendered = try self.arena.dupe(u8, try child.machine.renderFailure()) }),
                        else => |other| return other,
                    };
                    const result = child.machine.returned orelse return self.fail(.{ .rendered = "err: dynamic module call returned no value\n" });
                    child.machine.returned = null;
                    const detached = if (result == .str and result.str.obj == null) try self.ownStr(try self.heap.dupe(u8, result.str.bytes)) else result;
                    self.store(&s[inst.a], detached);
                },
                .stream_open => {
                    const cursor = try self.heap.create(StreamCursor);
                    errdefer self.heap.destroy(cursor);
                    const slots = try self.heap.alloc(Slot, self.p.functions[inst.b].slots.len);
                    errdefer self.heap.free(slots);
                    @memset(slots, .none);
                    cursor.* = .{ .refs = 2, .source = .{ .producer = .{ .function = inst.b, .slots = slots, .argument_slots = inst.d } }, .origin = inst.span };
                    try self.cleanups.append(self.heap, .{ .stream = cursor });
                    if (inst.d != ir.none) {
                        for (self.operands(inst.d), 0..) |argument, i| {
                            if (argument != ir.none) slots[i] = share(s[argument]);
                        }
                    }
                    self.store(&s[inst.a], .{ .stream = cursor });
                },
                .stream_default => {
                    const args = self.operands(frame.stream.?.source.producer.argument_slots);
                    frame.pc = if (args[inst.a] != ir.none) inst.b else inst.c;
                },
                .stream_own => {
                    if (s[inst.a].stream.source == .foreign) return self.fail(.{ .runtime_error = .{ .kind = "stream-owner", .message = "stream belongs to another evaluator", .span = inst.span } });
                    const stream = share(s[inst.a]);
                    errdefer self.release(stream);
                    try self.cleanups.append(self.heap, .{ .stream = stream.stream });
                },
                .stream_limit => s[inst.a].stream.remaining = @intCast(@max(0, s[inst.b].int)),
                .path_lines_open => self.store(&s[inst.a], try self.openFileLines(s[inst.b].path.bytes, inst.span)),
                .stream_next => {
                    const cursor = s[inst.b].stream;
                    if (cursor.source == .foreign) return self.fail(.{ .runtime_error = .{ .kind = "stream-owner", .message = "stream belongs to another evaluator", .span = inst.span } });
                    if (cursor.source != .producer) if (cursor.remaining) |*remaining| {
                        if (remaining.* == 0) {
                            self.store(&s[inst.a], .none);
                            continue;
                        }
                        remaining.* -= 1;
                    };
                    if (cursor.source == .file_lines) {
                        self.store(&s[inst.a], try self.nextFileLine(cursor, inst.span));
                        continue;
                    }
                    if (cursor.source == .process_lines) {
                        self.store(&s[inst.a], try self.nextProcessLine(cursor));
                        continue;
                    }
                    if (cursor.source == .directory or cursor.source == .directory_snapshot) {
                        self.store(&s[inst.a], try self.nextDirectoryEntry(cursor, inst.span));
                        continue;
                    }
                    if (cursor.source == .archive) {
                        self.store(&s[inst.a], try self.nextArchiveEntry(cursor));
                        continue;
                    }
                    const producer_state = &cursor.source.producer;
                    const exhausted = cursor.remaining == 0;
                    if (cursor.finished or (exhausted and producer_state.pc == 0)) {
                        cursor.finished = true;
                        self.store(&s[inst.a], .none);
                    } else {
                        // A splice suspends the delegating producer while its child runs.
                        const delegated = inst.d == ir.stream_delegate_pull;
                        const machine_depth = frame.machine_depth + @intFromBool(!delegated);
                        if (machine_depth > max_machine_depth) return self.machineDepthFailure(inst.span);
                        if (self.frames.items.len - 1 >= max_call_depth) return self.fail(.{ .stack_overflow = .{ .span = inst.span, .callee = producer_state.function } });
                        const callee = self.p.functions[producer_state.function];
                        for (self.p.captures[callee.captures.start..][0..callee.captures.len]) |g| {
                            if (!self.initialized[g]) return self.fail(.{ .uninitialized = .{ .global = g, .span = inst.span } });
                        }
                        producer_state.delegated = delegated;
                        try self.resumeStream(cursor, inst.a, inst.span, null, machine_depth);
                        if (exhausted) {
                            const producer = self.frames.items[self.frames.items.len - 1];
                            try self.beginUnwind(.{ .returned = .none }, producer.cleanup_base);
                        } else if (cursor.remaining) |*remaining| {
                            remaining.* -= 1;
                        }
                    }
                },
                .stream_yield => return .{ .yielded = share(s[inst.a]) },
                .stream_propagate => {
                    if (s[inst.a] == .result_fail) {
                        const error_value = s[inst.a].result_fail.typed.?;
                        const family = self.p.types[@intFromEnum(error_value.family)].error_family;
                        const variant = family.variants[error_value.variant];
                        const message_index = @import("types.zig").streamErrorMessageField(variant);
                        const message = if (message_index) |index| try self.arena.dupe(u8, error_value.fields[index].str.bytes) else null;
                        const kind = try std.fmt.allocPrint(self.arena, "{s}.{s}", .{ family.name, variant.name });
                        return self.fail(.{ .stream_producer = .{
                            .kind = kind,
                            .message = message,
                            .span = inst.span,
                            .variant = .{ .family = error_value.family, .variant = error_value.variant },
                            .typed = error_value,
                        } });
                    }
                    if (inst.b != ir.none) self.store(&s[inst.b], share(s[inst.a].result_ok.?.value));
                },
                .ret => {
                    if (inst.d == 1) self.parallel_worker.?.transferred = true;
                    if (inst.span != ir.none and inst.a != ir.none and s[inst.a] == .result_fail and s[inst.a].result_fail.origin != null and (f.kind == .proc or f.kind == .pure)) {
                        const call: ResultCall = .{ .func = frame.func, .span = frame.call_span };
                        // Returning an Err forwards provenance, but does not
                        // propagate at this site or attach its context labels.
                        return .{ .returned = .{ .result_fail = try self.propagatedFailure(s[inst.a].result_fail, inst.span, call) } };
                    }
                    if (inst.a != ir.none and s[inst.a] == .record and self.frames.items.len >= 2 and self.frames.items[self.frames.items.len - 2].func == 0) s[inst.a].record.lowered_stats = false;
                    return .{ .returned = if (inst.a != ir.none) share(s[inst.a]) else if (frame.boxes_unit) .unit else .none };
                },
                .print => {
                    const w = if (inst.a == 0) self.host.out else self.host.err;
                    for (self.operands(inst.b), 0..) |arg, i| {
                        if (i != 0) try w.writeByte(' ');
                        try w.writeAll(s[arg].str.bytes);
                    }
                    try w.writeByte('\n');
                    if (inst.c == 1) try w.flush();
                },
                .io_write_stderr => try self.host.err.writeAll(s[inst.a].str.bytes),
                .io_write_stdout, .io_write_stdout_bytes => {
                    try self.host.out.writeAll(if (inst.op == .io_write_stdout) s[inst.b].str.bytes else s[inst.b].bytes.bytes);
                    self.store(&s[inst.a], .{ .result_ok = null });
                },
                .io_flush_stdout => {
                    if (self.host.checked_stdout) |output| {
                        if (self.host.out == &output.interface) {
                            if (output.flushChecked()) |errno| {
                                const message = try osErrorMessage(self.arena, errno);
                                const failure = try self.failureValue(message, "io-flush-stdout", inst.span);
                                failure.result_fail.errno = @intFromEnum(errno);
                                self.store(&s[inst.a], failure);
                                continue;
                            }
                        }
                    }
                    self.store(&s[inst.a], .{ .result_ok = null });
                },
                .run => try self.runProcess(s, inst, null, .unit),
                .run_capture => try self.runProcess(s, inst, std.enums.fromInt(ir.RunForm, inst.d).?, self.p.slot_types[f.slots.start + inst.a]),
                .status_test => {
                    const query: ir.StatusTest = @enumFromInt(inst.c);
                    if (s[inst.b] == .result_fail) return switch (query) {
                        .ok => self.fail(.{ .missing_field = .{ .name = "ok", .span = inst.span } }),
                        .condition => self.fail(.{ .runtime_error = .{ .kind = "type-error", .message = "lowered expression expected Bool", .span = if (frame.call_span != ir.none) frame.call_span else inst.span } }),
                        .exited, .signaled, .exited_with => self.failedStatusMethod(@tagName(query), inst.span),
                    };
                    const status = s[inst.b].process_status;
                    const matched = switch (query) {
                        .condition, .ok => status == .exited and status.exited == 0,
                        .exited => status == .exited,
                        .signaled => status == .signal,
                        .exited_with => switch (status) {
                            .exited, .signal => |code| s[inst.d].int == code,
                            .exec => false,
                        },
                    };
                    s[inst.a] = .{ .boolean = matched };
                },
                .run_stream => try self.runStream(s, inst),
                .assert => return self.fail(.{ .assertion = .{ .info = inst.b, .span = inst.span } }),
                .assert_capture => {
                    var temporary: std.heap.ArenaAllocator = .init(self.heap);
                    defer temporary.deinit();
                    const body = std.mem.trimEnd(u8, self.assertionBody(temporary.allocator(), inst.b) catch return error.OutOfMemory, "\n");
                    self.store(&s[inst.a], try self.comparisonFailure(@enumFromInt(inst.c), body));
                    const scope = frame.recovery.?;
                    if (inst.d == ir.retry_propagation) {
                        const failure = s[inst.a].result_fail;
                        if (scope.preserve_origin) failure.origin = inst.span;
                        try self.contextualizeResult(failure, scope.cleanup_base);
                        try self.contextualizeRetryNominal(failure);
                    }
                    const captured_at = if (scope.retry) null else if (frame.call_span != ir.none) frame.call_span else if (scope.span != ir.none) scope.span else null;
                    try self.beginUnwind(.{ .captured_result = captured_at }, scope.cleanup_base);
                    return .next;
                },
                .list_join => {
                    const items = s[inst.b].list.items.items;
                    const parts = try self.heap.alloc([]const u8, items.len);
                    defer self.heap.free(parts);
                    const bytes_only = inst.c == ir.none;
                    for (items, parts) |item, *part| part.* = if (bytes_only) item.bytes.bytes else item.str.bytes;
                    const separator = if (bytes_only) "" else s[inst.c].str.bytes;
                    const joined = try self.ownStr(try std.mem.join(self.heap, separator, parts));
                    self.store(&s[inst.a], if (bytes_only) .{ .bytes = joined.str } else joined);
                },
                .exit => return .{ .exit = .{ .status = try self.exitStatus(s[inst.a].int, "runtime.error", inst.span), .span = inst.span } },
                .halt => return .{ .halt = if (inst.a == ir.none) 0 else try self.exitStatus(s[inst.a].int, "runtime.exit-status", inst.span) },
                .list_len => s[inst.a] = .{ .int = @intCast((switch (s[inst.b]) { .list, .set => |items| items, else => unreachable }).items.items.len) },
                .worker_count => if (s[inst.a].int <= 0) return self.fail(.{ .stream_jobs = inst.span }),
                .par_map => switch (try self.mapInWorkers(s, inst)) {
                    .list => |list| self.store(&s[inst.a], .{ .list = list }),
                    .returned => |control| {
                        const value = control.value;
                        if (!control.propagated and f.worker_slots != null) self.parallel_worker.?.transferred = true;
                        if (!control.propagated) return .{ .returned = value };
                        defer self.release(value);
                        const call: ?ResultCall = if (f.kind == .proc or f.kind == .pure) .{ .func = frame.func, .span = frame.call_span } else null;
                        if (self.p.functions[inst.d].worker_recovery != null) {
                            std.debug.assert(frame.recovery != null);
                            return self.fail(.{ .result_failure = try self.propagatedFailure(value.result_fail, inst.span, call) });
                        }
                        if (f.worker_slots != null) {
                            const failure = try self.propagatedFailure(value.result_fail, inst.span, null);
                            self.parallel_worker.?.transferred = true;
                            self.parallel_worker.?.propagated = true;
                            return self.returnPropagatedResult(failure, frame.cleanup_base);
                        }
                        if (!self.returnsResult(frame.*)) return self.fail(.{ .result_failure = try self.propagatedFailure(value.result_fail, inst.span, null) });
                        return .{ .returned = .{ .result_fail = try self.propagatedFailure(value.result_fail, inst.span, call) } };
                    },
                },
                .reduce_options => {
                    const options = self.operands(inst.b);
                    var selected: ?i64 = null;
                    for (options[0..3], 0..) |slot, mode| {
                        if (slot == ir.none or !s[slot].boolean) continue;
                        if (selected != null) return self.fail(.{ .reduce_mode = inst.span });
                        selected = @intCast(mode);
                    }
                    const jobs = options[3];
                    if (jobs != ir.none and s[jobs].int <= 0) return self.fail(.{ .reduce_jobs = inst.span });
                    s[inst.a] = .{ .int = selected orelse return self.fail(.{ .reduce_mode = inst.span }) };
                },
                .list_take => {
                    const source = s[inst.b].list;
                    const limit = std.math.cast(usize, @max(0, s[inst.c].int)) orelse source.items.items.len;
                    const trimmed: Slot = if (limit >= source.items.items.len)
                        share(s[inst.b])
                    else
                        .{ .list = try self.newList(&.{source.items.items[0..limit]}, 0) };
                    self.store(&s[inst.a], trimmed);
                },
                .pipeline_list => {
                    const list = switch (s[inst.b]) {
                        .set => |items| items,
                        .result_ok => |value| value.?.value.list,
                        .result_fail => return self.fail(.{ .stream_stage = inst.span }),
                        else => unreachable,
                    };
                    self.store(&s[inst.a], share(.{ .list = list }));
                },
                .batch_limits => {
                    const limits = self.operands(inst.b);
                    if (limits[0] != ir.none and s[limits[0]].int <= 0) return self.fail(.{ .adapter_error = .{
                        .kind = if (inst.c == 0) "stream-stage-option" else "stream-batch",
                        .message = if (inst.c == 0) "count must be positive" else "batch count must be a positive Int",
                        .span = inst.span,
                    } });
                    if (inst.c != 0 and limits[1] != ir.none and s[limits[1]].int <= 0) return self.fail(.{ .adapter_error = .{
                        .kind = "stream-batch", .message = "batch max_bytes must be a positive Int", .span = inst.span,
                    } });
                    const argv = if (limits[2] != ir.none and s[limits[2]].boolean) batchArgvLimit() else 0;
                    if (limits[0] == ir.none and limits[1] == ir.none and argv == 0) return self.fail(.{ .adapter_error = .{
                        .kind = "stream-batch", .message = "batch requires an enabled limit", .span = inst.span,
                    } });
                    s[inst.a] = .{ .int = argv };
                },
                .batch_push => {
                    const values = self.operands(inst.b);
                    const count = if (values[2] == ir.none) 0 else s[values[2]].int;
                    const max_bytes: ?i64 = if (values[3] == ir.none) null else @max(0, s[values[3]].int);
                    try self.batchPush(&s[inst.a], s[values[0]], &s[values[1]], count, max_bytes, s[values[4]].int, inst.span);
                },
                .list_repeat => {
                    const input = s[inst.b].list.items.items;
                    const count = @max(0, s[inst.c].int);
                    if (input.len == 0 or count == 1) {
                        self.store(&s[inst.a], share(s[inst.b]));
                        continue;
                    }
                    const total = @as(u128, input.len) * @as(u128, @intCast(count));
                    if (total > max_shape_items) return self.fail(.{ .shape_capacity = .{ .kind = .repeat, .span = inst.span } });
                    const result = try self.newList(&.{}, @intCast(total));
                    for (0..@intCast(count)) |_| {
                        for (input) |item| result.items.appendAssumeCapacity(share(item));
                    }
                    self.store(&s[inst.a], .{ .list = result });
                },
                .list_range => {
                    const start = s[inst.b].int;
                    const end = s[inst.c].int;
                    const count = @abs(@as(i128, start) - end);
                    if (count > max_shape_items) return self.fail(.{ .shape_capacity = .{ .kind = .range, .span = inst.span } });
                    const result = try self.newList(&.{}, @intCast(count));
                    const stride: i64 = if (start < end) 1 else -1;
                    var value = start;
                    while (value != end) : (value += stride) result.items.appendAssumeCapacity(.{ .int = value });
                    self.store(&s[inst.a], .{ .list = result });
                },
                .list_shuffle => {
                    const input = s[inst.b].list.items.items;
                    const result = try self.newList(&.{input}, 0);
                    var state = @as(u64, @bitCast(s[inst.c].int)) ^ (@as(u64, input.len) *% 0x9e3779b97f4a7c15);
                    var remaining = input.len;
                    while (remaining > 1) : (remaining -= 1) {
                        state = state *% 6364136223846793005 +% 1;
                        std.mem.swap(Slot, &result.items.items[remaining - 1], &result.items.items[@intCast(state % remaining)]);
                    }
                    self.store(&s[inst.a], .{ .list = result });
                },
                .map_len => s[inst.a] = .{ .int = @intCast(s[inst.b].map.items.items.len / 2) },
                .record_keys => {
                    const fields = s[inst.b].record.names;
                    const keys = try self.newList(&.{}, fields.len);
                    errdefer self.release(.{ .list = keys });
                    for (fields) |field| try self.appendString(keys, field.name);
                    std.mem.sort(Slot, keys.items.items, {}, mapKeyLess);
                    self.store(&s[inst.a], .{ .list = keys });
                },
                .map_entries => {
                    const entries = s[inst.b].map.items.items;
                    const indices = try sortedMapIndices(self.heap, entries);
                    defer self.heap.free(indices);
                    const list = try self.newList(&.{}, indices.len);
                    errdefer self.release(.{ .list = list });
                    const view: ir.types.View = .{ .descs = self.p.types };
                    const fields = view.desc(view.item(self.p.slot_types[f.slots.start + inst.a])).record;
                    for (indices) |i| {
                        const record = try self.newRecord(fields, entries[i * 2 ..][0..2]);
                        list.items.appendAssumeCapacity(.{ .record = record });
                    }
                    self.store(&s[inst.a], .{ .list = list });
                },
                .map_keys => {
                    const entries = s[inst.b].map.items.items;
                    const keys = try self.newList(&.{}, entries.len / 2);
                    var index: usize = 0;
                    while (index < entries.len) : (index += 2) {
                        keys.items.appendAssumeCapacity(share(entries[index]));
                    }
                    std.mem.sort(Slot, keys.items.items, {}, mapKeyLess);
                    self.store(&s[inst.a], .{ .list = keys });
                },
                .map_values => {
                    const entries = s[inst.b].map.items.items;
                    const indices = try sortedMapIndices(self.heap, entries);
                    defer self.heap.free(indices);
                    const values = try self.newList(&.{}, indices.len);
                    for (indices) |index| values.items.appendAssumeCapacity(share(entries[index * 2 + 1]));
                    self.store(&s[inst.a], .{ .list = values });
                },
                .list_nonempty => {
                    if (s[inst.b].list.items.items.len == 0) return self.fail(.{ .runtime_error = .{ .kind = "invalid-nonempty", .message = "expected a nonempty list", .span = inst.span } });
                    self.store(&s[inst.a], share(s[inst.b]));
                },
                .list_get, .list_get_try => {
                    const items = s[inst.b].list.items.items;
                    const index = s[inst.c].int;
                    if (index < 0 or index >= items.len) {
                        if (inst.op == .list_get) return self.fail(.{ .index = .{ .index = index, .span = inst.span } });
                        const message = try std.fmt.allocPrint(self.arena, "list index {d} is out of bounds", .{index});
                        return self.fail(.{ .propagated = .{
                            .kind = .{ .runtime = "index-out-of-bounds" },
                            .message = message,
                            .span = inst.span,
                            .result_call_span = self.resultFailureCallSpan(),
                        } });
                    }
                    self.store(&s[inst.a], share(items[@intCast(index)]));
                },
                .list_get_result => {
                    const items = s[inst.b].list.items.items;
                    const index = s[inst.c].int;
                    if (index < 0 or index >= items.len) {
                        const message = try self.ownStr(try std.fmt.allocPrint(self.heap, "list index {d} is out of bounds", .{index}));
                        errdefer self.release(message);
                        const failure = try self.heap.create(ResultFailure);
                        failure.* = .{ .detail = .{ .text = message.str }, .kind = .index_out_of_bounds, .refs = 1 };
                        self.store(&s[inst.a], .{ .result_fail = failure });
                    } else self.store(&s[inst.a], try self.successValue(share(items[@intCast(index)])));
                },
                .list_index => {
                    const items = s[inst.b].list.items.items;
                    const raw = s[inst.c].int;
                    const len: i64 = @intCast(items.len);
                    const index = if (inst.d == ir.list_index_from_end and raw < 0) raw + len else raw;
                    if (index < 0 or index >= len) return self.fail(.{ .list_index = .{ .span = inst.span } });
                    self.store(&s[inst.a], share(items[@intCast(index)]));
                },
                .list_place_get => {
                    const items = s[inst.b].list.items.items;
                    const index = s[inst.c].int;
                    if (index < 0 or index >= items.len) return self.fail(.{ .list_index = .{ .span = inst.span } });
                    self.store(&s[inst.a], share(items[@intCast(index)]));
                },
                .list_set => {
                    const args = self.operands(inst.b);
                    const items = s[args[0]].list.items.items;
                    const index = s[args[1]].int;
                    if (index < 0 or index >= items.len) return self.fail(.{ .list_index = .{ .span = inst.span } });
                    const copy = try self.newList(&.{items}, 0);
                    self.store(&copy.items.items[@intCast(index)], share(s[args[2]]));
                    self.store(&s[inst.a], .{ .list = copy });
                },
                .map_set, .map_push, .map_remove => {
                    const args = self.operands(inst.b);
                    const items = s[args[0]].map.items.items;
                    var position: usize = 0;
                    while (position < items.len) : (position += 2) {
                        if (valuesEqual(items[position], s[args[1]])) break;
                    }
                    if (inst.op == .map_remove) {
                        const result: Slot = if (position == items.len) share(s[args[0]]) else
                            .{ .map = try self.newList(&.{ items[0..position], items[position + 2 ..] }, 0) };
                        self.store(&s[inst.a], result);
                        continue;
                    }
                    const copy = try self.newList(&.{items}, 2);
                    errdefer self.release(.{ .map = copy });
                    const value: Slot = if (inst.op == .map_push) blk: {
                        const prior: []const Slot = if (position == items.len) &.{} else items[position + 1].list.items.items;
                        break :blk .{ .list = try self.newList(&.{ prior, s[args[2]..][0..1] }, 0) };
                    } else share(s[args[2]]);
                    if (position == items.len) {
                        copy.items.appendAssumeCapacity(share(s[args[1]]));
                        copy.items.appendAssumeCapacity(value);
                    } else self.store(&copy.items.items[position + 1], value);
                    self.store(&s[inst.a], .{ .map = copy });
                },
                .map_merge => {
                    const left = s[inst.b].map.items.items;
                    const right = s[inst.c].map.items.items;
                    const merged = try self.newList(&.{left}, right.len);
                    var i: usize = 0;
                    while (i < right.len) : (i += 2) {
                        var position: usize = 0;
                        while (position < merged.items.items.len) : (position += 2) {
                            if (valuesEqual(merged.items.items[position], right[i])) break;
                        }
                        if (position == merged.items.items.len) {
                            merged.items.appendAssumeCapacity(share(right[i]));
                            merged.items.appendAssumeCapacity(share(right[i + 1]));
                        } else self.store(&merged.items.items[position + 1], share(right[i + 1]));
                    }
                    self.store(&s[inst.a], .{ .map = merged });
                },
                .record_new => {
                    const t = self.p.slot_types[f.slots.start + inst.a];
                    const fields: ir.types.View = .{ .descs = self.p.types };
                    const values = self.operands(inst.b);
                    const r = try self.heap.create(RecordObj);
                    errdefer self.heap.destroy(r);
                    r.* = .{ .refs = 1, .names = fields.desc(t).record, .values = try self.heap.alloc(Slot, values.len) };
                    for (values, r.values) |op, *v| v.* = share(s[op]);
                    r.lowered_stats = self.inFunction() and statsShaped(r);
                    self.store(&s[inst.a], .{ .record = r });
                },
                .record_get, .record_read, .field_get_result, .field_get => {
                    const record = s[inst.b].record;
                    const key = switch (inst.op) {
                        .record_get, .record_read => s[inst.c].str.bytes,
                        else => key: {
                            const view: ir.types.View = .{ .descs = self.p.types };
                            const ty = self.p.slot_types[f.slots.start + inst.b];
                            break :key view.desc(ty).record[inst.c].name;
                        },
                    };
                    const checked = inst.op == .record_get or inst.op == .field_get_result;
                    const value: Slot = for (record.names, record.values) |field, item| {
                        if (!std.mem.eql(u8, field.name, key)) continue;
                        if (record.without_metadata and item == .none) {
                            const message = try std.fmt.allocPrint(self.arena, "filesystem entry field `{s}` requires stat=true; this entry was created with stat=false", .{key});
                            return self.fail(.{ .runtime_error = .{ .kind = "metadata-unavailable", .message = message, .span = inst.span } });
                        }
                        break if (checked) try self.successValue(share(item)) else share(item);
                    } else missing: {
                        if (!checked) return self.fail(.{ .missing_field = .{ .name = try self.arena.dupe(u8, key), .span = inst.span } });
                        const failure = try self.arena.create(ResultFailure);
                        failure.* = .{ .kind = .missing_field, .detail = .fromText(try std.fmt.allocPrint(self.arena, "missing field `{s}`", .{key})) };
                        break :missing .{ .result_fail = failure };
                    };
                    self.store(&s[inst.a], value);
                },
                .field_set => {
                    const args = self.operands(inst.b);
                    const view: ir.types.View = .{ .descs = self.p.types };
                    const static_type = self.p.slot_types[f.slots.start + args[0]];
                    const name = view.desc(static_type).record[inst.c].name;
                    const record = s[args[0]].record;
                    const index = for (record.names, 0..) |field, i| {
                        if (std.mem.eql(u8, field.name, name)) break i;
                    } else return self.fail(.{ .missing_field = .{ .name = name, .span = inst.span } });
                    const copy = try self.cloneRecord(record);
                    self.store(&copy.values[index], share(s[args[1]]));
                    self.store(&s[inst.a], .{ .record = copy });
                },
                .process_command => {
                    const args = self.operands(inst.b);
                    const target = switch (s[args[0]]) { .str => |v| v.bytes, .path => |v| v.bytes, else => unreachable };
                    if (std.mem.indexOfScalar(u8, target, 0) != null) return self.fail(.{ .runtime_error = .{ .kind = "nul-target", .message = "run target cannot contain NUL", .span = inst.span } });
                    const argv = s[args[1]].list.items.items;
                    if (argv.len == 0) return self.fail(.{ .runtime_error = .{ .kind = "argv-empty", .message = "argv must include argv[0], the child program name", .span = inst.span } });
                    for (argv) |word| {
                        const bytes = switch (word) { .str => |v| v.bytes, .path => |v| v.bytes, else => unreachable };
                        if (std.mem.indexOfScalar(u8, bytes, 0) != null) return self.fail(.{ .runtime_error = .{ .kind = "nul-argv", .message = "argv items cannot contain NUL bytes", .span = inst.span } });
                    }
                    if (args[3] != ir.none and s[args[3]] == .record) {
                        for (s[args[3]].record.values) |value| {
                            if (value != .list) continue;
                            for (value.list.items.items, 0..) |entry, index| {
                                if (entry != .path) {
                                    const message = try std.fmt.allocPrint(self.arena, "an environment list value must be a List[Path], found an item of type {s}", .{slotTypeName(entry)});
                                    return self.fail(.{ .runtime_error = .{ .kind = "env-value", .message = message, .span = inst.span } });
                                }
                                if (std.mem.indexOfScalar(u8, entry.path.bytes, ':') != null) {
                                    const message = try std.fmt.allocPrint(self.arena, "environment path list entry {d} contains the separator `:`", .{index});
                                    return self.fail(.{ .runtime_error = .{ .kind = "env-value", .message = message, .span = inst.span } });
                                }
                            }
                        }
                    }
                    const plan = try self.newList(&.{}, args.len);
                    for (args) |operand| plan.items.appendAssumeCapacity(if (operand == ir.none) @as(Slot, .none) else share(s[operand]));
                    self.store(&s[inst.a], .{ .command = plan });
                },
                .process_run => try self.commandPlan(s, inst, inst.b),
                .spawn_operand_check => try self.checkSpawnOperand(s[inst.a], @enumFromInt(inst.b), inst.span),
                .spawn_env_paths => {
                    var joined: std.ArrayList(u8) = .empty;
                    defer joined.deinit(self.heap);
                    _ = try self.environmentBytes(s[inst.b], &joined, inst.span, .assignment);
                    self.store(&s[inst.a], try self.ownStr(try joined.toOwnedSlice(self.heap)));
                },
                .spawn => try self.spawnChild(s, inst),
                .process_call => try self.processCall(s, inst),
                .process_exit_code => {
                    if (s[inst.b] == .result_fail) return self.failedStatusMethod(if (inst.c == 1) "shell_code" else "exit_code", inst.span);
                    if (inst.c == 1) switch (s[inst.b].process_status) {
                        .exited => |status| self.store(&s[inst.a], try self.successValue(.{ .int = status })),
                        .signal => |signal| self.store(&s[inst.a], try self.successValue(.{ .int = 128 + @as(i64, signal) })),
                        .exec => self.store(&s[inst.a], try self.failureValue("status was neither an exit nor a signal", "status-kind", inst.span)),
                    } else switch (s[inst.b].process_status) {
                        .exited => |status| self.store(&s[inst.a], try self.successValue(.{ .int = status })),
                        .signal, .exec => self.store(&s[inst.a], try self.failureValue("status was not an exit", "status-kind", null)),
                    }
                },
                .list_new => {
                    const items = self.operands(inst.b);
                    if (items.len == 1 and items[0] != inst.a and s[inst.a] == .list and s[inst.a].list.refs == 1 and s[inst.a].list.items.items.len == 1) {
                        const value = share(s[items[0]]);
                        self.store(&s[inst.a].list.items.items[0], value);
                        continue;
                    }
                    const l = try self.newList(&.{}, items.len);
                    for (items) |op| l.items.appendAssumeCapacity(share(s[op]));
                    self.store(&s[inst.a], .{ .list = l });
                },
                .map_new => {
                    const items = self.operands(inst.b);
                    const map = try self.newList(&.{}, items.len);
                    var i: usize = 0;
                    while (i < items.len) : (i += 2) {
                        var pos: usize = 0;
                        while (pos < map.items.items.len) : (pos += 2) {
                            if (valuesEqual(map.items.items[pos], s[items[i]])) break;
                        }
                        if (pos == map.items.items.len) {
                            map.items.appendAssumeCapacity(share(s[items[i]]));
                            map.items.appendAssumeCapacity(share(s[items[i + 1]]));
                        } else self.store(&map.items.items[pos + 1], share(s[items[i + 1]]));
                    }
                    self.store(&s[inst.a], .{ .map = map });
                },
                .map_collect => {
                    const rows = s[inst.b].list.items.items;
                    const map = try self.newList(&.{}, 0);
                    errdefer self.release(.{ .map = map });
                    for (rows) |row| {
                        const key = row.record.values[0];
                        const value = row.record.values[1];
                        var position: usize = 0;
                        while (position < map.items.items.len) : (position += 2) {
                            if (valuesEqual(map.items.items[position], key)) break;
                        }
                        if (position == map.items.items.len) {
                            try map.items.ensureUnusedCapacity(self.heap, 2);
                            map.items.appendAssumeCapacity(share(key));
                            map.items.appendAssumeCapacity(share(value));
                        } else self.store(&map.items.items[position + 1], share(value));
                    }
                    self.store(&s[inst.a], .{ .map = map });
                },
                .map_reduce => {
                    const key = s[inst.b];
                    const item = s[inst.c];
                    var map = s[inst.a].map;
                    if (map.refs != 1) {
                        map = try self.newList(&.{map.items.items}, 0);
                        self.store(&s[inst.a], .{ .map = map });
                    }
                    const items = map.items.items;
                    var position = items.len;
                    var existing: ?usize = null;
                    var index: usize = 0;
                    while (index < items.len) : (index += 2) {
                        switch (std.mem.order(u8, items[index].str.bytes, key.str.bytes)) {
                            .lt => {},
                            .gt => if (position == items.len) { position = index; },
                            .eq => {
                                existing = index;
                                break;
                            },
                        }
                    }
                    const op: ir.ReduceOp = @enumFromInt(inst.d);
                    if (!op.isSum()) try self.validateExtremaItem(item, inst.span);
                    if (existing) |found| {
                        const previous = &items[found + 1];
                        if (op.isSum()) {
                            self.store(previous, try self.reduceSum(previous.*, item, inst.span, .group));
                        } else self.store(previous, share(try self.selectExtrema(previous.*, item, op.isMaximum(), inst.span)));
                    } else {
                        try map.items.ensureUnusedCapacity(self.heap, 2);
                        map.items.items.len += 2;
                        const updated = map.items.items;
                        std.mem.copyBackwards(Slot, updated[position + 2 ..], updated[position .. updated.len - 2]);
                        updated[position] = share(key);
                        updated[position + 1] = share(item);
                    }
                },
                .reduce_key => {
                    const ty = self.p.slot_types[f.slots.start + inst.b];
                    const key = s[inst.b];
                    const converted: ?Slot = switch (key) {
                        .str => share(key),
                        .boolean => |value| .{ .str = .{ .bytes = if (value) "true" else "false", .obj = null } },
                        .int => |value| if (ty == .int) try self.ownStr(try std.fmt.allocPrint(self.heap, "{d}", .{value})) else null,
                        else => null,
                    };
                    if (converted) |text| {
                        self.store(&s[inst.a], text);
                    } else {
                        const name = if (ty == .uint) "UInt" else slotTypeName(key);
                        const message = try std.fmt.allocPrint(self.arena, "reduce-by key must be Str, Int, or Bool, found {s}", .{name});
                        return self.fail(.{ .reduce_type = .{ .span = inst.span, .message = message } });
                    }
                },
                .map_get, .map_index => {
                    const items = s[inst.b].map.items.items;
                    var pos = items.len;
                    while (pos != 0) {
                        pos -= 2;
                        if (valuesEqual(items[pos], s[inst.c])) break;
                    }
                    if (pos == 0 and (items.len == 0 or !valuesEqual(items[0], s[inst.c]))) {
                        var output: std.Io.Writer.Allocating = .init(self.arena);
                        try output.writer.print("map has no key {s}(", .{slotTypeName(s[inst.c])});
                        try writeDebug(&output.writer, s[inst.c]);
                        try output.writer.writeByte(')');
                        if (inst.op == .map_index) return self.fail(.{ .map_index = .{ .span = inst.span, .message = try output.toOwnedSlice() } });
                        const message = try self.ownStr(try self.heap.dupe(u8, output.written()));
                        errdefer self.release(message);
                        const failure = try self.heap.create(ResultFailure);
                        failure.* = .{ .detail = .{ .text = message.str }, .kind = .map_missing, .origin = inst.span + 1, .refs = 1 };
                        self.store(&s[inst.a], .{ .result_fail = failure });
                    } else {
                        const value = share(items[pos + 1]);
                        const result = if (inst.op == .map_index) value else try self.successValue(value);
                        self.store(&s[inst.a], result);
                    }
                },
                .main_cast_arg => {
                    const ty: ir.Type = @enumFromInt(inst.c);
                    self.store(&s[inst.a], try self.mainArgument(s[inst.b], ty, inst.span, inst.d));
                },
                .main_list_str => {
                    const items = s[inst.b].list.items.items;
                    const start = @min(inst.c, items.len);
                    for (items[start..]) |item| if (item != .str) return self.fail(.{ .call_argument_type = .{ .span = inst.span, .found = "List", .expected = null } });
                    const l = try self.newList(&.{items[start..]}, 0);
                    self.store(&s[inst.a], .{ .list = l });
                },
                .slice => {
                    const value = s[inst.b];
                    const start_offset: ?i64 = if (inst.c == ir.none) null else s[inst.c].int;
                    const end_offset: ?i64 = if (inst.d == ir.none) null else s[inst.d].int;
                    switch (value) {
                        .list => |list| {
                            const items = list.items.items;
                            const start = if (start_offset) |offset| sliceOffset(items.len, offset) else 0;
                            const end = @max(start, if (end_offset) |offset| sliceOffset(items.len, offset) else items.len);
                            const result = try self.newList(&.{items[start..end]}, 0);
                            self.store(&s[inst.a], .{ .list = result });
                        },
                        .str, .bytes => |text| {
                            const is_text = value == .str;
                            var count: usize = 0;
                            if (is_text) {
                                for (text.bytes) |byte| if (byte & 0xc0 != 0x80) { count += 1; };
                            } else count = text.bytes.len;
                            const start = if (start_offset) |offset| sliceOffset(count, offset) else 0;
                            const end = @max(start, if (end_offset) |offset| sliceOffset(count, offset) else count);
                            var byte_start = start;
                            var byte_end = end;
                            if (is_text) {
                                byte_start = 0;
                                var position: usize = 0;
                                while (position < start) : (position += 1) {
                                    byte_start += std.unicode.utf8ByteSequenceLength(text.bytes[byte_start]) catch unreachable;
                                }
                                byte_end = byte_start;
                                while (position < end) : (position += 1) {
                                    byte_end += std.unicode.utf8ByteSequenceLength(text.bytes[byte_end]) catch unreachable;
                                }
                            }
                            const result: Str = .{ .bytes = text.bytes[byte_start..byte_end], .obj = if (is_text) share(value).str.obj else share(value).bytes.obj };
                            self.store(&s[inst.a], if (is_text) .{ .str = result } else .{ .bytes = result });
                        },
                        else => unreachable,
                    }
                },
                .list_tail => {
                    const items = s[inst.b].list.items.items;
                    const start = @min(inst.c, items.len);
                    const l = try self.newList(&.{items[start..]}, 0);
                    self.store(&s[inst.a], .{ .list = l });
                },
                .list_concat => {
                    const l = try self.newList(&.{ s[inst.b].list.items.items, s[inst.c].list.items.items }, 0);
                    self.store(&s[inst.a], .{ .list = l });
                },
                .list_extend => {
                    const other = s[inst.b].list;
                    try self.transferOutward(s[inst.b], inst.c);
                    try self.extend(&s[inst.a], other, other.items.items.len);
                },
                .table_print => try self.printTable(s[inst.a].list, if (inst.b == ir.none) null else s[inst.b].list),
                .list_min, .list_max => {
                    const items = s[inst.b].list.items.items;
                    if (items.len == 0) {
                        self.store(&s[inst.a], try self.emptyStreamResult());
                    } else {
                        var selected = items[0];
                        try self.validateExtremaItem(selected, inst.span);
                        for (items[1..]) |item| selected = try self.selectExtrema(selected, item, inst.op == .list_max, inst.span);
                        self.store(&s[inst.a], try self.successValue(share(selected)));
                    }
                },
                .extrema_choose => self.store(&s[inst.a], share(try self.selectExtrema(s[inst.b], s[inst.c], inst.d != 0, inst.span))),
                .empty_stream => self.store(&s[inst.a], try self.emptyStreamResult()),
                .set_empty => self.store(&s[inst.a], .{ .set = try self.newList(&.{}, 0) }),
                .set_add, .set_remove => {
                    const result = try self.combineSets(if (inst.op == .set_add) .set_union else .set_difference, s[inst.b].set.items.items, &.{s[inst.c]});
                    self.store(&s[inst.a], .{ .set = result });
                },
                .set_to_list => self.store(&s[inst.a], .{ .list = try self.newList(&.{s[inst.b].set.items.items}, 0) }),
                .set_union, .set_intersect, .set_difference => {
                    const result = try self.combineSets(inst.op, s[inst.b].set.items.items, s[inst.c].set.items.items);
                    self.store(&s[inst.a], .{ .set = result });
                },
                .set_from_list => {
                    const set = try self.newList(&.{s[inst.b].list.items.items}, 0);
                    const items = set.items.items;
                    std.mem.sort(Slot, items, {}, setKeyLess);
                    var unique: usize = 0;
                    for (items) |item| {
                        if (unique != 0 and setKeyOrder(items[unique - 1], item) == .eq) {
                            self.release(item);
                            continue;
                        }
                        items[unique] = item;
                        unique += 1;
                    }
                    set.items.items.len = unique;
                    self.store(&s[inst.a], .{ .set = set });
                },
                .list_sum => {
                    const list = switch (s[inst.b]) {
                        .list, .set => |items| items,
                        .result_ok => |value| value.?.value.list,
                        .result_fail => return self.fail(.{ .stream_stage = inst.span }),
                        else => unreachable,
                    };
                    var total: i64 = 0;
                    for (list.items.items) |item| {
                        const value = @addWithOverflow(total, item.int);
                        if (value[1] != 0) return self.fail(.{ .arithmetic = .{ .kind = .overflow, .span = inst.span } });
                        total = value[0];
                    }
                    self.store(&s[inst.a], .{ .int = total });
                },
                .list_sort => {
                    var list = s[inst.a].list;
                    if (list.refs > 1) {
                        list = try self.newList(&.{list.items.items}, 0);
                        self.store(&s[inst.a], .{ .list = list });
                    }
                    std.mem.sort(Slot, list.items.items, s[inst.b].boolean, sortKeyLess);
                },
                .list_sort_by => {
                    const rows = s[inst.a].list.items.items;
                    const keys = s[inst.b].list.items.items;
                    if (rows.len != keys.len) return self.fail(.{ .rendered = "zxsh internal error: sort-by key count differs from row count\n" });
                    const indices = try self.heap.alloc(usize, rows.len);
                    defer self.heap.free(indices);
                    for (indices, 0..) |*index, i| index.* = i;
                    std.mem.sort(usize, indices, SortIndices{ .keys = keys, .descending = s[inst.c].boolean }, SortIndices.less);
                    const sorted = try self.newList(&.{}, rows.len);
                    for (indices) |index| sorted.items.appendAssumeCapacity(share(rows[index]));
                    self.store(&s[inst.a], .{ .list = sorted });
                },
                .group_append => {
                    const view: ir.types.View = .{ .descs = self.p.types };
                    const result_type = self.p.slot_types[f.slots.start + inst.a];
                    const fields = view.desc(view.item(result_type)).record;
                    try self.groupAppend(&s[inst.a], fields, s[inst.b], s[inst.c]);
                },
                .list_extend_global => {
                    if (self.parallel_worker) |worker| try self.checkGlobalWrite(inst.a, worker.stage.span);
                    if (!self.initialized[inst.a]) return self.fail(.{ .uninitialized = .{ .global = inst.a, .span = frame.call_span } });
                    const other = s[inst.b].list;
                    try self.transferToGlobal(s[inst.b]);
                    try self.extend(&self.globals[inst.a], other, other.items.items.len);
                },
                .env_int => s[inst.a] = .{ .int = try self.envInt(s[inst.b].str.bytes, s[inst.c].int, inst.span) },
                .time_now => s[inst.a] = .{ .int = epochMillis(std.Io.Timestamp.now(self.host.io, .real).toNanoseconds()) },
                .time_millis => s[inst.a] = .{ .duration = @intCast(@max(0, s[inst.b].int)) },
                .retry_sleep => try self.sleepDuration(s[inst.a].duration, inst.span),
                .main_arity => {
                    const count = s[inst.a].list.items.items.len;
                    if (inst.c & ir.main_call_arity != 0) {
                        const rest = inst.c & ir.main_rest_arity != 0;
                        const fixed = inst.c & ~(ir.main_call_arity | ir.main_rest_arity);
                        if (count < inst.b or (!rest and count > fixed)) return self.fail(.{ .call_arity = .{ .span = inst.span, .required = inst.b, .fixed = fixed, .rest = rest, .found = count } });
                    } else if (count < inst.b or (inst.c == 0 and count != inst.b) or (inst.c >= 2 and count > inst.c - 2)) return self.fail(.{ .main_dispatch = .{ .span = inst.span } });
                },
            }
            return .next;
        }
    }

    /// `env.int(name, fallback)`, as XSH reads it: an unset name gives the
    /// fallback; a set value is trimmed of Unicode whitespace and must be a
    /// decimal `Int` with an optional sign.
    fn envInt(self: *Machine, name: []const u8, fallback: i64, span: u32) error{Failed}!i64 {
        if (name.len == 0 or std.mem.indexOfAny(u8, name, "\x00=") != null) {
            return self.propagate("env-name", "environment names cannot be empty or contain NUL or `=`", span);
        }
        const value = self.activeEnv().get(name) orelse return fallback;
        if (!std.unicode.utf8ValidateSlice(value)) return self.propagate("invalid-utf8", "environment value is not valid UTF-8", span);
        return parseDecimal(trimWhitespace(value)) orelse self.propagate("env-int", "environment value is not an integer", span);
    }

    fn mainArgument(self: *Machine, value: Slot, ty: ir.Type, span: u32, implicit_decl: u32) (Error || error{Failed})!Slot {
        const view: ir.types.View = .{ .descs = self.p.types };
        const item = view.present(ty);
        if (ty != item and value == .none) return .none;
        if (item == .str and value == .str) return share(value);
        if (item == .path or item == .rel_path) {
            const path: ?[]const u8 = switch (value) {
                .path => |text| text.bytes,
                .str => |text| text.bytes,
                else => null,
            };
            if (path) |bytes| {
                if (value == .str and std.mem.indexOfScalar(u8, bytes, 0) != null) return self.fail(.{ .nul_path = .{ .span = span } });
                if (item == .rel_path and @import("types.zig").relativePathProblem(bytes) != null) {
                    if (implicit_decl != ir.none) return self.fail(.{ .main_dispatch = .{ .span = implicit_decl } });
                    return self.fail(.{ .call_argument_type = .{ .span = span, .found = "Path", .expected = ty } });
                }
                return if (value == .path) share(value) else self.ownPath(try self.heap.dupe(u8, bytes));
            }
        }
        return self.fail(.{ .call_argument_type = .{ .span = span, .found = slotTypeName(value), .expected = ty } });
    }

    fn uintRecordHolds(self: *Machine, value: Slot, input: ir.Type, wanted: ir.Type, depth: usize) bool {
        std.debug.assert(depth <= @import("types.zig").max_type_depth);
        const view: ir.types.View = .{ .descs = self.p.types };
        const record = value.record;
        for (view.desc(input).record, view.desc(wanted).record) |source, target| {
            if (source.ty == target.ty) continue;
            const index = for (record.names, 0..) |field, i| {
                if (std.mem.eql(u8, field.name, source.name)) break i;
            } else return false;
            const item = record.values[index];
            if (source.ty == .int and view.present(target.ty) == .uint and item.int < 0) return false;
            if (view.isRecord(source.ty) and view.isRecord(target.ty) and !self.uintRecordHolds(item, source.ty, target.ty, depth + 1)) return false;
        }
        return true;
    }

    fn checkCallTarget(self: *Machine, target: u32, span: u32) error{Failed}!void {
        if (self.frames.items.len - 1 >= max_call_depth) {
            return self.fail(.{ .stack_overflow = .{ .span = span, .callee = target } });
        }
        const callee = self.p.functions[target];
        const owner = if (self.parallel_worker) |worker| worker.stage.parent else self;
        for (self.p.captures[callee.captures.start..][0..callee.captures.len]) |g| {
            if (!owner.initialized[g]) return self.fail(.{ .uninitialized = .{ .global = g, .span = span } });
        }
    }

    fn callPureHandle(self: *Machine, caller: Frame, inst: ir.Inst) (Error || error{Failed})!void {
        const slots = self.operands(inst.b);
        const source = self.slotsOf(caller);
        const function = self.p.functions[source[slots[0]].pure_handle];
        const targets = function.pure_entrypoints.?;
        const required = function.params - (targets.len - 1);
        const args = slots[1..];
        if (args.len < required or args.len > function.params) {
            return self.fail(.{ .call_arity = .{ .span = inst.span, .required = required, .fixed = function.params, .rest = false, .found = args.len } });
        }
        for (args, self.p.slot_types[function.slots.start..][0..args.len]) |arg, ty| {
            var path: SchemaPath = .{};
            if (try self.checkSchema(source[arg], ty, &path, 0, null) != null) {
                return self.fail(.{ .call_argument_type = .{ .span = inst.span, .found = slotTypeName(source[arg]), .expected = ty } });
            }
        }
        const target = self.p.extra[targets.start + args.len - required];
        try self.checkCallTarget(target, inst.span);
        try self.newFrame(target, inst.a, inst.span);
        const from = self.slotsOf(caller);
        const frame = &self.frames.items[self.frames.items.len - 1];
        frame.boxes_unit = function.ret == .unit;
        const to = self.slotsOf(frame.*);
        for (args, to[0..args.len]) |arg, *slot| slot.* = share(from[arg]);
    }

    fn callProcHandle(self: *Machine, caller: Frame, inst: ir.Inst) (Error || error{Failed})!void {
        const slots = self.operands(inst.b);
        const source = self.slotsOf(caller);
        const target = source[slots[0]].proc_handle;
        const function = self.p.functions[target];
        const args = slots[1..];
        if (args.len != function.params) return self.fail(.{ .call_arity = .{ .span = inst.span, .required = function.params, .fixed = function.params, .rest = false, .found = args.len } });
        for (args, self.p.slot_types[function.slots.start..][0..args.len]) |arg, ty| {
            var path: SchemaPath = .{};
            if (try self.checkSchema(source[arg], ty, &path, 0, null) != null) return self.fail(.{ .call_argument_type = .{ .span = inst.span, .found = slotTypeName(source[arg]), .expected = ty } });
        }
        if (self.parallel_worker != null and !try @import("verify.zig").workerCode(self.heap, self.p, target)) {
            return self.fail(.{ .dynamic_unsupported = .{ .message = "external effects or nested workers in a multi-worker par-map callback are not supported by zxsh yet", .span = inst.span } });
        }
        try self.checkCallTarget(target, inst.span);
        try self.newFrame(target, inst.a, inst.span);
        const frame = &self.frames.items[self.frames.items.len - 1];
        frame.wraps_proc_result = true;
        frame.observes_result = true;
        const from = self.slotsOf(caller);
        const to = self.slotsOf(frame.*);
        for (args, to[0..args.len]) |arg, *slot| slot.* = share(from[arg]);
    }

    // Rust XSH's lowered evaluator stores a {blanks, blobs, code, comments}
    // record built inside a function as a stats value, which its erased
    // Record and Map checks reject; the top level keeps plain records.
    fn statsShaped(record: *const RecordObj) bool {
        const names = [_][]const u8{ "blanks", "blobs", "code", "comments" };
        if (record.names.len != names.len) return false;
        for (record.names, names) |field, name| if (!std.mem.eql(u8, field.name, name)) return false;
        return record.values[0] == .int and record.values[1] == .map and record.values[2] == .int and record.values[3] == .int;
    }

    fn inFunction(self: *const Machine) bool {
        return self.frames.items.len != 0 and self.frames.items[self.frames.items.len - 1].func != 0;
    }

    fn erasedStats(self: *const Machine, v: Slot) bool {
        return v == .record and v.record.lowered_stats and self.inFunction();
    }

    fn holds(self: *Machine, v: Slot, t: ir.Type) bool {
        const view: ir.types.View = .{ .descs = self.p.types };
        return switch (t) {
            .int => v == .int,
            .float => v == .float,
            .uint => v == .int and v.int >= 0,
            .duration => v == .duration,
            .bool => v == .boolean,
            .str => v == .str,
            .bytes => v == .bytes,
            .regex => v == .regex,
            .path => v == .path,
            .rel_path => v == .path and @import("types.zig").relativePathProblem(v.path.bytes) == null,
            .null => v == .none,
            .unit => v == .unit,
            .any => true,
            .pure_handle => v == .pure_handle,
            .proc_handle => v == .proc_handle,
            .env_path_list => v == .list,
            .erased_record => v == .record and !self.erasedStats(v),
            .poison => false,
            .sqlite_db => v == .database,
            .ssh_session => v == .ssh_session,
            .net_job => v == .net_job,
            .fs_root => v == .fs_root,
            .process_handle => v == .process_handle,
            .fs_lock => v == .fs_lock,
            .command => v == .command,
            .process_status => v == .process_status,
            _ => switch (view.desc(t)) {
                .module_handle, .loaded_module => v == .module_handle,
                .module_callable => v == .module_callable and v.module_callable.ty == t,
                .function_ref => v == .function_ref,
                .callable => |signature| if (signature.pure) v == .pure_handle else v == .proc_handle,
                .@"union" => |members| for (members) |m| {
                    if (self.holds(v, m)) break true;
                } else false,
                .enumeration => v == .tag and v.tag.declaration == t,
                .result => |item| switch (v) {
                    .result_ok => |success| if (success) |value| self.holds(value.value, item) else self.holds(.unit, item),
                    .result_fail => true,
                    else => false,
                },
                .failure => v == .result_fail or v == .typed_error,
                .typed_result => |result| switch (v) {
                    .result_ok => |success| if (success) |value| self.holds(value.value, result.item) else self.holds(.unit, result.item),
                    .result_fail => |failure| if (view.present(result.failure) == .str) failure.typed_string and (!failure.typed_null or view.isOptional(result.failure)) else if (failure.errorVariant()) |variant| variant.family == result.failure else false,
                    else => false,
                },
                .error_family => switch (v) {
                    .typed_error => |typed| typed.family == t,
                    .result_fail => |failure| if (failure.errorVariant()) |variant| variant.family == t else false,
                    else => false,
                },
                .list => v == .list,
                .nonempty => v == .list and v.list.items.items.len != 0,
                .set => v == .set,
                .stream => v == .stream,
                .map => v == .map,
                .record => v == .record,
                .optional => |inner| v == .none or self.holds(v, inner),
                .scalar, .nominal_record, .cli_reset_list => unreachable,
            },
        };
    }

    const SchemaPath = struct {
        const Segment = union(enum) { field: []const u8, index: usize, map_key: Slot };
        segments: [@import("types.zig").max_type_depth + 1]Segment = undefined,
        len: usize = 0,

        fn push(self: *SchemaPath, segment: Segment) void {
            std.debug.assert(self.len < self.segments.len);
            self.segments[self.len] = segment;
            self.len += 1;
        }

        fn format(self: *const SchemaPath, arena: std.mem.Allocator) Error![]const u8 {
            var output: std.Io.Writer.Allocating = .init(arena);
            if (self.len == 0) try output.writer.writeByte('$');
            for (self.segments[0..self.len]) |segment| switch (segment) {
                .field => |name| {
                    if (output.written().len != 0) try output.writer.writeByte('.');
                    try output.writer.writeAll(name);
                },
                .index => |index| {
                    if (output.written().len == 0) try output.writer.writeByte('$');
                    try output.writer.print("[{d}]", .{index});
                },
                .map_key => |key| {
                    if (output.written().len == 0) try output.writer.writeByte('$');
                    try output.writer.writeByte('[');
                    switch (key) {
                        .str => |text| try std.json.Stringify.value(text.bytes, .{}, &output.writer),
                        .int => |number| try output.writer.print("{d}", .{number}),
                        .boolean => |value| try output.writer.writeAll(if (value) "true" else "false"),
                        .duration => |millis| try output.writer.print("{d}ms", .{millis}),
                        else => try output.writer.writeAll(slotTypeName(key)),
                    }
                    try output.writer.writeByte(']');
                },
            };
            return output.written();
        }
    };

    const SchemaFailure = struct {
        path: []const u8,
        ty: ir.Type,
        value: Slot = .unit,
        missing_field: ?[]const u8 = null,
        map_key_path: ?[]const u8 = null,
        bad_wire: ?[]const u8 = null,

        fn render(self: SchemaFailure, arena: std.mem.Allocator, view: ir.types.View) Error![]const u8 {
            if (self.bad_wire) |input| {
                var message: std.Io.Writer.Allocating = .init(arena);
                try message.writer.print("schema check failed at {s}: unknown wire string ", .{self.path});
                try writeDebugString(&message.writer, input);
                try message.writer.print(" for {s}", .{view.desc(self.ty).enumeration.name});
                return message.written();
            }
            if (self.missing_field) |name| return std.fmt.allocPrint(arena, "schema check failed at {s}: missing required field {s}", .{ self.path, name });
            if (self.map_key_path) |key_path| return std.fmt.allocPrint(arena, "schema check failed at {s}: expected {s} key at {s}", .{ self.path, try view.name(arena, self.ty), key_path });
            const name = switch (view.desc(self.ty)) {
                .list => "List",
                .record => "Record",
                else => try view.name(arena, self.ty),
            };
            return std.fmt.allocPrint(arena, "schema check failed at {s}: expected {s}, found {s}", .{ self.path, name, slotTypeName(self.value) });
        }
    };

    // A replacement is owned by the caller even on failure. Passing null only
    // validates, so checked call boundaries never implicitly decode wire values.
    fn checkSchema(self: *Machine, value: Slot, wanted: ir.Type, path: *SchemaPath, depth: usize, replacement: ?*?Slot) Error!?SchemaFailure {
        if (depth > @import("types.zig").max_type_depth) return .{ .path = try path.format(self.arena), .ty = wanted, .value = value };
        std.debug.assert(path.len <= depth and depth <= @import("types.zig").max_type_depth);
        const view: ir.types.View = .{ .descs = self.p.types };
        if (wanted == .env_path_list) return .{ .path = try path.format(self.arena), .ty = wanted, .value = value };
        if (wanted == .pure_handle and value == .function_ref and value.function_ref != 0) if (replacement) |output| {
            output.* = .{ .pure_handle = value.function_ref };
            return null;
        };
        switch (view.desc(wanted)) {
            .record => |fields| {
                if (value != .record) return .{ .path = try path.format(self.arena), .ty = wanted, .value = value };
                for (fields) |field| {
                    const index = for (value.record.names, 0..) |actual, i| {
                        if (std.mem.eql(u8, field.name, actual.name)) break i;
                    } else return .{ .path = try path.format(self.arena), .ty = wanted, .missing_field = field.name };
                    const previous_len = path.len;
                    path.push(.{ .field = field.name });
                    defer path.len = previous_len;
                    var child: ?Slot = null;
                    errdefer if (child) |slot| self.release(slot);
                    if (try self.checkSchema(value.record.values[index], field.ty, path, depth + 1, if (replacement != null) &child else null)) |failure| {
                        if (child) |slot| self.release(slot);
                        return failure;
                    }
                    if (child) |slot| {
                        const output = replacement.?;
                        if (output.* == null) {
                            const copy = try self.cloneRecord(value.record);
                            output.* = .{ .record = copy };
                        }
                        self.store(&output.*.?.record.values[index], slot);
                    }
                }
            },
            .enumeration => |enumeration| {
                if (self.holds(value, wanted)) return null;
                if (replacement != null and value == .str) if (enumeration.wire_values) |values| {
                    for (values, 0..) |wire, ordinal| {
                        if (!std.mem.eql(u8, wire, value.str.bytes)) continue;
                        replacement.?.* = .{ .tag = .{ .declaration = wanted, .ordinal = @intCast(ordinal) } };
                        return null;
                    }
                    return .{ .path = try path.format(self.arena), .ty = wanted, .bad_wire = value.str.bytes };
                };
                return .{ .path = try path.format(self.arena), .ty = wanted, .value = value };
            },
            .list, .nonempty => |item_ty| {
                if (value != .list or (view.desc(wanted) == .nonempty and value.list.items.items.len == 0)) return .{ .path = try path.format(self.arena), .ty = wanted, .value = value };
                for (value.list.items.items, 0..) |item, i| {
                    const previous_len = path.len;
                    path.push(.{ .index = i });
                    defer path.len = previous_len;
                    var child: ?Slot = null;
                    errdefer if (child) |slot| self.release(slot);
                    if (try self.checkSchema(item, item_ty, path, depth + 1, if (replacement != null) &child else null)) |failure| {
                        if (child) |slot| self.release(slot);
                        return failure;
                    }
                    if (child) |slot| {
                        const output = replacement.?;
                        if (output.* == null) {
                            const copy = try self.newList(&.{value.list.items.items}, 0);
                            output.* = .{ .list = copy };
                        }
                        self.store(&output.*.?.list.items.items[i], slot);
                    }
                }
                return null;
            },
            .map => |map| {
                const entries = switch (value) {
                    .map => |items| items.items.items,
                    .record => |record| entries: {
                        if (replacement == null or map.key != .str or record.without_metadata or self.erasedStats(value)) return .{ .path = try path.format(self.arena), .ty = wanted, .value = value };
                        const items = try self.newList(&.{}, record.names.len * 2);
                        replacement.?.* = .{ .map = items };
                        for (record.names, record.values) |field, slot| {
                            items.items.appendAssumeCapacity(try self.ownStr(try self.heap.dupe(u8, field.name)));
                            items.items.appendAssumeCapacity(share(slot));
                        }
                        break :entries items.items.items;
                    },
                    else => return .{ .path = try path.format(self.arena), .ty = wanted, .value = value },
                };
                const indexes = try self.heap.alloc(usize, entries.len / 2);
                defer self.heap.free(indexes);
                for (indexes, 0..) |*index, i| index.* = i * 2;
                const sortable = if (indexes.len == 0) false else sortable: {
                    const first = entries[0];
                    switch (first) {
                        .str, .bytes, .int, .boolean, .duration, .path => {},
                        else => break :sortable false,
                    }
                    for (indexes[1..]) |index| if (std.meta.activeTag(entries[index]) != std.meta.activeTag(first)) break :sortable false;
                    break :sortable true;
                };
                if (sortable) std.mem.sort(usize, indexes, entries, struct {
                    fn less(items: []const Slot, left: usize, right: usize) bool {
                        return mapKeyLess({}, items[left], items[right]);
                    }
                }.less);
                for (indexes) |i| {
                    const key = entries[i];
                    if (!self.holds(key, map.key)) {
                        const parent = try path.format(self.arena);
                        path.push(.{ .map_key = key });
                        const key_path = try path.format(self.arena);
                        path.len -= 1;
                        return .{ .path = parent, .ty = map.key, .value = key, .map_key_path = key_path };
                    }
                    const previous_len = path.len;
                    path.push(.{ .map_key = key });
                    defer path.len = previous_len;
                    var child: ?Slot = null;
                    errdefer if (child) |slot| self.release(slot);
                    if (try self.checkSchema(entries[i + 1], map.value, path, depth + 1, if (replacement != null) &child else null)) |failure| {
                        if (child) |slot| self.release(slot);
                        return failure;
                    }
                    if (child) |slot| {
                        const output = replacement.?;
                        if (output.* == null) {
                            const copy = try self.newList(&.{entries}, 0);
                            output.* = .{ .map = copy };
                        }
                        self.store(&output.*.?.map.items.items[i + 1], slot);
                    }
                }
                return null;
            },
            .result, .typed_result => {
                if (value == .result_ok) {
                    const success = if (value.result_ok) |payload| payload.value else Slot.unit;
                    const item = switch (view.desc(wanted)) { .result => |ty| ty, .typed_result => |result| result.item, else => unreachable };
                    if (try self.checkSchema(success, item, path, depth + 1, null) == null) return null;
                } else if (self.holds(value, wanted)) return null;
                return .{ .path = try path.format(self.arena), .ty = wanted, .value = value };
            },
            .optional => |inner| if (value != .none) return self.checkSchema(value, inner, path, depth + 1, replacement),
            .set => |item_ty| {
                if (value != .set) return .{ .path = try path.format(self.arena), .ty = wanted, .value = value };
                for (value.set.items.items) |item| {
                    if (try self.checkSchema(item, item_ty, path, depth + 1, null)) |failure| return failure;
                }
            },
            else => if (!self.holds(value, wanted)) return .{ .path = try path.format(self.arena), .ty = wanted, .value = value },
        }
        return null;
    }

    fn scriptPath(self: *Machine, root: []const u8, name: []const u8) error{OutOfMemory}![]const u8 {
        const safe = try self.arena.dupe(u8, if (trimWhitespace(name).len == 0) "tmp" else name);
        for (safe) |*c| switch (c.*) {
            '/', '\\', ':', 0 => c.* = '_',
            else => {},
        };
        self.temp_paths += 1;
        const file = try std.fmt.allocPrint(self.arena, "{s}-{d}", .{ safe, self.temp_paths });
        return std.fs.path.join(self.arena, &.{ root, file });
    }

    fn testTemp(self: *Machine, s: []Slot, inst: ir.Inst) (Error || error{Failed})!void {
        const ops = self.operands(inst.b);
        const context = s[ops[0]].record;
        const root_index = for (context.names, 0..) |field, i| {
            if (std.mem.eql(u8, field.name, "temp_root")) break i;
        } else return self.fail(.{ .runtime_error = .{ .kind = "missing-field", .message = "missing `temp_root`", .span = inst.span } });
        const root = context.values[root_index].path.bytes;
        const name = if (ops[1] == ir.none) "" else s[ops[1]].str.bytes;
        const path = try self.scriptPath(root, name);
        if (inst.c == 1) {
            std.Io.Dir.cwd().createDirPath(self.host.io, path) catch |err| return self.propagate("test-temp", @errorName(err), inst.span);
        } else if (inst.c == 2) {
            std.Io.Dir.cwd().createDirPath(self.host.io, root) catch |err| return self.propagate("test-temp", @errorName(err), inst.span);
            const contents = if (ops[2] == ir.none) "" else s[ops[2]].bytes.bytes;
            std.Io.Dir.cwd().writeFile(self.host.io, .{ .sub_path = path, .data = contents }) catch |err| return self.propagate("test-temp", @errorName(err), inst.span);
        }
        self.store(&s[inst.a], try self.ownPath(try self.heap.dupe(u8, path)));
    }

    fn childCwd(self: *const Machine) ?[]const u8 {
        return if (std.mem.eql(u8, self.cwd, self.process_cwd)) null else self.cwd;
    }

    fn slotType(self: *const Machine, slot: u32) ir.Type {
        const frame = self.frames.items[self.frames.items.len - 1];
        return self.p.slot_types[self.p.functions[frame.func].slots.start + slot];
    }

    fn spawnFailure(self: *Machine, err: process.SpawnError, target: []const u8, span: u32) Error!Slot {
        return switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            error.FileNotFound => self.failureValue(try std.fmt.allocPrint(self.arena, "executable not found: \"{s}\"", .{target}), "not-found", span),
            error.AccessDenied, error.InvalidExe => self.failureValue("path is not an executable file", "not-executable", span),
            else => self.failureValue(@errorName(err), "process-spawn", span),
        };
    }

    fn checkSpawnOperand(self: *Machine, value: Slot, check: ir.SpawnOperandCheck, span: u32) error{Failed}!void {
        switch (check) {
            .accept => _ = try self.acceptedExitCodes(value, span),
            .cpumax => if (value.int <= 0) {
                return self.fail(.{ .runtime_error = .{ .kind = "cpu-max", .message = "cpu_max must be positive", .span = span } });
            },
            .word, .argv_item => if (std.mem.indexOfScalar(u8, value.str.bytes, 0) != null) {
                if (check == .word) return self.fail(.{ .nul_path = .{ .span = span } });
                return self.fail(.{ .runtime_error = .{ .kind = "nul-argv", .message = "argv items cannot contain NUL bytes", .span = span } });
            },
            .argv_splice, .command_splice => {
                const items = value.list.items.items;
                if (check == .command_splice and items.len == 0) {
                    return self.fail(.{ .runtime_error = .{ .kind = "empty-command", .message = "spliced command is empty: its first element names the program to run", .span = span } });
                }
                for (items) |item| {
                    const bytes = switch (item) {
                        .str => |text| text.bytes,
                        .path => |path| path.bytes,
                        else => continue,
                    };
                    if (std.mem.indexOfScalar(u8, bytes, 0) != null) return self.fail(.{ .runtime_error = .{ .kind = "nul-argv", .message = "argv items cannot contain NUL bytes", .span = span } });
                }
            },
        }
    }

    fn spawnChild(self: *Machine, s: []Slot, inst: ir.Inst) (Error || error{Failed, WithinExpired})!void {
        const items = self.operands(inst.b);
        if (inst.c == ir.none) return self.commandPlan(s, inst, items[0]);
        const flags: ir.RunFlags = @bitCast(inst.c);
        const args = items[0 .. items.len - flags.trailing()];
        var trailing = items[args.len..];
        const target = s[args[0]].str;
        const timeout = if (flags.timeout) s[takeOperand(&trailing)].duration else null;
        const accept: ?SpawnAccept = if (flags.accept) .{
            .target = target,
            .codes = try self.acceptedExitCodes(s[takeOperand(&trailing)], inst.span),
        } else null;
        if (flags.cpumax) try self.checkSpawnOperand(s[takeOperand(&trailing)], .cpumax, inst.span);
        const stdin_slot = if (flags.stdin != .none) s[takeOperand(&trailing)] else .none;
        const input = if (flags.stdin == .bytes) stdin_slot.bytes else null;
        const paths: std.EnumArray(ir.RunFlags.Stream, []const u8) = .init(.{
            .none = "",
            .stdin = if (flags.stdin == .file) stdin_slot.str.bytes else "",
            .stdout = if (flags.stdout != .none) s[takeOperand(&trailing)].str.bytes else "",
            .stderr = if (flags.stderr != .none) s[takeOperand(&trailing)].str.bytes else "",
        });
        var environment: ?std.process.Environ.Map = null;
        defer if (environment) |*map| map.deinit();
        if (flags.overlays != 0) {
            environment = try self.activeEnv().clone(self.heap);
            for (0..flags.overlays) |_| {
                const name = s[takeOperand(&trailing)].str.bytes;
                try environment.?.put(name, s[takeOperand(&trailing)].str.bytes);
            }
        }
        const env = if (environment) |*map| map else self.activeEnv();
        try self.host.out.flush();
        try self.host.err.flush();
        var scratch = std.heap.ArenaAllocator.init(self.heap);
        defer scratch.deinit();
        const resolution = try self.resolveExec(scratch.allocator(), self.cwd, target.bytes, env.get("PATH"));
        if (resolution != .path) {
            self.store(&s[inst.a], try self.execResolutionFailure(scratch.allocator(), resolution, target.bytes, inst.span));
            return;
        }
        const argv = try scratch.allocator().alloc([]const u8, args.len);
        argv[0] = resolution.path;
        for (args[1..], argv[1..]) |slot, *arg| arg.* = s[slot].str.bytes;

        var files: std.EnumArray(ir.RunFlags.Stream, ?std.Io.File) = .initFill(null);
        defer for (files.values) |file| if (file) |open| open.close(self.host.io);
        var previous: ir.RunFlags.Stream = .none;
        var previous_path: []const u8 = "";
        var shared: ?std.Io.File = null;
        for (0..3) |index| {
            const stream = flags.redirectStream(@intCast(index));
            if (stream == .none) break;
            const mode = flags.redirectMode(stream);
            defer previous = stream;
            if (mode == .bytes) continue;
            const path = try absoluteHostPath(scratch.allocator(), self.cwd, paths.get(stream));
            defer previous_path = path;
            if ((stream == .stdout and previous == .stderr or stream == .stderr and previous == .stdout) and
                mode == flags.redirectMode(previous) and sameRedirectionPath(path, previous_path))
            {
                shared = files.get(previous);
                continue;
            }
            const file = try self.openRunRedirection(path, if (stream == .stdin) .none else mode, inst.span, &s[inst.a]) orelse return;
            files.set(stream, file);
        }
        return self.launchHandle(s, inst, .{
            .argv = argv,
            .environ_map = env,
            .cwd = self.childCwd(),
            .stdin = if (files.get(.stdin)) |file| .{ .file = file } else if (flags.stdin == .bytes) .pipe else .inherit,
            .stdout = if (files.get(.stdout) orelse shared) |file| .{ .file = file } else .inherit,
            .stderr = if (files.get(.stderr) orelse shared) |file| .{ .file = file } else .inherit,
        }, .{ .timeout = timeout, .accept = accept, .input = input });
    }

    fn sameRedirectionPath(left: []const u8, right: []const u8) bool {
        var left_components = std.mem.tokenizeScalar(u8, left, '/');
        var right_components = std.mem.tokenizeScalar(u8, right, '/');
        while (true) {
            const a = nextRedirectionComponent(&left_components) orelse return nextRedirectionComponent(&right_components) == null;
            const b = nextRedirectionComponent(&right_components) orelse return false;
            if (!std.mem.eql(u8, a, b)) return false;
        }
    }

    fn nextRedirectionComponent(components: *std.mem.TokenIterator(u8, .scalar)) ?[]const u8 {
        while (components.next()) |part| {
            if (!std.mem.eql(u8, part, ".")) return part;
        }
        return null;
    }

    fn launchHandle(self: *Machine, s: []Slot, inst: ir.Inst, options: process.SpawnOptions, policy: SpawnPolicy) (Error || error{Failed, WithinExpired})!void {
        const io = self.host.io;
        const clock = if (self.host.scripts) |scripts| scripts.clock else null;
        const handle = try self.heap.create(ProcessHandle);
        if (clock) |active| if (!active.beginWorkerLaunch()) {
            self.heap.destroy(handle);
            return self.fail(.{ .test_stop = .{ .skip = false, .message = "test interrupted" } });
        };
        const child = process.Child.spawn(self.host.gpa, io, options) catch |err| {
            if (clock) |active| active.finishWorkerLaunch(null);
            if (policy.observation) |observed| observed.file.close(io);
            self.heap.destroy(handle);
            self.store(&s[inst.a], try self.spawnFailure(err, options.argv[0], inst.span));
            return;
        };
        handle.* = .{
            .id = self.next_process_handle_id, .pid = child.status.pid, .child = child, .clock = clock,
            .group = .{ .pid = child.status.pid, .group = child.status.pgid != null, .next = null },
            .relay = .{ .io = io }, .deadline = timeoutDeadline(io, policy.timeout),
            .accept = policy.accept, .observation = policy.observation,
        };
        if (policy.accept) |accept| _ = share(.{ .str = accept.target });
        self.next_process_handle_id += 1;
        handle.owner = self;
        handle.hook_owned = self.hook_frame != null;
        self.live_handles.append(&handle.node);
        if (clock) |active| active.finishWorkerLaunch(&handle.group);
        const value = Slot{ .process_handle = handle };
        const result = try self.successValue(value);
        errdefer self.release(result);
        if (policy.input) |input| {
            if (inst.c == ir.none) {
                try self.writeSpawnInput(&handle.child.?, input.bytes, inst.span);
            } else {
                handle.input = .{ .bytes = share(.{ .bytes = input }).bytes };
                const input_error = prepareSpawnPipe(handle.child.?.stdin.?) orelse self.pumpSpawnInput(handle);
                if (input_error) |code| {
                    const failure = try self.spawnInputFailure(handle, code, inst.span);
                    self.store(&s[inst.a], failure);
                    self.release(result);
                    return;
                }
            }
        }
        try self.ownHost(value);
        self.store(&s[inst.a], result);
    }

    fn writeSpawnInput(self: *Machine, child: *process.Child, input: []const u8, span: u32) error{Failed, WithinExpired}!void {
        const pipe = child.stdin orelse return;
        if (input.len != 0 and prepareSpawnPipe(pipe) != null)
            return self.propagate("process-spawn", "could not write standard input", span);
        var written: usize = 0;
        while (written < input.len) {
            if (self.shutdownRequested() or (self.hook_frame != null and shutdown.escalation.load(.acquire) != 0)) return;
            try self.checkWithin();
            try self.checkWorkerStop();
            try self.checkTestDeadline();
            const pending = input[written..];
            const count = std.c.write(pipe.handle, pending.ptr, @min(pending.len, 64 * 1024));
            switch (std.posix.errno(count)) {
                .SUCCESS => written += @intCast(count),
                .PIPE => break,
                .INTR => continue,
                .AGAIN => {
                    var fds = [_]std.posix.pollfd{.{ .fd = pipe.handle, .events = std.posix.POLL.OUT, .revents = 0 }};
                    switch (std.posix.errno(std.c.poll(&fds, fds.len, 10))) {
                        .SUCCESS, .INTR => continue,
                        else => return self.propagate("process-spawn", "could not write standard input", span),
                    }
                },
                else => return self.propagate("process-spawn", "could not write standard input", span),
            }
        }
        child.closeStdin(self.host.io);
    }

    fn prepareSpawnPipe(pipe: std.Io.File) ?std.posix.E {
        const flags = std.c.fcntl(pipe.handle, std.c.F.GETFL);
        if (flags < 0) return std.posix.errno(flags);
        const nonblocking: c_int = @bitCast(std.posix.O{ .NONBLOCK = true });
        const rc = std.c.fcntl(pipe.handle, std.c.F.SETFL, flags | nonblocking);
        return if (rc < 0) std.posix.errno(rc) else null;
    }

    fn pumpSpawnInput(self: *Machine, handle: *ProcessHandle) ?std.posix.E {
        const input = if (handle.input) |*input| input else return null;
        const pending = input.bytes.bytes[input.written..];
        if (pending.len != 0) {
            const count = std.c.write(handle.child.?.stdin.?.handle, pending.ptr, @min(pending.len, 64 * 1024));
            switch (std.posix.errno(count)) {
                .SUCCESS => {
                    if (count == 0) return .IO;
                    input.written += @intCast(count);
                    if (input.written < input.bytes.bytes.len) return null;
                },
                .PIPE => {},
                .INTR, .AGAIN => return null,
                else => |code| return code,
            }
        }
        handle.child.?.closeStdin(self.host.io);
        self.clearSpawnInput(handle);
        return null;
    }

    fn clearSpawnInput(self: *Machine, handle: *ProcessHandle) void {
        if (handle.input) |input| self.release(.{ .bytes = input.bytes });
        handle.input = null;
    }

    fn spawnInputFailure(self: *Machine, handle: *ProcessHandle, code: std.posix.E, span: u32) Error!Slot {
        self.stopHandle(handle, @intFromEnum(std.posix.SIG.KILL), 0);
        const message = try osErrorMessage(self.heap, code);
        defer self.heap.free(message);
        const result = try self.failureValue(message, "io", span);
        result.result_fail.errno = @intFromEnum(code);
        return result;
    }

    /// Signals the handle's process group, waits `grace_ms` for the child to
    /// exit, then kills the group and reaps the child.
    fn stopHandle(self: *Machine, handle: *ProcessHandle, signal: u8, grace_ms: u64) void {
        const io = self.host.io;
        var child = handle.child orelse return;
        handle.child = null;
        self.clearSpawnInput(handle);
        handle.unlink();
        defer self.settleObservation(handle);
        defer if (handle.clock) |clock| clock.removeWorkerGroup(&handle.group);
        if (handle.relay.signal == 0) {
            _ = if (child.status.pgid != null) child.signalGroup(signal) else child.signal(signal);
        }
        if (child.tryWait() == null) {
            const grace: std.Io.Timeout = .{ .deadline = timeoutDeadline(io, grace_ms).? };
            const finished = child.waitChecking(io, grace, handle.relay.checkpoint()) catch null;
            if (finished == null) _ = child.killGroup(io) catch null;
        }
        child.deinit(io);
    }

    fn stopLiveHandles(self: *Machine) void {
        var cursor = self.live_handles.first;
        while (cursor) |node| : (cursor = node.next) {
            const handle: *ProcessHandle = @alignCast(@fieldParentPtr("node", node));
            Relay.relay(&handle.relay, handle.child.?.status);
        }
        while (self.live_handles.first) |node| {
            const handle: *ProcessHandle = @alignCast(@fieldParentPtr("node", node));
            self.stopHandle(handle, handle.relay.signal, cancel_grace_ms);
        }
    }

    fn signalArgument(self: *Machine, s: []const Slot, slot: u32, span: u32) Error!union(enum) { signal: host_process.Signal, failure: Slot } {
        const parsed = host_process.parseSignal(s[slot].str.bytes) catch |err| return .{ .failure = try self.failureValue(host_process.signalMessage(err), "invalid-signal", span) };
        return .{ .signal = parsed };
    }

    fn processFailure(self: *Machine, errno: std.posix.E, span: u32) Error!Slot {
        const failure = switch (errno) {
            .SRCH => try self.failureValue("process does not exist", "process-missing", span),
            .PERM => try self.failureValue("permission denied", "permission-denied", span),
            else => try self.failureValue(@tagName(errno), "process", span),
        };
        failure.result_fail.errno = @intFromEnum(errno);
        return failure;
    }

    fn statusSlot(term: process.Term) Slot {
        return .{ .process_status = switch (term) {
            .exited => |code| .{ .exited = code },
            .signal, .stopped => |signal| .{ .signal = signal },
        } };
    }

    fn finishHandle(self: *Machine, handle: *ProcessHandle) void {
        if (handle.clock) |clock| clock.removeWorkerGroup(&handle.group);
        handle.child.?.deinit(self.host.io);
        handle.child = null;
        self.clearSpawnInput(handle);
        handle.unlink();
        self.settleObservation(handle);
    }

    fn settleObservation(self: *Machine, handle: *ProcessHandle) void {
        const observed = handle.observation orelse return;
        handle.observation = null;
        defer observed.file.close(self.host.io);
        var marker: [refusal_marker.len]u8 = undefined;
        const size = observed.file.readPositionalAll(self.host.io, &marker, 0) catch return;
        if (size != marker.len or !std.mem.eql(u8, &marker, refusal_marker)) return;
        const serialized = self.parallel_worker != null;
        if (serialized) worker_records_lock.lockUncancelable(ParallelAllocator.sync_io);
        defer if (serialized) worker_records_lock.unlock(ParallelAllocator.sync_io);
        const arena = self.recordArena();
        self.host.scripts.?.records.?.append(arena, .{
            .source = arena.dupe(u8, observed.source) catch return, .argv = &.{},
            .termination = "exit", .status = 2, .stderr_hex = "", .expected_status = null,
            .expected_stderr = &.{}, .preparation_refused = true,
        }) catch return;
    }

    fn waitHandle(self: *Machine, handle: *ProcessHandle, span: u32) (Error || error{ Failed, WithinExpired })!?Slot {
        const io = self.host.io;
        const child = &handle.child.?;
        defer if (handle.child == null) self.forgetResource(.{ .process_handle = handle });
        errdefer self.stopHandle(handle, @intFromEnum(std.posix.SIG.TERM), handle_release_grace_ms);
        const term = while (true) {
            if (self.pendingHook() != null) return null;
            if (self.hook_frame != null) self.forwardOverdueHook();
            try self.checkWithin();
            try self.checkTestDeadline();
            try self.checkWorkerStop();
            if (!self.shutdown_handled) Relay.relay(&handle.relay, child.status);
            if (self.pumpSpawnInput(handle)) |code| {
                const failure = try self.spawnInputFailure(handle, code, span);
                return failure;
            }
            if (child.tryWait()) |term| break term;
            if (deadlineReached(io, handle.deadline)) {
                self.stopHandle(handle, @intFromEnum(std.posix.SIG.KILL), 0);
                const failure = try self.failureValue("process timed out", "timeout", span);
                return failure;
            }
            const poll = earlierDeadline(io, timeoutDeadline(io, 10), if (handle.deadline) |end| .{ .deadline = end } else .none);
            if (child.wait(io, poll) catch |err| {
                self.stopHandle(handle, @intFromEnum(std.posix.SIG.TERM), handle_release_grace_ms);
                const failure = try self.failureValue(@errorName(err), "wait", span);
                return failure;
            }) |term| break term;
        };
        if (handle.observation) |observed| {
            handle.observation = null;
            defer observed.file.close(io);
            try self.notePreparationRefusal(observed.file, &.{ "", observed.source }, span);
        }
        self.finishHandle(handle);
        if (handle.relay.signal != 0) {
            const detail = try std.fmt.allocPrint(self.arena, "process work was canceled by signal {d}", .{handle.relay.signal});
            const failure = try self.failureValue(detail, "canceled", span);
            failure.result_fail.plan_shutdown = true;
            return failure;
        }
        const status = statusSlot(term);
        return (try self.rejectedSpawnStatus(handle, status.process_status, span)) orelse status;
    }

    fn rejectedSpawnStatus(self: *Machine, handle: *const ProcessHandle, status: ProcessStatus, span: u32) Error!?Slot {
        if (handle.accept) |accept| switch (status) {
            .exited => |code| if (!accept.codes.isSet(code)) {
                const message = try std.fmt.allocPrint(self.arena, "`{s}` exited with unaccepted status {d}", .{ accept.target.bytes, code });
                const failure = try self.failureValue(message, "unexpected-exit", span);
                return failure;
            },
            .signal => |signal| {
                const message = try std.fmt.allocPrint(self.arena, "`{s}` was terminated by signal {d}", .{ accept.target.bytes, signal });
                const failure = try self.failureValue(message, "signal", span);
                return failure;
            },
            .exec => unreachable,
        };
        return null;
    }

    fn waitHandles(self: *Machine, target: Slot, span: u32) (Error || error{ Failed, WithinExpired })!?Slot {
        try self.host.out.flush();
        try self.host.err.flush();
        if (target == .process_handle) {
            const handle = target.process_handle;
            if (handle.owner != self) {
                const detail = try std.fmt.allocPrint(self.arena, "process handle {d} is no longer live", .{handle.id});
                const failure = try self.failureValue(detail, "unknown", span);
                return failure;
            }
            const result = (try self.waitHandle(handle, span)) orelse return null;
            return if (result == .result_fail) result else try self.successValue(result);
        }

        const handles = target.list.items.items;
        const values = try self.newList(&.{}, handles.len);
        defer self.release(.{ .list = values });
        var seen: std.AutoHashMapUnmanaged(*ProcessHandle, void) = .empty;
        defer seen.deinit(self.heap);
        try seen.ensureTotalCapacity(self.heap, @intCast(handles.len));
        var first_failure: Slot = .none;
        defer self.release(first_failure);
        for (handles) |value| {
            const handle = value.process_handle;
            const entry = seen.getOrPutAssumeCapacity(handle);
            const result = if (entry.found_existing)
                try self.failureValue("process handle was already requested", "unknown", span)
            else if (handle.foreign)
                try self.failureValue(try std.fmt.allocPrint(self.arena, "process handle {d} is no longer live", .{handle.id}), "unknown", span)
            else if (handle.owner != self)
                try self.failureValue("process handle is no longer live", "unknown", span)
            else
                (try self.waitHandle(handle, span)) orelse return null;
            if (result == .result_fail) {
                if (first_failure == .none) first_failure = result else self.release(result);
            } else values.items.appendAssumeCapacity(result);
        }
        return if (first_failure != .none) share(first_failure) else try self.successValue(share(.{ .list = values }));
    }

    fn waitSelected(self: *Machine, handles: []const Slot, ready: bool, result_type: ir.Type, span: u32) Error!Slot {
        const io = self.host.io;
        const view: ir.types.View = .{ .descs = self.p.types };
        const success = view.desc(result_type).result;
        const fields = view.desc(if (ready) view.desc(success).list else success).record;
        for (handles) |value| if (value.process_handle.owner != self) return self.failureValue("process handle is no longer live", "unknown", span);
        const rows = try self.newList(&.{}, handles.len);
        defer self.release(.{ .list = rows });
        var first_failure: Slot = .none;
        defer self.release(first_failure);
        var draining = false;
        while (true) {
            for (handles, 0..) |value, index| {
                const handle = value.process_handle;
                const child = if (handle.child) |*child| child else {
                    if (draining) continue;
                    return self.failureValue("process handle is no longer live", "unknown", span);
                };
                if (self.pumpSpawnInput(handle)) |code| return self.spawnInputFailure(handle, code, span);
                const term = child.tryWait() orelse {
                    if (deadlineReached(io, handle.deadline)) child.status.sendGroupKill();
                    continue;
                };
                self.finishHandle(handle);
                self.forgetResource(.{ .process_handle = handle });
                const status = statusSlot(term);
                if (try self.rejectedSpawnStatus(handle, status.process_status, span)) |failure| {
                    if (!ready) return failure;
                    if (first_failure == .none) first_failure = failure else self.release(failure);
                }
                const record = try self.newRecord(fields, &.{ .{ .int = @intCast(index) }, .{ .int = handle.pid }, status });
                if (!ready) return self.successValue(.{ .record = record });
                rows.items.appendAssumeCapacity(.{ .record = record });
            }
            if (draining) break;
            if (rows.items.items.len != 0 or first_failure != .none) draining = true;
            try io.sleep(.fromMilliseconds(if (draining) 1 else 2), .awake);
        }
        if (first_failure != .none) return share(first_failure);
        return self.successValue(share(.{ .list = rows }));
    }

    fn processCall(self: *Machine, s: []Slot, inst: ir.Inst) (Error || error{ Failed, WithinExpired })!void {
        const io = self.host.io;
        const args = self.operands(inst.b);
        const view: ir.types.View = .{ .descs = self.p.types };
        switch (@as(ir.ProcessCall, @enumFromInt(inst.c))) {
            .pid => self.store(&s[inst.a], .{ .int = s[args[0]].process_handle.pid }),
            .cancel => {
                const handle = s[args[0]].process_handle;
                if (handle.foreign) {
                    self.store(&s[inst.a], try self.failureValue("process handle is no longer live", "unknown", inst.span));
                    return;
                }
                var next: usize = 1;
                var signal: u8 = @intFromEnum(std.posix.SIG.TERM);
                var grace_ms: u64 = cancel_grace_ms;
                if (inst.d & ir.process_signal_given != 0) {
                    switch (try self.signalArgument(s, args[next], inst.span)) {
                        .signal => |parsed| signal = parsed.number,
                        .failure => |failure| {
                            self.store(&s[inst.a], failure);
                            return;
                        },
                    }
                    next += 1;
                }
                if (inst.d & ir.process_grace_given != 0) grace_ms = s[args[next]].duration;
                self.stopHandle(handle, signal, grace_ms);
                self.forgetResource(.{ .process_handle = handle });
                self.store(&s[inst.a], try self.successValue(.unit));
            },
            .kill, .kill_group => {
                const pid = s[args[0]].int;
                var signal: u8 = @intFromEnum(std.posix.SIG.TERM);
                if (inst.d & ir.process_signal_given != 0) switch (try self.signalArgument(s, args[1], inst.span)) {
                    .signal => |parsed| signal = parsed.number,
                    .failure => |failure| {
                        self.store(&s[inst.a], failure);
                        return;
                    },
                };
                if (pid <= 0 or pid > std.math.maxInt(std.posix.pid_t)) {
                    self.store(&s[inst.a], try self.processFailure(.SRCH, inst.span));
                    return;
                }
                const target: std.posix.pid_t = @intCast(pid);
                const rc = std.c.kill(if (inst.c == @intFromEnum(ir.ProcessCall.kill_group)) -target else target, @enumFromInt(signal));
                if (rc != 0) {
                    self.store(&s[inst.a], try self.processFailure(std.c.errno(rc), inst.span));
                    return;
                }
                self.store(&s[inst.a], try self.successValue(.unit));
            },
            .current_pid => self.store(&s[inst.a], try self.successValue(.{ .int = std.c.getpid() })),
            .signal => switch (try self.signalArgument(s, args[0], inst.span)) {
                .failure => |failure| self.store(&s[inst.a], failure),
                .signal => |parsed| {
                    const name = try self.ownStr(try self.heap.dupe(u8, parsed.name));
                    defer self.release(name);
                    const fields = view.desc(view.desc(self.slotType(inst.a)).result).record;
                    self.store(&s[inst.a], try self.successValue(.{ .record = try self.newRecord(fields, &.{ name, .{ .int = parsed.number } }) }));
                },
            },
            .wait_timeout => {
                const handles = s[args[0]].list.items.items;
                const fields = view.desc(view.desc(view.desc(self.slotType(inst.a)).result).optional).record;
                const deadline = timeoutDeadline(io, s[args[1]].duration);
                while (true) {
                    for (handles, 0..) |value, index| {
                        const handle = value.process_handle;
                        const child = if (handle.child) |*child| child else {
                            self.store(&s[inst.a], try self.failureValue("process handle is no longer live", "unknown", inst.span));
                            return;
                        };
                        if (self.pumpSpawnInput(handle)) |code| {
                            self.store(&s[inst.a], try self.spawnInputFailure(handle, code, inst.span));
                            return;
                        }
                        const term = child.tryWait() orelse {
                            if (deadlineReached(io, handle.deadline)) child.status.sendGroupKill();
                            continue;
                        };
                        self.finishHandle(handle);
                        const status = statusSlot(term);
                        if (try self.rejectedSpawnStatus(handle, status.process_status, inst.span)) |failure| {
                            self.store(&s[inst.a], failure);
                            return;
                        }
                        const record = try self.newRecord(fields, &.{ .{ .int = @intCast(index) }, .{ .int = handle.pid }, status });
                        self.store(&s[inst.a], try self.successValue(.{ .record = record }));
                        return;
                    }
                    if (deadlineReached(io, deadline)) break;
                    io.sleep(.fromMilliseconds(2), .awake) catch break;
                }
                self.store(&s[inst.a], try self.successValue(.none));
            },
            .wait => if (try self.waitHandles(s[args[0]], inst.span)) |result| self.store(&s[inst.a], result),
            .wait_any, .wait_ready => self.store(&s[inst.a], try self.waitSelected(s[args[0]].list.items.items, @as(ir.ProcessCall, @enumFromInt(inst.c)) == .wait_ready, self.slotType(inst.a), inst.span)),
            .list => {
                var scratch = std.heap.ArenaAllocator.init(self.heap);
                defer scratch.deinit();
                const rows = host_process.list(scratch.allocator(), io) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    error.Unexpected => {
                        self.store(&s[inst.a], try self.failureValue("the process table could not be read", "process", inst.span));
                        return;
                    },
                };
                const list_type = view.desc(self.slotType(inst.a)).result;
                const fields = view.desc(view.desc(list_type).list).record;
                const values = try self.newList(&.{}, rows.len);
                errdefer self.release(.{ .list = values });
                const now_ms = epochMillis(std.Io.Timestamp.now(io, .real).toNanoseconds());
                for (rows) |row| {
                    const argv = try self.ownStr(try self.heap.dupe(u8, row.argv));
                    defer self.release(argv);
                    const argv0 = try self.ownStr(try self.heap.dupe(u8, row.argv0));
                    defer self.release(argv0);
                    const command = try self.ownStr(try self.heap.dupe(u8, row.command));
                    defer self.release(command);
                    const user = try self.ownStr(try self.heap.dupe(u8, row.user));
                    defer self.release(user);
                    const status = try self.ownStr(try self.heap.dupe(u8, row.status));
                    defer self.release(status);
                    const start_time = try self.ownStr(if (row.start_time_ms > 0) try formatEpochMsUtc(self.heap, row.start_time_ms) else try self.heap.dupe(u8, ""));
                    defer self.release(start_time);
                    const tty: Slot = if (row.sampling) |sampling| try self.ownStr(try self.heap.dupe(u8, sampling.tty)) else .none;
                    defer self.release(tty);
                    var counters: [14]Slot = @splat(.none);
                    if (row.sampling) |sampling| for (sampling.counters, &counters) |counter, *slot| {
                        slot.* = .{ .int = counter };
                    };
                    const runtime_seconds: i64 = if (row.start_time_ms > 0) @max(@divTrunc(now_ms -| row.start_time_ms, 1000), 0) else 0;
                    const record = try self.newRecord(fields, &.{
                        argv,                    argv0,       command,                        counters[2],  counters[10],     .{ .int = row.parent_pid }, counters[7],
                        .{ .int = row.pid },     counters[11], counters[13],                  counters[5],  .{ .int = runtime_seconds }, counters[8], counters[3],
                        start_time,              .{ .int = row.start_time_ms }, status,       counters[1],  counters[12],     counters[4],  tty,
                        counters[9],             .{ .int = row.uid }, user,                    counters[0],  counters[6],
                    });
                    values.items.appendAssumeCapacity(.{ .record = record });
                }
                self.store(&s[inst.a], try self.successValue(.{ .list = values }));
            },
        }
    }

    fn commandPlan(self: *Machine, s: []Slot, inst: ir.Inst, plan: u32) (Error || error{Failed, WithinExpired})!void {
        const values = s[plan].command.items.items;
        const target = commandWordBytes(values[0]);
        const words = values[1].list.items.items;
        if (words.len == 0) {
            self.store(&s[inst.a], try self.failureValue("argv must include argv[0]", "argv-empty", inst.span));
            return;
        }
        var argv: std.ArrayList([]const u8) = .empty;
        defer argv.deinit(self.heap);
        try argv.append(self.heap, target);
        for (words[1..]) |word| try argv.append(self.heap, commandWordBytes(word));
        var environment = try self.activeEnv().clone(self.heap);
        defer environment.deinit();
        if (values[3] == .record) for (values[3].record.names, values[3].record.values) |field, value| {
            if (field.name.len == 0 or std.mem.indexOfAny(u8, field.name, "=\x00") != null) {
                return self.fail(.{ .runtime_error = .{ .kind = "env-name", .message = "environment names cannot be empty or contain NUL or `=`", .span = inst.span } });
            }
            var joined: ?[]u8 = null;
            defer if (joined) |owned| self.heap.free(owned);
            const text = switch (value) {
                .str => |v| v.bytes,
                .path => |v| v.bytes,
                .list => |paths| blk: {
                    var entries: std.ArrayList([]const u8) = .empty;
                    defer entries.deinit(self.heap);
                    for (paths.items.items) |entry| try entries.append(self.heap, entry.path.bytes);
                    joined = try std.mem.join(self.heap, ":", entries.items);
                    break :blk joined.?;
                },
                else => {
                    self.store(&s[inst.a], try self.failureValue("environment value must be text or a path", "env-value", inst.span));
                    return;
                },
            };
            if (std.mem.indexOfScalar(u8, text, 0) != null) {
                return self.fail(.{ .runtime_error = .{ .kind = "env-value", .message = "environment values cannot contain NUL", .span = inst.span } });
            }
            try environment.put(field.name, text);
        };
        var scratch = std.heap.ArenaAllocator.init(self.heap);
        defer scratch.deinit();
        const cwd = if (values[2] == .path) try self.hostPath(scratch.allocator(), values[2].path.bytes) else self.childCwd();
        const executable = if (inst.op == .process_run) resolved: {
            const resolution = try self.resolveExec(scratch.allocator(), cwd orelse self.cwd, target, environment.get("PATH"));
            if (resolution == .not_found) try self.refuseTestHelper(target, inst.span);
            if (resolution != .path) {
                self.store(&s[inst.a], try self.successValue(.{ .process_status = .exec }));
                return;
            }
            break :resolved resolution.path;
        } else null;
        var input: ?std.Io.File = null;
        defer if (input) |file| file.close(self.host.io);
        if (values[4] == .path) input = try self.openCommandPlanFile(s, inst, values[4].path.bytes, .{ .ACCMODE = .RDONLY }) orelse return;
        const quiet = inst.op == .process_run and inst.d == 1;
        const stdout_append = values[7] == .boolean and values[7].boolean;
        const stderr_append = values[8] == .boolean and values[8].boolean;
        var output: ?std.Io.File = null;
        defer if (output) |file| file.close(self.host.io);
        if (values[5] == .path) output = try self.openCommandPlanFile(s, inst, values[5].path.bytes, redirectionFlags(stdout_append)) orelse return;
        const shared = output != null and values[6] == .path and stdout_append == stderr_append and std.mem.eql(u8, values[5].path.bytes, values[6].path.bytes);
        var errors: ?std.Io.File = null;
        defer if (errors) |file| file.close(self.host.io);
        if (values[6] == .path and !shared) errors = try self.openCommandPlanFile(s, inst, values[6].path.bytes, redirectionFlags(stderr_append)) orelse return;
        if (output == null or (errors == null and !shared)) {
            try self.host.out.flush();
            try self.host.err.flush();
        }
        var observation = observe: {
            const host = self.host.scripts orelse break :observe null;
            if (host.records == null or argv.items.len < 2) break :observe null;
            break :observe try self.runObservation(&environment, inst.span);
        };
        defer if (observation) |file| file.close(self.host.io);
        const relayed = relay: {
            if (observation != null or self.host.scripts != null) break :relay null;
            const resolved = executable orelse break :relay null;
            break :relay try self.relayObservation(scratch.allocator(), &environment, resolved);
        };
        const options: process.SpawnOptions = .{
            .argv = argv.items,
            .sigpipe_ignored = sigpipeIgnored(),
            .process_group = if (values[15] == .boolean and values[15].boolean) .inherited else .new,
            .cwd = cwd,
            .environ_map = &environment,
            .inherited_file = observation orelse relayed,
            .stdin = if (input) |file| .{ .file = file } else if (values[4] == .bytes) .pipe else .inherit,
            .stdout = if (output) |file| .{ .file = file } else if (quiet) .ignore else .inherit,
            .stderr = if (errors) |file| .{ .file = file } else if (shared) .{ .file = output.? } else if (quiet) .ignore else .inherit,
        };
        if (inst.op == .spawn) {
            const observed: ?SpawnObservation = if (observation) |file| .{ .file = file, .source = try self.arena.dupe(u8, argv.items[1]) } else null;
            observation = null;
            return self.launchHandle(s, inst, options, .{
                .timeout = if (values[9] == .duration) values[9].duration else null,
                .input = if (values[4] == .bytes) values[4].bytes else null,
                .observation = observed,
            });
        }
        const clock = if (self.host.scripts) |host| host.clock else null;
        const inherited = options.process_group == .inherited;
        if (clock) |active| if (!(if (inherited) active.beginWorkerLaunch() else active.beginChildLaunch())) return self.fail(.{ .test_stop = .{ .skip = false, .message = "test interrupted" } });
        argv.items[0] = executable.?;
        const launched = process.Child.spawn(self.host.gpa, self.host.io, options);
        argv.items[0] = target;
        var child = launched catch |err| {
            if (clock) |active| if (inherited) active.finishWorkerLaunch(null) else active.cancelChildLaunch();
            if (err == error.OutOfMemory) return error.OutOfMemory;
            switch (err) {
                error.FileNotFound, error.AccessDenied, error.InvalidExe, error.BadWorkingDirectory, error.NameTooLong, error.SymLinkLoop => self.store(&s[inst.a], try self.successValue(.{ .process_status = .exec })),
                else => self.store(&s[inst.a], try self.failureValue(@errorName(err), "process-spawn", inst.span)),
            }
            return;
        };
        var tracked = TestClock.WorkerGroup{ .pid = child.status.pid, .group = false, .next = null };
        if (clock) |active| if (inherited) active.finishWorkerLaunch(&tracked) else active.publishChild(child.status.pid);
        var transferred = false;
        defer {
            if (!transferred) child.deinit(self.host.io);
            if (clock) |active| if (inherited) active.removeWorkerGroup(&tracked) else active.finishChild();
        }
        const limit: std.Io.Timeout = if (clock) |active| active.deadline() else if (self.host.scripts) |host| host.deadline else .none;
        const scope = self.nearestWithin();
        var timeout = earlierDeadline(self.host.io, if (scope) |active| active.when else null, limit);
        var plan_bounded = false;
        if (values[9] == .duration) {
            const end = std.Io.Clock.Timestamp.now(self.host.io, .awake).addDuration(.{ .raw = .fromNanoseconds(@as(i96, values[9].duration) * std.time.ns_per_ms), .clock = .awake });
            plan_bounded = switch (timeout) {
                .deadline => |deadline| end.compare(.lt, deadline),
                else => true,
            };
            if (plan_bounded) timeout = .{ .deadline = end };
        }
        var relay: Relay = .{ .io = self.host.io, .hook_owner = self };
        var result = child.exchange(self.host.gpa, self.host.io, if (values[4] == .bytes) values[4].bytes.bytes else "", .{
            .timeout = timeout,
            .checkpoint = relay.checkpoint(),
        }) catch |err| {
            if (err == error.Interrupted) {
                try self.saveInterruptedCommand(child, clock);
                transferred = true;
                return;
            }
            if (err == error.OutOfMemory) return error.OutOfMemory;
            self.store(&s[inst.a], try self.failureValue(@errorName(err), "process-wait", inst.span));
            return;
        };
        defer result.deinit(self.host.gpa);
        if (result.timed_out and plan_bounded) {
            _ = child.killGroup(self.host.io) catch {
                self.store(&s[inst.a], try self.failureValue("timed out process could not be stopped", "timeout", inst.span));
                return;
            };
            self.store(&s[inst.a], try self.failureValue("process timed out", "timeout", inst.span));
            return;
        }
        if (result.timed_out) {
            if (scope) |active| if (timeout == .deadline and timeout.deadline.compare(.eq, active.when)) {
                const waited = if (relay.signal != 0)
                    child.waitChecking(self.host.io, .none, relay.checkpoint())
                else
                    child.cancelGroup(self.host.io, Relay.grace);
                _ = waited catch |err| {
                    self.store(&s[inst.a], try self.failureValue(@errorName(err), "process-wait", inst.span));
                    return;
                };
                self.store(&s[inst.a], try self.failureValue("process interrupted", "canceled", inst.span));
                return;
            };
            if (clock) |active| active.expired.store(true, .release);
            _ = child.cancelGroup(self.host.io, .fromSeconds(1)) catch {
                if (clock) |active| return self.failTestDeadline(active);
                self.store(&s[inst.a], try self.failureValue("timed out process could not be stopped", "process-timeout", inst.span));
                return;
            };
            if (clock) |active| return self.failTestDeadline(active);
            self.store(&s[inst.a], try self.failureValue("process timed out", "process-timeout", inst.span));
            return;
        }
        if (relay.signal != 0) {
            const message = try std.fmt.allocPrint(self.arena, "process work was canceled by signal {d}", .{relay.signal});
            const canceled = try self.failureValue(message, "canceled", inst.span);
            canceled.result_fail.origin = null;
            canceled.result_fail.plan_shutdown = true;
            self.store(&s[inst.a], canceled);
            return;
        }
        const status: ProcessStatus = switch (result.term) { .exited => |code| .{ .exited = code }, .signal, .stopped => |signal| .{ .signal = signal } };
        if (observation) |file| try self.notePreparationRefusal(file, argv.items, inst.span);
        self.store(&s[inst.a], try self.successValue(.{ .process_status = status }));
    }

    fn measureCommand(self: *Machine, args: HostOperands, result_type: ir.Type, span: u32) (Error || error{ Failed, WithinExpired })!Slot {
        var local = [_]Slot{ .none, args.get(0).? };
        const quiet = args.flag(1, false);
        const before = childCpuNs();
        const started = std.Io.Clock.Timestamp.now(self.host.io, .awake);
        try self.commandPlan(&local, .{ .op = .process_run, .a = 0, .b = 1, .d = @intFromBool(quiet), .span = span }, 1);
        const elapsed = started.durationTo(std.Io.Clock.Timestamp.now(self.host.io, .awake)).raw.nanoseconds;
        if (local[0] != .result_ok) return local[0];
        defer self.release(local[0]);
        const after = childCpuNs();
        const wall_ns: i64 = @intCast(std.math.clamp(elapsed, 0, std.math.maxInt(i64)));
        const values = [_]Slot{
            .{ .int = @divTrunc(wall_ns, std.time.ns_per_ms) },
            local[0].result_ok.?.value,
            .{ .int = @max(0, after.system - before.system) },
            .{ .int = @max(0, after.user - before.user) },
            .{ .int = wall_ns },
        };
        return self.rootObservationRecord(result_type, &values);
    }

    const ChildCpu = struct { user: i64, system: i64 };

    fn childCpuNs() ChildCpu {
        const usage = std.posix.getrusage(std.posix.rusage.CHILDREN);
        return .{ .user = timevalNs(usage.utime), .system = timevalNs(usage.stime) };
    }

    fn timevalNs(value: std.posix.timeval) i64 {
        const seconds = std.math.mul(i64, @intCast(value.sec), std.time.ns_per_s) catch std.math.maxInt(i64);
        return seconds +| @as(i64, @intCast(value.usec)) *| std.time.ns_per_us;
    }

    fn openCommandPlanFile(self: *Machine, s: []Slot, inst: ir.Inst, path: []const u8, flags: std.c.O) Error!?std.Io.File {
        switch (try self.openRedirect(path, flags)) {
            .fd => |fd| return .{ .handle = fd, .flags = .{ .nonblocking = false } },
            .errno => |code| {
                const message = try osErrorMessage(self.heap, code);
                defer self.heap.free(message);
                self.store(&s[inst.a], try self.failureValue(message, "redirection", inst.span));
                return null;
            },
        }
    }

    fn openRedirect(self: *Machine, path: []const u8, flags: std.c.O) Error!HostOpened {
        const resolved = try self.scopedPath(path);
        defer resolved.deinit(self.heap);
        const name = try self.heap.dupeSentinel(u8, resolved.bytes, 0);
        defer self.heap.free(name);
        return openPlanRedirection(name, flags);
    }

    fn openPlanRedirection(path: [:0]const u8, flags: std.c.O) HostOpened {
        var options = flags;
        options.NOCTTY = true;
        options.CLOEXEC = true;
        return hostOpen(path, options, 0o666);
    }

    fn redirectionFlags(append: bool) std.c.O {
        return .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = !append, .APPEND = append };
    }

    fn testScript(self: *Machine, s: []Slot, inst: ir.Inst) (Error || error{Failed})!void {
        const ops = self.operands(inst.b);
        const host = self.host.scripts orelse return self.propagate("test-run-xsh", "native test host is not installed", inst.span);
        const serialized = self.parallel_worker != null;
        if (serialized) worker_records_lock.lockUncancelable(ParallelAllocator.sync_io);
        defer if (serialized) worker_records_lock.unlock(ParallelAllocator.sync_io);
        const record_arena = self.recordArena();
        var overrides: std.ArrayList(InvocationEnvironment) = .empty;
        var environment: ?std.process.Environ.Map = if ((inst.op == .test_script_io and ops[7] != ir.none) or host.module_path != null) try self.activeEnv().clone(self.heap) else null;
        defer if (environment) |*env| env.deinit();
        if (host.module_path) |module_path| try environment.?.put("XSH_MODULE_PATH", module_path);
        if (inst.op == .test_script_io and ops[7] != ir.none) {
            const record = s[ops[7]].record;
            for (record.names, record.values) |field, value| {
                const text = switch (value) {
                    .str => |v| v.bytes,
                    .path => |v| v.bytes,
                    .list => |list| blk: {
                        var entries: std.ArrayList([]const u8) = .empty;
                        defer entries.deinit(self.heap);
                        for (list.items.items, 0..) |item, i| {
                            if (item != .path) return self.fail(.{ .runtime_error = .{ .kind = "env-value", .message = try std.fmt.allocPrint(self.arena, "an environment list value must be a List[Path], found an item of type {s}", .{slotTypeName(item)}), .span = inst.span } });
                            if (std.mem.indexOfScalar(u8, item.path.bytes, ':') != null) return self.fail(.{ .runtime_error = .{ .kind = "env-value", .message = try std.fmt.allocPrint(self.arena, "environment path list entry {d} contains the separator `:`", .{i}), .span = inst.span } });
                            try entries.append(self.heap, item.path.bytes);
                        }
                        break :blk try std.mem.join(self.arena, ":", entries.items);
                    },
                    else => return self.fail(.{ .runtime_error = .{ .kind = "type-error", .message = try std.fmt.allocPrint(self.arena, "test.{s} env field `{s}` expected Str or Path, found {s}", .{ if (inst.c == 1) "expect" else if (inst.c == 2) "run_xsh" else "run_script", field.name, slotTypeName(value) }), .span = inst.span } }),
                };
                try environment.?.put(field.name, text);
                if (host.records != null) try overrides.append(record_arena, .{ .name = try record_arena.dupe(u8, field.name), .value = try record_arena.dupe(u8, text) });
            }
        }
        const written = if (ops[6] != ir.none) s[ops[6]].str.bytes else "";
        const path = try self.scriptPath(host.temp_root, if (written.len == 0) "script.xsh" else written);
        std.Io.Dir.cwd().writeFile(self.host.io, .{ .sub_path = path, .data = s[ops[1]].str.bytes }) catch
            return self.propagate("test-run-xsh", "failed to write the script", inst.span);
        var argv: std.ArrayList([]const u8) = .empty;
        defer argv.deinit(self.heap);
        try argv.appendSlice(self.heap, &.{ host.xsh_bin, path, "--" });
        if (ops[5] != ir.none) for (s[ops[5]].list.items.items) |arg| {
            const word = switch (arg) {
                .str => |text| text.bytes,
                .path => |arg_path| arg_path.bytes,
                else => unreachable,
            };
            try argv.append(self.heap, word);
        };
        try self.host.out.flush();
        try self.host.err.flush();
        const clock = host.clock;
        if (clock) |active| if (!active.beginChildLaunch()) return self.fail(.{ .test_stop = .{ .skip = false, .message = "test interrupted" } });
        var child = process.Child.spawn(self.host.gpa, self.host.io, .{
            .argv = argv.items,
            .environ_map = if (environment) |*env| env else self.activeEnv(),
            .stdin = if (inst.op == .test_script_io and ops[8] != ir.none) .pipe else .ignore,
            .stdout = .pipe,
            .stderr = .pipe,
            .process_group = .new,
        }) catch {
            if (clock) |active| active.cancelChildLaunch();
            return self.propagate("test-run-xsh", "failed to start the script", inst.span);
        };
        if (clock) |active| active.publishChild(child.status.pid);
        defer {
            child.deinit(self.host.io);
            if (clock) |active| active.finishChild();
        }
        const input = if (inst.op == .test_script_io and ops[8] != ir.none) s[ops[8]].bytes.bytes else null;
        const deadline = if (clock) |active| active.deadline() else host.deadline;
        var output = (if (input) |bytes| child.exchange(self.host.gpa, self.host.io, bytes, .{ .max_bytes = capture_limit, .timeout = deadline }) else child.output(self.host.gpa, self.host.io, .{ .max_bytes = capture_limit, .timeout = deadline })) catch
            return self.propagate("test-run-xsh", "failed to collect the script's output", inst.span);
        defer output.deinit(self.host.gpa);
        if (output.timed_out) {
            if (clock) |active| active.expired.store(true, .release);
            if (child.cancelGroup(self.host.io, .fromSeconds(1)) catch
                if (clock) |active| return self.failTestDeadline(active) else return self.propagate("test-run-xsh", "the script outlived the test's time limit and could not be stopped", inst.span)) |term| output.term = term;
        }
        const status: i64 = switch (output.term) {
            .exited => |code| code,
            .signal, .stopped => |signal| 128 + @as(i64, signal),
        };
        if (host.records) |records| {
            const args = try record_arena.alloc([]const u8, argv.items.len - 2);
            for (argv.items[2..], 0..) |arg, i| args[i] = try record_arena.dupe(u8, arg);
            const hex = try record_arena.alloc(u8, output.stderr.len * 2);
            const digits = "0123456789abcdef";
            for (output.stderr, 0..) |byte, i| {
                hex[i * 2] = digits[byte >> 4];
                hex[i * 2 + 1] = digits[byte & 15];
            }
            var expected: std.ArrayList([]const u8) = .empty;
            if (inst.c == 1 and ops[4] != ir.none) {
                for (s[ops[4]].list.items.items) |fragment| try expected.append(record_arena, try record_arena.dupe(u8, fragment.str.bytes));
            }
            try records.append(record_arena, .{
                .source = try record_arena.dupe(u8, path),
                .argv = args,
                .termination = switch (output.term) { .exited => "exit", .signal => "signal", .stopped => "stopped" },
                .status = switch (output.term) { .exited => |code| code, .signal, .stopped => |signal| signal },
                .stderr_hex = hex,
                .expected_status = if (inst.c == 1) s[ops[2]].int else null,
                .expected_stderr = try expected.toOwnedSlice(record_arena),
                .environment = try overrides.toOwnedSlice(record_arena),
                .inherited_environment_changed = if (self.host.environment) |state| state.current != null else false,
            });
        }
        if (output.timed_out) {
            if (clock) |active| return self.failTestDeadline(active);
            return self.propagate("test-run-xsh", "the script did not finish within the test's time limit", inst.span);
        }
        if (status == 2 and output.stdout.len == 0 and nestedRefusal(output.stderr)) {
            return self.fail(.{ .nested_refusal = try self.arena.dupe(u8, output.stderr) });
        }
        if (inst.c == 1) try self.checkExpectation(s, ops, status, output.stdout, output.stderr, inst.span);
        const t = self.p.slot_types[self.p.functions[self.frames.items[self.frames.items.len - 1].func].slots.start + inst.a];
        const view: ir.types.View = .{ .descs = self.p.types };
        const values = try self.heap.alloc(Slot, 6);
        @memset(values, .none);
        errdefer {
            for (values) |v| self.release(v);
            self.heap.free(values);
        }
        values[0] = .{ .int = status };
        values[1] = try self.ownStr(try self.heap.dupe(u8, output.stderr));
        values[2] = .{ .bytes = (try self.ownStr(try self.heap.dupe(u8, output.stderr))).str };
        values[3] = try self.ownStr(try self.heap.dupe(u8, output.stdout));
        values[4] = .{ .bytes = (try self.ownStr(try self.heap.dupe(u8, output.stdout))).str };
        values[5] = .{ .boolean = status == 0 };
        const r = try self.heap.create(RecordObj);
        r.* = .{ .refs = 1, .names = view.desc(t).record, .values = values };
        self.store(&s[inst.a], .{ .record = r });
    }

    /// `test.expect`'s requirements: the status, and each fragment within
    /// its stream. Every mismatch is named, then the whole output.
    fn checkExpectation(self: *Machine, s: []Slot, ops: []const u32, status: i64, stdout: []const u8, stderr: []const u8, span: u32) (Error || error{Failed})!void {
        var message: std.Io.Writer.Allocating = .init(self.arena);
        const w = &message.writer;
        var failed = false;
        const want = s[ops[2]].int;
        if (want != status) {
            failed = true;
            try w.print("expected status {d}, found {d}\n", .{ want, status });
        }
        for ([_]struct { u32, []const u8, []const u8 }{ .{ ops[3], stdout, "stdout" }, .{ ops[4], stderr, "stderr" } }) |entry| {
            if (entry[0] == ir.none) continue;
            for (s[entry[0]].list.items.items) |fragment| {
                if (std.mem.indexOf(u8, entry[1], fragment.str.bytes) != null) continue;
                failed = true;
                try w.print("{s} lacks {s}\n", .{ entry[2], fragment.str.bytes });
            }
        }
        if (!failed) return;
        try w.print("status: {d}\nstdout:\n{s}\nstderr:\n{s}", .{ status, stdout, stderr });
        return self.fail(.{ .expectation = .{ .message = message.written(), .span = span + 1 } });
    }

    fn nestedRefusal(stderr: []const u8) bool {
        var lines = std.mem.splitScalar(u8, stderr, '\n');
        var found = false;
        while (lines.next()) |line| {
            if (std.mem.startsWith(u8, line, "err:")) return false;
            if (!std.mem.startsWith(u8, line, "err[")) continue;
            if (!std.mem.startsWith(u8, line, "err[zxsh.unsupported]:")) return false;
            found = true;
        }
        return found;
    }

    fn exitStatus(self: *Machine, status: i64, code: []const u8, span: u32) error{Failed}!u8 {
        if (status < 0 or status > 255) return self.fail(.{ .exit_status = .{ .code = code, .span = span } });
        return @intCast(status);
    }

    fn operands(self: *Machine, index: u32) []const u32 {
        const count = self.p.extra[index];
        return self.p.extra[index + 1 ..][0..count];
    }

    fn equal(self: *Machine, frame: Frame, a: u32, b: u32) bool {
        const s = self.slotsOf(frame);
        return valuesEqual(s[a], s[b]);
    }

    fn order(self: *Machine, frame: Frame, a: u32, b: u32) std.math.Order {
        const s = self.slotsOf(frame);
        return orderValues(s[a], s[b]);
    }

    /// The value as an assertion report shows it: strings quoted.
    fn debug(self: *Machine, arena: std.mem.Allocator, frame: Frame, slot: u32) Error![]const u8 {
        var out: std.Io.Writer.Allocating = .init(arena);
        try writeDebug(&out.writer, self.slotsOf(frame)[slot]);
        return out.written();
    }

    fn printTable(self: *Machine, source: *ListObj, configured: ?*ListObj) Error!void {
        var scratch = std.heap.ArenaAllocator.init(self.heap);
        defer scratch.deinit();
        const arena = scratch.allocator();
        const records = source.items.items;
        var names: std.StringArrayHashMapUnmanaged(void) = .empty;
        if (configured == null) for (records) |slot| {
            for (slot.record.names) |field| try names.put(arena, field.name, {});
        };
        const count = if (configured) |chosen| chosen.items.items.len else names.count();
        const columns = try arena.alloc(table.Column, count);
        const cell_count = std.math.mul(usize, records.len, count) catch return error.OutOfMemory;
        const cells = try arena.alloc([]const u8, cell_count);
        const view = ir.types.View{ .descs = self.p.types };
        for (columns, 0..) |*column, index| {
            const name = if (configured) |chosen| chosen.items.items[index].str.bytes else names.keys()[index];
            column.* = .{ .header = try table.sanitize(arena, name), .right_aligned = false };
            for (records, 0..) |slot, ordinal| {
                const cell = &cells[ordinal * count + index];
                cell.* = "";
                for (slot.record.names, slot.record.values) |field, value| {
                    if (!std.mem.eql(u8, field.name, name)) continue;
                    const typed = view.present(field.ty);
                    if (ordinal == 0) column.right_aligned = switch (value) {
                        .int => typed != .uint,
                        .duration, .float => true,
                        else => false,
                    };
                    cell.* = try table.sanitize(arena, try tableCell(arena, value, typed));
                    break;
                }
            }
        }
        const terminal = if (self.host.stdout_file) |file| table.stdoutColumns(file) else null;
        const width = table.columnsLimit(terminal, self.activeEnv().get("COLUMNS"));
        try table.render(arena, self.host.out, columns, cells, records.len, width);
    }

    fn tableCell(arena: std.mem.Allocator, value: Slot, ty: ir.Type) Error![]const u8 {
        return switch (value) {
            .none, .unit => "",
            .str, .path => |string| string.bytes,
            .int => |n| if (ty == .uint) "<UInt>" else std.fmt.allocPrint(arena, "{d}", .{n}),
            .float => |n| floatText(arena, n),
            .duration => |n| std.fmt.allocPrint(arena, "{d}ms", .{n}),
            .boolean => |b| if (b) "true" else "false",
            else => std.fmt.allocPrint(arena, "<{s}>", .{slotTypeName(value)}),
        };
    }

    fn runProcess(self: *Machine, s: []Slot, inst: ir.Inst, form: ?ir.RunForm, result_type: ir.Type) (Error || error{Failed, WithinExpired})!void {
        const io = self.host.io;
        const flags: ir.RunFlags = @bitCast(if (form == null) inst.b else inst.c);
        const items = self.operands(if (form == null) inst.a else inst.b);
        const args = items[0 .. items.len - flags.trailing()];
        var trailing = items[args.len..];
        const limit: ?u64 = if (flags.timeout) s[takeOperand(&trailing)].duration else null;
        const accept: ?std.StaticBitSet(256) = if (flags.accept) try self.acceptedExitCodes(s[takeOperand(&trailing)], inst.span) else null;
        if (flags.cpumax and s[takeOperand(&trailing)].int <= 0) return self.fail(.{ .runtime_error = .{ .kind = "cpu-max", .message = "cpu_max must be positive", .span = inst.span } });
        var spliced = std.heap.ArenaAllocator.init(self.heap);
        defer spliced.deinit();
        var argv_items: std.ArrayList([]const u8) = .empty;
        defer argv_items.deinit(self.heap);
        for (args) |slot| switch (s[slot]) {
            .list => |list| for (list.items.items) |item| try argv_items.append(self.heap, try argvItemBytes(spliced.allocator(), item)),
            else => try argv_items.append(self.heap, s[slot].str.bytes),
        };
        const argv = argv_items.items;
        try self.host.out.flush();
        try self.host.err.flush();
        const unchecked_status = form == .status and accept == null;
        const status_failure_slot = if (unchecked_status) &s[inst.a] else null;
        const launch_form = if (form == .status and !unchecked_status) null else form;
        const stdin_path = if (flags.stdin != .none) s[takeOperand(&trailing)].str.bytes else null;
        const stdout_path = if (flags.stdout != .none) s[takeOperand(&trailing)].str.bytes else null;
        const stderr_path = if (flags.stderr != .none) s[takeOperand(&trailing)].str.bytes else null;
        var environment: ?std.process.Environ.Map = null;
        defer if (environment) |*map| map.deinit();
        const observing = if (self.host.scripts) |host| host.records != null else false;
        const relaying = !observing and self.host.preparation_observation != null;
        if (flags.overlays != 0 or observing or relaying) {
            environment = try self.activeEnv().clone(self.heap);
            for (0..flags.overlays) |_| {
                const name = s[takeOperand(&trailing)].str.bytes;
                try environment.?.put(name, s[takeOperand(&trailing)].str.bytes);
            }
        }
        const env = if (environment) |*map| map else self.activeEnv();
        var scratch = std.heap.ArenaAllocator.init(self.heap);
        defer scratch.deinit();
        const target = argv[0];
        const executable = try self.resolveExec(scratch.allocator(), self.cwd, target, env.get("PATH"));
        if (executable != .path) {
            if (unchecked_status) {
                self.store(&s[inst.a], .{ .process_status = .exec });
                return;
            }
            if (form == null or form == .status) switch (executable) {
                .not_found => return self.commandFailed(.not_found, argv, inst.span),
                .not_executable => |reason| return self.commandFailed(.{ .not_executable = reason }, argv, inst.span),
                else => {},
            };
            const failure = try execResolutionError(self.arena, executable, target);
            return self.fail(.{ .process = .{ .kind = failure.kind, .message = failure.message, .span = inst.span } });
        }
        const stdin_file = if (stdin_path) |path| try self.openRunRedirection(path, .none, inst.span, status_failure_slot) orelse return else null;
        defer if (stdin_file) |file| file.close(io);
        const stdout_file = if (stdout_path) |path| try self.openRunRedirection(path, flags.stdout, inst.span, status_failure_slot) orelse return else null;
        defer if (stdout_file) |file| file.close(io);
        const shared = stdout_path != null and stderr_path != null and flags.stdout == flags.stderr and std.mem.eql(u8, stdout_path.?, stderr_path.?);
        const stderr_file = if (stderr_path != null and !shared) try self.openRunRedirection(stderr_path.?, flags.stderr, inst.span, status_failure_slot) orelse return else null;
        defer if (stderr_file) |file| file.close(io);
        const captures_stdout = if (form) |kind| kind != .status else false;
        const captures_stderr = form == .capture_text or form == .capture_bytes;
        const stdout: process.Stream = if (stdout_file) |file| .{ .file = file } else if (captures_stdout) .pipe else .inherit;
        const stderr: process.Stream = if (if (shared) stdout_file else stderr_file) |file| .{ .file = file } else if (captures_stderr) .pipe else .inherit;
        const capturing = stdout == .pipe or stderr == .pipe;
        const observation = if (observing) try self.runObservation(&environment.?, inst.span) else null;
        defer if (observation) |file| file.close(io);
        const relayed = if (relaying) try self.relayObservation(scratch.allocator(), &environment.?, executable.path) else null;
        const clock = if (self.host.scripts) |scripts| scripts.clock else null;
        const worker_clock = if (self.parallel_worker != null) clock else null;
        const launch_clock = if (self.parallel_worker == null) clock else null;
        var worker_group: TestClock.WorkerGroup = undefined;
        if (worker_clock) |supervisor| if (!supervisor.beginWorkerLaunch()) return self.failTestDeadline(supervisor);
        if (launch_clock) |active| if (!active.beginChildLaunch()) return self.fail(.{ .test_stop = .{ .skip = false, .message = "test interrupted" } });
        const own = timeoutDeadline(io, limit);
        const scope = self.nearestWithin();
        const foreground = if (self.parallel_worker == null) foregroundTerminal() else null;
        argv[0] = executable.path;
        const launched = process.Child.spawn(self.host.gpa, io, .{
            .argv = argv,
            .sigpipe_ignored = sigpipeIgnored(),
            .cwd = self.childCwd(),
            .environ_map = env,
            .stdin = if (stdin_file) |file| .{ .file = file } else .inherit,
            .stdout = stdout,
            .stderr = stderr,
            .inherited_file = observation orelse relayed,
            .process_group = .new,
            .foreground_tty = foreground,
        });
        argv[0] = target;
        var child = launched catch |err| {
            if (worker_clock) |supervisor| supervisor.finishWorkerLaunch(null);
            if (launch_clock) |active| active.cancelChildLaunch();
            return self.launchFailed(s, inst, launch_form, err, argv);
        };
        if (worker_clock) |supervisor| {
            worker_group = .{ .pid = child.status.pid, .next = null };
            supervisor.finishWorkerLaunch(&worker_group);
        }
        if (launch_clock) |active| active.publishChild(child.status.pid);
        var transferred = false;
        defer {
            restoreForeground(foreground);
            if (worker_clock) |supervisor| supervisor.removeWorkerGroup(&worker_group);
            if (!transferred) child.deinit(io);
            if (launch_clock) |active| active.finishChild();
        }
        const test_deadline: std.Io.Timeout = if (self.host.scripts) |scripts| if (clock) |active| active.deadline() else scripts.deadline else .none;
        const prior = earlierDeadline(io, own, test_deadline);
        const deadline = earlierDeadline(io, if (scope) |active| active.when else null, prior);
        const scope_first = if (scope) |active| prior == .none or active.when.compare(.lte, prior.deadline) else false;
        var relay: Relay = .{ .io = io, .hook_owner = self };
        var captured: ?process.Output = null;
        defer if (captured) |*output| output.deinit(self.heap);
        const term: process.Term = if (capturing) term: {
            captured = child.output(self.heap, io, .{
                .max_bytes = capture_limit,
                .timeout = deadline,
                .enforcement = if (scope_first) .kill_on_overflow else .kill_group,
                .end = .child_exit,
                .checkpoint = relay.checkpoint(),
            }) catch |err| {
                if (err == error.Interrupted) {
                    try self.saveInterruptedCommand(child, launch_clock);
                    transferred = true;
                    return;
                }
                return self.commandFailed(.{ .spawn = err }, argv, inst.span);
            };
            const output = captured.?;
            if (relay.signal != 0 and !(scope_first and output.timed_out)) return self.commandCanceled(relay.signal, inst.span);
            if (output.stdout_truncated) return self.fail(.{ .process = .{ .kind = "capture-limit", .message = "captured stdout exceeded the capture limit", .span = inst.span } });
            if (output.stderr_truncated) return self.fail(.{ .process = .{ .kind = "capture-limit", .message = "captured stderr exceeded the capture limit", .span = inst.span } });
            if (output.timed_out) {
                if (scope_first) return self.expireRun(&child, &relay, argv, inst.span);
                if (deadlineReached(io, own)) return self.commandTimedOut(inst.span);
                if (clock) |active| return self.failTestDeadline(active);
                return self.commandFailed(.{ .spawn = error.Canceled }, argv, inst.span);
            }
            break :term output.term;
        } else while (true) {
            const wait_deadline = if (self.parallel_worker != null) earlierDeadline(io, timeoutDeadline(io, 10), deadline) else deadline;
            if (child.waitChecking(io, wait_deadline, relay.checkpoint()) catch |err| {
                if (err == error.Interrupted) {
                    try self.saveInterruptedCommand(child, launch_clock);
                    transferred = true;
                    return;
                }
                return self.commandFailed(.{ .spawn = err }, argv, inst.span);
            }) |term| break term;
            if (self.parallel_worker) |worker| {
                if (worker.stage.stop.canceled.load(.acquire)) {
                    _ = child.cancelGroup(io, .fromMilliseconds(150)) catch |err| return self.commandFailed(.{ .spawn = err }, argv, inst.span);
                    worker.canceled = true;
                    return self.fail(.{ .runtime_error = .{ .kind = "canceled", .message = "the parallel stage that started this worker was stopped", .span = inst.span } });
                }
                const signal = shutdown.primary.load(.acquire);
                if (signal != 0) {
                    _ = child.cancelGroup(io, .fromMilliseconds(150)) catch |err| return self.commandFailed(.{ .spawn = err }, argv, inst.span);
                    if (unchecked_status) return;
                    return self.commandCanceled(signal, inst.span);
                }
                if (deadline == .none or !deadlineReached(io, deadline.deadline)) continue;
            }
            if (scope_first) return self.expireRun(&child, &relay, argv, inst.span);
            if (relay.signal != 0) {
                _ = child.killGroup(io) catch |err| return self.commandFailed(.{ .spawn = err }, argv, inst.span);
                if (unchecked_status) return;
                return self.commandCanceled(relay.signal, inst.span);
            }
            if (deadlineReached(io, own)) {
                _ = child.killGroup(io) catch |err| return self.commandFailed(.{ .spawn = err }, argv, inst.span);
                if (status_failure_slot) |slot| {
                    self.store(slot, try self.failureValue("process timed out", "timeout", inst.span));
                    return;
                }
                return self.commandTimedOut(inst.span);
            }
            if (clock) |active| active.expired.store(true, .release);
            _ = child.cancelGroup(io, .fromSeconds(1)) catch {
                if (clock) |active| return self.failTestDeadline(active);
                return self.commandFailed(.{ .spawn = error.Canceled }, argv, inst.span);
            };
            if (clock) |active| return self.failTestDeadline(active);
            return self.commandFailed(.{ .spawn = error.Canceled }, argv, inst.span);
        };
        if (relay.signal != 0) {
            if (unchecked_status) return;
            return self.commandCanceled(relay.signal, inst.span);
        }
        const status: ProcessStatus = switch (term) {
            .exited => |code| .{ .exited = code },
            .signal, .stopped => |signal| .{ .signal = signal },
        };
        if (observation) |file| try self.notePreparationRefusal(file, argv, inst.span);
        const accepted = switch (status) {
            .exited => |code| if (accept) |codes| code < 256 and codes.isSet(code) else code == 0,
            .signal, .exec => false,
        };
        const status_data = accept == null and (form == .status or form == .capture_text or form == .capture_bytes);
        if (!accepted and !status_data) {
            if (accept != null) return switch (status) {
                .exited => |code| self.fail(.{ .process = .{ .kind = "unexpected-exit", .message = try std.fmt.allocPrint(self.arena, "`{s}` exited with unaccepted status {d}", .{ argv[0], code }), .span = inst.span } }),
                .signal => |signal| self.fail(.{ .process = .{ .kind = "signal", .message = try std.fmt.allocPrint(self.arena, "`{s}` was terminated by signal {d}", .{ argv[0], signal }), .span = inst.span } }),
                .exec => unreachable,
            };
            return switch (status) {
                .exited => |code| self.commandFailed(.{ .exited = code }, argv, inst.span),
                .signal => |signal| self.commandFailed(.{ .signal = @intCast(signal) }, argv, inst.span),
                .exec => unreachable,
            };
        }
        const kind = form orelse return;
        if (kind == .status) {
            self.store(&s[inst.a], .{ .process_status = status });
            return;
        }
        const text = kind == .text or kind == .capture_text;
        const out = try self.takeCaptured(if (captured) |*output| &output.stdout else null);
        if (kind == .text or kind == .bytes) {
            if (text and !std.unicode.utf8ValidateSlice(out.str.bytes)) {
                self.release(out);
                return self.fail(.{ .process = .{ .kind = "invalid-utf8", .message = "captured stdout was not valid UTF-8", .span = inst.span } });
            }
            self.store(&s[inst.a], if (text) out else .{ .bytes = out.str });
            return;
        }
        const err_text = self.takeCaptured(if (captured) |*output| &output.stderr else null) catch |err| {
            self.release(out);
            return err;
        };
        if (text and (!std.unicode.utf8ValidateSlice(out.str.bytes) or !std.unicode.utf8ValidateSlice(err_text.str.bytes))) {
            self.release(out);
            self.release(err_text);
            return self.fail(.{ .process = .{ .kind = "invalid-utf8", .message = "captured stdout or stderr was not valid UTF-8", .span = inst.span } });
        }
        const fields: ir.types.View = .{ .descs = self.p.types };
        const names = fields.desc(result_type).record;
        const record = self.heap.create(RecordObj) catch |err| {
            self.release(out);
            self.release(err_text);
            return err;
        };
        const values = self.heap.alloc(Slot, names.len) catch |err| {
            self.heap.destroy(record);
            self.release(out);
            self.release(err_text);
            return err;
        };
        for (names, values) |field, *value| {
            const stream = if (std.mem.eql(u8, field.name, "stdout")) out else if (std.mem.eql(u8, field.name, "stderr")) err_text else null;
            value.* = if (stream) |captured_stream| (if (text) captured_stream else .{ .bytes = captured_stream.str }) else .{ .process_status = status };
        }
        record.* = .{ .refs = 1, .names = names, .values = values };
        self.store(&s[inst.a], .{ .record = record });
    }

    fn saveInterruptedCommand(self: *Machine, child: process.Child, clock: ?*TestClock) error{Failed}!void {
        if (clock) |active| if (!active.beginWorkerLaunch()) return self.failTestDeadline(active);
        self.interrupted_command = .{
            .pid = child.status.pid,
            .child = child,
            .clock = clock,
            .group = .{ .pid = child.status.pid, .group = child.status.pgid != null, .next = null },
            .relay = .{ .io = self.host.io },
            .deadline = null,
            .owner = self,
        };
        const saved = &self.interrupted_command.?;
        self.live_handles.append(&saved.node);
        if (clock) |active| active.finishWorkerLaunch(&saved.group);
    }

    fn expireRun(self: *Machine, child: *process.Child, relay: *Relay, argv: []const []const u8, span: u32) (Error || error{Failed, WithinExpired}) {
        const io = self.host.io;
        const waited = if (relay.signal != 0)
            child.waitChecking(io, .none, relay.checkpoint())
        else
            child.cancelGroup(io, Relay.grace);
        _ = waited catch |err| return self.commandFailed(.{ .spawn = err }, argv, span);
        return error.WithinExpired;
    }

    fn takeOperand(rest: *[]const u32) u32 {
        const slot = rest.*[0];
        rest.* = rest.*[1..];
        return slot;
    }

    /// Moves a captured stream into a Str slot; a stream with no pipe is empty.
    fn takeCaptured(self: *Machine, stream: ?*[]u8) Error!Slot {
        const bytes = if (stream) |owned| bytes: {
            const taken = owned.*;
            owned.* = &.{};
            break :bytes taken;
        } else try self.heap.alloc(u8, 0);
        return self.ownStr(bytes);
    }

    /// XSH's accept-policy checks, for a list computed at run time.
    fn acceptedExitCodes(self: *Machine, value: Slot, span: u32) error{Failed}!std.StaticBitSet(256) {
        const codes = value.list.items.items;
        if (codes.len == 0) return self.fail(.{ .runtime_error = .{ .kind = "accept-policy", .message = "accepted exit codes must be a nonempty List[Int]", .span = span } });
        var set: std.StaticBitSet(256) = .empty;
        for (codes) |code| {
            if (code.int < 0 or code.int > 255) return self.fail(.{ .runtime_error = .{ .kind = "accept-policy", .message = "accepted exit codes must be in 0..255", .span = span } });
            if (set.isSet(@intCast(code.int))) return self.fail(.{ .runtime_error = .{ .kind = "accept-policy", .message = "accepted exit codes must not contain duplicates", .span = span } });
            set.set(@intCast(code.int));
        }
        return set;
    }

    fn failedStatusMethod(self: *Machine, name: []const u8, span: u32) (Error || error{Failed}) {
        const message = try std.fmt.allocPrint(self.arena, "unknown method `{s}` on Result", .{name});
        return self.fail(.{ .runtime_error = .{ .kind = "unsupported-call", .message = message, .span = span } });
    }

    fn openRunRedirection(self: *Machine, path: []const u8, mode: ir.RunFlags.Redirect, span: u32, result: ?*Slot) (Error || error{Failed})!?std.Io.File {
        const flags: std.c.O = if (mode == .none) .{ .ACCMODE = .RDONLY } else redirectionFlags(mode == .append);
        return switch (try self.openRedirect(path, flags)) {
            .fd => |fd| .{ .handle = fd, .flags = .{ .nonblocking = false } },
            .errno => |code| failed: {
                const message = try osErrorMessage(self.arena, code);
                if (result) |slot| {
                    self.store(slot, try self.failureValue(message, "redirection", span));
                    break :failed null;
                }
                return self.fail(.{ .process = .{ .kind = "redirection", .message = message, .span = span } });
            },
        };
    }

    fn launchFailed(self: *Machine, s: []Slot, inst: ir.Inst, form: ?ir.RunForm, err: process.SpawnError, argv: []const []const u8) (Error || error{Failed})!void {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        const kind = form orelse return self.commandFailed(switch (err) {
            error.FileNotFound => .not_found,
            error.InvalidExe => .exec_format,
            else => .{ .spawn = err },
        }, argv, inst.span);
        if (kind == .status) switch (err) {
            error.FileNotFound, error.AccessDenied, error.InvalidExe, error.BadWorkingDirectory, error.NameTooLong, error.SymLinkLoop => {
                self.store(&s[inst.a], .{ .process_status = .exec });
                return;
            },
            else => {},
        };
        return switch (err) {
            error.FileNotFound => self.fail(.{ .process = .{ .kind = "not-found", .message = try executableNotFound(self.arena, argv[0]), .span = inst.span } }),
            error.InvalidExe => self.fail(.{ .process = .{ .kind = "exec-format", .message = "executable format error", .span = inst.span } }),
            else => self.commandFailed(.{ .spawn = err }, argv, inst.span),
        };
    }

    /// In a native test, a child that is a zxsh refusing its script marks
    /// the test as measuring an unsupported construct, through the
    /// preparation observation the child inherits.
    fn runObservation(self: *Machine, environment: *std.process.Environ.Map, span: u32) (Error || error{Failed})!?std.Io.File {
        const host = self.host.scripts orelse return null;
        if (host.records == null) return null;
        const original = environment.get(preparation_observation_env);
        if (original) |value| if (value.len > preparation_observation_env_limit) return null;
        var nonce: [16]u8 = undefined;
        self.host.io.random(&nonce);
        const name = try std.fmt.allocPrint(self.arena, ".zxsh-preparation-{x}", .{std.mem.readInt(u128, &nonce, .little)});
        const path = try std.fs.path.join(self.arena, &.{ host.temp_root, name });
        const file = std.Io.Dir.cwd().createFile(self.host.io, path, .{ .exclusive = true, .read = true }) catch return self.propagate("test-observation", "failed to create preparation observation", span);
        errdefer file.close(self.host.io);
        std.Io.Dir.cwd().deleteFile(self.host.io, path) catch return self.propagate("test-observation", "failed to unlink preparation observation", span);
        const flags = std.c.fcntl(file.handle, std.c.F.GETFL);
        const nonblocking: c_int = @bitCast(std.posix.O{ .NONBLOCK = true });
        if (file.handle < 3 or flags < 0 or std.c.fcntl(file.handle, std.c.F.SETFL, flags | nonblocking) < 0) return self.propagate("test-observation", "failed to configure preparation observation", span);
        file.writeStreamingAll(self.host.io, PreparationHeader.prefix(host.stop_on_refusal)) catch return self.propagate("test-observation", "failed to write preparation observation", span);
        if (original) |value| {
            file.writeStreamingAll(self.host.io, "1") catch return self.propagate("test-observation", "failed to write preparation observation", span);
            file.writeStreamingAll(self.host.io, value) catch return self.propagate("test-observation", "failed to write preparation observation", span);
        } else file.writeStreamingAll(self.host.io, "0") catch return self.propagate("test-observation", "failed to write preparation observation", span);
        try environment.put(preparation_observation_env, try std.fmt.allocPrint(self.arena, "fd:{d}", .{file.handle}));
        return file;
    }

    fn relayObservation(self: *Machine, scratch: std.mem.Allocator, environment: *std.process.Environ.Map, executable: [:0]const u8) Error!?std.Io.File {
        const file = self.host.preparation_observation orelse return null;
        if (!try self.startsZxsh(scratch, executable)) return null;
        const header = readPreparationHeader(self.host.io, file) orelse return null;
        const saved = try scratch.alloc(u8, header.size - preparation_observation_prefix.len);
        const count = file.readPositionalAll(self.host.io, saved, preparation_observation_prefix.len) catch return null;
        if (count != saved.len) return null;
        const inherited = if (environment.get(preparation_observation_env)) |value|
            saved[0] == '1' and std.mem.eql(u8, saved[1..], value)
        else
            std.mem.eql(u8, saved, "0");
        if (!inherited) return null;
        try environment.put(preparation_observation_env, try std.fmt.allocPrint(self.arena, "fd:{d}", .{file.handle}));
        return file;
    }

    fn startsZxsh(self: *const Machine, scratch: std.mem.Allocator, executable: [:0]const u8) Error!bool {
        if (try self.isSelfExecutable(scratch, executable)) return true;
        const directory = std.fs.path.dirname(self.host.executable) orelse return false;
        return sameExecutable(scratch, try std.fs.path.join(scratch, &.{ directory, "zxsht" }), executable);
    }

    fn notePreparationRefusal(self: *Machine, file: std.Io.File, argv: []const []const u8, span: u32) (Error || error{Failed})!void {
        var marker: [refusal_marker.len]u8 = undefined;
        const size = file.readPositionalAll(self.host.io, &marker, 0) catch return self.propagate("test-observation", "failed to read preparation observation", span);
        if (size != marker.len or !std.mem.eql(u8, &marker, refusal_marker)) return;
        const host = self.host.scripts.?;
        const diagnostic = if (host.stop_on_refusal) text: {
            const length = file.length(self.host.io) catch return self.propagate("test-observation", "failed to read preparation diagnostic", span);
            if (length <= marker.len or length - marker.len > capture_limit) return self.propagate("test-observation", "invalid preparation diagnostic length", span);
            const reason = try self.arena.alloc(u8, @intCast(length - marker.len));
            const count = file.readPositionalAll(self.host.io, reason, marker.len) catch return self.propagate("test-observation", "failed to read preparation diagnostic", span);
            if (count != reason.len) return self.propagate("test-observation", "incomplete preparation diagnostic", span);
            if (!std.unicode.utf8ValidateSlice(reason)) return self.propagate("test-observation", "invalid preparation diagnostic text", span);
            var text: std.ArrayList(u8) = .empty;
            var lines = std.mem.splitScalar(u8, reason, '\n');
            while (lines.next()) |line| {
                try text.appendSlice(self.arena, "err[zxsh.unsupported]: ");
                try text.appendSlice(self.arena, line);
                try text.append(self.arena, '\n');
            }
            break :text text.items;
        } else null;
        try host.records.?.append(self.arena, .{
            .source = try self.arena.dupe(u8, if (argv.len > 1) argv[1] else argv[0]),
            .argv = &.{},
            .termination = "exit", .status = 2, .stderr_hex = "", .expected_status = null,
            .expected_stderr = &.{}, .preparation_refused = true,
        });
        if (diagnostic) |message| return self.fail(.{ .nested_refusal = message });
    }

    /// As in XSH, the child leads its own process group and takes the
    /// terminal's foreground when the script holds it; lines are read as the
    /// stream is pulled.
    fn runStream(self: *Machine, s: []Slot, inst: ir.Inst) (Error || error{Failed})!void {
        const io = self.host.io;
        const args = self.operands(inst.b);
        const argv = try self.heap.alloc([]const u8, args.len);
        defer self.heap.free(argv);
        for (args, argv) |slot, *arg| arg.* = s[slot].str.bytes;
        try self.host.out.flush();
        try self.host.err.flush();
        const foreground = foregroundTerminal();
        var child = process.Child.spawn(self.host.gpa, io, .{
            .argv = argv,
            .sigpipe_ignored = sigpipeIgnored(),
            .cwd = self.childCwd(),
            .environ_map = self.activeEnv(),
            .argv0 = .resolved_executable,
            .stdin = .inherit,
            .stdout = .pipe,
            .stderr = .inherit,
            .process_group = .new,
            .foreground_tty = foreground,
        }) catch |err| return switch (err) {
            error.FileNotFound => self.fail(.{ .process = .{ .kind = "not-found", .message = try std.fmt.allocPrint(self.arena, "executable not found: \"{s}\"", .{argv[0]}), .span = inst.span } }),
            error.InvalidExe => self.fail(.{ .process = .{ .kind = "exec-format", .message = "executable format error", .span = inst.span } }),
            else => self.commandFailed(.{ .spawn = err }, argv, inst.span),
        };
        var owned = true;
        errdefer if (owned) {
            _ = child.killGroup(io) catch {};
            restoreForeground(foreground);
            child.deinit(io);
        };
        const name = try self.heap.dupe(u8, argv[0]);
        errdefer self.heap.free(name);
        const lines = try self.heap.create(ProcessLines);
        errdefer self.heap.destroy(lines);
        const cursor = try self.heap.create(StreamCursor);
        errdefer self.heap.destroy(cursor);
        cursor.* = .{ .refs = 1, .origin = inst.span, .source = .{ .process_lines = lines } };
        try self.ownHost(.{ .stream = cursor });
        const stdout = child.takeStdout();
        lines.* = .{
            .relay = .{ .io = io },
            .owner = self,
            .cursor = cursor,
            .hook_owned = self.hook_frame != null,
            .child = child,
            .stdout = stdout,
            .foreground = foreground,
            .name = name,
            .bytes = inst.c == 1,
        };
        self.live_process_lines.append(&lines.node);
        owned = false;
        self.store(&s[inst.a], .{ .stream = cursor });
    }

    fn restoreForeground(foreground: ?std.Io.File) void {
        const tty = foreground orelse return;
        const group = process.job.processGroup(0) orelse return;
        // ziglint-ignore: Z026 -- as in XSH, a terminal the script can no longer reclaim stays where it is
        process.job.setTerminalProcessGroup(tty.handle, group) catch {};
    }

    /// Reaps the child, killing its process group first when it may still be
    /// running, as XSH does when a consumer stops early.
    fn closeProcessLines(self: *Machine, cursor: *StreamCursor) void {
        if (cursor.finished) return;
        const io = self.host.io;
        const lines = cursor.source.process_lines;
        if (lines.stdout) |file| file.close(io);
        lines.stdout = null;
        if (lines.child) |child| {
            child.status.sendGroupKill();
            self.finishProcessLines(lines);
        }
        cursor.finished = true;
    }

    fn finishProcessLines(self: *Machine, lines: *ProcessLines) void {
        restoreForeground(lines.foreground);
        lines.child.?.deinit(self.host.io);
        lines.child = null;
        lines.owner.live_process_lines.remove(&lines.node);
    }

    fn closeLiveProcessLines(self: *Machine) void {
        while (self.live_process_lines.last) |node| {
            const lines: *ProcessLines = @alignCast(@fieldParentPtr("node", node));
            self.closeProcessLines(lines.cursor);
        }
    }

    fn expireProcessLines(self: *Machine, cursor: *StreamCursor) (Error || error{Failed, WithinExpired}) {
        const lines = cursor.source.process_lines;
        defer self.closeProcessLines(cursor);
        if (lines.child) |*child| {
            const wait = if (lines.relay.signal != 0)
                child.waitChecking(self.host.io, .none, lines.relay.checkpoint())
            else
                child.cancelGroup(self.host.io, Relay.grace);
            _ = wait catch |err| return self.fail(.{ .adapter_error = .{ .kind = "io", .message = @errorName(err), .span = cursor.origin } });
            self.finishProcessLines(lines);
        }
        return error.WithinExpired;
    }

    fn processLineWait(self: *Machine, cursor: *StreamCursor) (Error || error{Failed, WithinExpired, ShutdownPending})!i32 {
        const remaining = if (self.nearestWithin()) |scope|
            std.Io.Clock.Timestamp.now(self.host.io, .awake).durationTo(scope.when).raw.nanoseconds
        else
            10 * std.time.ns_per_ms;
        if (remaining <= 0) return self.expireProcessLines(cursor);
        if (self.pendingHook() != null and shutdown.escalation.load(.acquire) == 0) {
            self.interrupted_stream = cursor.origin;
            return error.ShutdownPending;
        }
        if (self.hook_frame != null) {
            self.forwardOverdueHook();
            if (!self.hook_escalated and shutdown.escalation.load(.acquire) != 0) return error.ShutdownPending;
        }
        const lines = cursor.source.process_lines;
        if (!self.shutdown_handled) Relay.relay(&lines.relay, lines.child.?.status);
        return @intCast(@min(10, @divTrunc(remaining + std.time.ns_per_ms - 1, std.time.ns_per_ms)));
    }

    fn nextProcessLine(self: *Machine, cursor: *StreamCursor) (Error || error{Failed, WithinExpired, ShutdownPending})!Slot {
        defer if (cursor.finished) self.forgetResource(.{ .stream = cursor });
        const io = self.host.io;
        const lines = cursor.source.process_lines;
        if (cursor.finished or cursor.remaining == 0) {
            self.closeProcessLines(cursor);
            return .none;
        }
        if (lines.deferred) |term| {
            self.closeProcessLines(cursor);
            return self.processStreamFailed(lines.name, term, cursor.origin);
        }
        while (true) {
            const unread = lines.pending.items[lines.start..];
            if (lines.bytes and unread.len != 0) {
                const chunk = unread[0..@min(unread.len, process_chunk)];
                lines.start += chunk.len;
                if (cursor.remaining) |*remaining| remaining.* -= 1;
                return .{ .bytes = (try self.ownStr(try self.heap.dupe(u8, chunk))).str };
            }
            if (!lines.bytes) if (std.mem.indexOfScalar(u8, unread, '\n')) |end| {
                lines.start += end + 1;
                return self.processLine(cursor, if (std.mem.endsWith(u8, unread[0..end], "\r")) unread[0 .. end - 1] else unread[0..end]);
            };
            const stdout = lines.stdout orelse break;
            if (lines.start != 0) {
                std.mem.copyForwards(u8, lines.pending.items, unread);
                lines.pending.shrinkRetainingCapacity(unread.len);
                lines.start = 0;
            }
            try lines.pending.ensureUnusedCapacity(self.heap, 8192);
            var fds = [_]std.posix.pollfd{.{ .fd = stdout.handle, .events = std.posix.POLL.IN, .revents = 0 }};
            const ready = std.c.poll(&fds, fds.len, try self.processLineWait(cursor));
            const polled = std.posix.errno(ready);
            if (ready == 0 or polled == .INTR) continue;
            if (polled != .SUCCESS) {
                self.closeProcessLines(cursor);
                return self.fail(.{ .adapter_error = .{ .kind = "io", .message = @tagName(polled), .span = cursor.origin } });
            }
            const count = stdout.readStreaming(io, &.{lines.pending.unusedCapacitySlice()}) catch |err| switch (err) {
                error.EndOfStream => {
                    stdout.close(io);
                    lines.stdout = null;
                    continue;
                },
                error.Canceled => {
                    self.closeProcessLines(cursor);
                    return error.Canceled;
                },
                else => {
                    self.closeProcessLines(cursor);
                    return self.fail(.{ .adapter_error = .{ .kind = "io", .message = @errorName(err), .span = cursor.origin } });
                },
            };
            lines.captured += count;
            if (lines.captured > capture_limit) {
                self.closeProcessLines(cursor);
                return self.fail(.{ .adapter_error = .{ .kind = "capture-limit", .message = "streamed stdout exceeded the capture limit", .span = cursor.origin } });
            }
            lines.pending.items.len += count;
        }
        var child = lines.child orelse {
            self.closeProcessLines(cursor);
            return .none;
        };
        const term = while (true) {
            const timeout: std.Io.Timeout = .{
                .duration = .{ .raw = .fromMilliseconds(try self.processLineWait(cursor)), .clock = .awake },
            };
            if (child.wait(io, timeout) catch |err| {
                self.closeProcessLines(cursor);
                return self.fail(.{ .adapter_error = .{ .kind = "io", .message = @errorName(err), .span = cursor.origin } });
            }) |term| break term;
        };
        self.finishProcessLines(lines);
        if (lines.relay.signal != 0) {
            self.closeProcessLines(cursor);
            self.shutdown_handled = true;
            return self.fail(try self.signalFailure(lines.relay.signal, cursor.origin));
        }
        const rest = lines.pending.items[lines.start..];
        lines.start = lines.pending.items.len;
        if (!term.succeeded()) {
            if (rest.len != 0) {
                lines.deferred = term;
                return self.processLine(cursor, rest);
            }
            self.closeProcessLines(cursor);
            return self.processStreamFailed(lines.name, term, cursor.origin);
        }
        if (rest.len != 0) return self.processLine(cursor, rest);
        self.closeProcessLines(cursor);
        return .none;
    }

    fn signalFailure(self: *Machine, signal: u8, span: u32) Error!Failure {
        const message = try std.fmt.allocPrint(self.arena, "process work was canceled by signal {d}", .{signal});
        return .{ .adapter_error = .{ .kind = "canceled", .message = message, .span = span } };
    }

    fn captureFailureSignal(self: *Machine, span: u32) Error!CleanupFailure {
        self.failure = try self.signalFailure(shutdown.primary.load(.acquire), span);
        return self.captureFailure();
    }

    fn processLine(self: *Machine, cursor: *StreamCursor, line: []const u8) (Error || error{Failed})!Slot {
        if (!std.unicode.utf8ValidateSlice(line)) {
            self.closeProcessLines(cursor);
            return self.fail(.{ .adapter_error = .{ .kind = "invalid-utf8", .message = "streamed stdout was not valid UTF-8", .span = cursor.origin } });
        }
        if (cursor.remaining) |*remaining| remaining.* -= 1;
        return self.ownStr(try self.heap.dupe(u8, line));
    }

    fn processStreamFailed(self: *Machine, name: []const u8, term: process.Term, span: u32) (Error || error{Failed}) {
        const kept = try self.arena.dupe(u8, name);
        return switch (term) {
            .exited => |code| self.fail(.{ .stream_exit = .{ .name = kept, .code = code, .span = span } }),
            .signal, .stopped => |signal| self.fail(.{ .adapter_error = .{
                .kind = "signal",
                .message = try std.fmt.allocPrint(self.arena, "`{s}` was terminated by signal {d}", .{ kept, signal }),
                .span = span,
            } }),
        };
    }

    fn commandCanceled(self: *Machine, signal: u8, span: u32) (Error || error{Failed})!void {
        if (self.pendingHook() != null) return;
        self.shutdown_handled = true;
        return self.fail(.{ .process = .{ .kind = "canceled", .message = try std.fmt.allocPrint(self.arena, "process work was canceled by signal {d}", .{signal}), .span = span } });
    }

    fn commandTimedOut(self: *Machine, span: u32) error{Failed} {
        return self.fail(.{ .process = .{ .kind = "timeout", .message = "process timed out", .span = span } });
    }

    fn foregroundTerminal() ?std.Io.File {
        const stdin = std.Io.File.stdin();
        const owner = process.job.terminalProcessGroup(stdin.handle) catch return null;
        return if (process.job.processGroup(0) == owner) stdin else null;
    }

    fn timeoutDeadline(io: std.Io, limit: ?u64) ?std.Io.Clock.Timestamp {
        const ms = limit orelse return null;
        const duration: std.Io.Duration = .fromMilliseconds(std.math.cast(i64, ms) orelse std.math.maxInt(i64));
        return std.Io.Clock.Timestamp.now(io, .awake).addDuration(.{ .raw = duration, .clock = .awake });
    }

    fn earlierDeadline(io: std.Io, own: ?std.Io.Clock.Timestamp, other: std.Io.Timeout) std.Io.Timeout {
        const end = own orelse return other.toDeadline(io);
        return switch (other.toDeadline(io)) {
            .deadline => |limit| .{ .deadline = if (limit.compare(.lt, end)) limit else end },
            else => .{ .deadline = end },
        };
    }

    fn deadlineReached(io: std.Io, own: ?std.Io.Clock.Timestamp) bool {
        const end = own orelse return false;
        return std.Io.Clock.Timestamp.untilNow(end, io).raw.nanoseconds >= 0;
    }

    /// Records a command failure. Its argv outlives the run's temporaries
    /// because the report reads it.
    fn commandFailed(self: *Machine, kind: Failure.Command, argv: []const []const u8, span: u32) (Error || error{Failed}) {
        const kept = try self.arena.alloc([]const u8, argv.len);
        for (argv, kept) |arg, *k| k.* = try self.arena.dupe(u8, arg);
        return self.fail(.{ .command = .{ .kind = kind, .argv = kept, .span = span } });
    }

    fn reportRuntimeError(self: *Machine, w: *std.Io.Writer, worker: ?*const WorkerFault, kind: []const u8, message: []const u8, at: u32) Error!void {
        const detail = try self.workerMessage(worker, try self.contextMessage(message, 0));
        const source = if (worker) |fault| fault.source else self.host.source;
        try diag.render(w, source, .{ .code = "runtime.error", .message = detail, .span = self.p.spans[at], .label = "" });
        try w.print("err: {s}: {s}\n", .{ kind, detail });
    }

    fn renderCapturedWorkerFault(self: *Machine, fault: *const WorkerFault) Error![]const u8 {
        var buffer: std.Io.Writer.Allocating = .init(self.arena);
        try self.reportFailure(&buffer.writer, fault.failure, fault);
        return buffer.written();
    }

    fn report(self: *Machine, w: *std.Io.Writer) Error!void {
        try self.reportFailure(w, self.failure.?, null);
    }

    fn writeErrorAnnotations(_: *Machine, w: *std.Io.Writer, annotations: *const FailureAnnotations) Error!void {
        for (annotations.contexts) |context| {
            try w.writeAll(" context ");
            try writeDebugString(w, context.kind.bytes);
            if (context.message) |message| {
                try w.writeAll(": ");
                try writeDebugString(w, message.bytes);
            }
        }
    }

    fn writeErrorCause(self: *Machine, w: *std.Io.Writer, initial: Slot) Error!void {
        var cause = initial;
        var depth: usize = 0;
        while (depth < 256) : (depth += 1) {
            try w.writeAll("caused by: ");
            if (cause == .result_fail) {
                const failure = cause.result_fail;
                if (failure.typed == null and failure.kind_label == null and failure.kind == .validation) try w.writeAll("Error.");
                try w.print("{s}: ", .{failure.kindName()});
                try writeDebugString(w, (try failure.detail.display(self.arena)).bytes);
                if (failure.annotations) |annotations| try self.writeErrorAnnotations(w, annotations);
                try w.writeByte('\n');
                cause = if (failure.annotations) |annotations| annotations.cause orelse return else return;
            } else if (cause == .typed_error) {
                const typed = cause.typed_error;
                const family = self.p.types[@intFromEnum(typed.family)].error_family;
                const variant = family.variants[typed.variant];
                try w.print("{s}: ", .{try self.namedFailureLabel(typed)});
                const message = if (typed.contextual_message) |text| text.bytes else if (@import("types.zig").streamErrorMessageField(variant)) |index| typed.fields[index].str.bytes else family.name;
                try writeDebugString(w, message);
                try w.writeByte('\n');
                return;
            } else unreachable;
        }
        try w.writeAll("caused by: error cause depth exceeded\n");
    }

    fn reportFailure(self: *Machine, w: *std.Io.Writer, failure: Failure, worker: ?*const WorkerFault) Error!void {
        const source = if (worker) |fault| fault.source else self.host.source;
        const crossed = if (worker) |fault| fault.crossed_call else self.crossedFailureCall();
        var call_path = false;
        var span: u32 = undefined;
        switch (failure) {
            .worker_fault => |fault| return self.reportFailure(w, fault.failure, fault),
            .rendered => |diagnostic| return w.writeAll(diagnostic),
            .cli_stop => |stop| return w.writeAll(stop.rendered),
            .missing_field => |missing| {
                try self.reportRuntimeError(w, worker, "missing-field", missing.name, missing.span);
                span = missing.span;
            },
            .arithmetic => |a| {
                const message, const kind = arithmeticDescription(a.kind);
                try self.reportRuntimeError(w, worker, kind, message, a.span);
                span = a.span;
            },
            .stream_stage => |at| {
                try self.reportRuntimeError(w, worker, stream_stage_kind, stream_stage_message, at);
                span = at;
            },
            .stream_jobs => |at| {
                try self.reportRuntimeError(w, worker, "stream-jobs", stream_jobs_message, at);
                span = at;
            },
            .reduce_mode => |at| {
                try self.reportRuntimeError(w, worker, "stream-reduce-mode", reduce_mode_message, at);
                span = at;
            },
            .reduce_jobs => |at| {
                try self.reportRuntimeError(w, worker, "stream-jobs", reduce_jobs_message, at);
                span = at;
            },
            .map_index => |missing| {
                try self.reportRuntimeError(w, worker, "map-missing", missing.message, missing.span);
                span = missing.span;
            },
            .reduce_type => |invalid| {
                try self.reportRuntimeError(w, worker, "type-error", invalid.message, invalid.span);
                span = invalid.span;
            },
            .adapter_error => |adapter| {
                try self.reportRuntimeError(w, worker, adapter.kind, adapter.message, adapter.span);
                span = adapter.span;
            },
            .shape_capacity => |capacity| {
                const message = try osErrorMessage(self.heap, .NOMEM);
                defer self.heap.free(message);
                try self.reportRuntimeError(w, worker, @tagName(capacity.kind), message, capacity.span);
                span = capacity.span;
            },
            .uint_conversion => |u| {
                const message = if (u.mode == 0) "expected UInt, found Int" else if (u.mode == 1) "assignment violates UInt constraint in UInt" else if (u.mode == ir.none) "return violates UInt constraint in UInt" else self.p.strings[u.mode - 2];
                try self.reportRuntimeError(w, worker, "type-error", message, u.span);
                span = u.span;
            },
            .uint_schema => |at| {
                const message = "schema check failed: expected UInt, found Int";
                if (worker != null) {
                    try self.reportRuntimeError(w, worker, "schema", message, at);
                } else {
                    try w.print("err: schema: {s}\n", .{message});
                    call_path = true;
                }
                span = at;
            },
            .membership_key => |at| {
                const message = "schema check failed: expected UInt, found Int";
                if (worker != null or self.frames.items.len > 1) {
                    try self.reportRuntimeError(w, worker, "schema", message, at);
                } else try w.print("err: schema: {s}\n", .{message});
                span = at;
            },
            .call_argument_type => |m| {
                const view: ir.types.View = .{ .descs = self.p.types };
                const expected = if (m.expected) |ty| try view.name(self.arena, ty) else "List[Str]";
                const message = try std.fmt.allocPrint(self.arena, "lowered call expected {s}, found {s}", .{ expected, m.found });
                try diag.render(w, source, .{ .code = "runtime.error", .message = message, .span = self.p.spans[m.span], .label = "" });
                try w.print("err: type-error: {s}\n", .{message});
                span = m.span;
            },
            .uint_list => |u| {
                const message = uintListMessage(u.optional);
                try self.reportRuntimeError(w, worker, "type-error", message, u.span);
                span = u.span;
            },
            .uint_record => |u| {
                const message = if (u.message == ir.none) "return violates UInt constraint in Record" else self.p.strings[u.message];
                try self.reportRuntimeError(w, worker, "type-error", message, u.span);
                span = u.span;
            },
            .abort => |a| {
                try w.print("err: abort: script aborted with status {d}\n", .{a.status});
                span = a.span;
            },
            .exit_status => |e| {
                const message = "script exit status must be an integer from 0 to 255";
                try diag.render(w, source, .{ .code = e.code, .message = message, .span = self.p.spans[e.span], .label = "" });
                try w.print("err: exit-status: {s}\n", .{message});
                span = e.span;
            },
            .runtime_error => |t| {
                try self.reportRuntimeError(w, worker, t.kind, t.message, t.span);
                span = t.span;
            },
            .nul_path => |p| {
                const message = "paths cannot contain NUL bytes";
                try self.reportRuntimeError(w, worker, "nul-path", message, p.span);
                span = p.span;
            },
            .stack_overflow => |o| {
                var text: std.Io.Writer.Allocating = .init(self.arena);
                try text.writer.print("more than {d} calls are open; the innermost are ", .{max_call_depth});
                if (worker) |fault| {
                    for (fault.overflow_calls) |func| try text.writer.print("{s} -> ", .{self.p.functions[func].name});
                } else {
                    const open = self.frames.items[1..];
                    for (open[open.len - @min(open.len, overflow_path_calls) ..]) |frame| {
                        try text.writer.print("{s} -> ", .{self.p.functions[frame.func].name});
                    }
                }
                try text.writer.writeAll(self.p.functions[o.callee].name);
                const message = text.written();
                try self.reportRuntimeError(w, worker, "stack-overflow", message, o.span);
                span = o.span;
            },
            .uninitialized => |u| {
                const message = try std.fmt.allocPrint(self.arena, "unknown captured name `{s}`", .{self.p.global_names[u.global]});
                try self.reportRuntimeError(w, worker, "unknown-name", message, u.span);
                span = u.span;
            },
            .index => |x| {
                if (worker != null) {
                    const message = try std.fmt.allocPrint(self.arena, "list index {d} is out of bounds", .{x.index});
                    try self.reportRuntimeError(w, worker, "index-out-of-bounds", message, x.span);
                } else {
                    try w.print("err: index-out-of-bounds: list index {d} is out of bounds\n", .{x.index});
                    call_path = true;
                }
                span = x.span;
            },
            .nested_refusal => |message| {
                try w.writeAll(message);
                try w.flush();
                return;
            },
            .dynamic_unsupported => |refusal| {
                try w.print("err[zxsh.unsupported]: {s}\n", .{refusal.message});
                try diag.excerpt(w, source, self.p.spans[refusal.span], "unsupported");
                return;
            },
            .expectation => |x| {
                try w.print("err: AssertionError.Failed: test.expect: {s}\n", .{x.message});
                span = x.span;
                call_path = true;
            },
            .test_stop => |t| {
                try w.print("{s}\n", .{t.message});
                try w.flush();
                return;
            },
            .null_unwrapped => |n| {
                try w.writeAll("err: zxsh internal error: a narrowed value was not of its proven type\nat ");
                try diag.writeRange(w, source, self.p.spans[n.span]);
                try w.writeByte('\n');
                try w.flush();
                return;
            },
            .list_index => |x| {
                try self.reportRuntimeError(w, worker, "index-out-of-range", "list index", x.span);
                span = x.span;
            },
            .main_dispatch => |m| {
                const message = "proc main could not run in the compact runtime";
                try diag.render(w, source, .{ .code = "runtime.compact-unsupported-main", .message = message, .span = self.p.spans[m.span], .label = "" });
                try w.print("err: compact-unsupported-main: {s}\n", .{message});
                span = m.span;
            },
            .call_arity => |a| {
                const message = if (a.rest)
                    try std.fmt.allocPrint(self.arena, "expected at least {d} and up to rest parameter {d} arguments, found {d}", .{ a.required, a.fixed, a.found })
                else if (a.required == a.fixed)
                    try std.fmt.allocPrint(self.arena, "expected {d} arguments, found {d}", .{ a.fixed, a.found })
                else
                    try std.fmt.allocPrint(self.arena, "expected {d} to {d} arguments, found {d}", .{ a.required, a.fixed, a.found });
                try diag.render(w, source, .{ .code = "runtime.error", .message = message, .span = self.p.spans[a.span], .label = "" });
                try w.print("err: arity: {s}\n", .{message});
                span = a.span;
            },
            .assertion => |a| {
                const body = if (worker) |fault| fault.assertion_body else try self.assertionBody(self.arena, a.info);
                if (crossed and worker != null) {
                    try self.reportRuntimeError(w, worker, "AssertionError.Failed", std.mem.trimEnd(u8, body, "\n"), a.span);
                } else {
                    const trimmed = std.mem.trimEnd(u8, body, "\n");
                    const message = try self.contextMessage(trimmed, 0);
                    const ending = body[trimmed.len..];
                    if (crossed) {
                        try w.print("err[runtime.error]: {s}{s}", .{ message, ending });
                        try diag.excerpt(w, source, self.p.spans[a.span], "");
                    }
                    try w.print("err: AssertionError.Failed: {s}{s}", .{ message, ending });
                    call_path = true;
                }
                span = a.span;
            },
            .command => |c| {
                const name = c.argv[0];
                var details: std.Io.Writer.Allocating = .init(self.arena);
                const cwd = try self.commandDirectory();
                try details.writer.print("cwd: {s}\nargv: ", .{cwd});
                for (c.argv, 0..) |arg, i| {
                    if (i != 0) try details.writer.writeByte(' ');
                    try writeQuoted(&details.writer, arg);
                }
                try details.writer.writeByte('\n');
                if (crossed) {
                    switch (c.kind) {
                        .exited => |code| try w.print("err[runtime.error]: `{s}` exited with status {d}\n", .{ name, code }),
                        .signal => |signal| try w.print("err[runtime.error]: `{s}` was terminated by signal {d}\n", .{ name, signal }),
                        .not_found => try w.print("err[runtime.error]: `{s}` failed to execute: {s}\n", .{ name, try executableNotFound(self.arena, name) }),
                        .exec_format => try w.print("err[runtime.error]: `{s}` failed to execute: executable format error\n", .{name}),
                        .not_executable => |reason| try w.print("err[runtime.error]: `{s}` failed to execute: {s}\n", .{ name, reason.message() }),
                        .spawn => |err| try w.print("err[runtime.error]: `{s}` failed to execute: {s}\n", .{ name, @errorName(err) }),
                    }
                    try w.writeAll(details.written());
                    try diag.excerpt(w, source, self.p.spans[c.span], "");
                }
                switch (c.kind) {
                    .exited => |code| try w.print("err: `{s}` exited {d}\n", .{ name, code }),
                    .signal => |signal| try w.print("err: signal: `{s}` was terminated by signal {d}\n", .{ name, signal }),
                    .not_found => try w.print("err: not-found: `{s}` failed to execute: {s}\n", .{ name, try executableNotFound(self.arena, name) }),
                    .exec_format => try w.print("err: exec-format: `{s}` failed to execute: executable format error\n", .{name}),
                    .not_executable => |reason| try w.print("err: not-executable: `{s}` failed to execute: {s}\n", .{ name, reason.message() }),
                    .spawn => |err| try w.print("err: spawn: `{s}` failed to execute: {s}\n", .{ name, @errorName(err) }),
                }
                try w.writeAll(details.written());
                span = c.span;
                call_path = true;
            },
            .stream_exit => |x| {
                const message = try std.fmt.allocPrint(self.arena, "`{s}` exited with status {d}", .{ x.name, x.code });
                try diag.render(w, source, .{ .code = "runtime.error", .message = message, .span = self.p.spans[x.span], .label = "" });
                try w.print("err: `{s}` exited {d}\n", .{ x.name, x.code });
                span = x.span;
            },
            .process => |p| {
                if (crossed) {
                    try w.print("err[runtime.error]: {s}\n", .{p.message});
                    try diag.excerpt(w, source, self.p.spans[p.span], "");
                }
                if (std.mem.eql(u8, p.kind, "unexpected-exit")) {
                    try w.print("err: {s}\n", .{p.message});
                } else try w.print("err: {s}: {s}\n", .{ p.kind, p.message });
                span = p.span;
                call_path = true;
            },
            .result_failure => |e| result: {
                if (e.cleanup_rendered) |rendered| {
                    try w.writeAll(rendered);
                    try w.flush();
                    return;
                }
                const detail = (try e.detail.display(self.arena)).bytes;
                if (worker) |fault| {
                    span = fault.call_span;
                    try self.reportRuntimeError(w, worker, e.kindName(), detail, span);
                    if (e.annotations) |annotations| {
                        if (annotations.contexts.len != 0) {
                            try w.writeAll("error");
                            try self.writeErrorAnnotations(w, annotations);
                            try w.writeByte('\n');
                        }
                        if (annotations.cause) |cause| try self.writeErrorCause(w, cause);
                    }
                    break :result;
                }
                const message = try self.contextMessage(detail, 0);
                const last_frame = self.frames.items.len - 1;
                const call_site = self.resultFailureCallSpan();
                const plain_text = e.typed_string and e.annotations == null;
                const hook_span = if (self.hook_frame) |depth| self.frames.items[depth - 1].call_span else null;
                const report_site = call_site orelse hook_span;
                if (!plain_text and (report_site != null or crossed)) {
                    const header_span = e.payload_span orelse report_site orelse e.origin.?;
                    try w.print("err[runtime.error]: {s}\n", .{message});
                    try diag.excerpt(w, source, self.p.spans[header_span], "");
                }
                if (plain_text) {
                    if (report_site) |at| {
                        const typed_message = if (e.typed_null) "stream stage failed with Null" else stream_stage_message;
                        try w.print("err[runtime.error]: {s}\n", .{typed_message});
                        try diag.excerpt(w, source, self.p.spans[at], "");
                        try w.writeAll("err: runtime-error: runtime error\n");
                    } else {
                        try w.writeAll("err: error: propagated error\n");
                    }
                    try w.print("executable: {s}\nat ", .{self.host.executable});
                } else if (e.annotations) |annotations| {
                    try w.writeAll("err: ");
                    if (e.typed == null and e.kind_label == null and e.kind == .validation) try w.writeAll("Error.");
                    try w.print("{s}: ", .{e.kindName()});
                    try writeDebugString(w, message);
                    try self.writeErrorAnnotations(w, annotations);
                    try w.print("\nexecutable: {s}\n", .{self.host.executable});
                    if (annotations.cause) |cause| try self.writeErrorCause(w, cause);
                    try w.writeAll("at ");
                } else if (e.typed) |typed| {
                    const family = self.p.types[@intFromEnum(typed.family)].error_family;
                    const variant = family.variants[typed.variant];
                    if (typed.contextual_message == null and @import("types.zig").streamErrorMessageField(variant) == null and std.mem.eql(u8, message, e.kindName()))
                        try w.print("err: {s}\nexecutable: {s}\nat ", .{ e.kindName(), self.host.executable })
                    else
                        try w.print("err: {s}: {s}\nexecutable: {s}\nat ", .{ e.kindName(), message, self.host.executable });
                } else try w.print("err: {s}: {s}\nexecutable: {s}\nat ", .{ e.kindName(), message, self.host.executable });
                try diag.writeRange(w, source, self.p.spans[e.origin.?]);
                try w.writeByte('\n');
                var listed: usize = 0;
                for (self.frames.items[1..], 1..) |call, index| {
                    if (index + 1 == self.hook_frame) continue;
                    const called = self.p.functions[call.func];
                    const stream = if (index == last_frame) call.stream else null;
                    if (called.kind != .proc and stream == null) continue;
                    if (listed == 0) try w.writeAll("call path:\n");
                    listed += 1;
                    try w.print("  {d}. {s} {s} at ", .{ listed, @tagName(called.kind), called.name });
                    try diag.writeRange(w, source, self.p.spans[if (stream) |cursor| cursor.origin else call.call_span]);
                    try w.writeByte('\n');
                }
                for (e.calls) |call| {
                    if (listed == 0) try w.writeAll("call path:\n");
                    listed += 1;
                    const called = self.p.functions[call.func];
                    try w.print("  {d}. {s} {s} at ", .{ listed, @tagName(called.kind), called.name });
                    try diag.writeRange(w, source, self.p.spans[call.span]);
                    try w.writeByte('\n');
                }
                try w.flush();
                return;
            },
            .propagated => |e| {
                if (worker != null) {
                    span = e.span;
                    try self.reportRuntimeError(w, worker, e.kindName(), e.message, span);
                } else {
                    const message = try self.contextMessage(e.message, 0);
                    if (e.result_call_span orelse (if (crossed) e.span else null)) |header_span| {
                        try w.print("err[runtime.error]: {s}\n", .{message});
                        try diag.excerpt(w, source, self.p.spans[header_span], "");
                    }
                    try w.print("err: {s}: {s}\n", .{ e.kindName(), message });
                    span = e.span + 1;
                    call_path = true;
                }
            },
            .stream_producer => |e| {
                const message = try self.contextMessage(e.message orelse "", 0);
                if (crossed) {
                    try w.print("err[runtime.error]: {s}\n", .{if (message.len == 0) e.kind else message});
                    try diag.excerpt(w, source, self.p.spans[e.span], "");
                }
                try w.print("err: {s}", .{e.kind});
                if (message.len != 0) try w.print(": {s}", .{message});
                try w.writeByte('\n');
                span = e.span + 1;
                call_path = true;
            },
        }
        try w.print("executable: {s}\nat ", .{self.host.executable});
        try diag.writeRange(w, source, self.p.spans[span]);
        try w.writeByte('\n');
        if (call_path and worker == null) {
            var listed: u32 = 0;
            const show_producer = failure == .stream_producer or failure == .propagated or failure == .command;
            const last_frame = self.frames.items.len - 1;
            for (self.frames.items[1..], 1..) |frame, index| {
                const f = self.p.functions[frame.func];
                const stream = if (show_producer and index == last_frame) frame.stream else null;
                if (f.kind != .proc and f.kind != .pure and stream == null) continue;
                if (listed == 0) try w.writeAll("call path:\n");
                listed += 1;
                try w.print("  {d}. {s} {s} at ", .{ listed, @tagName(f.kind), f.name });
                try diag.writeRange(w, source, self.p.spans[if (stream) |cursor| cursor.origin else frame.call_span]);
                try w.writeByte('\n');
            }
        }
        try w.flush();
    }

    /// An assertion failure after its `AssertionError.Failed: ` prefix: the
    /// condition, then the compared values and their diff.
    fn assertionBody(self: *Machine, arena: std.mem.Allocator, index: u32) Error![]const u8 {
        const info = self.p.assertions[index];
        const frame = self.frames.items[self.frames.items.len - 1];
        const text = self.p.strings[info.text];
        var body: std.Io.Writer.Allocating = .init(arena);
        const w = &body.writer;
        try w.print("assertion failed: {s}", .{text[0..scalarPrefix(text, 512)]});
        if (info.message != ir.none) {
            try w.print(": {s}", .{self.slotsOf(frame)[info.message].str.bytes});
        } else if (info.detail == .condition) {
            try w.writeAll(": evaluated to false");
        }
        try w.writeByte('\n');
        switch (info.detail) {
            .condition => {},
            .comparison => |detail| {
                try self.writeAssertionComparison(arena, w, frame, detail);
                try w.writeByte('\n');
            },
            .short_circuit => |detail| {
                var captured: std.Io.Writer.Allocating = .init(arena);
                try self.writeAssertionComparison(arena, &captured.writer, frame, detail.comparison);
                const suffix = " (right operand skipped)";
                const max_scalars = 1024;
                for (0..@min(detail.skipped, max_scalars / suffix.len + 1)) |_| try captured.writer.writeAll(suffix);
                const observed = captured.written();
                const end = scalarPrefix(observed, max_scalars);
                try w.writeAll(observed[0..end]);
                if (end != observed.len) try w.writeAll("…");
                try w.writeByte('\n');
            },
            .alternatives => |detail| {
                try self.writeAssertionComparison(arena, w, frame, detail.left);
                try w.writeAll("; ");
                try self.writeAssertionComparison(arena, w, frame, detail.right);
                try w.writeByte('\n');
            },
            .operands => |pair| {
                try w.print("left: {s}\nright: {s}\n", .{ try self.debug(arena, frame, pair.left), try self.debug(arena, frame, pair.right) });
                const slots = self.slotsOf(frame);
                if (slots[pair.left] != .str or slots[pair.right] != .str) return body.written();
                const left = slots[pair.left].str.bytes;
                const right = slots[pair.right].str.bytes;
                if (!std.mem.eql(u8, left, right) and left.len <= 4096 and right.len <= 4096 and
                    (std.mem.indexOfScalar(u8, left, '\n') != null or std.mem.indexOfScalar(u8, right, '\n') != null))
                {
                    try w.writeAll("diff:\n");
                    try textdiff.write(arena, w, left, right);
                    try w.writeByte('\n');
                }
            },
        }
        return body.written();
    }

    fn writeAssertionComparison(self: *Machine, arena: std.mem.Allocator, w: *std.Io.Writer, frame: Frame, maybe: ?ir.AssertionComparison) Error!void {
        const detail = maybe orelse return w.writeAll("boolean assertion failed");
        const prefix = switch (detail.kind) {
            .equality => "",
            .ordering => "ordering ",
            .membership => "membership ",
        };
        try w.print("{s}comparison failed: {s} {s} {s}", .{
            prefix, try self.debug(arena, frame, detail.operands.left), self.p.strings[detail.operator],
            try self.debug(arena, frame, detail.operands.right),
        });
    }
};

/// A value as an assertion report shows it: strings quoted and escaped,
/// lists bracketed.
fn floatText(arena: std.mem.Allocator, value: f64) std.mem.Allocator.Error![]u8 {
    if (specialFloat(value)) |text| return arena.dupe(u8, text);
    return std.fmt.allocPrint(arena, "{d}", .{value});
}

fn parseDecimalFloat(text: []const u8) ?f64 {
    if (text.len == 0) return null;
    const body = if (text[0] == '+' or text[0] == '-') text[1..] else text;
    if (std.ascii.eqlIgnoreCase(body, "infinity") or std.ascii.eqlIgnoreCase(body, "inf")) return if (text[0] == '-') -std.math.inf(f64) else std.math.inf(f64);
    if (std.ascii.eqlIgnoreCase(body, "nan")) return std.math.nan(f64);
    for (body) |ch| if (!std.ascii.isDigit(ch) and std.mem.indexOfScalar(u8, ".eE+-", ch) == null) return null;
    return std.fmt.parseFloat(f64, text) catch null;
}

fn specialFloat(value: f64) ?[]const u8 {
    if (std.math.isNan(value)) return "NaN";
    if (std.math.isInf(value)) return if (value < 0) "-Infinity" else "Infinity";
    return null;
}

fn joinCwd(heap: std.mem.Allocator, cwd: []const u8, path: []const u8) error{OutOfMemory}![]u8 {
    const separator: []const u8 = if (std.mem.endsWith(u8, cwd, "/")) "" else "/";
    return std.mem.concat(heap, u8, &.{ cwd, separator, path });
}

fn validEnvName(name: []const u8) bool {
    if (name.len == 0) return false;
    if (!std.ascii.isAlphabetic(name[0]) and name[0] != '_') return false;
    for (name[1..]) |byte| if (!std.ascii.isAlphanumeric(byte) and byte != '_') return false;
    return true;
}

fn durationParts(value: u64) struct { u64, []const u8 } {
    for ([_]struct { u64, []const u8 }{ .{ 3600000, "h" }, .{ 60000, "m" }, .{ 1000, "s" } }) |unit| {
        if (value % unit[0] == 0) return .{ value / unit[0], unit[1] };
    }
    return .{ value, "ms" };
}

fn durationText(arena: std.mem.Allocator, value: u64) std.mem.Allocator.Error![]u8 {
    const number, const suffix = durationParts(value);
    return std.fmt.allocPrint(arena, "{d}{s}", .{ number, suffix });
}

/// Rust bounds assertion details: strings at 256 characters inside the quotes,
/// field names and string map keys at 64, containers at 8 entries, and values
/// nested three deep by their type name.
const debug_depth_limit = 3;
const debug_entry_limit = 8;
const debug_name_limit = 64;

fn writeDebug(w: *std.Io.Writer, v: Slot) std.Io.Writer.Error!void {
    return writeDebugAt(w, v, 0);
}

fn writeDebugAt(w: *std.Io.Writer, v: Slot, depth: usize) std.Io.Writer.Error!void {
    if (depth == debug_depth_limit) return w.writeAll(slotTypeName(v));
    switch (v) {
        .typed_error, .database, .ssh_session, .net_job, .fs_root, .fs_lock, .command, .process_status, .module_handle, .stream, .process_handle => try w.writeAll(slotTypeName(v)),
        .result_ok, .result_fail => try w.writeAll("Result"),
        .regex => try w.writeAll("Regex"),
        .set => try w.writeAll("Set"),
        .tag => try w.writeAll("Tag"),
        .none => try w.writeAll("null"),
        .unit => try w.writeAll("Unit"),
        .function_ref, .module_callable => try w.writeAll("callable"),
        .pure_handle => try w.writeAll("Pure"),
        .proc_handle => try w.writeAll("Proc"),
        .int => |n| try w.print("{d}", .{n}),
        .float => |n| if (specialFloat(n)) |text| try w.writeAll(text) else try w.print("{d}", .{n}),
        .duration => |n| {
            const number, const suffix = durationParts(n);
            try w.print("{d}{s}", .{ number, suffix });
        },
        .boolean => |b| try w.writeAll(if (b) "true" else "false"),
        .bytes => |text| {
            try w.writeByte('b');
            try writeDebugString(w, text.bytes);
        },
        .path => |text| {
            try w.writeByte('p');
            try writeDebugString(w, text.bytes);
        },
        .str => |text| {
            const prefix = scalarPrefix(text.bytes, 256);
            try writeDebugString(w, text.bytes[0..prefix]);
            if (prefix != text.bytes.len) try w.writeAll("…");
        },
        .record => |r| {
            try w.writeByte('{');
            for (r.names, r.values, 0..) |name, value, i| {
                if (i == debug_entry_limit) break;
                if (i != 0) try w.writeAll(", ");
                try w.writeAll(name.name[0..scalarPrefix(name.name, debug_name_limit)]);
                try w.writeAll(": ");
                try writeDebugAt(w, value, depth + 1);
            }
            try w.writeByte('}');
        },
        .list => |l| {
            try w.writeByte('[');
            for (l.items.items, 0..) |item, i| {
                if (i == debug_entry_limit) {
                    try w.writeAll(", …");
                    break;
                }
                if (i != 0) try w.writeAll(", ");
                try writeDebugAt(w, item, depth + 1);
            }
            try w.writeByte(']');
        },
        .map => |m| {
            try w.writeByte('{');
            var i: usize = 0;
            while (i < m.items.items.len and i < 2 * debug_entry_limit) : (i += 2) {
                if (i != 0) try w.writeAll(", ");
                switch (m.items.items[i]) {
                    .str => |key| try writeDebugString(w, key.bytes[0..scalarPrefix(key.bytes, debug_name_limit)]),
                    else => |key| try writeDebugAt(w, key, depth + 1),
                }
                try w.writeAll(": ");
                try writeDebugAt(w, m.items.items[i + 1], depth + 1);
            }
            try w.writeByte('}');
        },
    }
}

fn writeDebugString(w: *std.Io.Writer, text: []const u8) std.Io.Writer.Error!void {
    try w.writeByte('"');
    for (text) |c| switch (c) {
        '"' => try w.writeAll("\\\""),
        '\\' => try w.writeAll("\\\\"),
        '\n' => try w.writeAll("\\n"),
        '\r' => try w.writeAll("\\r"),
        '\t' => try w.writeAll("\\t"),
        else => try w.writeByte(c),
    };
    try w.writeByte('"');
}

fn pathBasename(path: []const u8) []const u8 {
    if (path.len == 0) return path;
    var end = path.len;
    while (end > 1 and path[end - 1] == '/') end -= 1;
    if (end == 1 and path[0] == '/') return path[0..1];
    var start = end;
    while (start > 0 and path[start - 1] != '/') start -= 1;
    return path[start..end];
}

fn pathName(path: []const u8) []const u8 {
    const end = pathComponentEnd(path, path.len);
    var start = end;
    while (start > 0 and path[start - 1] != '/') start -= 1;
    const name = path[start..end];
    return if (std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) "" else name;
}

fn pathComponentEnd(path: []const u8, initial_end: usize) usize {
    var end = initial_end;
    while (true) {
        while (end > 0 and path[end - 1] == '/') end -= 1;
        var start = end;
        while (start > 0 and path[start - 1] != '/') start -= 1;
        if (std.mem.eql(u8, path[start..end], ".")) {
            end = start;
            continue;
        }
        return end;
    }
}

fn nextPrefixComponent(iterator: *std.mem.TokenIterator(u8, .scalar)) ?[]const u8 {
    while (iterator.next()) |component| {
        if (!std.mem.eql(u8, component, ".") or component.ptr == iterator.buffer.ptr) return component;
    }
    return null;
}

const PathComponents = struct {
    path: []const u8,
    index: usize = 0,

    fn next(self: *PathComponents) ?[]const u8 {
        if (self.index == 0 and self.path.len != 0) {
            if (self.path[0] == '/') {
                self.index = 1;
                return "/";
            }
            if (std.mem.eql(u8, self.path, ".") or std.mem.startsWith(u8, self.path, "./")) {
                self.index = 1;
                return ".";
            }
        }
        while (self.index < self.path.len) {
            while (self.index < self.path.len and self.path[self.index] == '/') self.index += 1;
            const start = self.index;
            while (self.index < self.path.len and self.path[self.index] != '/') self.index += 1;
            const component = self.path[start..self.index];
            if (component.len != 0 and !std.mem.eql(u8, component, ".")) return component;
        }
        return null;
    }
};

/// Rust's `Path::strip_prefix`: whole components of `base` must lead
/// `path`, and the rest drops its empty and `.` components at both ends.
fn relativeTo(path: []const u8, base: []const u8) ?[]const u8 {
    var remaining: PathComponents = .{ .path = path };
    var prefix: PathComponents = .{ .path = base };
    while (prefix.next()) |wanted| {
        const found = remaining.next() orelse return null;
        if (!std.mem.eql(u8, wanted, found)) return null;
    }
    var rest = path[remaining.index..];
    while (true) {
        if (std.mem.startsWith(u8, rest, "/")) {
            rest = rest[1..];
        } else if (std.mem.eql(u8, rest, ".") or std.mem.startsWith(u8, rest, "./")) {
            rest = rest[1..];
        } else break;
    }
    while (true) {
        if (std.mem.endsWith(u8, rest, "/")) {
            rest = rest[0 .. rest.len - 1];
        } else if (std.mem.eql(u8, rest, ".") or std.mem.endsWith(u8, rest, "/.")) {
            rest = rest[0 .. rest.len - 1];
        } else break;
    }
    return rest;
}

fn pathPrefixRemainder(path: []const u8, prefix: []const u8) ?[]const u8 {
    if (std.fs.path.isAbsolute(path) != std.fs.path.isAbsolute(prefix)) return null;
    var source = std.mem.tokenizeScalar(u8, path, '/');
    var base = std.mem.tokenizeScalar(u8, prefix, '/');
    while (nextPrefixComponent(&base)) |component| {
        const actual = nextPrefixComponent(&source) orelse return null;
        if (!std.mem.eql(u8, component, actual)) return null;
    }
    const first = nextPrefixComponent(&source) orelse return ".";
    const start = @intFromPtr(first.ptr) - @intFromPtr(path.ptr);
    return path[start..pathComponentEnd(path, path.len)];
}

fn pathParent(path: []const u8) []const u8 {
    var end = pathComponentEnd(path, path.len);
    while (end > 0 and path[end - 1] != '/') end -= 1;
    while (end > 0) {
        while (end > 0 and path[end - 1] == '/') end -= 1;
        if (end == 0) break;
        const component_end = end;
        while (end > 0 and path[end - 1] != '/') end -= 1;
        if (!std.mem.eql(u8, path[end..component_end], ".")) return path[0..component_end];
    }
    return if (path.len > 0 and path[0] == '/') "/" else ".";
}

fn normalizePath(allocator: std.mem.Allocator, path: []const u8) error{OutOfMemory}![]u8 {
    var parts: std.ArrayList([]const u8) = .empty;
    defer parts.deinit(allocator);
    const absolute = path.len > 0 and path[0] == '/';
    var iter = std.mem.tokenizeScalar(u8, path, '/');
    while (iter.next()) |part| {
        if (std.mem.eql(u8, part, ".")) continue;
        if (std.mem.eql(u8, part, "..")) {
            if (parts.items.len > 0 and !std.mem.eql(u8, parts.items[parts.items.len - 1], "..")) {
                _ = parts.pop();
                continue;
            }
            if (absolute) continue;
        }
        try parts.append(allocator, part);
    }
    var result: std.ArrayList(u8) = .empty;
    errdefer result.deinit(allocator);
    if (absolute) try result.append(allocator, '/');
    for (parts.items, 0..) |part, i| {
        if (i > 0) try result.append(allocator, '/');
        try result.appendSlice(allocator, part);
    }
    if (result.items.len == 0) try result.append(allocator, '.');
    return result.toOwnedSlice(allocator);
}

fn errorCauseEqual(left: Slot, right: Slot) bool {
    if (left == .result_fail and right == .result_fail) {
        const a = left.result_fail;
        const b = right.result_fail;
        if (!std.mem.eql(u8, a.kindName(), b.kindName()) or a.errno != b.errno or !std.meta.eql(a.facets, b.facets)) return false;
    }
    return valuesEqual(left, right);
}

fn annotationsEqual(left: ?*const FailureAnnotations, right: ?*const FailureAnnotations) bool {
    const a = left orelse return right == null;
    const b = right orelse return false;
    if (a.cause) |cause| {
        if (b.cause) |other| {
            if (!errorCauseEqual(cause, other)) return false;
        } else return false;
    } else if (b.cause != null) return false;
    if (a.contexts.len != b.contexts.len) return false;
    for (a.contexts, b.contexts) |x, y| {
        if (!std.mem.eql(u8, x.kind.bytes, y.kind.bytes)) return false;
        if (x.message) |message| {
            if (y.message) |other| {
                if (!std.mem.eql(u8, message.bytes, other.bytes)) return false;
            } else return false;
        } else if (y.message != null) return false;
    }
    return true;
}

fn argvItemBytes(allocator: std.mem.Allocator, item: Slot) error{OutOfMemory}![]const u8 {
    return switch (item) {
        .str => |text| text.bytes,
        .path => |path| path.bytes,
        .int => |value| std.fmt.allocPrint(allocator, "{d}", .{value}),
        .boolean => |value| if (value) "true" else "false",
        .duration => |value| durationText(allocator, value),
        else => unreachable,
    };
}

fn commandWordBytes(word: Slot) []const u8 {
    return switch (word) {
        .str => |value| value.bytes,
        .path => |value| value.bytes,
        else => unreachable,
    };
}

fn commandEnvValueEqual(left: Slot, right: Slot) bool {
    if ((left != .list and left != .str and left != .path) or
        (right != .list and right != .str and right != .path))
        return valuesEqual(left, right);
    if (left == .list and right == .list) return valuesEqual(left, right);
    if (left != .list and right != .list) return std.mem.eql(u8, commandWordBytes(left), commandWordBytes(right));
    const paths = if (left == .list) left.list.items.items else right.list.items.items;
    const text = commandWordBytes(if (left == .list) right else left);
    if (paths.len == 0) return text.len == 0;
    var components = std.mem.splitScalar(u8, text, ':');
    for (paths) |path| {
        if (!std.mem.eql(u8, path.path.bytes, components.next() orelse return false)) return false;
    }
    return components.next() == null;
}

fn commandEnvEqual(left: Slot, right: Slot) bool {
    const left_count = if (left == .record) left.record.names.len else 0;
    const right_count = if (right == .record) right.record.names.len else 0;
    if (left_count != right_count) return false;
    if (left_count == 0) return true;
    for (left.record.names, left.record.values) |field, value| {
        const other = for (right.record.names, right.record.values) |candidate, candidate_value| {
            if (std.mem.eql(u8, candidate.name, field.name)) break candidate_value;
        } else return false;
        if (!commandEnvValueEqual(value, other)) return false;
    }
    return true;
}

fn commandsEqual(left: []const Slot, right: []const Slot) bool {
    if (!std.mem.eql(u8, commandWordBytes(left[0]), commandWordBytes(right[0]))) return false;
    const left_args = left[1].list.items.items[1..];
    const right_args = right[1].list.items.items[1..];
    if (left_args.len != right_args.len) return false;
    for (left_args, right_args) |a, b| {
        if (!std.mem.eql(u8, commandWordBytes(a), commandWordBytes(b))) return false;
    }
    if (!valuesEqual(left[2], right[2]) or !commandEnvEqual(left[3], right[3])) return false;
    for (left[4..7], right[4..7]) |a, b| {
        if (!valuesEqual(a, b)) return false;
    }
    for (5..7) |output| {
        const left_appends = left[output + 2] == .boolean and left[output + 2].boolean;
        const right_appends = right[output + 2] == .boolean and right[output + 2].boolean;
        if (left[output] != .none and left_appends != right_appends) return false;
    }
    const left_same_group = left[15] == .boolean and left[15].boolean;
    const right_same_group = right[15] == .boolean and right[15].boolean;
    return left_same_group == right_same_group and valuesEqual(left[9], right[9]);
}

fn valuesEqual(a: Slot, b: Slot) bool {
    if (std.meta.activeTag(a) != std.meta.activeTag(b)) return false;
    return switch (a) {
        .typed_error => |value| blk: {
            const other = b.typed_error;
            if (value.family != other.family or value.variant != other.variant or value.fields.len != other.fields.len) break :blk false;
            for (value.fields, other.fields) |left, right| if (!valuesEqual(left, right)) break :blk false;
            break :blk true;
        },
        .none, .unit, .function_ref => true,
        .pure_handle => |target| target == b.pure_handle,
        .proc_handle => |target| target == b.proc_handle,
        .result_ok => |v| valuesEqual(if (v) |value| value.value else .unit, if (b.result_ok) |other| other.value else .unit),
        .result_fail => |v| v.typed_null == b.result_fail.typed_null and annotationsEqual(v.annotations, b.result_fail.annotations) and (v.kind != .cleanup and b.result_fail.kind != .cleanup or v.kind == b.result_fail.kind) and if (v.typed) |typed| if (b.result_fail.typed) |other| valuesEqual(.{ .typed_error = typed }, .{ .typed_error = other }) and v.detail.sameMessage(b.result_fail.detail) else false else b.result_fail.typed == null and std.meta.eql(v.recovered_variant, b.result_fail.recovered_variant) and v.detail.sameMessage(b.result_fail.detail),
        .int => |v| v == b.int,
        .process_status => |v| std.meta.eql(v, b.process_status),
        .command => |v| commandsEqual(v.items.items, b.command.items.items),
        .tag => |v| v.declaration == b.tag.declaration and v.ordinal == b.tag.ordinal and if (v.payload) |payload| if (b.tag.payload) |other| valuesEqual(.{ .list = payload }, .{ .list = other }) else false else b.tag.payload == null,
        .float => |v| v == b.float,
        .duration => |v| v == b.duration,
        .boolean => |v| v == b.boolean,
        .str => |v| std.mem.eql(u8, v.bytes, b.str.bytes),
        .bytes => |v| std.mem.eql(u8, v.bytes, b.bytes.bytes),
        .database => |db| db == b.database,
        .ssh_session => |session| session == b.ssh_session,
        .net_job => |job| job == b.net_job,
        .fs_root => |root| root == b.fs_root,
        .process_handle => |handle| handle == b.process_handle,
        .fs_lock => |lock| lock.owner == b.fs_lock.owner and lock.id == b.fs_lock.id,
        .module_handle => |handle| handle == b.module_handle,
        .module_callable => |callable| callable.child == b.module_callable.child and callable.export_index == b.module_callable.export_index,
        .stream => |stream| stream == b.stream,
        .path => |v| std.mem.eql(u8, v.bytes, b.path.bytes),
        .regex => |v| std.mem.eql(u8, v.bytes, b.regex.bytes),
        .list, .set => |l| blk: {
            const other = if (b == .list) b.list else b.set;
            if (l.items.items.len != other.items.items.len) break :blk false;
            for (l.items.items, other.items.items) |x, y| {
                if (!valuesEqual(x, y)) break :blk false;
            }
            break :blk true;
        },
        .map => |m| blk: {
            const left = m.items.items;
            const right = b.map.items.items;
            if (left.len != right.len) break :blk false;
            var i: usize = 0;
            while (i < left.len) : (i += 2) {
                var j: usize = 0;
                while (j < right.len) : (j += 2) if (valuesEqual(left[i], right[j])) break;
                if (j == right.len or !valuesEqual(left[i + 1], right[j + 1])) break :blk false;
            }
            break :blk true;
        },
        .record => |r| blk: {
            const other = b.record;
            if (r.names.len != other.names.len) break :blk false;
            for (r.names, other.names, r.values, other.values) |left_name, right_name, x, y| {
                if (!std.mem.eql(u8, left_name.name, right_name.name) or !valuesEqual(x, y)) break :blk false;
            }
            break :blk true;
        },
    };
}

/// A decimal `Int` as Rust's `i64::from_str` reads it: an optional sign,
/// then one or more ASCII digits, nothing else.
fn parseDecimal(text: []const u8) ?i64 {
    var digits = text;
    var negative = false;
    if (digits.len != 0 and (digits[0] == '+' or digits[0] == '-')) {
        negative = digits[0] == '-';
        digits = digits[1..];
    }
    if (digits.len == 0) return null;
    var value: i64 = 0;
    for (digits) |c| {
        if (c < '0' or c > '9') return null;
        value = std.math.mul(i64, value, 10) catch return null;
        const digit: i64 = c - '0';
        value = (if (negative) std.math.sub(i64, value, digit) else std.math.add(i64, value, digit)) catch return null;
    }
    return value;
}

/// `text` without leading and trailing Unicode `White_Space`, as Rust's
/// `str::trim` removes it. `text` is valid UTF-8.
fn sliceOffset(length: usize, offset: i64) usize {
    if (offset >= 0) return @intCast(@min(@as(u64, @intCast(offset)), length));
    const magnitude: u64 = @intCast(-(@as(i128, offset)));
    return if (magnitude >= length) 0 else length - @as(usize, @intCast(magnitude));
}

fn textBoundary(text: []const u8, offset: usize) bool {
    return offset == text.len or text[offset] & 0xc0 != 0x80;
}

fn parseSignedInteger(allocator: std.mem.Allocator, text: []const u8) (std.fmt.ParseIntError || error{ ExpectedDigits, OutOfMemory })!i64 {
    const negative = text.len != 0 and text[0] == '-';
    var digits = if (negative) text[1..] else text;
    if (digits.len != 0 and digits[0] == '+') digits = digits[1..];
    var radix: u8 = 10;
    if (digits.len >= 2 and digits[0] == '0') {
        radix = switch (std.ascii.toLower(digits[1])) { 'x' => 16, 'o' => 8, 'b' => 2, else => 10 };
        if (radix != 10) digits = digits[2..];
    }
    const without_separators = if (std.mem.indexOfScalar(u8, digits, '_') != null) try allocator.alloc(u8, digits.len) else null;
    defer if (without_separators) |buffer| allocator.free(buffer);
    if (without_separators) |buffer| {
        var count: usize = 0;
        for (digits) |digit| {
            if (digit == '_') continue;
            buffer[count] = digit;
            count += 1;
        }
        digits = buffer[0..count];
    }
    if (digits.len == 0) return error.ExpectedDigits;
    const value = try std.fmt.parseInt(i64, digits, radix);
    return if (negative) 0 -% value else value;
}

fn parseUnsignedDecimal(text: []const u8) std.fmt.ParseIntError!i64 {
    for (text) |byte| if (!std.ascii.isDigit(byte)) return error.InvalidCharacter;
    return std.fmt.parseInt(i64, text, 10);
}

fn parseDecimalDigits(text: []const u8) std.fmt.ParseIntError!i64 {
    if (text.len == 0 or (text.len > 1 and text[0] == '0')) return error.InvalidCharacter;
    return parseUnsignedDecimal(text);
}

fn allocNumberError(allocator: std.mem.Allocator, kind: ResultFailureKind, text: []const u8) error{OutOfMemory}![]u8 {
    return std.fmt.allocPrint(allocator, "invalid {s} `{s}`", .{ if (kind == .parse_int) "integer" else "unsigned integer", text });
}

fn trimWhitespace(text: []const u8) []const u8 {
    var start: ?usize = null;
    var end: usize = 0;
    var it = std.unicode.Utf8View.initUnchecked(text).iterator();
    while (true) {
        const at = it.i;
        const c = it.nextCodepoint() orelse break;
        if (isWhiteSpace(c)) continue;
        if (start == null) start = at;
        end = it.i;
    }
    return if (start) |first| text[first..end] else text[0..0];
}

fn isWhiteSpace(c: u21) bool {
    return switch (c) {
        0x09...0x0D, 0x20, 0x85, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000 => true,
        else => false,
    };
}

/// The byte length of the first `limit` Unicode scalars of `text`.
fn scalarPrefix(text: []const u8, limit: usize) usize {
    var count: usize = 0;
    for (text, 0..) |byte, i| {
        if (byte & 0xC0 != 0x80) {
            if (count == limit) return i;
            count += 1;
        }
    }
    return text.len;
}

/// Shell-quotes one argument for the `argv:` line of a command failure.
fn writeQuoted(w: *std.Io.Writer, arg: []const u8) std.Io.Writer.Error!void {
    const safe = arg.len != 0 and for (arg) |c| {
        if (!(std.ascii.isAlphanumeric(c) or std.mem.indexOfScalar(u8, "@%+=:,./_-", c) != null)) break false;
    } else true;
    if (safe) return w.writeAll(arg);
    try w.writeByte('\'');
    for (arg) |c| {
        if (c == '\'') try w.writeAll("'\"'\"'") else try w.writeByte(c);
    }
    try w.writeByte('\'');
}

fn textBytes(value: Slot) []const u8 {
    return switch (value) { .str => |text| text.bytes, .bytes => |text| text.bytes, else => unreachable };
}

fn trimBytes(bytes: []const u8) []const u8 {
    const ascii = for (bytes) |byte| {
        if (byte >= 0x80) break false;
    } else true;
    var first: ?usize = null;
    var last: usize = 0;
    var index: usize = 0;
    while (index < bytes.len) {
        const start = index;
        const length = std.unicode.utf8ByteSequenceLength(bytes[index]) catch 1;
        const end = index + @min(length, bytes.len - index);
        const codepoint = std.unicode.utf8Decode(bytes[index..end]) catch 0xFFFD;
        index = if (codepoint == 0xFFFD) start + 1 else end;
        const space = if (ascii) codepoint == 0x20 or (codepoint >= 9 and codepoint <= 13 and codepoint != 11) else isWhiteSpace(codepoint);
        if (!space) {
            if (first == null) first = start;
            last = index;
        }
    }
    return if (first) |start| bytes[start..last] else bytes[0..0];
}

const legacy_match_text_limit = 8;
const legacy_match_limit = 4096;

extern "c" fn strerror(c_int) [*:0]const u8;
extern "c" fn ttyname_r(fd: c_int, buf: [*]u8, len: usize) c_int;
const SpeedCode = @typeInfo(std.c.speed_t).@"enum".tag_type;
extern "c" fn cfgetispeed(attrs: *const std.c.termios) SpeedCode;
extern "c" fn cfgetospeed(attrs: *const std.c.termios) SpeedCode;
extern "c" fn mkfifo(path: [*:0]const u8, mode: std.c.mode_t) c_int;

extern "c" fn pathconf(path: [*:0]const u8, name: c_int) c_long;

const StatVfs = if (builtin.os.tag.isDarwin()) extern struct {
    f_bsize: c_ulong,
    f_frsize: c_ulong,
    f_blocks: c_uint,
    f_bfree: c_uint,
    f_bavail: c_uint,
    f_files: c_uint,
    f_ffree: c_uint,
    f_favail: c_uint,
    f_fsid: c_ulong,
    f_flag: c_ulong,
    f_namemax: c_ulong,
} else extern struct {
    f_bsize: c_ulong,
    f_frsize: c_ulong,
    f_blocks: u64,
    f_bfree: u64,
    f_bavail: u64,
    f_files: u64,
    f_ffree: u64,
    f_favail: u64,
    f_fsid: c_ulong,
    f_flag: c_ulong,
    f_namemax: c_ulong,
    spare: [6]c_int,
};
extern "c" fn statvfs(path: [*:0]const u8, stats: *StatVfs) c_int;

const StatFs = if (builtin.os.tag.isDarwin()) extern struct {
    f_bsize: u32,
    f_iosize: i32,
    f_blocks: u64,
    f_bfree: u64,
    f_bavail: u64,
    f_files: u64,
    f_ffree: u64,
    f_fsid: [2]i32,
    f_owner: u32,
    f_type: u32,
    f_flags: u32,
    f_fssubtype: u32,
    f_fstypename: [16]u8,
    f_mntonname: [1024]u8,
    f_mntfromname: [1024]u8,
    f_flags_ext: u32,
    f_reserved: [7]u32,
} else extern struct { f_type: c_long, rest: [15]c_long };
extern "c" fn statfs(path: [*:0]const u8, stats: *StatFs) c_int;
extern "c" fn getmntinfo(entries: *?[*]StatFs, flags: c_int) c_int;
extern "c" fn mknod(path: [*:0]const u8, mode: std.c.mode_t, dev: i32) c_int;
extern "c" fn mknodat(dir: c_int, path: [*:0]const u8, mode: std.c.mode_t, dev: u64) c_int;

/// rustix's makedev, major and minor: macOS packs an 8-bit major and a 24-bit
/// minor into a signed 32-bit dev_t; Linux uses glibc's 64-bit layout.
const DeviceNumber = struct {
    fn make(major_number: i64, minor_number: i64) i64 {
        const high: u64 = @as(u32, @truncate(@as(u64, @bitCast(major_number))));
        const low: u64 = @as(u32, @truncate(@as(u64, @bitCast(minor_number))));
        if (builtin.os.tag.isDarwin()) {
            const packed_dev: u32 = @truncate(((high & 0xff) << 24) | (low & 0xffffff));
            return @as(i32, @bitCast(packed_dev));
        }
        return @bitCast(((high & 0xffff_f000) << 32) | ((high & 0xfff) << 8) | ((low & 0xffff_ff00) << 12) | (low & 0xff));
    }

    fn major(dev: i64) i64 {
        if (builtin.os.tag.isDarwin()) {
            const narrow: i32 = @truncate(dev);
            return (narrow >> 24) & 0xff;
        }
        const wide: u64 = @bitCast(dev);
        return @as(u32, @truncate(((wide >> 32) & 0xffff_f000) | ((wide >> 8) & 0xfff)));
    }

    fn minor(dev: i64) i64 {
        if (builtin.os.tag.isDarwin()) {
            const narrow: i32 = @truncate(dev);
            return narrow & 0xffffff;
        }
        const wide: u64 = @bitCast(dev);
        return @as(u32, @truncate(((wide >> 12) & 0xffff_ff00) | (wide & 0xff)));
    }
};
extern "c" fn syncfs(fd: c_int) c_int;

const PathConf = if (builtin.os.tag.isDarwin()) struct {
    const name_max: c_int = 4;
    const path_max: c_int = 5;
} else struct {
    const name_max: c_int = 3;
    const path_max: c_int = 4;
};

const RenameMode = enum { exchange, noreplace };

/// One atomic rename: the two entries swapped, or the source moved only when
/// nothing is at the destination.
fn renameWith(source: [*:0]const u8, dest: [*:0]const u8, mode: RenameMode) std.posix.E {
    if (builtin.os.tag.isDarwin()) {
        const flags: c_uint = switch (mode) {
            .exchange => 0x2,
            .noreplace => 0x4,
        };
        return std.posix.errno(renamex_np(source, dest, flags));
    }
    const flags: std.os.linux.RENAME = switch (mode) {
        .exchange => .{ .EXCHANGE = true },
        .noreplace => .{ .NOREPLACE = true },
    };
    return std.os.linux.errno(std.os.linux.renameat2(std.os.linux.AT.FDCWD, source, std.os.linux.AT.FDCWD, dest, flags));
}

extern "c" fn renamex_np(from: [*:0]const u8, to: [*:0]const u8, flags: c_uint) c_int;

const Xattr = struct {
    const Flags = enum { upsert, create, replace };
    const darwin = builtin.os.tag.isDarwin();
    const nofollow: c_int = 1;

    const c = if (darwin) struct {
        extern "c" fn getxattr(path: [*:0]const u8, name: [*:0]const u8, value: ?[*]u8, size: usize, position: u32, options: c_int) isize;
        extern "c" fn listxattr(path: [*:0]const u8, names: ?[*]u8, size: usize, options: c_int) isize;
        extern "c" fn setxattr(path: [*:0]const u8, name: [*:0]const u8, value: [*]const u8, size: usize, position: u32, options: c_int) c_int;
        extern "c" fn removexattr(path: [*:0]const u8, name: [*:0]const u8, options: c_int) c_int;
    } else struct {
        extern "c" fn getxattr(path: [*:0]const u8, name: [*:0]const u8, value: ?[*]u8, size: usize) isize;
        extern "c" fn lgetxattr(path: [*:0]const u8, name: [*:0]const u8, value: ?[*]u8, size: usize) isize;
        extern "c" fn listxattr(path: [*:0]const u8, names: ?[*]u8, size: usize) isize;
        extern "c" fn llistxattr(path: [*:0]const u8, names: ?[*]u8, size: usize) isize;
        extern "c" fn setxattr(path: [*:0]const u8, name: [*:0]const u8, value: [*]const u8, size: usize, flags: c_int) c_int;
        extern "c" fn lsetxattr(path: [*:0]const u8, name: [*:0]const u8, value: [*]const u8, size: usize, flags: c_int) c_int;
        extern "c" fn removexattr(path: [*:0]const u8, name: [*:0]const u8) c_int;
        extern "c" fn lremovexattr(path: [*:0]const u8, name: [*:0]const u8) c_int;
    };

    /// Reads an attribute's value, or the name list when `name` is null; an
    /// empty buffer asks for the size.
    fn read(path: [*:0]const u8, name: ?[*:0]const u8, buffer: []u8, follow: bool) isize {
        const data: ?[*]u8 = if (buffer.len == 0) null else buffer.ptr;
        if (darwin) {
            const options: c_int = if (follow) 0 else nofollow;
            return if (name) |attribute| c.getxattr(path, attribute, data, buffer.len, 0, options) else c.listxattr(path, data, buffer.len, options);
        }
        if (name) |attribute| return if (follow) c.getxattr(path, attribute, data, buffer.len) else c.lgetxattr(path, attribute, data, buffer.len);
        return if (follow) c.listxattr(path, data, buffer.len) else c.llistxattr(path, data, buffer.len);
    }

    fn set(path: [*:0]const u8, name: [*:0]const u8, value: []const u8, flags: Flags, follow: bool) c_int {
        if (darwin) {
            const mode: c_int = switch (flags) {
                .upsert => 0,
                .create => 2,
                .replace => 4,
            };
            return c.setxattr(path, name, value.ptr, value.len, 0, mode | (if (follow) 0 else nofollow));
        }
        const mode: c_int = switch (flags) {
            .upsert => 0,
            .create => 1,
            .replace => 2,
        };
        return if (follow) c.setxattr(path, name, value.ptr, value.len, mode) else c.lsetxattr(path, name, value.ptr, value.len, mode);
    }

    fn remove(path: [*:0]const u8, name: [*:0]const u8, follow: bool) c_int {
        if (darwin) return c.removexattr(path, name, if (follow) 0 else nofollow);
        return if (follow) c.removexattr(path, name) else c.lremovexattr(path, name);
    }
};
extern "c" fn tmpfile() ?*std.c.FILE;
extern "c" fn fileno(file: *std.c.FILE) std.posix.fd_t;
extern "c" fn __libc_current_sigrtmin() c_int;
extern "c" fn __libc_current_sigrtmax() c_int;

fn sigpipeIgnored() bool {
    var current: std.posix.Sigaction = undefined;
    if (std.c.errno(std.c.sigaction(.PIPE, null, &current)) != .SUCCESS) return false;
    return current.handler.handler == std.posix.SIG.IGN;
}

fn osErrorMessage(allocator: std.mem.Allocator, errno: std.posix.E) std.mem.Allocator.Error![]const u8 {
    const number = @intFromEnum(errno);
    return std.fmt.allocPrint(allocator, "{s} (os error {d})", .{ std.mem.span(strerror(@intCast(number))), number });
}

/// Rust's fs::create_dir and fs::create_dir_all: an existing directory
/// satisfies create_dir_all, and its failure is the errno of the last mkdir.
fn makeDirectory(gpa: std.mem.Allocator, path: []const u8, parents: bool) error{OutOfMemory}!std.posix.E {
    if (path.len == 0) return if (parents) .SUCCESS else .NOENT;
    const path_z = try gpa.dupeSentinel(u8, path, 0);
    defer gpa.free(path_z);
    const first = std.posix.errno(std.c.mkdir(path_z, 0o777));
    if (first == .SUCCESS or !parents) return first;
    if (first != .NOENT) return if (isDirectory(path_z)) .SUCCESS else first;
    const parent = std.fs.path.dirname(path) orelse return first;
    const made = try makeDirectory(gpa, parent, true);
    if (made != .SUCCESS) return made;
    const second = std.posix.errno(std.c.mkdir(path_z, 0o777));
    if (second == .SUCCESS or isDirectory(path_z)) return .SUCCESS;
    return second;
}

fn isDirectory(path: [*:0]const u8) bool {
    return switch (host_stat.at(std.c.AT.FDCWD, path, true)) {
        .stat => |info| info.mode & std.c.S.IFMT == std.c.S.IFDIR,
        .errno => false,
    };
}

/// Rust's Path::with_extension: the path cut after its file stem, then
/// `.ext` when ext is not empty; a path without a file name is unchanged.
fn withExtension(gpa: std.mem.Allocator, path: []const u8, ext: []const u8) error{OutOfMemory}![]u8 {
    var end = path.len;
    const name = while (true) {
        while (end > 0 and path[end - 1] == '/') end -= 1;
        if (end == 0) return gpa.dupe(u8, path);
        const start = if (std.mem.lastIndexOfScalar(u8, path[0..end], '/')) |slash| slash + 1 else 0;
        const component = path[start..end];
        if (std.mem.eql(u8, component, "..")) return gpa.dupe(u8, path);
        if (!std.mem.eql(u8, component, ".")) break component;
        if (start == 0) return gpa.dupe(u8, path);
        end = start;
    };
    const name_start = end - name.len;
    const stem_len = if (std.mem.lastIndexOfScalar(u8, name, '.')) |dot| (if (dot == 0) name.len else dot) else name.len;
    const stem_end = name_start + stem_len;
    if (ext.len == 0) return gpa.dupe(u8, path[0..stem_end]);
    return std.mem.concat(gpa, u8, &.{ path[0..stem_end], ".", ext });
}
