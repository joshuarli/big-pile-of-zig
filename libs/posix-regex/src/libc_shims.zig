//! Local definitions for the C entry points the vendored engine uses. The C
//! sources are compiled without a libc, so these symbols are supplied here.
//! Every allocation carries its size immediately before the returned pointer,
//! which keeps `free` and `realloc` correct without an allocator registry.

const std = @import("std");

const magic: usize = 0x4d55534c52454745;
const Header = extern struct {
    size: usize,
    magic: usize = magic,
};
const header_size: usize = @sizeOf(Header);

fn userPointer(raw: [*]u8) [*]u8 {
    return raw + header_size;
}

fn headerFor(user: ?*anyopaque) ?*Header {
    const ptr: [*]u8 = @ptrCast(@alignCast(user orelse return null));
    if (@intFromPtr(ptr) < header_size) return null;
    const header: *Header = @ptrCast(@alignCast(ptr - header_size));
    if (header.magic != magic) return null;
    return header;
}

export fn malloc(size: usize) callconv(.c) ?*anyopaque {
    if (size == 0) return null;
    const total = std.math.add(usize, size, header_size) catch return null;
    const raw = std.heap.page_allocator.alloc(u8, total) catch return null;
    const header: *Header = @ptrCast(@alignCast(raw.ptr));
    header.* = .{ .size = size };
    return @ptrCast(userPointer(raw.ptr));
}

export fn calloc(count: usize, size: usize) callconv(.c) ?*anyopaque {
    const total = std.math.mul(usize, count, size) catch return null;
    const memory = malloc(total) orelse return null;
    const bytes: [*]u8 = @ptrCast(@alignCast(memory));
    @memset(bytes[0..total], 0);
    return memory;
}

export fn realloc(user: ?*anyopaque, size: usize) callconv(.c) ?*anyopaque {
    if (user == null) return malloc(size);
    if (size == 0) {
        free(user);
        return null;
    }
    const header = headerFor(user) orelse return null;
    const previous = header.size;
    const fresh = malloc(size) orelse return null;
    const source: [*]const u8 = @ptrCast(@alignCast(user.?));
    const destination: [*]u8 = @ptrCast(@alignCast(fresh));
    @memcpy(destination[0..@min(previous, size)], source[0..@min(previous, size)]);
    free(user);
    return fresh;
}

export fn free(user: ?*anyopaque) callconv(.c) void {
    const header = headerFor(user) orelse return;
    const total = header.size + header_size;
    const raw: [*]u8 = @ptrCast(@alignCast(user.?));
    std.heap.page_allocator.free((raw - header_size)[0..total]);
}

fn stringLength(value: [*:0]const u8) usize {
    var length: usize = 0;
    while (value[length] != 0) : (length += 1) {}
    return length;
}

export fn strcmp(left: [*:0]const u8, right: [*:0]const u8) callconv(.c) c_int {
    var index: usize = 0;
    while (true) : (index += 1) {
        const a = left[index];
        const b = right[index];
        if (a != b or a == 0) return @as(c_int, a) - @as(c_int, b);
    }
}

export fn strncmp(left: [*:0]const u8, right: [*:0]const u8, count: usize) callconv(.c) c_int {
    var index: usize = 0;
    while (index < count) : (index += 1) {
        const a = left[index];
        const b = right[index];
        if (a != b or a == 0) return @as(c_int, a) - @as(c_int, b);
    }
    return 0;
}

// regerror is the only caller and always passes "%s" with one string argument.
// The extra parameter matches the first variadic argument on both SysV AMD64
// and AArch64, so no variadic Zig declaration is needed.
export fn snprintf(buffer: ?[*]u8, size: usize, format: [*:0]const u8, value: [*:0]const u8) callconv(.c) c_int {
    _ = format;
    const length = stringLength(value);
    if (size != 0) {
        const target = buffer orelse return -1;
        const copied = @min(length, size - 1);
        @memcpy(target[0..copied], value[0..copied]);
        target[copied] = 0;
    }
    return @intCast(length);
}

const Comparator = *const fn (?*const anyopaque, ?*const anyopaque) callconv(.c) c_int;

export fn qsort(base: [*]u8, count: usize, width: usize, compare: Comparator) callconv(.c) void {
    if (width == 0) return;
    _ = std.math.mul(usize, count, width) catch return;
    var i: usize = 1;
    while (i < count) : (i += 1) {
        var j = i;
        while (j > 0) {
            const left: *const anyopaque = @ptrCast(@alignCast(base + (j - 1) * width));
            const right: *const anyopaque = @ptrCast(@alignCast(base + j * width));
            if (compare(left, right) <= 0) break;
            var k: usize = 0;
            while (k < width) : (k += 1) {
                const temporary = base[(j - 1) * width + k];
                base[(j - 1) * width + k] = base[j * width + k];
                base[j * width + k] = temporary;
            }
            j -= 1;
        }
    }
}

export fn islower(character: c_int) callconv(.c) c_int {
    return @intFromBool(character >= 'a' and character <= 'z');
}

export fn isupper(character: c_int) callconv(.c) c_int {
    return @intFromBool(character >= 'A' and character <= 'Z');
}

export fn toupper(character: c_int) callconv(.c) c_int {
    return if (character >= 'a' and character <= 'z') character - 32 else character;
}
