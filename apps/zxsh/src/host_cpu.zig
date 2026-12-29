const builtin = @import("builtin");
const std = @import("std");

pub fn features(buffer: *[6][]const u8) [][]const u8 {
    if (builtin.abi.isAndroid()) return buffer[0..0];
    var result: std.ArrayList([]const u8) = .initBuffer(buffer);
    switch (builtin.cpu.arch) {
        .x86, .x86_64 => {
            const max = cpuid(0).eax;
            if (max < 1) return result.items;
            const base = cpuid(1);
            const state = if (base.ecx & (1 << 27) != 0) xcr0() else 0;
            const avx = base.ecx & (1 << 28) != 0 and state & 0x6 == 0x6;
            const extended = if (max >= 7) cpuid(7) else Registers{};
            const avx512_mask = (1 << 16) | (1 << 30);
            const avx512 = avx and state & 0xe0 == 0xe0 and extended.ebx & avx512_mask == avx512_mask;
            if (avx512) result.appendAssumeCapacity("avx512");
            if (avx and extended.ebx & (1 << 5) != 0) result.appendAssumeCapacity("avx2");
            if (avx) result.appendAssumeCapacity("avx");
            if (avx and extended.ecx & (1 << 10) != 0) result.appendAssumeCapacity("vpclmulqdq");
            if (base.ecx & (1 << 1) != 0) result.appendAssumeCapacity("pclmul");
            if (base.edx & (1 << 26) != 0) result.appendAssumeCapacity("sse2");
        },
        .aarch64 => {
            const asimd = if (builtin.os.tag == .linux)
                std.c.getauxval(std.elf.AT.HWCAP) & (1 << 1) != 0
            else
                std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon);
            if (asimd) {
                result.appendAssumeCapacity("asimd");
                result.appendAssumeCapacity("vmull");
            }
        },
        else => {},
    }
    return result.items;
}

const Registers = struct { eax: u32 = 0, ebx: u32 = 0, ecx: u32 = 0, edx: u32 = 0 };

fn cpuid(leaf: u32) Registers {
    var eax: u32 = undefined;
    var ebx: u32 = undefined;
    var ecx: u32 = undefined;
    var edx: u32 = undefined;
    asm volatile ("cpuid"
        : [_] "={eax}" (eax),
          [_] "={ebx}" (ebx),
          [_] "={ecx}" (ecx),
          [_] "={edx}" (edx),
        : [_] "{eax}" (leaf),
          [_] "{ecx}" (@as(u32, 0)),
    );
    return .{ .eax = eax, .ebx = ebx, .ecx = ecx, .edx = edx };
}

fn xcr0() u32 {
    return asm volatile ("xgetbv"
        : [_] "={eax}" (-> u32),
        : [_] "{ecx}" (@as(u32, 0)),
        : .{ .edx = true });
}
