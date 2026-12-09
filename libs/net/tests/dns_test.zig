const std = @import("std");
const net = @import("net");
const fixture = @import("dns_fixture.zig");
const Io = std.Io;
const testing = std.testing;

fn responseFor(name: []const u8, kind: net.dns.Kind, scenario: fixture.Scenario) ![]u8 {
    var query_buffer: [net.dns.max_query_size]u8 = undefined;
    const query = try net.dns.buildQuery(&query_buffer, 0x4d53, name, kind);
    return fixture.response(testing.allocator, query, scenario);
}

fn expectFailure(result: net.Result, expected: net.Failure) !void {
    switch (result) {
        .failed => |actual| try testing.expectEqual(expected, actual),
        else => return error.UnexpectedResult,
    }
}

fn timeout(ms: u64) Io.Timeout {
    return .{ .duration = .{ .raw = .fromMilliseconds(@intCast(ms)), .clock = .awake } };
}

test "a parsed A answer keeps the name, value and TTL" {
    const response = try responseFor("fixture.test", .a, .a);
    defer testing.allocator.free(response);
    const records = try net.dns.parseResponse(testing.allocator, response, 0x4d53, "fixture.test", .a, net.dns.max_records);
    defer net.dns.freeRecords(testing.allocator, records);
    try testing.expectEqual(@as(usize, 1), records.len);
    try testing.expectEqualStrings("fixture.test", records[0].name);
    try testing.expectEqualStrings("192.0.2.10", records[0].value);
    try testing.expectEqual(@as(u32, 60), records[0].ttl);
    try testing.expectEqual(net.dns.Kind.a, records[0].kind);
}

test "a parsed AAAA answer formats the compressed IPv6 spelling" {
    const response = try responseFor("fixture.test", .aaaa, .aaaa);
    defer testing.allocator.free(response);
    const records = try net.dns.parseResponse(testing.allocator, response, 0x4d53, "fixture.test", .aaaa, net.dns.max_records);
    defer net.dns.freeRecords(testing.allocator, records);
    try testing.expectEqual(@as(usize, 1), records.len);
    try testing.expectEqualStrings("2001:db8::42", records[0].value);
    try testing.expectEqual(net.dns.Kind.aaaa, records[0].kind);
}

test "a CNAME chain resolves to the owner of the terminal A record" {
    const response = try responseFor("cname.test", .a, .cname_chain);
    defer testing.allocator.free(response);
    const records = try net.dns.parseResponse(testing.allocator, response, 0x4d53, "cname.test", .a, net.dns.max_records);
    defer net.dns.freeRecords(testing.allocator, records);
    try testing.expectEqual(@as(usize, 1), records.len);
    try testing.expectEqualStrings("edge.test", records[0].name);
    try testing.expectEqualStrings("192.0.2.10", records[0].value);
}

test "truncation, rcode, ID and response-bit failures are distinct" {
    const cases = [_]struct {
        scenario: fixture.Scenario,
        want: anyerror,
    }{
        .{ .scenario = .truncated, .want = error.Truncated },
        .{ .scenario = .nxdomain, .want = error.NotFound },
        .{ .scenario = .servfail, .want = error.ServerFailure },
        .{ .scenario = .wrong_id, .want = error.IdMismatch },
        .{ .scenario = .not_response, .want = error.NotAResponse },
        .{ .scenario = .wrong_class, .want = error.NotFound },
    };
    for (cases) |case| {
        const response = try responseFor("fixture.test", .a, case.scenario);
        defer testing.allocator.free(response);
        const result = net.dns.parseResponse(
            testing.allocator,
            response,
            0x4d53,
            "fixture.test",
            .a,
            net.dns.max_records,
        );
        try testing.expectError(case.want, result);
    }
}

