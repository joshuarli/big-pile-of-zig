const std = @import("std");
const receipt = @import("qualification_receipt.zig");

pub fn build(b: *std.Build) void {
    const first = b.addRunArtifact(b.addTest(.{
        .name = "first-receipt-executable",
        .root_module = b.createModule(.{ .root_source_file = b.path("qualification_receipt_fixture_test.zig"), .target = b.graph.host }),
    }));
    const second = b.addRunArtifact(b.addTest(.{
        .name = "second-receipt-executable",
        .root_module = b.createModule(.{ .root_source_file = b.path("qualification_receipt_fixture_test.zig"), .target = b.graph.host }),
    }));
    const a = b.step("test-unit-a", "Two actual test executions");
    a.dependOn(&first.step);
    a.dependOn(&second.step);
    const shared = b.step("test-unit-b", "Shared actual test execution");
    shared.dependOn(&second.step);
    const failing = b.step("test-unit-failing", "Refuse receipt after failed run");
    failing.dependOn(&first.step);
    const false_run = b.addSystemCommand(&.{ "sh", "-c", "exit 1" });
    false_run.has_side_effects = true;
    failing.dependOn(&false_run.step);
    receipt.add(b);
}
