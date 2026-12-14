//! Native-test mocks of host operations: `test.mock` installs a reply,
//! `test.calls` reads the calls a mocked operation received. XSH keeps both
//! per test; a fresh machine runs each test, so the registry lives on it.
const std = @import("std");
const types = @import("types.zig");

/// The type a mock's result must hold, as XSH's static type of the operation.
pub const Expect = union(enum) {
    unit,
    int,
    bool,
    str,
    bytes,
    list: *const Expect,
    record: []const Field,
    result: *const Expect,

    pub const Field = struct { name: []const u8, expect: Expect };
};

/// A host operation a test may mock. `shown` is how XSH prints `expect`
/// in the rejection of a mock result that does not hold it.
pub const Contract = struct {
    op: []const u8,
    expect: Expect,
    shown: []const u8,
};

const str_list: Expect = .{ .list = &.str };
const dns_lookup_row: Expect = .{ .record = &.{
    .{ .name = "name", .expect = .str },
    .{ .name = "record", .expect = .str },
    .{ .name = "ttl", .expect = .int },
    .{ .name = "value", .expect = .str },
} };
const dns_host_row: Expect = .{ .record = &.{
    .{ .name = "addr", .expect = .str },
    .{ .name = "family", .expect = .str },
    .{ .name = "name", .expect = .str },
} };
const net_header: Expect = .{ .record = &.{
    .{ .name = "name", .expect = .str },
    .{ .name = "value", .expect = .str },
} };
const net_response_fields = [_]Expect.Field{
    .{ .name = "bytes", .expect = .int },
    .{ .name = "effective_url", .expect = .str },
    .{ .name = "headers", .expect = .{ .list = &net_header } },
    .{ .name = "reason", .expect = .str },
    .{ .name = "redirect_count", .expect = .int },
    .{ .name = "status", .expect = .int },
    .{ .name = "url", .expect = .str },
};
const net_response: Expect = .{ .record = &net_response_fields };
const net_response_body: Expect = .{ .record = &(net_response_fields ++ [_]Expect.Field{ .{ .name = "body", .expect = .bytes }, .{ .name = "truncated", .expect = .bool } }) };
const net_pool: Expect = .{ .record = &.{
    .{ .name = "idle_timeout_ms", .expect = .int },
    .{ .name = "max_idle_per_host", .expect = .int },
    .{ .name = "name", .expect = .str },
} };

fn result(comptime item: Expect) Expect {
    return .{ .result = &item };
}

fn list(comptime item: Expect) Expect {
    return .{ .list = &item };
}

/// The operations XSH type-checks a mock result for: every `dns` and `net`
/// function, with `net.start` answering as a completed `net.request`.
pub const contracts = [_]Contract{
    .{ .op = "dns.lookup", .expect = result(list(dns_lookup_row)), .shown = "Result[List[Record], Error]" },
    .{ .op = "dns.resolve_host", .expect = result(list(dns_host_row)), .shown = "Result[List[Record], Error]" },
    .{ .op = "dns.reverse", .expect = result(str_list), .shown = "Result[List[Str], Error]" },
    .{ .op = "dns.nameservers", .expect = result(str_list), .shown = "Result[List[Str], Error]" },
    .{ .op = "net.validate_root_bundle", .expect = result(.unit), .shown = "Result[Unit, Error]" },
    .{ .op = "net.request", .expect = result(net_response_body), .shown = "Result[Record, Error]" },
    .{ .op = "net.start", .expect = result(net_response_body), .shown = "Result[Record, Error]" },
    .{ .op = "net.request_many", .expect = result(list(result(net_response_body))), .shown = "Result[List[Result[Record, Error]], Error]" },
    .{ .op = "net.download", .expect = result(net_response), .shown = "Result[Record, Error]" },
    .{ .op = "net.download_many", .expect = result(list(result(net_response))), .shown = "Result[List[Result[Record, Error]], Error]" },
    .{ .op = "net.upload", .expect = result(net_response), .shown = "Result[Record, Error]" },
    .{ .op = "net.pool", .expect = result(net_pool), .shown = "Result[Record, Error]" },
    .{ .op = "net.close_pool", .expect = result(.unit), .shown = "Result[Unit, Error]" },
    .{ .op = "net.close_all_pools", .expect = result(.unit), .shown = "Result[Unit, Error]" },
};

