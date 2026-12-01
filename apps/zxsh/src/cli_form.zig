const std = @import("std");

pub fn label(arena: std.mem.Allocator, form: ?[]const u8, name: []const u8, defaulted: bool) ![]const u8 {
    if (form) |text| {
        if (!std.mem.startsWith(u8, text, "-")) return if (std.mem.startsWith(u8, text, "...")) text[3..] else text;
        var words = std.mem.tokenizeAny(u8, text, " \t\r\n");
        const first = words.next() orelse return name;
        while (words.next()) |word| if (std.mem.startsWith(u8, word, "--")) return word;
        return first;
    }
    if (!defaulted) return name;
    const result = try std.fmt.allocPrint(arena, "--{s}", .{name});
    for (result[2..]) |*c| if (c.* == '_') { c.* = '-'; };
    return result;
}

pub fn valid(form: []const u8) bool {
    var words = std.mem.tokenizeAny(u8, form, " \t\r\n");
    const first = words.next() orelse return false;
    if (form[0] == '-') {
        var word: ?[]const u8 = first;
        var options: usize = 0;
        var metavar = false;
        while (word) |part| : (word = words.next()) {
            if (part[0] == '-') {
                if (metavar) return false;
                options += 1;
                if (std.mem.startsWith(u8, part, "--")) {
                    const name = part[2..];
                    if (name.len == 0 or !std.ascii.isAlphanumeric(name[0]) or !std.ascii.isAlphanumeric(name[name.len - 1])) return false;
                    for (name) |c| if (!std.ascii.isAlphanumeric(c) and c != '-') return false;
                } else if (part.len != 2 or !std.ascii.isAlphabetic(part[1])) return false;
            } else {
                if (metavar or !validMetavar(part)) return false;
                metavar = true;
            }
        }
        return options != 0;
    }
    if (words.next() != null) return false;
    const metavar = if (std.mem.startsWith(u8, first, "...")) first[3..] else first;
    return validMetavar(metavar);
}

fn validMetavar(word: []const u8) bool {
    if (word.len == 0) return false;
    for (word) |c| if (!std.ascii.isAlphanumeric(c) and c != '_' and c != '-') return false;
    return true;
}

pub fn hasMetavar(form: []const u8) bool {
    var words = std.mem.tokenizeAny(u8, form, " \t\r\n");
    while (words.next()) |word| if (word[0] != '-') return true;
    return false;
}

pub fn aliases(form: ?[]const u8, name: []const u8, defaulted: bool, word: []const u8) bool {
    if (form) |text| {
        if (!std.mem.startsWith(u8, text, "-")) return false;
        var words = std.mem.tokenizeAny(u8, text, " \t\r\n");
        while (words.next()) |part| {
            if (part[0] != '-') break;
            if (std.mem.eql(u8, part, word)) return true;
        }
        return false;
    }
    if (!defaulted or !std.mem.startsWith(u8, word, "--") or word.len != name.len + 2) return false;
    for (name, word[2..]) |a, b| if ((if (a == '_') @as(u8, '-') else a) != b) return false;
    return true;
}

pub fn overlap(a_form: ?[]const u8, a_name: []const u8, a_defaulted: bool, b_form: ?[]const u8, b_name: []const u8, b_defaulted: bool) bool {
    if (a_form) |form| {
        if (!std.mem.startsWith(u8, form, "-")) return false;
        var words = std.mem.tokenizeAny(u8, form, " \t\r\n");
        while (words.next()) |word| {
            if (word[0] != '-') break;
            if (aliases(b_form, b_name, b_defaulted, word)) return true;
        }
        return false;
    }
    if (!a_defaulted) return false;
    if (b_form != null) return overlap(b_form, b_name, b_defaulted, a_form, a_name, a_defaulted);
    if (!b_defaulted or a_name.len != b_name.len) return false;
    for (a_name, b_name) |a, b| if ((if (a == '_') @as(u8, '-') else a) != (if (b == '_') @as(u8, '-') else b)) return false;
    return true;
}

pub fn duplicateAliases(form: []const u8) bool {
    if (!std.mem.startsWith(u8, form, "-")) return false;
    var outer = std.mem.tokenizeAny(u8, form, " \t\r\n");
    while (outer.next()) |word| {
        if (word[0] != '-') break;
        var inner = outer;
        while (inner.next()) |other| {
            if (other[0] != '-') break;
            if (std.mem.eql(u8, word, other)) return true;
        }
    }
    return false;
}