test "a response must echo the one question that was asked" {
    const response = try responseFor("fixture.test", .a, .a);
    defer testing.allocator.free(response);
    const records = try net.dns.parseResponse(testing.allocator, response, 0x4d53, "FIXTURE.test.", .a, net.dns.max_records);
    net.dns.freeRecords(testing.allocator, records);
    try testing.expectError(error.QuestionMismatch, net.dns.parseResponse(testing.allocator, response, 0x4d53, "other.test", .a, net.dns.max_records));
    try testing.expectError(error.QuestionMismatch, net.dns.parseResponse(testing.allocator, response, 0x4d53, "fixture.test", .aaaa, net.dns.max_records));
    response[5] = 2;
    try testing.expectError(error.QuestionMismatch, net.dns.parseResponse(testing.allocator, response, 0x4d53, "fixture.test", .a, net.dns.max_records));
    response[5] = 1;
    response[2] |= 0x08;
    try testing.expectError(error.NotAResponse, net.dns.parseResponse(testing.allocator, response, 0x4d53, "fixture.test", .a, net.dns.max_records));
}

test "short and malformed responses fail without reading past the buffer" {
    try testing.expectError(error.ShortResponse, net.dns.parseResponse(
        testing.allocator,
        "12345678901",
        1,
        "fixture.test",
        .a,
        net.dns.max_records,
    ));
    var header = [_]u8{ 0, 1, 0x81, 0x80, 0, 1, 0, 1, 0, 0, 0, 0, 0xc0 };
    try testing.expectError(error.ShortName, net.dns.parseResponse(
        testing.allocator,
        &header,
        1,
        "fixture.test",
        .a,
        net.dns.max_records,
    ));
    header[12] = 0;
    try testing.expectError(error.ShortQuestion, net.dns.parseResponse(
        testing.allocator,
        &header,
        1,
        "fixture.test",
        .a,
        net.dns.max_records,
    ));
}

