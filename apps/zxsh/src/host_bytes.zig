const std = @import("std");

const Format = enum { canonical, hex_u8, octal_u8 };

fn parseFormat(text: []const u8) ?Format {
    if (std.mem.eql(u8, text, "canonical")) return .canonical;
    if (std.mem.eql(u8, text, "hex-u8")) return .hex_u8;
    if (std.mem.eql(u8, text, "octal-u8")) return .octal_u8;
    return null;
}

pub fn dump(gpa: std.mem.Allocator, data: []const u8, format_text: []const u8) error{ OutOfMemory, InvalidFormat }![]u8 {
    const format = parseFormat(format_text) orelse return error.InvalidFormat;
    return switch (format) {
        .canonical => canonicalDump(gpa, data),
        .hex_u8 => radixDump(gpa, data, 16),
        .octal_u8 => radixDump(gpa, data, 8),
    };
}

fn canonicalDump(gpa: std.mem.Allocator, data: []const u8) error{OutOfMemory}![]u8 {
    var output: std.Io.Writer.Allocating = .init(gpa);
    defer output.deinit();
    const w = &output.writer;
    var offset: usize = 0;
    while (offset < data.len) : (offset += 16) {
        const end = @min(offset + 16, data.len);
        w.print("{x:0>8}  ", .{offset}) catch return error.OutOfMemory;
        for (0..16) |column| {
            if (column == 8) w.writeByte(' ') catch return error.OutOfMemory;
            if (offset + column < end) {
                w.print("{x:0>2} ", .{data[offset + column]}) catch return error.OutOfMemory;
            } else {
                w.writeAll("   ") catch return error.OutOfMemory;
            }
        }
        w.writeAll(" |") catch return error.OutOfMemory;
        for (data[offset..end]) |byte| {
            const printable = byte == ' ' or std.ascii.isPrint(byte);
            w.writeByte(if (printable) byte else '.') catch return error.OutOfMemory;
        }
        w.writeAll("|\n") catch return error.OutOfMemory;
    }
    w.print("{x:0>8}", .{data.len}) catch return error.OutOfMemory;
    return output.toOwnedSlice();
}

fn radixDump(gpa: std.mem.Allocator, data: []const u8, radix: u8) error{OutOfMemory}![]u8 {
    var output: std.Io.Writer.Allocating = .init(gpa);
    defer output.deinit();
    const w = &output.writer;
    if (data.len == 0) {
        w.writeAll("0000000") catch return error.OutOfMemory;
        return output.toOwnedSlice();
    }
    var offset: usize = 0;
    while (offset < data.len) : (offset += 16) {
        if (offset != 0) w.writeByte('\n') catch return error.OutOfMemory;
        w.print("{o:0>7}", .{offset}) catch return error.OutOfMemory;
        for (data[offset..@min(offset + 16, data.len)]) |byte| {
            if (radix == 16) {
                w.print(" {x:0>2}", .{byte}) catch return error.OutOfMemory;
            } else {
                w.print(" {o:0>3}", .{byte}) catch return error.OutOfMemory;
            }
        }
    }
    return output.toOwnedSlice();
}

test "dump formats byte data like XSH" {
    const gpa = std.testing.allocator;
    const canonical = try dump(gpa, "a\tb", "canonical");
    defer gpa.free(canonical);
    try std.testing.expectEqualStrings("00000000  61 09 62                                          |a.b|\n00000003", canonical);
    const hex = try dump(gpa, "hello", "hex-u8");
    defer gpa.free(hex);
    try std.testing.expectEqualStrings("0000000 68 65 6c 6c 6f", hex);
    const octal = try dump(gpa, "hello", "octal-u8");
    defer gpa.free(octal);
    try std.testing.expectEqualStrings("0000000 150 145 154 154 157", octal);
    try std.testing.expectError(error.InvalidFormat, dump(gpa, "x", "nope"));
}
