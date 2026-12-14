const std = @import("std");
const compress = @import("compress");
const source = @import("source.zig");
const module = @import("sys").linux.module;
const Allocator = std.mem.Allocator;

pub const Metadata = struct {
    path: []const u8,
    name: []const u8,
    fields: []module.Field,

    pub fn first(self: Metadata, key: []const u8) []const u8 {
        return module.lookup(self.fields, key) orelse "";
    }
};

pub const Outcome = union(enum) {
    metadata: Metadata,
    io_error: anyerror,
    invalid: []const u8,
};

pub fn lookup(gpa: Allocator, io: std.Io, root: []const u8, name: []const u8) Allocator.Error!Outcome {
    const wanted = try normalize(gpa, name);
    const dir = std.Io.Dir.cwd().openDir(io, root, .{ .iterate = true }) catch |err| return ioError(err);
    defer dir.close(io);
    var walker = try dir.walk(gpa);
    defer walker.deinit();
    var selected: ?Metadata = null;
    var selected_order: []const u8 = "";
    while (walker.next(io) catch |err| return ioError(err)) |entry| {
        if (entry.kind == .directory or !isModulePath(entry.path)) continue;
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const scratch = arena.allocator();
        const relative = try source.lossyUtf8(scratch, entry.path);
        for (relative) |*byte| if (byte.* == '\\') { byte.* = '/'; };
        const path = try std.fs.path.join(scratch, &.{ root, entry.path });
        const metadata = switch (try readFields(scratch, io, path)) {
            .metadata => |metadata| metadata,
            else => |other| return other,
        };
        const current_name = try normalize(scratch, relative);
        if (std.mem.eql(u8, current_name, wanted) and (selected == null or std.mem.order(u8, relative, selected_order) == .gt)) {
            selected_order = try gpa.dupe(u8, relative);
            const fields = try gpa.dupe(module.Field, metadata.fields);
            for (fields) |*field| {
                field.key = try gpa.dupe(u8, field.key);
                field.value = try gpa.dupe(u8, field.value);
            }
            selected = .{ .path = try gpa.dupe(u8, path), .name = wanted, .fields = fields };
        }
    }
    return if (selected) |metadata| .{ .metadata = metadata } else .{ .invalid = "module not found" };
}

pub fn byPath(gpa: Allocator, io: std.Io, path: []const u8) Allocator.Error!Outcome {
    const result = try readFields(gpa, io, path);
    return switch (result) {
        .metadata => |metadata| .{ .metadata = .{ .path = path, .name = try normalize(gpa, std.fs.path.basename(path)), .fields = metadata.fields } },
        else => result,
    };
}

fn ioError(err: anyerror) Allocator.Error!Outcome {
    return if (err == error.OutOfMemory) error.OutOfMemory else .{ .io_error = err };
}

fn isModulePath(path: []const u8) bool {
    for (module.module_extensions) |extension| if (std.mem.endsWith(u8, path, extension)) return true;
    return false;
}

fn normalize(gpa: Allocator, spelling: []const u8) Allocator.Error![]const u8 {
    const stem = for (module.module_extensions) |extension| {
        if (std.mem.endsWith(u8, spelling, extension)) break spelling[0 .. spelling.len - extension.len];
    } else spelling;
    var components = std.mem.tokenizeScalar(u8, stem, '/');
    var leaf: []const u8 = "";
    while (components.next()) |component| {
        if (!std.mem.eql(u8, component, ".")) leaf = component;
    }
    const normalized = try gpa.dupe(u8, if (leaf.len == 0) stem else leaf);
    for (normalized) |*byte| if (byte.* == '-') { byte.* = '_'; };
    if (std.unicode.utf8ValidateSlice(normalized)) return normalized;
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    const w = &out.writer;
    w.writeAll("b\"") catch return error.OutOfMemory;
    for (normalized) |byte| {
        const written = switch (byte) {
            '\\' => w.writeAll("\\\\"),
            '"' => w.writeAll("\\\""),
            '\n' => w.writeAll("\\n"),
            '\r' => w.writeAll("\\r"),
            '\t' => w.writeAll("\\t"),
            0x20...0x21, 0x23...0x5b, 0x5d...0x7e => w.writeByte(byte),
            else => w.print("\\x{x:0>2}", .{byte}),
        };
        written catch return error.OutOfMemory;
    }
    w.writeByte('"') catch return error.OutOfMemory;
    return out.toOwnedSlice();
}

