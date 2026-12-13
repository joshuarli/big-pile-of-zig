const std = @import("std");
const Allocator = std.mem.Allocator;

pub const DynamicTag = struct { tag: []const u8, value: i64 };
pub const Info = struct {
    class: []const u8 = "",
    endian: []const u8 = "",
    machine: []const u8 = "",
    os_abi: []const u8 = "",
    kind: []const u8 = "not-elf",
    interpreter: []const u8 = "",
    soname: []const u8 = "",
    needed: std.ArrayList([]const u8) = .empty,
    rpath: []const u8 = "",
    runpath: []const u8 = "",
    flags: std.ArrayList([]const u8) = .empty,
    dynamic_tags: std.ArrayList(DynamicTag) = .empty,
};
pub const Outcome = union(enum) { info: Info, malformed: []const u8 };
const Program = struct { kind: u32, offset: u64, vaddr: u64, size: u64 };
const Section = struct { kind: u32, offset: u64, size: u64, link: u32, entry_size: u64 };
const Entry = struct { tag: i64, value: u64 };

const Reader = struct {
    data: []const u8,
    endian: std.builtin.Endian,
    message: []const u8 = "truncated ELF data",

    fn range(self: *Reader, offset: u64, size: u64) error{Malformed}![]const u8 {
        const start = std.math.cast(usize, offset) orelse { self.message = "ELF offset overflow"; return error.Malformed; };
        const length = std.math.cast(usize, size) orelse { self.message = "ELF size overflow"; return error.Malformed; };
        const end = std.math.add(usize, start, length) catch return error.Malformed;
        if (end > self.data.len) return error.Malformed;
        return self.data[start..end];
    }

    fn number(self: *Reader, comptime T: type, offset: u64) error{Malformed}!T {
        const bytes = try self.range(offset, @sizeOf(T));
        return std.mem.readInt(T, bytes[0..@sizeOf(T)], self.endian);
    }

    fn string(self: *Reader, bytes: []const u8, offset: u64) error{Malformed}![]const u8 {
        const at = std.math.cast(usize, offset) orelse { self.message = "string table offset overflow"; return error.Malformed; };
        if (at >= bytes.len) { self.message = "string table offset is out of range"; return error.Malformed; }
        const end = if (std.mem.indexOfScalar(u8, bytes[at..], 0)) |n| at + n else bytes.len;
        const text = bytes[at..end];
        if (!std.unicode.utf8ValidateSlice(text)) { self.message = "ELF string is not valid UTF-8"; return error.Malformed; }
        return text;
    }
};

fn tableOffset(r: *Reader, base: u64, size: u16, index: u16) error{Malformed}!u64 {
    return std.math.add(u64, base, @as(u64, size) * index) catch { r.message = "ELF table offset overflow"; return error.Malformed; };
}

fn tagName(tag: i64) []const u8 {
    return switch (tag) {
        1 => "DT_NEEDED", 2 => "DT_PLTRELSZ", 3 => "DT_PLTGOT", 4 => "DT_HASH", 5 => "DT_STRTAB", 6 => "DT_SYMTAB", 7 => "DT_RELA", 8 => "DT_RELASZ", 9 => "DT_RELAENT", 10 => "DT_STRSZ", 11 => "DT_SYMENT", 12 => "DT_INIT", 13 => "DT_FINI", 14 => "DT_SONAME", 15 => "DT_RPATH", 16 => "DT_SYMBOLIC", 17 => "DT_REL", 18 => "DT_RELSZ", 19 => "DT_RELENT", 20 => "DT_PLTREL", 21 => "DT_DEBUG", 22 => "DT_TEXTREL", 23 => "DT_JMPREL", 24 => "DT_BIND_NOW", 25 => "DT_INIT_ARRAY", 26 => "DT_FINI_ARRAY", 27 => "DT_INIT_ARRAYSZ", 28 => "DT_FINI_ARRAYSZ", 29 => "DT_RUNPATH", 30 => "DT_FLAGS", 32 => "DT_PREINIT_ARRAY", 33 => "DT_PREINIT_ARRAYSZ",
        0x6000000f => "DT_ANDROID_REL", 0x60000010 => "DT_ANDROID_RELSZ", 0x60000011 => "DT_ANDROID_RELA", 0x60000012 => "DT_ANDROID_RELASZ", 0x6ffffef5 => "DT_GNU_HASH", 0x6fffffef => "DT_GNU_PRELINKED", 0x6ffffff0 => "DT_GNU_CONFLICTSZ", 0x6ffffff9 => "DT_RELACOUNT", 0x6ffffffa => "DT_RELCOUNT", 0x6ffffffb => "DT_FLAGS_1", 0x6ffffffc => "DT_VERDEF", 0x6ffffffd => "DT_VERDEFNUM", 0x6ffffffe => "DT_VERNEED", 0x6fffffff => "DT_VERNEEDNUM", 0x6ffffff1...0x6ffffff8 => "DT_GNU", else => "DT_UNKNOWN",
    };
}

