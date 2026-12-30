const c = @import("c");

pub export fn bpoz_bare_probe() c_int {
    return c.proof_provider_sum(.{ .tag = 8, .value = -3, .offset = 11 });
}
