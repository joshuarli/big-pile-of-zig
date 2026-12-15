const std = @import("std");

pub const Encoding = enum { base32, base64 };

pub const FailureKind = enum { length, symbol, padding, trailing };

pub const Failure = struct { kind: FailureKind, position: usize };

pub const Result = union(enum) {
    ok: []u8,
    failure: Failure,
};

pub const max_message_len = 96;

const invalid_symbol = 128;
const padding_symbol = 130;

const base32_values = values("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567", true);
const base64_values = values("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/", false);

const Length = union(enum) {
    ok: usize,
    failure: usize,
};

const Padding = union(enum) {
    ok: usize,
    failure: usize,
};

const Partial = struct {
    read: usize,
    failure: Failure,
};

const BaseDecode = union(enum) {
    ok,
    partial: Partial,
};

pub fn decode(allocator: std.mem.Allocator, encoding: Encoding, input: []const u8) std.mem.Allocator.Error!Result {
    return switch (encoding) {
        .base32 => decodeEncoded(allocator, input, 5, base32_values),
        .base64 => decodeEncoded(allocator, input, 6, base64_values),
    };
}

pub fn message(buffer: []u8, encoding: Encoding, failure: Failure) []const u8 {
    const kind = switch (failure.kind) {
        .length => "invalid length",
        .symbol => "invalid symbol",
        .padding => "invalid padding length",
        .trailing => "non-zero trailing bits",
    };
    return std.fmt.bufPrint(buffer, "invalid {s}: {s} at {d}", .{ @tagName(encoding), kind, failure.position }) catch unreachable;
}

fn values(comptime alphabet: []const u8, comptime fold_lowercase: bool) [256]u8 {
    var table: [256]u8 = @splat(invalid_symbol);
    for (alphabet, 0..) |symbol, value| {
        table[symbol] = @intCast(value);
        if (fold_lowercase and symbol >= 'A' and symbol <= 'Z') table[symbol + 32] = @intCast(value);
    }
    table['='] = padding_symbol;
    return table;
}

fn decodeEncoded(allocator: std.mem.Allocator, input: []const u8, comptime bit: usize, table: [256]u8) std.mem.Allocator.Error!Result {
    var filtered: std.ArrayList(u8) = .empty;
    defer filtered.deinit(allocator);
    try filtered.ensureTotalCapacity(allocator, input.len);
    for (input) |byte| {
        if (!asciiWhitespace(byte)) filtered.appendAssumeCapacity(byte);
    }
    const data = filtered.items;
    const padded = std.mem.indexOfScalar(u8, data, '=') != null;
    const length = if (padded) paddedLength(bit, data.len) else unpaddedLength(bit, data.len);
    const capacity = switch (length) {
        .ok => |size| size,
        .failure => |position| return .{ .failure = .{ .kind = .length, .position = position } },
    };
    var output: std.ArrayList(u8) = .empty;
    defer output.deinit(allocator);
    try output.ensureTotalCapacity(allocator, capacity);
    if (padded) return decodePadded(bit, table, data, &output, allocator);
    return decodeUnpadded(bit, table, data, &output, allocator);
}

fn decodeUnpadded(comptime bit: usize, table: [256]u8, input: []const u8, output: *std.ArrayList(u8), allocator: std.mem.Allocator) std.mem.Allocator.Error!Result {
    return switch (decodeBase(bit, table, input, output)) {
        .ok => .{ .ok = try output.toOwnedSlice(allocator) },
        .partial => |partial| .{ .failure = partial.failure },
    };
}

fn decodePadded(comptime bit: usize, table: [256]u8, input: []const u8, output: *std.ArrayList(u8), allocator: std.mem.Allocator) std.mem.Allocator.Error!Result {
    var input_position: usize = 0;
    while (input_position < input.len) {
        switch (decodeBase(bit, table, input[input_position..], output)) {
            .ok => break,
            .partial => |partial| input_position += partial.read,
        }
        const quantum = input[input_position..][0..symbolsPerQuantum(bit)];
        const data_len = switch (checkPadding(bit, table, quantum)) {
            .ok => |len| len,
            .failure => |position| return .{ .failure = .{ .kind = .padding, .position = input_position + position } },
        };
        switch (decodeBase(bit, table, input[input_position..][0..data_len], output)) {
            .ok => {},
            .partial => |partial| return .{ .failure = .{ .kind = partial.failure.kind, .position = input_position + partial.failure.position } },
        }
        input_position += symbolsPerQuantum(bit);
    }
    return .{ .ok = try output.toOwnedSlice(allocator) };
}

fn decodeBase(comptime bit: usize, table: [256]u8, input: []const u8, output: *std.ArrayList(u8)) BaseDecode {
    if (decodeMut(bit, table, input, output)) |position| {
        return .{ .partial = makePartial(bit, position, .symbol) };
    }
    if (!trailingZero(bit, table, input)) {
        return .{ .partial = makePartial(bit, input.len - 1, .trailing) };
    }
    return .ok;
}

fn makePartial(comptime bit: usize, position: usize, kind: FailureKind) Partial {
    const quantum = position / symbolsPerQuantum(bit);
    return .{
        .read = quantum * symbolsPerQuantum(bit),
        .failure = .{ .kind = kind, .position = position },
    };
}

