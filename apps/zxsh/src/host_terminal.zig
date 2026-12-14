const std = @import("std");
const builtin = @import("builtin");

pub const Word = enum { iflag, oflag, cflag, lflag };
pub const Flag = struct { name: []const u8, field: Word, mask: u64, value: u64, sane: bool };
pub const Char = struct { name: []const u8, index: u8, sane: u8 };

const linux = std.os.linux;

fn flag(name: []const u8, comptime word: Word, comptime field: []const u8, comptime value: anytype, sane: bool) Flag {
    const FieldWord = switch (word) {
        .iflag => linux.tc_iflag_t,
        .oflag => linux.tc_oflag_t,
        .cflag => linux.tc_cflag_t,
        .lflag => linux.tc_lflag_t,
    };
    const field_type = @FieldType(FieldWord, field);
    const shift = @bitOffsetOf(FieldWord, field);
    const mask = ((@as(u64, 1) << @bitSizeOf(field_type)) - 1) << shift;
    const bits = if (field_type == bool) 1 else @intFromEnum(@field(field_type, value));
    return .{ .name = name, .field = word, .mask = mask, .value = @as(u64, bits) << shift, .sane = sane };
}

pub const linux_flags = [_]Flag{
    flag("ignbrk", .iflag, "IGNBRK", null, false),
    flag("brkint", .iflag, "BRKINT", null, true),
    flag("ignpar", .iflag, "IGNPAR", null, false),
    flag("parmrk", .iflag, "PARMRK", null, false),
    flag("inpck", .iflag, "INPCK", null, false),
    flag("istrip", .iflag, "ISTRIP", null, false),
    flag("inlcr", .iflag, "INLCR", null, false),
    flag("igncr", .iflag, "IGNCR", null, false),
    flag("icrnl", .iflag, "ICRNL", null, true),
    flag("iuclc", .iflag, "IUCLC", null, false),
    flag("ixon", .iflag, "IXON", null, false),
    flag("ixany", .iflag, "IXANY", null, false),
    flag("ixoff", .iflag, "IXOFF", null, false),
    flag("imaxbel", .iflag, "IMAXBEL", null, true),
    flag("iutf8", .iflag, "IUTF8", null, false),
    flag("opost", .oflag, "OPOST", null, true),
    flag("olcuc", .oflag, "OLCUC", null, false),
    flag("ocrnl", .oflag, "OCRNL", null, false),
    flag("onlcr", .oflag, "ONLCR", null, true),
    flag("onocr", .oflag, "ONOCR", null, false),
    flag("onlret", .oflag, "ONLRET", null, false),
    flag("ofill", .oflag, "OFILL", null, false),
    flag("ofdel", .oflag, "OFDEL", null, false),
    flag("nl0", .oflag, "NLDLY", "NL0", true),
    flag("nl1", .oflag, "NLDLY", "NL1", false),
    flag("cr0", .oflag, "CRDLY", "CR0", true),
    flag("cr1", .oflag, "CRDLY", "CR1", false),
    flag("cr2", .oflag, "CRDLY", "CR2", false),
    flag("cr3", .oflag, "CRDLY", "CR3", false),
    flag("tab0", .oflag, "TABDLY", "TAB0", true),
    flag("tab1", .oflag, "TABDLY", "TAB1", false),
    flag("tab2", .oflag, "TABDLY", "TAB2", false),
    flag("tab3", .oflag, "TABDLY", "TAB3", false),
    flag("bs0", .oflag, "BSDLY", "BS0", true),
    flag("bs1", .oflag, "BSDLY", "BS1", false),
    flag("vt0", .oflag, "VTDLY", "VT0", true),
    flag("vt1", .oflag, "VTDLY", "VT1", false),
    flag("ff0", .oflag, "FFDLY", "FF0", true),
    flag("ff1", .oflag, "FFDLY", "FF1", false),
    flag("parenb", .cflag, "PARENB", null, false),
    flag("parodd", .cflag, "PARODD", null, false),
    flag("cmspar", .cflag, "CMSPAR", null, false),
    flag("cs5", .cflag, "CSIZE", "CS5", false),
    flag("cs6", .cflag, "CSIZE", "CS6", false),
    flag("cs7", .cflag, "CSIZE", "CS7", false),
    flag("cs8", .cflag, "CSIZE", "CS8", true),
    flag("hupcl", .cflag, "HUPCL", null, false),
    flag("cstopb", .cflag, "CSTOPB", null, false),
    flag("cread", .cflag, "CREAD", null, true),
    flag("clocal", .cflag, "CLOCAL", null, false),
    flag("crtscts", .cflag, "CRTSCTS", null, false),
    flag("isig", .lflag, "ISIG", null, true),
    flag("icanon", .lflag, "ICANON", null, true),
    flag("iexten", .lflag, "IEXTEN", null, true),
    flag("echo", .lflag, "ECHO", null, true),
    flag("echoe", .lflag, "ECHOE", null, true),
    flag("echok", .lflag, "ECHOK", null, true),
    flag("echonl", .lflag, "ECHONL", null, false),
    flag("noflsh", .lflag, "NOFLSH", null, false),
    flag("xcase", .lflag, "XCASE", null, false),
    flag("tostop", .lflag, "TOSTOP", null, false),
    flag("echoprt", .lflag, "ECHOPRT", null, false),
    flag("echoctl", .lflag, "ECHOCTL", null, true),
    flag("echoke", .lflag, "ECHOKE", null, true),
    flag("flusho", .lflag, "FLUSHO", null, false),
    flag("extproc", .lflag, "EXTPROC", null, false),
};

