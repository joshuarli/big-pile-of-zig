const std = @import("std");
const Call = @import("host.zig").Call;

const max_transfer = 1 << 20;
const max_word = std.math.maxInt(u32);

pub const Operand = union(enum) { int: i64, bytes: []const u8, str: []const u8, boolean: bool };
pub const Failure = struct { kind: []const u8, message: []const u8 };

const Transfer = union(enum) {
    none,
    from_device: usize,
    to_device: []const u8,

    fn fromLength(count: usize) Transfer {
        return if (count == 0) .none else .{ .from_device = count };
    }

    fn expected(transfer: Transfer) usize {
        return if (transfer == .from_device) transfer.from_device else 0;
    }
};

const Scsi = struct { cdb: []const u8, transfer: Transfer };
const Nvme = struct {
    opcode: u8,
    nsid: u32 = 0,
    cdw: [6]u32 = @splat(0),
    transfer: Transfer = .none,
    require_complete: bool = true,
};
const Ata = struct { request: Scsi, command: u8, smart_status: bool };

pub const Request = union(enum) {
    sg_io: Scsi,
    nvme_admin: Nvme,
    nvme_namespace_id,
    ata: Ata,

    fn tag(request: Request) Operation {
        return switch (request) {
            .sg_io, .ata => .sg_io,
            .nvme_admin => .nvme_admin,
            .nvme_namespace_id => .nvme_namespace_id,
        };
    }
};

pub const Response = union(enum) {
    failure: Failure,
    host_error: struct { kind: []const u8, number: i32 },
    sg_io: ScsiReply,
    nvme_admin: struct { data: []const u8, result: u32, status: u32 },
    nvme_namespace_id: u32,
    ata: struct { data: []const u8, sense: []const u8, registers: AtaRegisters },
    smart_status: struct { passed: bool, registers: AtaRegisters },
};

const ScsiReply = struct {
    data: []const u8,
    sense: []const u8,
    status: u8,
    host_status: u16,
    driver_status: u16,
    resid: u32,
};

const AtaRegisters = struct {
    device: u8,
    @"error": u8,
    lba_high: u8,
    lba_low: u8,
    lba_mid: u8,
    sector_count: u8,
    status: u8,
};

pub const Prepared = union(enum) { request: Request, failure: Failure };
const PrepareError = error{ OutOfMemory, Invalid };