fn readInfo(arena: Allocator, r: *Reader) (Allocator.Error || error{Malformed})!Info {
    const data = r.data;
    if (data.len < 4 or !std.mem.eql(u8, data[0..4], "\x7fELF")) return .{};
    if (data.len < 16) { r.message = "truncated ELF ident"; return error.Malformed; }
    const wide = switch (data[4]) { 1 => false, 2 => true, else => { r.message = "unsupported ELF class"; return error.Malformed; } };
    r.endian = switch (data[5]) { 1 => .little, 2 => .big, else => { r.message = "unsupported ELF endian"; return error.Malformed; } };
    _ = try r.range(0, if (wide) 64 else 52);
    const file_type = try r.number(u16, 16);
    const machine = try r.number(u16, 18);
    const header_flags = try r.number(u32, if (wide) 48 else 36);
    const phoff = if (wide) try r.number(u64, 32) else try r.number(u32, 28);
    const shoff = if (wide) try r.number(u64, 40) else try r.number(u32, 32);
    const ph_size = try r.number(u16, if (wide) 54 else 42);
    const ph_count = try r.number(u16, if (wide) 56 else 44);
    const sh_size = try r.number(u16, if (wide) 58 else 46);
    const sh_count = try r.number(u16, if (wide) 60 else 48);
    var info: Info = .{
        .class = if (wide) "ELF64" else "ELF32",
        .endian = if (r.endian == .little) "little" else "big",
        .kind = switch (file_type) { 0 => "none", 1 => "relocatable", 2 => "executable", 3 => "shared", 4 => "core", else => "unknown" },
        .machine = switch (machine) { 3 => "i386", 8 => "mips", 20 => "powerpc", 21 => "powerpc64", 40 => "arm", 50 => "ia64", 62 => "x86_64", 183 => "aarch64", 243 => "riscv", else => "unknown" },
        .os_abi = switch (data[7]) { 0 => "sysv", 1 => "hpux", 2 => "netbsd", 3 => "linux", 6 => "solaris", 7 => "aix", 8 => "irix", 9 => "freebsd", 12 => "openbsd", 64 => "arm-eabi", 97 => "arm", else => "unknown" },
    };
    if (header_flags != 0) try info.flags.append(arena, try std.fmt.allocPrint(arena, "e_flags=0x{x}", .{header_flags}));
    var programs: std.ArrayList(Program) = .empty;
    if (phoff != 0 and ph_count != 0) {
        if (ph_size < (if (wide) @as(u16, 56) else 32)) { r.message = "program header entry is too small"; return error.Malformed; }
        for (0..ph_count) |index| {
            const base = try tableOffset(r, phoff, ph_size, @intCast(index));
            _ = try r.range(base, if (wide) 56 else 32);
            try programs.append(arena, .{ .kind = try r.number(u32, base), .offset = if (wide) try r.number(u64, base + 8) else try r.number(u32, base + 4), .vaddr = if (wide) try r.number(u64, base + 16) else try r.number(u32, base + 8), .size = if (wide) try r.number(u64, base + 32) else try r.number(u32, base + 16) });
        }
    }
    var sections: std.ArrayList(Section) = .empty;
    if (shoff != 0 and sh_count != 0) {
        if (sh_size < (if (wide) @as(u16, 64) else 40)) { r.message = "section header entry is too small"; return error.Malformed; }
        for (0..sh_count) |index| {
            const base = try tableOffset(r, shoff, sh_size, @intCast(index));
            _ = try r.range(base, if (wide) 64 else 40);
            try sections.append(arena, .{ .kind = try r.number(u32, base + 4), .offset = if (wide) try r.number(u64, base + 24) else try r.number(u32, base + 16), .size = if (wide) try r.number(u64, base + 32) else try r.number(u32, base + 20), .link = try r.number(u32, base + if (wide) @as(u64, 40) else 24), .entry_size = if (wide) try r.number(u64, base + 56) else try r.number(u32, base + 36) });
        }
    }
    var dynamic_offset: u64 = 0;
    var dynamic_size: u64 = 0;
    var entry_size: u64 = if (wide) 16 else 8;
    var dynamic_found = false;
    for (programs.items) |program| if (program.kind == 2) { dynamic_offset = program.offset; dynamic_size = program.size; dynamic_found = true; break; };
    if (!dynamic_found) for (sections.items) |section| if (section.kind == 6) { dynamic_offset = section.offset; dynamic_size = section.size; if (section.entry_size != 0) entry_size = section.entry_size; break; };
    if (entry_size < (if (wide) @as(u64, 16) else 8)) { r.message = "dynamic entry is too small"; return error.Malformed; }
    var entries: std.ArrayList(Entry) = .empty;
    var index: u64 = 0;
    while (index < dynamic_size / entry_size) : (index += 1) {
        const relative = std.math.mul(u64, index, entry_size) catch { r.message = "ELF table offset overflow"; return error.Malformed; };
        const base = std.math.add(u64, dynamic_offset, relative) catch { r.message = "ELF table offset overflow"; return error.Malformed; };
        _ = try r.range(base, if (wide) 16 else 8);
        const tag: i64 = if (wide) @bitCast(try r.number(u64, base)) else @as(i32, @bitCast(try r.number(u32, base)));
        if (tag == 0) break;
        const value = if (wide) try r.number(u64, base + 8) else try r.number(u32, base + 4);
        try entries.append(arena, .{ .tag = tag, .value = value });
    }
    var strtab: ?[]const u8 = null;
    var address: ?u64 = null;
    var strsize: ?u64 = null;
    for (entries.items) |entry| {
        if (entry.tag == 5 and address == null) address = entry.value;
        if (entry.tag == 10 and strsize == null) strsize = entry.value;
    }
    if (address) |vaddr| for (programs.items) |program| {
        if (program.kind == 1 and vaddr >= program.vaddr and vaddr < program.vaddr +| program.size) {
            const offset = std.math.add(u64, program.offset, vaddr - program.vaddr) catch { r.message = "ELF offset overflow"; return error.Malformed; };
            strtab = try r.range(offset, strsize orelse 0);
            break;
        }
    };
    if (strtab == null) for (sections.items) |section| if (section.kind == 6) {
        if (section.link < sections.items.len) {
            const strings = sections.items[section.link];
            strtab = try r.range(strings.offset, strings.size);
        }
        break;
    };
    if (strtab == null) for (entries.items) |entry| {
        if (entry.tag == 1 or entry.tag == 14 or entry.tag == 15 or entry.tag == 29) {
            r.message = "dynamic string table not found";
            return error.Malformed;
        }
    };
    for (programs.items) |program| if (program.kind == 3) {
        info.interpreter = try r.string(try r.range(program.offset, program.size), 0);
        break;
    };
    for (entries.items) |entry| {
        try info.dynamic_tags.append(arena, .{ .tag = tagName(entry.tag), .value = @intCast(@min(entry.value, std.math.maxInt(i64))) });
        switch (entry.tag) {
            1, 14, 15, 29 => {
                const strings = strtab orelse { r.message = "dynamic string table not found"; return error.Malformed; };
                const text = try r.string(strings, entry.value);
                switch (entry.tag) { 1 => try info.needed.append(arena, text), 14 => info.soname = text, 15 => info.rpath = text, 29 => info.runpath = text, else => unreachable }
            },
            30, 0x6ffffffb => try appendFlags(arena, &info.flags, entry.value, entry.tag == 0x6ffffffb),
            else => {},
        }
    }
    return info;
}