fn char(name: []const u8, index: linux.V, sane: u8) Char {
    return .{ .name = name, .index = @intCast(@intFromEnum(index)), .sane = sane };
}

pub const linux_chars = [_]Char{
    char("intr", .INTR, 3),
    char("quit", .QUIT, 28),
    char("erase", .ERASE, 127),
    char("kill", .KILL, 21),
    char("eof", .EOF, 4),
    char("eol", .EOL, 0),
    char("eol2", .EOL2, 0),
    char("swtch", .SWTC, 0),
    char("start", .START, 17),
    char("stop", .STOP, 19),
    char("susp", .SUSP, 26),
    char("rprnt", .REPRINT, 18),
    char("werase", .WERASE, 23),
    char("lnext", .LNEXT, 22),
    char("discard", .DISCARD, 15),
    char("min", .MIN, 1),
    char("time", .TIME, 0),
};

pub const linux_speeds = [_]i64{
    0, 50, 75, 110, 134, 150, 200, 300, 600, 1200, 1800, 2400, 4800, 9600, 19200, 38400,
    57600, 115200, 230400, 460800, 500000, 576000, 921600, 1000000, 1152000, 1500000,
    2000000, 2500000, 3000000, 3500000, 4000000,
};

fn encodeSpeed(baud: u32) u32 {
    @setEvalBranchQuota(10_000);
    const speeds = @typeInfo(linux.speed_t).@"enum";
    inline for (speeds.field_names, speeds.field_values) |name, value| {
        if (baud == comptime (std.fmt.parseInt(u32, name[1..], 10) catch continue)) return value;
    }
    return if (wideBaudField()) 31 else 4096;
}

fn wideBaudField() bool {
    return switch (builtin.cpu.arch) {
        .powerpc, .powerpcle, .powerpc64, .powerpc64le, .alpha => true,
        else => false,
    };
}

pub const LinuxAttrs = if (@offsetOf(linux.termios2, "cc") < @offsetOf(linux.termios2, "line")) extern struct {
    iflag: linux.tc_iflag_t,
    oflag: linux.tc_oflag_t,
    cflag: linux.tc_cflag_t,
    lflag: linux.tc_lflag_t,
    cc: @FieldType(linux.termios2, "cc"),
    line: linux.cc_t,
    ispeed: u32,
    ospeed: u32,
} else extern struct {
    iflag: linux.tc_iflag_t,
    oflag: linux.tc_oflag_t,
    cflag: linux.tc_cflag_t,
    lflag: linux.tc_lflag_t,
    line: linux.cc_t,
    cc: @FieldType(linux.termios2, "cc"),
    ispeed: u32,
    ospeed: u32,
};

pub fn setLinuxSpeeds(attrs: *LinuxAttrs, input: u32, output: u32) void {
    const baud_mask: u32 = if (wideBaudField()) 255 else 4111;
    const input_shift = 16;
    var flags: linux.tcflag_t = @bitCast(attrs.cflag);
    flags = (flags & ~baud_mask) | encodeSpeed(output);
    attrs.ospeed = output;
    if (input != output) {
        flags = (flags & ~(baud_mask << input_shift)) | (encodeSpeed(input) << input_shift);
        attrs.ispeed = input;
    }
    attrs.cflag = @bitCast(flags);
}