const Arguments = struct {
    scratch: std.mem.Allocator,
    call: Call,
    values: []const ?Operand,
    failure: Failure = undefined,

    fn reject(self: *Arguments, kind: []const u8, message: []const u8) error{Invalid} {
        self.failure = .{ .kind = kind, .message = message };
        return error.Invalid;
    }

    fn range(self: *Arguments, field: []const u8, detail: []const u8) PrepareError {
        return self.reject("invalid-argument", try std.fmt.allocPrint(self.scratch, "linux.{s}: {s} {s}", .{ self.call.signature().name, field, detail }));
    }

    fn bounded(self: *Arguments, index: usize, field: []const u8, default: u32, max: u32) PrepareError!u32 {
        const value = if (self.values[index]) |arg| arg.int else default;
        if (value < 0 or value > max) {
            const detail = try std.fmt.allocPrint(self.scratch, "must be between 0 and {d}", .{max});
            return self.range(field, detail);
        }
        return @intCast(value);
    }

    fn transfer(self: *Arguments, index: usize) PrepareError!Transfer {
        if (self.values[index]) |arg| {
            if (arg == .bytes) {
                if (arg.bytes.len == 0 or arg.bytes.len > max_transfer) return self.range("data", "must hold 1 to 1048576 bytes");
                return .{ .to_device = arg.bytes };
            }
        }
        return Transfer.fromLength(try self.bounded(index, "data_len", 0, max_transfer));
    }

    fn request(self: *Arguments) PrepareError!Request {
        const fd = self.values[0].?.int;
        if (fd < 0 or fd > std.math.maxInt(i32)) return self.range("fd", "must be a non-negative descriptor number");
        return switch (self.call) {
            .linux_sg_io, .linux_sg_io_command => blk: {
                const cdb = self.values[1].?.bytes;
                const phase = try self.transfer(2);
                if (cdb.len == 0 or cdb.len > 32) return self.reject("linux-sg-io", "cdb must be 1 to 32 bytes");
                if (self.call == .linux_sg_io and !scsiReadOnly(cdb))
                    return self.reject("linux-sg-io", try std.fmt.allocPrint(self.scratch, "operation code 0x{x:0>2} may change device state; use linux.sg_io_command", .{cdb[0]}));
                _ = try self.bounded(3, "timeout_ms", 60000, max_word);
                break :blk .{ .sg_io = .{ .cdb = cdb, .transfer = phase } };
            },
            .linux_nvme_namespace_id => .nvme_namespace_id,
            .linux_nvme_admin, .linux_nvme_admin_command, .linux_nvme_identify_controller, .linux_nvme_identify_namespace,
            .linux_nvme_log_page, .linux_nvme_get_feature, .linux_nvme_set_feature,
            => .{ .nvme_admin = try self.nvme() },
            else => .{ .ata = try self.ata() },
        };
    }

    fn nvme(self: *Arguments) PrepareError!Nvme {
        switch (self.call) {
            .linux_nvme_admin, .linux_nvme_admin_command => {
                const opcode: u8 = @intCast(try self.bounded(1, "opcode", 0, 255));
                if (self.call == .linux_nvme_admin and opcode != 2 and opcode != 6 and opcode != 10)
                    return self.reject("linux-nvme", try std.fmt.allocPrint(self.scratch, "admin opcode 0x{x:0>2} may change device state; use linux.nvme_admin_command", .{opcode}));
                var cdw: [6]u32 = undefined;
                for (&cdw, 4..) |*word, index| word.* = try self.bounded(index, "cdw", 0, max_word);
                const nsid = try self.bounded(3, "nsid", 0, max_word);
                const phase = try self.transfer(2);
                _ = try self.bounded(10, "timeout_ms", 0, max_word);
                return .{ .opcode = opcode, .nsid = nsid, .cdw = cdw, .transfer = phase, .require_complete = false };
            },
            .linux_nvme_identify_controller => return .{ .opcode = 6, .cdw = .{ 1, 0, 0, 0, 0, 0 }, .transfer = .{ .from_device = 4096 } },
            .linux_nvme_identify_namespace => return .{ .opcode = 6, .nsid = try self.bounded(1, "nsid", 0, max_word), .transfer = .{ .from_device = 4096 } },
            .linux_nvme_log_page => {
                const id = try self.bounded(1, "log_id", 0, 255);
                const length = try self.bounded(2, "data_len", 512, max_transfer);
                if (length < 4 or length % 4 != 0) return self.reject("invalid-argument", "data_len must be a positive multiple of 4");
                const dwords = @divExact(length, 4) - 1;
                return .{
                    .opcode = 2,
                    .nsid = try self.bounded(3, "nsid", max_word, max_word),
                    .cdw = .{ ((dwords & 0xffff) << 16) | id, dwords >> 16, 0, 0, 0, 0 },
                    .transfer = .{ .from_device = length },
                };
            },
            .linux_nvme_get_feature => {
                const feature = try self.bounded(1, "feature_id", 0, 255);
                const select = try self.bounded(3, "select", 0, 7);
                const length = try self.bounded(5, "data_len", 0, max_transfer);
                return .{
                    .opcode = 10,
                    .nsid = try self.bounded(2, "nsid", 0, max_word),
                    .cdw = .{ (select << 8) | feature, try self.bounded(4, "cdw11", 0, max_word), 0, 0, 0, 0 },
                    .transfer = Transfer.fromLength(length),
                };
            },
            .linux_nvme_set_feature => {
                const feature = try self.bounded(1, "feature_id", 0, 255);
                const val = try self.bounded(2, "value", 0, max_word);
                const save = if (self.values[4]) |arg| arg.boolean else false;
                return .{
                    .opcode = 9,
                    .nsid = try self.bounded(3, "nsid", 0, max_word),
                    .cdw = .{ ( @as(u32, @intFromBool(save)) << 31) | feature, val, 0, 0, 0, 0 },
                };
            },
            else => unreachable,
        }
    }

    fn ata(self: *Arguments) PrepareError!Ata {
        const identify = self.call == .linux_ata_identify;
        const command: u8 = if (identify) 0xec else 0xb0;
        const feature: u8 = switch (self.call) {
            .linux_ata_identify => 0,
            .linux_ata_smart_read_data => 0xd0,
            .linux_ata_smart_read_thresholds => 0xd1,
            .linux_ata_smart_read_log => 0xd5,
            .linux_ata_smart_start_self_test => 0xd4,
            .linux_ata_smart_enable => 0xd8,
            .linux_ata_smart_disable => 0xd9,
            .linux_ata_smart_status => 0xda,
            else => unreachable,
        };
        const mid: u8 = if (identify) 0 else 0x4f;
        const high: u8 = if (identify) 0 else 0xc2;
        var lba: u8 = 0;
        var sectors: u8 = switch (self.call) {
            .linux_ata_identify, .linux_ata_smart_read_data, .linux_ata_smart_read_thresholds => 1,
            else => 0,
        };
        if (self.call == .linux_ata_smart_read_log) {
            lba = @intCast(try self.bounded(1, "log_address", 0, 255));
            sectors = @intCast(try self.bounded(2, "sectors", 1, 255));
            if (sectors == 0) return self.reject("invalid-argument", "sectors must be at least 1");
        }
        if (self.call == .linux_ata_smart_start_self_test) {
            const kind = self.values[1].?.str;
            const kinds = [_][]const u8{ "offline", "short", "extended", "conveyance", "abort" };
            for (kinds, 0..) |known, index| {
                if (std.mem.eql(u8, known, kind)) {
                    lba = if (index == 4) 127 else @intCast(index);
                    break;
                }
            } else return self.reject("invalid-argument", try std.fmt.allocPrint(self.scratch, "unknown self-test kind `{s}`; expected offline, short, extended, conveyance, or abort", .{kind}));
        }
        const cdb_size = try self.bounded(self.values.len - 1, "cdb_size", 16, 255);
        const protocol: u8 = if (sectors == 0) 6 else 8;
        const flags: u8 = if (sectors == 0) 0x20 else 0x2e;
        const cdb = switch (cdb_size) {
            12 => try self.scratch.dupe(u8, &.{ 0xa1, protocol, flags, feature, sectors, lba, mid, high, 0, command, 0, 0 }),
            16 => try self.scratch.dupe(u8, &.{ 0x85, protocol, flags, 0, feature, 0, sectors, 0, lba, 0, mid, 0, high, 0, command, 0 }),
            else => return self.reject("invalid-argument", "cdb_size must be 12 or 16"),
        };
        return .{
            .request = .{ .cdb = cdb, .transfer = Transfer.fromLength(@as(usize, sectors) * 512) },
            .command = command,
            .smart_status = self.call == .linux_ata_smart_status,
        };
    }
};