fn decodeMut(comptime bit: usize, table: [256]u8, input: []const u8, output: *std.ArrayList(u8)) ?usize {
    const width = symbolsPerQuantum(bit);
    const full = input.len / width;
    for (0..full) |index| {
        if (decodeBlock(bit, table, input[index * width ..][0..width], output)) |position| return index * width + position;
    }
    if (decodeBlock(bit, table, input[full * width ..], output)) |position| return full * width + position;
    return null;
}

fn decodeBlock(comptime bit: usize, table: [256]u8, input: []const u8, output: *std.ArrayList(u8)) ?usize {
    var block: u64 = 0;
    for (input, 0..) |byte, index| {
        const value = table[byte];
        if (value >= @as(u8, 1) << @intCast(bit)) return index;
        block |= @as(u64, value) << @intCast(bit * (symbolsPerQuantum(bit) - 1 - index));
    }
    const size = bit * input.len / 8;
    for (0..size) |index| {
        output.appendAssumeCapacity(@intCast((block >> @intCast(8 * (bytesPerQuantum(bit) - 1 - index))) & 0xff));
    }
    return null;
}

fn trailingZero(comptime bit: usize, table: [256]u8, input: []const u8) bool {
    const trail = bit * (input.len % 8) % 8;
    if (trail == 0) return true;
    const mask = (@as(u8, 1) << @intCast(trail)) - 1;
    return table[input[input.len - 1]] & mask == 0;
}

fn checkPadding(comptime bit: usize, table: [256]u8, input: []const u8) Padding {
    var count: usize = 0;
    while (count < input.len and table[input[input.len - 1 - count]] == padding_symbol) count += 1;
    const len = input.len - count;
    if (!(len > 0 and bit * len % 8 < bit)) return .{ .failure = len };
    return .{ .ok = len };
}

fn paddedLength(comptime bit: usize, len: usize) Length {
    const valid = len / symbolsPerQuantum(bit) * symbolsPerQuantum(bit);
    if (valid != len) return .{ .failure = valid };
    return .{ .ok = len / symbolsPerQuantum(bit) * bytesPerQuantum(bit) };
}

fn unpaddedLength(comptime bit: usize, len: usize) Length {
    const trail = bit * (len % 8) % 8;
    const valid = len - trail / bit;
    if (valid != len) return .{ .failure = valid };
    return .{ .ok = len / 8 * bit + bit * (len % 8) / 8 };
}

fn bytesPerQuantum(comptime bit: usize) usize {
    return switch (bit) {
        5 => 5,
        6 => 3,
        else => unreachable,
    };
}

fn symbolsPerQuantum(comptime bit: usize) usize {
    return bytesPerQuantum(bit) * 8 / bit;
}

fn asciiWhitespace(byte: u8) bool {
    return byte == ' ' or byte == '\t' or byte == '\n' or byte == '\r' or byte == 0x0c;
}

test "base64 decoding matches data-encoding behavior" {
    const allocator = std.testing.allocator;
    try expectDecode(allocator, .base64, "", "");
    try expectDecode(allocator, .base64, "aGVsbG8=", "hello");
    try expectDecode(allocator, .base64, "aGVsbA==byB3b3JsZA==", "hello world");
    try expectFailure(allocator, .base64, "a===", .{ .kind = .padding, .position = 1 });
    try expectFailure(allocator, .base64, "aG==", .{ .kind = .trailing, .position = 1 });
    try expectFailure(allocator, .base64, "aGVsbG8=aGk", .{ .kind = .length, .position = 8 });
    try expectFailure(allocator, .base64, "aGk==aGk", .{ .kind = .symbol, .position = 4 });
}

test "base32 decoding filters whitespace and folds lowercase" {
    const allocator = std.testing.allocator;
    try expectDecode(allocator, .base32, "", "");
    try expectDecode(allocator, .base32, "mf rg\tgz\ndf", "abcde");
    try expectDecode(allocator, .base32, "MY======", "f");
    try expectDecode(allocator, .base32, "NBUQ====EE======", "hi!");
    try expectFailure(allocator, .base32, "MZX", .{ .kind = .length, .position = 2 });
    try expectFailure(allocator, .base32, "!!!!", .{ .kind = .symbol, .position = 0 });
    try expectFailure(allocator, .base32, "M=======", .{ .kind = .padding, .position = 1 });
    try expectFailure(allocator, .base32, "MB", .{ .kind = .trailing, .position = 1 });
}

test "decode releases partial allocations" {
    for (0..6) |index| {
        var failing: std.testing.FailingAllocator = .init(std.testing.allocator, .{ .fail_index = index });
        const gpa = failing.allocator();
        const decoded = decode(gpa, .base64, "aGVsbA==byB3b3JsZA==") catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        switch (decoded) {
            .ok => |bytes| gpa.free(bytes),
            .failure => return error.TestUnexpectedResult,
        }
    }
}

fn expectDecode(allocator: std.mem.Allocator, encoding: Encoding, input: []const u8, expected: []const u8) !void {
    const decoded = try decode(allocator, encoding, input);
    switch (decoded) {
        .ok => |bytes| {
            defer allocator.free(bytes);
            try std.testing.expectEqualStrings(expected, bytes);
        },
        .failure => return error.TestUnexpectedResult,
    }
}

fn expectFailure(allocator: std.mem.Allocator, encoding: Encoding, input: []const u8, expected: Failure) !void {
    const decoded = try decode(allocator, encoding, input);
    switch (decoded) {
        .ok => |bytes| {
            defer allocator.free(bytes);
            return error.TestUnexpectedResult;
        },
        .failure => |failure| try std.testing.expectEqual(expected, failure),
    }
}
