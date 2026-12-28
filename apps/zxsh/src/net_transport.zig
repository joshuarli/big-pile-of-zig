//! The evaluator's background network transport, after XSH's driver in
//! `crates/xsh-net/src/runtime.rs`: every transfer is submitted, runs on a
//! worker thread and is waited for. At most 32 transfers run at once and 128
//! more wait; a further submission is refused as `net-overload`. A transfer's
//! total deadline runs from its admission, so waiting for a worker spends it.
//! Releasing a transfer that is still running cancels it and waits for it to
//! stop, so a released transfer never outlives its owner.

const std = @import("std");
const host_http = @import("host_http.zig");

pub const max_active = 32;
pub const max_pending = 128;
pub const overload_kind = "net-overload";
pub const overload_message = "network operation admission is full";
/// How many responses `net.open` holds at once, which leaves half the workers for other requests.
pub const max_open = max_active / 2;
pub const open_message = std.fmt.comptimePrint("{d} responses are already open", .{max_open});

/// How long a waiter blocks before it checks its own deadline again.
const wait_slice_ns = 25 * std.time.ns_per_ms;

const gpa = std.heap.smp_allocator;
const max_admitted = max_active + max_pending;

const Expired = struct {
    agents: [max_admitted]*host_http.Agent = undefined,
    count: usize = 0,

    fn release(self: *const Expired, client: *host_http.Client) void {
        for (self.agents[0..self.count]) |agent| client.releaseAgent(agent);
    }
};

pub const Operation = struct {
    arena: std.heap.ArenaAllocator,
    request: host_http.Request,
    agent: *host_http.Agent,
    accepted: u64,
    /// The span of the call that started it, which its failure reports.
    span: u32,
    state: State,
    outcome: host_http.Outcome,
    /// Read by the transfer between its blocking steps. A connection keeps
    /// the hook while idle in its pool, so the operation's memory lives as
    /// long as the transport and is reused.
    canceled: std.atomic.Value(bool),

    const State = enum { queued, running, done, released };

    fn progress(self: *Operation) host_http.Progress {
        return .{ .context = self, .step = step };
    }

    fn step(context: *anyopaque, _: host_http.Phase) bool {
        const self: *Operation = @ptrCast(@alignCast(context));
        return !self.canceled.load(.acquire);
    }

    fn deadline(self: *const Operation) ?u64 {
        const ms = self.request.timeouts.total orelse return null;
        return self.accepted +| ms *| std.time.ns_per_ms;
    }
};

