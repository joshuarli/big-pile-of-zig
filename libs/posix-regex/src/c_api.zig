//! C ABI surface of the vendored musl-derived engine. The struct layout and
//! constants mirror `vendor/musl-regex/regex.h` exactly.

pub const Regex = extern struct {
    re_nsub: usize,
    @"opaque": ?*anyopaque,
    padding: [4]?*anyopaque,
    nsub2: usize,
    padding2: u8,
};

pub const Match = extern struct {
    rm_so: isize,
    rm_eo: isize,
};

pub const REG_EXTENDED: c_int = 1;
pub const REG_ICASE: c_int = 2;
pub const REG_NOTBOL: c_int = 1;
pub const REG_NOMATCH: c_int = 1;
pub const REG_ESPACE: c_int = 12;

pub const CAPTURE_SLOTS: usize = 10;

extern fn xsh_musl_regcomp(preg: *Regex, pattern: [*:0]const u8, cflags: c_int) c_int;
extern fn xsh_musl_regexec(preg: *const Regex, string: [*:0]const u8, nmatch: usize, pmatch: [*]Match, eflags: c_int) c_int;
extern fn xsh_musl_regfree(preg: *Regex) void;
extern fn xsh_musl_regerror(code: c_int, preg: *const Regex, buffer: ?[*]u8, size: usize) usize;

pub fn compile(preg: *Regex, pattern: [*:0]const u8, flags: c_int) c_int {
    return xsh_musl_regcomp(preg, pattern, flags);
}

pub fn execute(preg: *const Regex, text: [*:0]const u8, matches: []Match, flags: c_int) c_int {
    return xsh_musl_regexec(preg, text, matches.len, matches.ptr, flags);
}

pub fn free(preg: *Regex) void {
    xsh_musl_regfree(preg);
}

pub fn errorText(code: c_int, preg: *const Regex, buffer: ?[*]u8, size: usize) usize {
    return xsh_musl_regerror(code, preg, buffer, size);
}