pub fn contract(op: []const u8) ?*const Contract {
    for (&contracts) |*entry| if (std.mem.eql(u8, entry.op, op)) return entry;
    return null;
}

/// The argument record of each mockable call an adapter builds, with its
/// fields in record order. An adapter registers a call by passing one of
/// these with the values to `Machine.mockedCall`; a call whose argument is
/// already a record, as `net.request`'s is, passes the op and that record
/// to `Machine.mockedReply` instead.
pub const Args = enum {
    dns_lookup,
    dns_resolve_host,
    dns_reverse,
    dns_nameservers,

    pub fn op(args: Args) []const u8 {
        return switch (args) {
            .dns_lookup => "dns.lookup",
            .dns_resolve_host => "dns.resolve_host",
            .dns_reverse => "dns.reverse",
            .dns_nameservers => "dns.nameservers",
        };
    }

    pub fn fields(args: Args) []const types.Field {
        return switch (args) {
            .dns_lookup => &.{ .{ .name = "name", .ty = .str }, .{ .name = "record", .ty = .str }, .{ .name = "server", .ty = .str }, .{ .name = "timeout_ms", .ty = .int } },
            .dns_resolve_host => &.{ .{ .name = "family", .ty = .str }, .{ .name = "name", .ty = .str } },
            .dns_reverse => &.{.{ .name = "addr", .ty = .str }},
            .dns_nameservers => &.{},
        };
    }
};

pub const times_message = "times must be at least 1";

/// Whether `value` holds `expect`. Extra record fields are allowed; an
/// `Err` holds any `Result` only when its payload is an `Error`.
pub fn holds(value: anytype, expect: Expect) bool {
    return switch (expect) {
        .unit => value == .unit,
        .int => value == .int,
        .bool => value == .boolean,
        .str => value == .str,
        .bytes => value == .bytes,
        .list => |item| value == .list and for (value.list.items.items) |entry| {
            if (!holds(entry, item.*)) break false;
        } else true,
        .record => |fields| value == .record and for (fields) |field| {
            const index = fieldIndex(value.record.names, field.name) orelse break false;
            if (!holds(value.record.values[index], field.expect)) break false;
        } else true,
        .result => |item| switch (value) {
            .result_ok => |success| if (success) |payload| holds(payload.value, item.*) else item.* == .unit,
            .result_fail => |failure| !failure.typed_string,
            else => false,
        },
    };
}

fn fieldIndex(names: []const types.Field, name: []const u8) ?usize {
    for (names, 0..) |field, index| if (std.mem.eql(u8, field.name, name)) return index;
    return null;
}

/// XSH's matcher rule: every matcher field is present in the call's
/// arguments and equal to it, nested records matched the same way.
pub fn matches(matcher: anytype, actual: @TypeOf(matcher), comptime equal: fn (@TypeOf(matcher), @TypeOf(matcher)) bool) bool {
    if (matcher != .record or actual != .record) return equal(matcher, actual);
    for (matcher.record.names, matcher.record.values) |field, expected| {
        const index = fieldIndex(actual.record.names, field.name) orelse return false;
        if (!matches(expected, actual.record.values[index], equal)) return false;
    }
    return true;
}