pub fn prepare(scratch: std.mem.Allocator, call: Call, values: []const ?Operand) error{OutOfMemory}!Prepared {
    var args: Arguments = .{ .scratch = scratch, .call = call, .values = values };
    return .{ .request = args.request() catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Invalid => return .{ .failure = args.failure },
    } };
}

fn scsiReadOnly(cdb: []const u8) bool {
    return switch (cdb[0]) {
        0x00, 0x03, 0x08, 0x12, 0x1a, 0x25, 0x28, 0x4d, 0x5a, 0x88, 0xa0, 0xa8 => true,
        0x9e => cdb.len > 1 and (cdb[1] & 0x1f == 0x10 or cdb[1] & 0x1f == 0x12),
        else => false,
    };
}

const Operation = enum {
    sg_io,
    nvme_admin,
    nvme_namespace_id,

    fn fields(op: Operation) []const []const u8 {
        return switch (op) {
            .sg_io => &.{ "op", "cdb", "direction", "data_len", "data_out", "status", "host_status", "driver_status", "sense", "data", "resid", "errno" },
            .nvme_admin => &.{ "op", "opcode", "nsid", "cdw10", "cdw11", "cdw12", "cdw13", "cdw14", "cdw15", "direction", "data_len", "data_out", "status", "result", "data", "errno" },
            .nvme_namespace_id => &.{ "op", "nsid", "errno" },
        };
    }
};