fn appendFlags(arena: Allocator, flags: *std.ArrayList([]const u8), value: u64, extended: bool) Allocator.Error!void {
    const base = [_]struct { u64, []const u8 }{ .{ 1, "origin" }, .{ 2, "symbolic" }, .{ 4, "textrel" }, .{ 8, "bind-now" }, .{ 16, "static-tls" } };
    const extra = [_]struct { u64, []const u8 }{ .{ 1, "now" }, .{ 2, "global" }, .{ 4, "group" }, .{ 8, "nodelete" }, .{ 16, "loadfltr" }, .{ 32, "initfirst" }, .{ 64, "noopen" }, .{ 128, "origin" }, .{ 256, "direct" }, .{ 1024, "interpose" }, .{ 2048, "nodeflib" }, .{ 4096, "nodump" }, .{ 8192, "confalt" }, .{ 16384, "endfiltee" }, .{ 32768, "dispreldne" }, .{ 65536, "disprelpnd" }, .{ 131072, "nodirect" }, .{ 262144, "ignmuldef" }, .{ 524288, "noksyms" }, .{ 1048576, "nohdr" }, .{ 2097152, "edited" }, .{ 4194304, "noreloc" }, .{ 8388608, "symintpose" }, .{ 16777216, "globalaudit" }, .{ 33554432, "singleton" } };
    const known: []const struct { u64, []const u8 } = if (extended) &extra else &base;
    for (known) |entry| if (value & entry[0] != 0) try flags.append(arena, try std.fmt.allocPrint(arena, "{s}:{s}", .{ if (extended) "flags_1" else "flags", entry[1] }));
}

pub fn inspect(arena: Allocator, bytes: []const u8) Allocator.Error!Outcome {
    var reader: Reader = .{ .data = bytes, .endian = .little };
    const result = readInfo(arena, &reader) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Malformed => return .{ .malformed = reader.message },
    };
    return .{ .info = result };
}