test "record allocation failure leaves no partially owned records" {
    const response = try responseFor("cname.test", .a, .cname_chain);
    defer testing.allocator.free(response);
    for (0..6) |fail_index| {
        var failing = testing.FailingAllocator.init(testing.allocator, .{ .fail_index = fail_index });
        const records = net.dns.parseResponse(
            failing.allocator(),
            response,
            0x4d53,
            "cname.test",
            .a,
            net.dns.max_records,
        ) catch |err| {
            try testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        net.dns.freeRecords(failing.allocator(), records);
    }
}

test "an explicit A lookup reads a real UDP response" {
    const io = testing.io;
    var server = try fixture.Server.start(io, .a, false);
    var task = io.concurrent(fixture.Server.serveOne, .{&server}) catch return error.ConcurrencyUnavailable;
    defer task.cancel(io);

    var buffer: [net.dns.max_response_size]u8 = undefined;
    const records = try net.dns.lookup(
        testing.allocator,
        io,
        0x4d53,
        "fixture.test",
        .a,
        server.address(),
        &buffer,
        timeout(2000),
    );
    defer net.dns.freeRecords(testing.allocator, records);
    try testing.expectEqual(@as(usize, 1), records.len);
    try testing.expectEqualStrings("192.0.2.10", records[0].value);
    task.await(io);
    try testing.expect(server.replies.load(.monotonic) >= 1);
}

test "an explicit AAAA lookup reads a real UDP response" {
    const io = testing.io;
    var server = try fixture.Server.start(io, .aaaa, false);
    var task = io.concurrent(fixture.Server.serve, .{&server}) catch return error.ConcurrencyUnavailable;
    defer task.cancel(io);

    var buffer: [net.dns.max_response_size]u8 = undefined;
    const records = try net.dns.lookup(
        testing.allocator,
        io,
        0x4d53,
        "fixture.test",
        .aaaa,
        server.address(),
        &buffer,
        timeout(2000),
    );
    defer net.dns.freeRecords(testing.allocator, records);
    try testing.expectEqualStrings("2001:db8::42", records[0].value);
}

test "a real UDP CNAME chain and a truncated UDP reply" {
    const io = testing.io;
    var chain = try fixture.Server.start(io, .cname_chain, false);
    var chain_task = io.concurrent(fixture.Server.serve, .{&chain}) catch return error.ConcurrencyUnavailable;
    defer chain_task.cancel(io);
    var buffer: [net.dns.max_response_size]u8 = undefined;
    const records = try net.dns.lookup(
        testing.allocator,
        io,
        0x4d53,
        "cname.test",
        .a,
        chain.address(),
        &buffer,
        timeout(2000),
    );
    defer net.dns.freeRecords(testing.allocator, records);
    try testing.expectEqualStrings("edge.test", records[0].name);

    var truncated = try fixture.Server.start(io, .truncated, false);
    var truncated_task = io.concurrent(fixture.Server.serve, .{&truncated}) catch return error.ConcurrencyUnavailable;
    defer truncated_task.cancel(io);
    try testing.expectError(error.Truncated, net.dns.lookup(
        testing.allocator,
        io,
        0x4d53,
        "truncated.test",
        .a,
        truncated.address(),
        &buffer,
        timeout(2000),
    ));
}

test "the shared runtime deadline covers an unanswered UDP query" {
    const io = testing.io;
    var server = try fixture.Server.start(io, .a, true);
    var task = io.concurrent(fixture.Server.serve, .{&server}) catch return error.ConcurrencyUnavailable;
    defer task.cancel(io);

    var buffer: [net.dns.max_response_size]u8 = undefined;
    var pipeline: net.dns.Pipeline = .{
        .allocator = testing.allocator,
        .name = "silent.test",
        .kind = .a,
        .server = server.address(),
        .response_buffer = &buffer,
    };
    var rt = net.Runtime.init(testing.allocator, .{ .max_active = 1, .max_pending = 1 });
    defer rt.deinit(io);
    const handle = try rt.submit(io, pipeline.steps(), timeout(30));
    try expectFailure(rt.wait(io, handle), error.OperationTimedOut);
    try testing.expectEqual(net.Phase.dns, handle.completion.phase);
    try testing.expect(rt.retire(io, handle));
    switch (rt.quiesceResult(io)) {
        .drained => {},
        else => return error.UnexpectedQuiesce,
    }
    try testing.expectEqual(@as(usize, 0), rt.counters.liveTasks());
    try testing.expectEqual(@as(usize, 0), rt.counters.liveTimers());
}

test "cancellation stops a UDP query in the DNS phase" {
    const io = testing.io;
    var server = try fixture.Server.start(io, .a, true);
    var task = io.concurrent(fixture.Server.serve, .{&server}) catch return error.ConcurrencyUnavailable;
    defer task.cancel(io);

    var buffer: [net.dns.max_response_size]u8 = undefined;
    var pipeline: net.dns.Pipeline = .{
        .allocator = testing.allocator,
        .name = "silent.test",
        .kind = .aaaa,
        .server = server.address(),
        .response_buffer = &buffer,
    };
    var rt = net.Runtime.init(testing.allocator, .{ .max_active = 1, .max_pending = 1 });
    defer rt.deinit(io);
    const handle = try rt.submit(io, pipeline.steps(), .none);
    rt.cancel(io, handle);
    try expectFailure(rt.wait(io, handle), error.Canceled);
    try testing.expectEqual(net.Phase.dns, handle.completion.phase);
    try testing.expectEqual(@as(usize, 1), rt.counters.completionCount());
}

test "host resolution stays separate from explicit DNS queries" {
    const hosts = try net.dns.resolveHost(testing.allocator, testing.io, "127.0.0.1", .v4);
    defer net.dns.freeHosts(testing.allocator, hosts);
    try testing.expectEqual(@as(usize, 1), hosts.len);
    try testing.expectEqualStrings("127.0.0.1", hosts[0].value);
    try testing.expectEqual(net.dns.Family.v4, hosts[0].family);
}