fn readFields(gpa: Allocator, io: std.Io, path: []const u8) Allocator.Error!Outcome {
    const raw = std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .unlimited) catch |err| return ioError(err);
    var input: std.Io.Reader = .fixed(raw);
    var output: std.Io.Writer.Allocating = .init(gpa);
    defer output.deinit();
    const gzip = std.mem.endsWith(u8, path, ".gz");
    const bzip2 = std.mem.endsWith(u8, path, ".bz2");
    const xz = std.mem.endsWith(u8, path, ".xz");
    if (gzip) {
        _ = compress.gzip.Reader.streamAll(&input, &output.writer) catch |err| return switch (err) {
            error.WriteFailed => error.OutOfMemory,
            error.ReadFailed => .{ .invalid = "corrupt deflate stream" },
        };
    } else if (bzip2) {
        compress.bzip2.Reader.streamAll(gpa, &input, &output.writer, .{}) catch |err| return switch (err) {
            error.OutOfMemory, error.WriteFailed => error.OutOfMemory,
            error.UnexpectedEof => .{ .invalid = "decompression not finished but EOF reached" },
            error.InvalidMagic => .{ .invalid = "bz2 header missing" },
            else => .{ .invalid = "corrupt bzip2 stream" },
        };
    } else if (xz) {
        const buffer = try gpa.alloc(u8, 64 * 1024);
        const workspace = 1 << 30;
        var reader: compress.xz.Decompress.Reader = .init(gpa, &input, buffer, workspace, .{ .max_workspace = workspace });
        defer reader.deinit();
        _ = reader.interface.streamRemaining(&output.writer) catch |err| return switch (err) {
            error.WriteFailed => error.OutOfMemory,
            error.ReadFailed => blk: {
                if (reader.err()) |failure| {
                    if (failure == error.OutOfMemory) return error.OutOfMemory;
                }
                break :blk .{ .invalid = "corrupt xz stream" };
            },
        };
    }
    const encoded = if (gzip or bzip2 or xz) try output.toOwnedSlice() else raw;
    var elf: Elf = .{ .data = encoded };
    const data = elf.modinfo() catch return .{ .invalid = elf.message };
    var fields: std.ArrayList(module.Field) = .empty;
    var chunks = std.mem.tokenizeScalar(u8, data, 0);
    while (chunks.next()) |chunk| {
        if (!std.unicode.utf8ValidateSlice(chunk)) return .{ .invalid = "modinfo field is not UTF-8" };
        const equals = std.mem.indexOfScalar(u8, chunk, '=') orelse return .{ .invalid = "modinfo field has no value" };
        const key = chunk[0..equals];
        if (key.len == 0) return .{ .invalid = "modinfo field name is invalid" };
        for (key) |byte| if (!std.ascii.isAlphanumeric(byte) and byte != '_') return .{ .invalid = "modinfo field name is invalid" };
        try fields.append(gpa, .{ .key = key, .value = chunk[equals + 1 ..] });
    }
    return .{ .metadata = .{ .path = path, .name = "", .fields = fields.items } };
}

const Elf = struct {
    data: []const u8,
    endian: std.builtin.Endian = .little,
    message: []const u8 = "",

    fn fail(self: *Elf, message: []const u8) error{InvalidElf} {
        self.message = message;
        return error.InvalidElf;
    }

    fn add(self: *Elf, offset: usize, increment: usize) error{InvalidElf}!usize {
        return std.math.add(usize, offset, increment) catch self.fail("ELF offset overflow");
    }

    fn number(self: *Elf, offset: usize, width: usize) error{InvalidElf}!usize {
        const end = try self.add(offset, width);
        if (end > self.data.len) return self.fail("truncated ELF image");
        const data = self.data[offset..];
        const value: u64 = switch (width) {
            2 => std.mem.readInt(u16, data[0..2], self.endian),
            4 => std.mem.readInt(u32, data[0..4], self.endian),
            8 => std.mem.readInt(u64, data[0..8], self.endian),
            else => unreachable,
        };
        return std.math.cast(usize, value) orelse self.fail("ELF offset is outside the host range");
    }

    fn section(self: *Elf, header: usize, width: usize) error{InvalidElf}![]const u8 {
        const offset = try self.number(header + (if (width == 8) @as(usize, 24) else 16), width);
        const size = try self.number(header + (if (width == 8) @as(usize, 32) else 20), width);
        const end = std.math.add(usize, offset, size) catch return self.fail("ELF section overflow");
        if (end > self.data.len) return self.fail("truncated ELF section");
        return self.data[offset..end];
    }

    fn modinfo(self: *Elf) error{InvalidElf}![]const u8 {
        const data = self.data;
        if (!std.mem.startsWith(u8, data, "\x7fELF") or data.len < 7 or data[6] != 1) return self.fail("module is not an ELF image");
        self.endian = switch (data[5]) {
            1 => .little, 2 => .big, else => return self.fail("invalid ELF byte order"),
        };
        const wide = switch (data[4]) {
            1 => false, 2 => true, else => return self.fail("invalid ELF class"),
        };
        const width: usize = if (wide) 8 else 4;
        const table = try self.number(if (wide) 40 else 32, width);
        const stride = try self.number(if (wide) 58 else 46, 2);
        var count = try self.number(if (wide) 60 else 48, 2);
        var names_index = try self.number(if (wide) 62 else 50, 2);
        if (table == 0) return self.fail("module has no ELF section table");
        if (stride < (if (wide) @as(usize, 64) else 40)) return self.fail("ELF section header is too small");
        if (count == 0) count = try self.number(try self.add(table, if (wide) 32 else 20), width);
        if (names_index == 0xffff) names_index = try self.number(try self.add(table, if (wide) 40 else 24), 4);
        const size = std.math.mul(usize, stride, count) catch return self.fail("ELF section table overflow");
        const end = std.math.add(usize, table, size) catch return self.fail("ELF section table overflow");
        if (end > data.len or names_index >= count) return self.fail("invalid ELF section table");
        const names = try self.section(table + names_index * stride, width);
        for (0..count) |index| {
            const header = table + index * stride;
            const at = try self.number(header, 4);
            if (at > names.len) return self.fail("invalid ELF section name");
            const stop = std.mem.indexOfScalar(u8, names[at..], 0) orelse return self.fail("unterminated ELF section name");
            if (std.mem.eql(u8, names[at..][0..stop], ".modinfo")) return self.section(header, width);
        }
        return self.fail("module has no .modinfo section");
    }
};
