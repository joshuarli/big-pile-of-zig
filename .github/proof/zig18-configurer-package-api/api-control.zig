const std = @import("std");
const Step = std.Build.Step;
const testing = std.testing;
test "receipt map shared run identity and duplicate name control" {
    var runs: std.AutoHashMapUnmanaged(*Step, usize) = .empty;
    defer runs.deinit(testing.allocator);
    var names: std.StringHashMapUnmanaged(void) = .empty;
    defer names.deinit(testing.allocator);
    var a: Step = undefined;
    var b: Step = undefined;
    const first = try runs.getOrPut(testing.allocator, &a);
    try testing.expect(!first.found_existing);
    first.value_ptr.* = 0;
    const revisit = try runs.getOrPut(testing.allocator, &a);
    try testing.expect(revisit.found_existing);
    try testing.expectEqual(@as(usize, 0), revisit.value_ptr.*);
    const second = try runs.getOrPut(testing.allocator, &b);
    try testing.expect(!second.found_existing);
    second.value_ptr.* = 1;
    try testing.expect(!(try names.getOrPut(testing.allocator, "test-unit-one")).found_existing);
    try testing.expect((try names.getOrPut(testing.allocator, "test-unit-one")).found_existing);
    try testing.expect(!(try names.getOrPut(testing.allocator, "test-unit-two")).found_existing);
}
test "package identity and module/step table projections" {
    var b: std.Build = undefined;
    if (comptime @hasField(std.Build, "package")) {
        var package: std.Build.Package = undefined;
        b.package = &package;
        package.pkg_hash = "";
        package.modules = .empty;
        package.top_level_steps = .empty;
        const projected = if (comptime @hasField(std.Build, "package")) b.package else &b;
        try testing.expect(projected.pkg_hash.len == 0);
        projected.pkg_hash = "fixture-package";
        try testing.expectEqualStrings("fixture-package", package.pkg_hash);
    } else {
        b.pkg_hash = "";
        b.modules = .empty;
        b.top_level_steps = .empty;
        const projected = if (comptime @hasField(std.Build, "package")) b.package else &b;
        try testing.expect(projected.pkg_hash.len == 0);
        projected.pkg_hash = "fixture-package";
        try testing.expectEqualStrings("fixture-package", b.pkg_hash);
    }
}
test "x86 musl baseline and walker cleanup ABI" {
    const arch: std.Target.Cpu.Arch = .x86_64;
    const abi: std.Target.Abi = .musl;
    const os = std.Target.Os.Tag.linux.defaultVersionRange(arch, abi);
    const baseline: ?*const std.Target.Cpu.Model = if (comptime @hasField(std.Build, "package"))
        std.Target.Cpu.Model.baseline(arch, os, abi)
    else
        std.Target.Cpu.Model.baseline(arch, os);
    try testing.expect(baseline.? == &std.Target.x86.cpu.x86_64);
    const info = @typeInfo(@TypeOf(std.Io.Dir.Walker.deinit)).@"fn";
    try testing.expectEqual(@as(usize, if (comptime @hasField(std.Build, "package")) 2 else 1), info.param_types.len);
}
