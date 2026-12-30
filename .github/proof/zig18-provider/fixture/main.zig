const c = @import("c");

pub fn main() void {
    if (c.proof_provider_size() != @sizeOf(c.proof_record)) @trap();
    if (c.proof_provider_offset() != @offsetOf(c.proof_record, "offset")) @trap();
    const signed = @typeInfo(c_char).int.signedness == .signed;
    if (c.proof_provider_char_signed() != @intFromBool(signed)) @trap();
    const input: c.proof_record = .{ .tag = 8, .value = -3, .offset = 11 };
    if (c.proof_provider_sum(input) != 16) @trap();
    if (c.PROOF_KIND != 17 or c.proof_scaled(5) != 35 or c.proof_swapped(0x01020304) != 0x04030201) @trap();
}
