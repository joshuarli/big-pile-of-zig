//! Plain TCP implementation of the four runtime phases.
//!
//! The caller owns the buffers and the greeting this side sends during the
//! handshake. The runtime owns the deadline and the descriptor: the stream is
//! registered as a resource so a connection that comes up after cancellation
//! is closed by the runtime rather than left in a descriptor table.

const std = @import("std");
const Io = std.Io;
const bounded = @import("bounded.zig");
const runtime = @import("runtime.zig");

pub const Pipeline = struct {
    host: []const u8,
    port: u16,
    address: ?Io.net.IpAddress = null,
    stream: Io.net.Stream = undefined,
    read_buffer: []u8,
    write_buffer: []u8,
    line_buffer: []u8,
    greeting: u8 = 1,
    expected: u8 = 2,
    received: ?[]const u8 = null,

    pub fn steps(self: *Pipeline) runtime.Steps {
        return .{
            .ctx = self,
            .dns = dns,
            .connect = connect,
            .handshake = handshake,
            .transfer = transfer,
            .release = release,
        };
    }

    fn from(op: *runtime.Operation) *Pipeline {
        return @ptrCast(@alignCast(op.ctx));
    }
};

fn dns(op: *runtime.Operation, io: Io) runtime.PhaseError!void {
    const self = Pipeline.from(op);
    self.address = Io.net.IpAddress.resolve(io, self.host, self.port) catch return error.DnsFailed;
}

fn connect(op: *runtime.Operation, io: Io) runtime.PhaseError!void {
    const self = Pipeline.from(op);
    const address = self.address orelse return error.DnsFailed;
    const stream = address.connect(io, .{ .mode = .stream }) catch return error.ConnectFailed;
    self.stream = stream;
    op.registerResource(io, @ptrCast(&self.stream));
}

fn handshake(op: *runtime.Operation, io: Io) runtime.PhaseError!void {
    const self = Pipeline.from(op);
    var writer = self.stream.writer(io, self.write_buffer);
    writer.interface.writeByte(self.greeting) catch return error.HandshakeFailed;
    writer.interface.flush() catch return error.HandshakeFailed;

    var reply: [1]u8 = undefined;
    var buffers = [_][]u8{&reply};
    const count = self.stream.read(io, &buffers) catch return error.HandshakeFailed;
    if (count == 0 or reply[0] != self.expected) return error.HandshakeFailed;
}

fn transfer(op: *runtime.Operation, io: Io) runtime.PhaseError!void {
    const self = Pipeline.from(op);
    var reader = self.stream.reader(io, self.read_buffer);
    const line = bounded.readLine(&reader.interface, io, self.line_buffer, .none) catch
        return error.TransferFailed;
    self.received = line;
}

fn release(ctx: *anyopaque, io: Io, resource: *anyopaque) void {
    _ = ctx;
    const stream: *Io.net.Stream = @ptrCast(@alignCast(resource));
    stream.close(io);
}

test "the tcp steps are wired to the four runtime phases" {
    var pipeline: Pipeline = .{
        .host = "127.0.0.1",
        .port = 1,
        .read_buffer = undefined,
        .write_buffer = undefined,
        .line_buffer = undefined,
    };
    const steps = pipeline.steps();
    try std.testing.expect(steps.dns == dns);
    try std.testing.expect(steps.connect == connect);
    try std.testing.expect(steps.handshake == handshake);
    try std.testing.expect(steps.transfer == transfer);
    try std.testing.expect(steps.release == release);
}