const Entry = struct {
    object: std.json.ObjectMap,

    fn string(entry: Entry, key: []const u8, fallback: []const u8) []const u8 {
        const value = entry.object.get(key) orelse return fallback;
        return if (value == .string) value.string else fallback;
    }

    fn number(entry: Entry, key: []const u8, fallback: u64) u64 {
        return entry.optionalNumber(key) orelse fallback;
    }

    fn optionalNumber(entry: Entry, key: []const u8) ?u64 {
        const value = entry.object.get(key) orelse return null;
        if (value != .number_string) return null;
        return @import("test_linux_fake.zig").parseUnsigned(u64, value.number_string);
    }

    fn bytes(entry: Entry, scratch: std.mem.Allocator, key: []const u8) error{ OutOfMemory, InvalidBase64 }![]const u8 {
        const decoder = std.base64.standard.Decoder;
        const encoded = entry.string(key, "");
        const length = decoder.calcSizeForSlice(encoded) catch return error.InvalidBase64;
        const output = try scratch.alloc(u8, length);
        decoder.decode(output, encoded) catch return error.InvalidBase64;
        return output;
    }

    fn matchesTransfer(entry: Entry, scratch: std.mem.Allocator, phase: Transfer) error{OutOfMemory}!bool {
        const direction = entry.string("direction", "none");
        if (!std.mem.eql(u8, direction, @tagName(phase))) return false;
        return switch (phase) {
            .none => true,
            .from_device => |length| entry.number("data_len", 0) == length,
            .to_device => |sent| std.mem.eql(u8, try entry.decoded(scratch, "data_out"), sent),
        };
    }

    fn decoded(entry: Entry, scratch: std.mem.Allocator, key: []const u8) error{OutOfMemory}![]const u8 {
        return entry.bytes(scratch, key) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            error.InvalidBase64 => unreachable,
        };
    }

    fn matches(entry: Entry, scratch: std.mem.Allocator, request: Request) error{OutOfMemory}!bool {
        switch (request) {
            .sg_io, .ata => {
                const cmd = if (request == .sg_io) request.sg_io else request.ata.request;
                return std.mem.eql(u8, try entry.decoded(scratch, "cdb"), cmd.cdb) and try entry.matchesTransfer(scratch, cmd.transfer);
            },
            .nvme_admin => |cmd| {
                if (entry.number("opcode", std.math.maxInt(u64)) != cmd.opcode or entry.number("nsid", 0) != cmd.nsid) return false;
                for (cmd.cdw, [_][]const u8{ "cdw10", "cdw11", "cdw12", "cdw13", "cdw14", "cdw15" }) |word, key| {
                    if (entry.number(key, 0) != word) return false;
                }
                return entry.matchesTransfer(scratch, cmd.transfer);
            },
            .nvme_namespace_id => return true,
        }
    }
};

fn failed(kind: []const u8, message: []const u8) Response {
    return .{ .failure = .{ .kind = kind, .message = message } };
}

fn fixtureFault(scratch: std.mem.Allocator, path: []const u8, line: usize, message: []const u8) error{OutOfMemory}!Response {
    return failed("linux-storage-fake", try std.fmt.allocPrint(scratch, "{s}:{d}: {s}", .{ path, line, message }));
}

fn fixtureJsonFault(scratch: std.mem.Allocator, path: []const u8, line: usize, scanner: *const std.json.Scanner, diagnostic: *const std.json.Diagnostics, fault: anyerror) error{OutOfMemory}!Response {
    if (fault == error.OutOfMemory) return error.OutOfMemory;
    const message = if (fault == error.UnexpectedEndOfInput)
        "EndOfFile: unexpected end of file"
    else switch (scanner.state) {
        .object_start, .object_post_comma => "Syntax: expected map key",
        .value => if (scanner.cursor < scanner.input.len and std.mem.indexOfScalar(u8, "}]", scanner.input[scanner.cursor]) != null)
            "Syntax: expected a value"
        else
            "Syntax: unexpected character",
        .post_value => if (scanner.stackHeight() == 0) "Syntax: garbage after input" else "Syntax: expected a comma",
        .number_leading_zero => "Syntax: only a single leading 0 is allowed",
        .string_backslash => "Syntax: invalid escape in string",
        else => "Syntax: unexpected character",
    };
    const detail = try std.fmt.allocPrint(scratch, "{s} at line {d} column {d}", .{ message, diagnostic.getLine(), diagnostic.getColumn() });
    return fixtureFault(scratch, path, line, detail);
}

fn hex(scratch: std.mem.Allocator, bytes: []const u8) error{OutOfMemory}![]const u8 {
    var writer: std.Io.Writer.Allocating = .init(scratch);
    for (bytes, 0..) |byte, index| {
        if (index != 0) writer.writer.writeByte(' ') catch return error.OutOfMemory;
        writer.writer.print("{x:0>2}", .{byte}) catch return error.OutOfMemory;
    }
    return writer.written();
}

