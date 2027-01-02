const std = @import("std");
const Target = std.Target;
const testing = std.testing;

const has_old_generic = @hasDecl(Target.aarch64.cpu, "generic");
const arm_generic_cpu = if (@hasDecl(Target.aarch64.cpu, "generic"))
    "generic"
else
    "armv8a+neon+ete+fuse_adrp_add+fuse_aes";

fn resolve(cpu: []const u8) !Target {
    const query = try Target.Query.parse(.{
        .arch_os_abi = "aarch64-linux-gnu",
        .cpu_features = cpu,
    });
    if (comptime has_old_generic) {
        return std.zig.system.resolveTargetQuery(testing.io, query);
    } else {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        var diags: std.zig.system.ResolveTargetDiagnostics = .none;
        return std.zig.system.resolveTargetQuery(testing.io, arena.allocator(), query, &diags);
    }
}

test "generic target retains all supported feature semantics" {
    const t = try resolve(arm_generic_cpu);
    try testing.expectEqual(Target.Cpu.Arch.aarch64, t.cpu.arch);
    try testing.expectEqual(Target.Os.Tag.linux, t.os.tag);
    try testing.expectEqual(Target.Abi.gnu, t.abi);
    try testing.expectEqualStrings("generic", t.cpu.model.llvm_name.?);
    const expected = if (comptime has_old_generic) Target.aarch64.featureSet(&.{
        .enable_select_opt, .ete,                  .fuse_adrp_add, .fuse_aes,
        .neon,              .use_postra_scheduler, .trbe,          .fp_armv8,
    }) else Target.aarch64.featureSet(&.{
        .aclass, .ete,  .fuse_adrp_add, .fuse_aes,
        .neon,   .trbe, .tracev8_4,     .fp_armv8,
    });
    try testing.expect(expected.eql(t.cpu.features));
    if (comptime has_old_generic) {
        try testing.expectEqualStrings("generic", t.cpu.model.name);
        const original = try resolve("generic");
        try testing.expect(original.cpu.features.eql(t.cpu.features));
        try testing.expect(original.cpu.model == t.cpu.model);
    } else {
        try testing.expectEqualStrings("armv8a", t.cpu.model.name);
        try testing.expectError(error.UnknownCpuModel, Target.Query.parse(.{
            .arch_os_abi = "aarch64-linux-gnu",
            .cpu_features = "generic",
        }));
        const bare = try resolve("armv8a");
        try testing.expect(!bare.cpu.features.eql(t.cpu.features));
    }

    for (std.enums.values(Target.aarch64.Feature)) |f| {
        if (t.cpu.features.isEnabled(@backingInt(f))) {
            std.debug.print("feature={s}\n", .{@tagName(f)});
        }
    }
    std.debug.print("model={s} llvm_model={s}\n", .{ t.cpu.model.name, t.cpu.model.llvm_name.? });
}

test "the three Neoverse byte-gate models resolve unchanged" {
    for ([_][]const u8{ "neoverse_v1", "neoverse_v2", "neoverse_v3" }) |name| {
        const t = try resolve(name);
        try testing.expectEqual(Target.Cpu.Arch.aarch64, t.cpu.arch);
        try testing.expectEqual(Target.Os.Tag.linux, t.os.tag);
        try testing.expectEqual(Target.Abi.gnu, t.abi);
        try testing.expectEqualStrings(name, t.cpu.model.name);
        try testing.expect(Target.aarch64.featureSetHas(t.cpu.features, .neon));
        std.debug.print("model={s} llvm_model={s}\n", .{ t.cpu.model.name, t.cpu.model.llvm_name.? });
    }
}