pub const Transport = struct {
    client: host_http.Client,
    mutex: std.Io.Mutex = .init,
    work: std.Io.Condition = .init,
    finished: std.Io.Condition = .init,
    queue: std.ArrayList(*Operation) = .empty,
    /// Every operation ever made, live or released for reuse.
    operations: std.ArrayList(*Operation) = .empty,
    spare: std.ArrayList(*Operation) = .empty,
    threads: std.ArrayList(std.Thread) = .empty,
    admitted: usize = 0,
    /// Responses that `open` made and `close` has not ended. Only the evaluator's thread uses it.
    open_responses: usize = 0,
    idle: usize = 0,
    stopping: bool = false,

    pub fn create() error{OutOfMemory}!*Transport {
        const self = try gpa.create(Transport);
        self.* = .{ .client = host_http.Client.init(gpa) };
        return self;
    }

    fn io(self: *Transport) std.Io {
        return self.client.threaded.io();
    }

    /// Stops every transfer, joins the workers and frees everything.
    pub fn destroy(self: *Transport) void {
        self.mutex.lockUncancelable(self.io());
        self.stopping = true;
        for (self.operations.items) |operation| operation.canceled.store(true, .release);
        self.work.broadcast(self.io());
        self.mutex.unlock(self.io());
        for (self.threads.items) |thread| thread.join();
        for (self.queue.items) |operation| self.client.releaseAgent(operation.agent);
        self.client.deinit();
        for (self.operations.items) |operation| {
            if (operation.state != .released) operation.arena.deinit();
            gpa.destroy(operation);
        }
        self.queue.deinit(gpa);
        self.operations.deinit(gpa);
        self.spare.deinit(gpa);
        self.threads.deinit(gpa);
        gpa.destroy(self);
    }

    /// Admits `request` and queues it for a worker, or returns null when
    /// admission is full. The request is copied.
    pub fn submit(self: *Transport, agent: *host_http.Agent, request: host_http.Request, span: u32) error{OutOfMemory}!?*Operation {
        const accepted = host_http.admittedNow();
        var expired: Expired = .{};
        defer expired.release(&self.client);
        self.mutex.lockUncancelable(self.io());
        defer self.mutex.unlock(self.io());
        self.expireQueued(accepted, &expired);
        if (self.admitted >= max_admitted) return null;
        try self.queue.ensureUnusedCapacity(gpa, 1);
        const operation = self.spare.pop() orelse made: {
            try self.operations.ensureUnusedCapacity(gpa, 1);
            try self.spare.ensureTotalCapacity(gpa, self.operations.items.len + 1);
            const made = try gpa.create(Operation);
            made.state = .released;
            self.operations.appendAssumeCapacity(made);
            break :made made;
        };
        operation.* = .{
            .arena = .init(gpa),
            .request = undefined,
            .agent = agent,
            .accepted = accepted,
            .span = span,
            .state = .queued,
            .outcome = undefined,
            .canceled = .init(false),
        };
        operation.request = copyRequest(operation.arena.allocator(), request) catch |err| {
            operation.arena.deinit();
            operation.state = .released;
            self.spare.appendAssumeCapacity(operation);
            return err;
        };
        agent.retain();
        self.admitted += 1;
        self.queue.appendAssumeCapacity(operation);
        self.dispatchQueued();
        return operation;
    }

    /// Starts a request whose body its reader takes while it arrives, or returns null when
    /// admission is full.
    pub fn open(self: *Transport, agent: *host_http.Agent, request: host_http.Request, span: u32) error{OutOfMemory}!?*Operation {
        const flow = try gpa.create(host_http.Flow);
        errdefer gpa.destroy(flow);
        flow.* = .{ .io = self.io() };
        var streamed = request;
        streamed.transfer = .{ .open = flow };
        const operation = try self.submit(agent, streamed, span) orelse {
            gpa.destroy(flow);
            return null;
        };
        self.open_responses += 1;
        return operation;
    }

    /// Ends a response, whose connection closes unless its body was complete.
    pub fn close(self: *Transport, operation: *Operation) void {
        const flow = operation.request.transfer.open;
        self.release(operation);
        self.open_responses -= 1;
        flow.deinit(gpa);
        gpa.destroy(flow);
    }

    fn dispatchQueued(self: *Transport) void {
        if (self.queue.items.len > self.idle and self.threads.items.len < max_active) self.spawnWorker();
        self.work.signal(self.io());
    }

    /// A worker for the queue; with none running, the queued transfers fail.
    fn spawnWorker(self: *Transport) void {
        self.threads.ensureUnusedCapacity(gpa, 1) catch return self.failQueued();
        const thread = std.Thread.spawn(.{}, serve, .{self}) catch return self.failQueued();
        self.threads.appendAssumeCapacity(thread);
    }

    fn failQueued(self: *Transport) void {
        if (self.threads.items.len != 0) return;
        for (self.queue.items) |operation| {
            self.client.releaseAgent(operation.agent);
            self.finish(operation, .{ .failure = .{ .kind = "net-runtime", .message = "network driver could not start" } });
        }
        self.queue.clearRetainingCapacity();
    }

    fn finish(self: *Transport, operation: *Operation, outcome: host_http.Outcome) void {
        operation.outcome = outcome;
        operation.state = .done;
        if (operation.request.transfer == .open) operation.request.transfer.open.finish(outcome);
        self.admitted -= 1;
        self.finished.broadcast(self.io());
    }

    fn expireQueued(self: *Transport, now: u64, expired: *Expired) void {
        var index: usize = 0;
        while (index < self.queue.items.len) {
            const operation = self.queue.items[index];
            if (operation.deadline()) |deadline| {
                if (now >= deadline) {
                    _ = self.queue.orderedRemove(index);
                    expired.agents[expired.count] = operation.agent;
                    expired.count += 1;
                    self.finish(operation, .{ .failure = host_http.request_timeout });
                    continue;
                }
            }
            index += 1;
        }
    }

    fn serve(self: *Transport) void {
        self.mutex.lockUncancelable(self.io());
        defer self.mutex.unlock(self.io());
        while (!self.stopping) {
            if (self.queue.items.len == 0) {
                self.idle += 1;
                self.work.waitUncancelable(self.io(), &self.mutex);
                self.idle -= 1;
                continue;
            }
            const operation = self.queue.orderedRemove(0);
            operation.state = .running;
            self.mutex.unlock(self.io());
            const deadline = operation.deadline();
            const outcome: host_http.Outcome = if (deadline != null and host_http.admittedNow() >= deadline.?)
                .{ .failure = host_http.request_timeout }
            else
                host_http.transfer(&self.client, operation.agent, operation.arena.allocator(), operation.request, operation.accepted, operation.progress()) catch |err| switch (err) {
                    error.OutOfMemory => .{ .failure = .{ .kind = "net-runtime", .message = "out of memory" } },
                };
            self.client.releaseAgent(operation.agent);
            self.mutex.lockUncancelable(self.io());
            self.finish(operation, outcome);
        }
    }

    /// The index of an operation in `operations` that has finished, or null
    /// when none finished within one wait slice.
    pub fn poll(self: *Transport, operations: []const *Operation) ?usize {
        var expired: Expired = .{};
        defer expired.release(&self.client);
        self.mutex.lockUncancelable(self.io());
        defer self.mutex.unlock(self.io());
        for (0..2) |attempt| {
            self.expireQueued(host_http.admittedNow(), &expired);
            for (operations, 0..) |operation, index| if (operation.state == .done) return index;
            if (attempt == 1) break;
            self.finished.waitTimeout(self.io(), &self.mutex, .{ .duration = .{ .raw = .fromNanoseconds(wait_slice_ns), .clock = .awake } }) catch |err| switch (err) {
                error.Timeout, error.Canceled => {},
            };
        }
        return null;
    }

    /// Gives `operation` back: a queued one is withdrawn and a running one
    /// canceled and waited for. Its outcome is gone afterwards.
    pub fn release(self: *Transport, operation: *Operation) void {
        var queued_agent: ?*host_http.Agent = null;
        defer if (queued_agent) |agent| self.client.releaseAgent(agent);
        self.mutex.lockUncancelable(self.io());
        defer self.mutex.unlock(self.io());
        switch (operation.state) {
            .queued => {
                for (self.queue.items, 0..) |queued, index| if (queued == operation) {
                    _ = self.queue.orderedRemove(index);
                    break;
                };
                self.admitted -= 1;
                queued_agent = operation.agent;
            },
            .running => {
                operation.canceled.store(true, .release);
                while (operation.state != .done) self.finished.waitUncancelable(self.io(), &self.mutex);
            },
            .done => {},
            .released => unreachable,
        }
        operation.arena.deinit();
        operation.state = .released;
        self.spare.appendAssumeCapacity(operation);
    }
};

