const std = @import("std");
const types = @import("types.zig");

pub const item_limit = 1_000_000;
pub const input_limit = 64 * 1024 * 1024;
pub const file_limit = 256 * 1024 * 1024;
pub const output_limit = 128 * 1024 * 1024;

pub const Format = enum {
    json, yaml, toml, ini, csv, tsv,

    pub fn sequences(format: Format) bool {
        return switch (format) {
            .json, .yaml, .csv, .tsv => true,
            .toml, .ini => false,
        };
    }
};

pub const Kind = enum {
    Syntax, Encoding, Schema, UnsupportedFormat, UnsupportedValue, Overflow, DuplicateKey, Limit, Options,

    pub fn facets(kind: Kind) []const []const u8 {
        return switch (kind) {
            .Syntax, .Encoding, .Schema, .Overflow, .DuplicateKey => &.{"InvalidData"},
            .Limit => &.{"CaptureLimit"},
            .UnsupportedFormat, .UnsupportedValue, .Options => &.{},
        };
    }
};

const error_fields = [_]struct { name: []const u8, ty: types.Type, optional: bool = false }{
    .{ .name = "message", .ty = .str },
    .{ .name = "format", .ty = .str },
    .{ .name = "input_path", .ty = .path, .optional = true },
    .{ .name = "line", .ty = .uint, .optional = true },
    .{ .name = "column", .ty = .uint, .optional = true },
    .{ .name = "offset", .ty = .uint, .optional = true },
    .{ .name = "value_path", .ty = .str, .optional = true },
};

pub fn errorType(table: *types.Table, arena: std.mem.Allocator) error{OutOfMemory}!types.Type {
    const fields = try arena.alloc(types.Field, error_fields.len);
    for (fields, error_fields) |*field, spec| field.* = .{
        .name = spec.name,
        .ty = if (spec.optional) try table.optional(arena, spec.ty) else spec.ty,
    };
    const kinds = comptime std.enums.values(Kind);
    const variants = try arena.alloc(types.ErrorVariant, kinds.len);
    for (variants, kinds) |*variant, kind| variant.* = .{ .name = @tagName(kind), .fields = fields, .facets = kind.facets() };
    return table.errorFamily(arena, .{ .module = null, .name = "CodecError", .variants = variants });
}

pub fn isErrorFamily(view: anytype, ty: types.Type) bool {
    const desc = view.desc(ty);
    return desc == .error_family and desc.error_family.module == null and std.mem.eql(u8, desc.error_family.name, "CodecError");
}

pub fn validErrorLayout(view: types.RuntimeView, family: types.ErrorFamily) bool {
    const kinds = comptime std.enums.values(Kind);
    if (family.variants.len != kinds.len) return false;
    for (family.variants, kinds) |variant, kind| {
        if (variant.implicit_message or !std.mem.eql(u8, variant.name, @tagName(kind)) or
            variant.fields.len != error_fields.len or variant.facets.len != kind.facets().len) return false;
        for (variant.facets, kind.facets()) |actual, expected| if (!std.mem.eql(u8, actual, expected)) return false;
        for (variant.fields, error_fields) |field, spec| {
            if (!std.mem.eql(u8, field.name, spec.name) or view.isOptional(field.ty) != spec.optional or view.present(field.ty) != spec.ty) return false;
        }
    }
    return true;
}

pub const Location = struct {
    line: ?usize = null,
    column: ?usize = null,
    offset: ?usize = null,
    item: ?usize = null,
    value_path: ?[]const u8 = null,
};

pub const Frame = struct {
    bytes: []const u8,
    line: usize,
    column: usize,
    offset: usize,

    pub fn location(self: Frame, within: usize, item: usize) Location {
        var line = self.line;
        var column = self.column;
        for (self.bytes[0..within]) |byte| advance(&line, &column, byte);
        return .{ .line = line, .column = column, .offset = self.offset + within, .item = item };
    }
};

fn advance(line: *usize, column: *usize, byte: u8) void {
    if (byte == '\n') {
        line.* += 1;
        column.* = 1;
    } else if (byte & 0xc0 != 0x80) {
        column.* += 1;
    }
}

pub const Frames = struct {
    const Quote = enum { start, unquoted, quoted, after_quote };

    offset: usize = 0,
    line: usize = 1,
    column: usize = 1,

    pub fn next(self: *Frames, reader: *std.Io.Reader, arena: std.mem.Allocator, format: Format) (std.mem.Allocator.Error || error{ ReadFailed, Limit })!?Frame {
        if (reader.buffer.len == 0) return null;
        const bom = "\xef\xbb\xbf";
        if (self.offset == 0 and format != .json and reader.buffer.len >= bom.len) {
            const prefix = reader.peek(bom.len) catch |err| switch (err) {
                error.EndOfStream => "",
                error.ReadFailed => return error.ReadFailed,
            };
            if (std.mem.eql(u8, prefix, bom)) {
                reader.toss(bom.len);
                self.offset += bom.len;
                self.column += 1;
            }
        }
        var text: std.ArrayList(u8) = .empty;
        while (true) {
            const line = self.line;
            const column = self.column;
            const offset = self.offset;
            text.clearRetainingCapacity();
            var quote: Quote = .start;
            while (true) {
                const byte = reader.takeByte() catch |err| switch (err) {
                    error.EndOfStream => {
                        if (text.items.len == 0) return null;
                        break;
                    },
                    error.ReadFailed => return error.ReadFailed,
                };
                self.offset += 1;
                if (self.offset > file_limit) return error.Limit;
                advance(&self.line, &self.column, byte);
                if ((byte == '\n' or (byte == '\r' and format != .json)) and quote != .quoted) {
                    if (byte == '\r' and (reader.peekByte() catch |err| switch (err) {
                        error.EndOfStream => 0,
                        error.ReadFailed => return error.ReadFailed,
                    }) == '\n') {
                        reader.toss(1);
                        advance(&self.line, &self.column, '\n');
                        self.offset += 1;
                        if (self.offset > file_limit) return error.Limit;
                    }
                    break;
                }
                if (text.items.len == input_limit) return error.Limit;
                try text.append(arena, byte);
                if (format == .csv) quote = switch (quote) {
                    .start => if (byte == '"') .quoted else if (byte == ',') .start else .unquoted,
                    .unquoted => if (byte == ',') .start else .unquoted,
                    .quoted => if (byte == '"') .after_quote else .quoted,
                    .after_quote => if (byte == '"') .quoted else if (byte == ',') .start else .unquoted,
                };
            }
            if (text.items.len == 0) continue;
            if (format == .json and std.mem.trim(u8, text.items, " \t\r").len == 0) continue;
            return .{ .bytes = text.items, .line = line, .column = column, .offset = offset };
        }
    }
};