pub fn replay(scratch: std.mem.Allocator, path: []const u8, source: []const u8, request: Request) error{OutOfMemory}!Response {
    var input = std.mem.splitScalar(u8, source, '\n');
    var line: usize = 0;
    var match: ?Entry = null;
    while (input.next()) |text| {
        line += 1;
        if (std.mem.trim(u8, text, " \t\r").len == 0) continue;
        var scanner = std.json.Scanner.initCompleteInput(scratch, text);
        defer scanner.deinit();
        var diagnostic: std.json.Diagnostics = .{};
        scanner.enableDiagnostics(&diagnostic);
        const parsed = std.json.parseFromTokenSourceLeaky(std.json.Value, scratch, &scanner, .{ .parse_numbers = false, .duplicate_field_behavior = .use_last }) catch |err|
            return fixtureJsonFault(scratch, path, line, &scanner, &diagnostic, err);
        if (parsed != .object) return fixtureFault(scratch, path, line, "each line must be a JSON object");
        const entry: Entry = .{ .object = parsed.object };
        const op_value = parsed.object.get("op") orelse return fixtureFault(scratch, path, line, "missing `op`");
        if (op_value != .string) return fixtureFault(scratch, path, line, "missing `op`");
        const op = std.meta.stringToEnum(Operation, op_value.string) orelse
            return fixtureFault(scratch, path, line, try std.fmt.allocPrint(scratch, "unknown op `{s}`", .{op_value.string}));
        var fields = parsed.object.iterator();
        while (fields.next()) |field| {
            const key = field.key_ptr.*;
            for (op.fields()) |allowed| {
                if (std.mem.eql(u8, key, allowed)) break;
            } else return fixtureFault(scratch, path, line, try std.fmt.allocPrint(scratch, "unknown field `{s}` for {s}", .{ key, @tagName(op) }));
            const binary = std.mem.eql(u8, key, "cdb") or std.mem.eql(u8, key, "data_out") or std.mem.eql(u8, key, "sense") or std.mem.eql(u8, key, "data");
            if (!binary) continue;
            const invalid = field.value_ptr.* != .string or invalid: {
                _ = entry.bytes(scratch, key) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    error.InvalidBase64 => break :invalid true,
                };
                break :invalid false;
            };
            if (invalid) return fixtureFault(scratch, path, line, try std.fmt.allocPrint(scratch, "`{s}` must be base64 text", .{key}));
        }
        if (match == null and op == request.tag() and try entry.matches(scratch, request)) match = entry;
    }
    const entry = match orelse {
        const label = switch (request) {
            .sg_io, .ata => blk: {
                const cmd = if (request == .sg_io) request.sg_io else request.ata.request;
                break :blk try std.fmt.allocPrint(scratch, "sg_io cdb [{s}] direction {s}", .{ try hex(scratch, cmd.cdb), @tagName(cmd.transfer) });
            },
            .nvme_admin => |cmd| try std.fmt.allocPrint(scratch, "nvme_admin opcode 0x{x:0>2} nsid {d} cdw10..15 [{d}, {d}, {d}, {d}, {d}, {d}] direction {s}", .{
                cmd.opcode, cmd.nsid, cmd.cdw[0], cmd.cdw[1], cmd.cdw[2], cmd.cdw[3], cmd.cdw[4], cmd.cdw[5], @tagName(cmd.transfer),
            }),
            .nvme_namespace_id => "nvme_namespace_id",
        };
        return failed("linux-storage-fake", try std.fmt.allocPrint(scratch, "{s}: no recorded response for {s}", .{ path, label }));
    };
    if (entry.optionalNumber("errno")) |errno| return .{ .host_error = .{
        .kind = if (request.tag() == .sg_io) "linux-sg-io" else "linux-nvme",
        .number = @bitCast(@as(u32, @truncate(errno))),
    } };
    return switch (request) {
        .nvme_namespace_id => .{ .nvme_namespace_id = @truncate(entry.number("nsid", 0)) },
        .sg_io => |cmd| .{ .sg_io = try scsiReply(scratch, entry, cmd.transfer) },
        .ata => |cmd| ataReply(scratch, cmd, try scsiReply(scratch, entry, cmd.request.transfer)),
        .nvme_admin => |cmd| blk: {
            const status: u32 = @truncate(entry.number("status", 0));
            const data = try entry.decoded(scratch, "data");
            if (cmd.require_complete and status != 0) {
                const more = if (status & 0x2000 != 0) ", more" else "";
                const no_retry = if (status & 0x4000 != 0) ", do not retry" else "";
                break :blk failed("linux-nvme", try std.fmt.allocPrint(scratch, "admin command 0x{x:0>2} failed: status 0x{x:0>4} (type {d}, code 0x{x:0>2}{s}{s})", .{ cmd.opcode, status, (status >> 8) & 7, status & 0xff, more, no_retry }));
            }
            if (cmd.require_complete and data.len != cmd.transfer.expected())
                break :blk failed("linux-nvme", try std.fmt.allocPrint(scratch, "admin command 0x{x:0>2} returned {d} of {d} data bytes", .{ cmd.opcode, data.len, cmd.transfer.expected() }));
            break :blk .{ .nvme_admin = .{ .status = status, .result = @truncate(entry.number("result", 0)), .data = data } };
        },
    };
}