/// Installed mocks and recorded calls. Values are references the registry
/// owns; `deinit` hands each back to `release`.
pub fn Registry(comptime Value: type) type {
    return struct {
        const Self = @This();

        pub const Mock = struct { op: []u8, matcher: Value, result: Value, remaining: i64 };
        pub const Call = struct { op: []u8, args: Value };
        pub const Answer = union(enum) { unmatched, result: Value };

        mocks: std.ArrayList(Mock) = .empty,
        calls: std.ArrayList(Call) = .empty,

        pub fn mocked(self: *const Self, op: []const u8) bool {
            for (self.mocks.items) |mock| if (std.mem.eql(u8, mock.op, op)) return true;
            return false;
        }

        /// Takes the references to `matcher` and `reply`.
        pub fn install(self: *Self, gpa: std.mem.Allocator, op: []const u8, matcher: Value, reply: Value, times: i64) error{OutOfMemory}!void {
            const name = try gpa.dupe(u8, op);
            errdefer gpa.free(name);
            try self.mocks.append(gpa, .{ .op = name, .matcher = matcher, .result = reply, .remaining = times });
        }

        /// Records the call, taking the reference to `args`, and picks the
        /// first mock of `op` with uses left whose matcher accepts it. The
        /// returned result stays owned by the registry.
        pub fn answer(self: *Self, gpa: std.mem.Allocator, op: []const u8, args: Value, comptime equal: fn (Value, Value) bool) error{OutOfMemory}!Answer {
            const name = try gpa.dupe(u8, op);
            errdefer gpa.free(name);
            try self.calls.append(gpa, .{ .op = name, .args = args });
            for (self.mocks.items) |*mock| {
                if (mock.remaining <= 0 or !std.mem.eql(u8, mock.op, op) or !matches(mock.matcher, args, equal)) continue;
                mock.remaining -= 1;
                return .{ .result = mock.result };
            }
            return .unmatched;
        }

        pub fn deinit(self: *Self, gpa: std.mem.Allocator, owner: anytype, comptime release: fn (@TypeOf(owner), Value) void) void {
            for (self.mocks.items) |mock| {
                release(owner, mock.matcher);
                release(owner, mock.result);
                gpa.free(mock.op);
            }
            for (self.calls.items) |call| {
                release(owner, call.args);
                gpa.free(call.op);
            }
            self.mocks.deinit(gpa);
            self.calls.deinit(gpa);
        }
    };
}

const TestValue = union(enum) {
    int: i64,
    record: *const Record,

    const Record = struct { names: []const types.Field, values: []const TestValue };

    fn equal(a: TestValue, b: TestValue) bool {
        return a == .int and b == .int and a.int == b.int;
    }
};

test "a mock answers its op until its uses run out" {
    const gpa = std.testing.allocator;
    var registry: Registry(TestValue) = .{};
    defer registry.deinit(gpa, {}, struct {
        fn release(_: void, _: TestValue) void {}
    }.release);
    try registry.install(gpa, "dns.reverse", .{ .int = 1 }, .{ .int = 7 }, 1);
    try std.testing.expect(registry.mocked("dns.reverse"));
    try std.testing.expect(!registry.mocked("dns.lookup"));
    try std.testing.expectEqual(Registry(TestValue).Answer{ .result = .{ .int = 7 } }, try registry.answer(gpa, "dns.reverse", .{ .int = 1 }, TestValue.equal));
    try std.testing.expectEqual(Registry(TestValue).Answer.unmatched, try registry.answer(gpa, "dns.reverse", .{ .int = 1 }, TestValue.equal));
    try std.testing.expectEqual(@as(usize, 2), registry.calls.items.len);
}

test "a matcher accepts calls that carry its fields" {
    const names = [_]types.Field{ .{ .name = "name", .ty = .int }, .{ .name = "timeout_ms", .ty = .int } };
    const call: TestValue.Record = .{ .names = &names, .values = &.{ .{ .int = 1 }, .{ .int = 2000 } } };
    const subset: TestValue.Record = .{ .names = names[1..], .values = &.{.{ .int = 2000 }} };
    const other: TestValue.Record = .{ .names = names[1..], .values = &.{.{ .int = 3000 }} };
    const absent: TestValue.Record = .{ .names = &.{.{ .name = "server", .ty = .int }}, .values = &.{.{ .int = 1 }} };
    try std.testing.expect(matches(TestValue{ .record = &subset }, .{ .record = &call }, TestValue.equal));
    try std.testing.expect(!matches(TestValue{ .record = &other }, .{ .record = &call }, TestValue.equal));
    try std.testing.expect(!matches(TestValue{ .record = &absent }, .{ .record = &call }, TestValue.equal));
}