fn copyRequest(arena: std.mem.Allocator, request: host_http.Request) error{OutOfMemory}!host_http.Request {
    var copy = request;
    copy.method = try arena.dupe(u8, request.method);
    copy.url = try arena.dupe(u8, request.url);
    const headers = try arena.alloc(host_http.Header, request.headers.len);
    for (request.headers, headers) |header, *owned| owned.* = .{ .name = try arena.dupe(u8, header.name), .value = try arena.dupe(u8, header.value) };
    copy.headers = headers;
    copy.body = try arena.dupe(u8, request.body);
    if (request.body_file) |path| copy.body_file = try arena.dupe(u8, path);
    copy.transfer = switch (request.transfer) {
        .request => .request,
        .open => |flow| .{ .open = flow },
        .download => |download| .{ .download = .{ .dest = try arena.dupe(u8, download.dest), .atomic = download.atomic, .overwrite = download.overwrite } },
        .upload => |source| .{ .upload = try arena.dupe(u8, source) },
    };
    return copy;
}

test "a request is copied with every borrowed slice" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var name = "x-one".*;
    const headers = [_]host_http.Header{.{ .name = &name, .value = "1" }};
    const copy = try copyRequest(arena.allocator(), .{ .method = "GET", .url = "http://example.test/", .headers = &headers, .transfer = .{ .download = .{ .dest = "/tmp/out", .atomic = true, .overwrite = false } } });
    name[0] = 'y';
    try std.testing.expectEqualStrings("x-one", copy.headers[0].name);
    try std.testing.expectEqualStrings("/tmp/out", copy.transfer.download.dest);
}

test "overlapping transports share signal ownership and keep independent pools" {
    const first = try Transport.create();
    const second = Transport.create() catch |err| {
        first.destroy();
        return err;
    };
    defer second.destroy();
    const shared = first.client.threaded;
    first.destroy();
    try std.testing.expect(shared == second.client.threaded);
    const third = try Transport.create();
    defer third.destroy();
    try std.testing.expect(shared == third.client.threaded);
    try second.client.configurePool("example", .{});
    try std.testing.expectEqual(@as(usize, 0), third.client.pools.items.len);
}

test "one idle network worker covers only one queued transfer" {
    const transport = try Transport.create();
    defer transport.destroy();
    transport.mutex.lockUncancelable(transport.io());
    defer transport.mutex.unlock(transport.io());

    try transport.queue.ensureUnusedCapacity(gpa, 2);
    var first: Operation = undefined;
    var second: Operation = undefined;
    defer transport.queue.clearRetainingCapacity();

    transport.spawnWorker();
    try std.testing.expectEqual(@as(usize, 1), transport.threads.items.len);
    transport.idle = 1;
    defer transport.idle = 0;

    transport.queue.appendAssumeCapacity(&first);
    transport.dispatchQueued();
    try std.testing.expectEqual(@as(usize, 1), transport.threads.items.len);
    transport.queue.appendAssumeCapacity(&second);
    transport.dispatchQueued();
    try std.testing.expectEqual(@as(usize, 2), transport.threads.items.len);
}