fn scsiReply(scratch: std.mem.Allocator, entry: Entry, phase: Transfer) error{OutOfMemory}!ScsiReply {
    const data = try entry.decoded(scratch, "data");
    return .{
        .data = data,
        .sense = try entry.decoded(scratch, "sense"),
        .status = @truncate(entry.number("status", 0)),
        .host_status = @truncate(entry.number("host_status", 0)),
        .driver_status = @truncate(entry.number("driver_status", 0)),
        .resid = @truncate(entry.number("resid", phase.expected() -| data.len)),
    };
}

fn ataRegisters(sense: []const u8) ?AtaRegisters {
    if (sense.len < 8 or (sense[0] & 0x7f != 0x72 and sense[0] & 0x7f != 0x73)) return null;
    const limit = @min(sense.len, 8 + @as(usize, sense[7]));
    var offset: usize = 8;
    while (offset + 2 <= limit) {
        const size = sense[offset + 1];
        const end = offset + 2 + size;
        if (end > sense.len) return null;
        if (sense[offset] == 9 and size >= 12) {
            const body = sense[offset + 2 .. end];
            return .{ .@"error" = body[1], .sector_count = body[3], .lba_low = body[5], .lba_mid = body[7], .lba_high = body[9], .device = body[10], .status = body[11] };
        }
        offset = end;
    }
    return null;
}

fn ataReply(scratch: std.mem.Allocator, cmd: Ata, response: ScsiReply) error{OutOfMemory}!Response {
    const context = try std.fmt.allocPrint(scratch, "ATA command 0x{x:0>2}: scsi status 0x{x:0>2}, host status 0x{x:0>4}, driver status 0x{x:0>4}", .{ cmd.command, response.status, response.host_status, response.driver_status });
    if (response.host_status != 0)
        return failed("linux-ata", try std.fmt.allocPrint(scratch, "{s}: transport failure, sense [{s}]", .{ context, try hex(scratch, response.sense) }));
    if (response.status != 0 and response.status != 2)
        return failed("linux-ata", try std.fmt.allocPrint(scratch, "{s}: unexpected SCSI status, sense [{s}]", .{ context, try hex(scratch, response.sense) }));
    const registers = ataRegisters(response.sense) orelse
        return failed("linux-ata", try std.fmt.allocPrint(scratch, "{s}: no ATA status return descriptor in sense data [{s}]", .{ context, try hex(scratch, response.sense) }));
    if (registers.status & 0x21 != 0)
        return failed("linux-ata", try std.fmt.allocPrint(scratch, "{s}: device reported ATA status 0x{x:0>2}, error 0x{x:0>2}", .{ context, registers.status, registers.@"error" }));
    const expected = cmd.request.transfer.expected();
    if (response.data.len != expected)
        return failed("linux-ata", try std.fmt.allocPrint(scratch, "{s}: device returned {d} of {d} data bytes", .{ context, response.data.len, expected }));
    if (!cmd.smart_status) return .{ .ata = .{ .data = response.data, .sense = response.sense, .registers = registers } };
    const passed = if (registers.lba_mid == 0x4f and registers.lba_high == 0xc2)
        true
    else if (registers.lba_mid == 0xf4 and registers.lba_high == 0x2c)
        false
    else
        return failed("linux-ata", try std.fmt.allocPrint(scratch, "SMART RETURN STATUS reported an unknown signature: lba_mid 0x{x:0>2}, lba_high 0x{x:0>2}", .{ registers.lba_mid, registers.lba_high }));
    return .{ .smart_status = .{ .passed = passed, .registers = registers } };
}
