const std = @import("std");
const Compile = std.Build.Step.Compile;
test "three section flag assignments map to exact pinned fields" {
    var tables: Compile = undefined;
    var obj: Compile = undefined;
    if (comptime @hasField(Compile, "data_sections")) {
        tables.data_sections = null;
        tables.function_sections = null;
        obj.data_sections = null;
        obj.function_sections = null;
        tables.data_sections = true;
        obj.function_sections = true;
        obj.data_sections = true;
        try std.testing.expectEqual(@as(?bool, true), tables.data_sections);
        try std.testing.expect(tables.function_sections == null);
        try std.testing.expectEqual(@as(?bool, true), obj.function_sections);
        try std.testing.expectEqual(@as(?bool, true), obj.data_sections);
    } else {
        tables.link_data_sections = false;
        tables.link_function_sections = false;
        obj.link_data_sections = false;
        obj.link_function_sections = false;
        tables.link_data_sections = true;
        obj.link_function_sections = true;
        obj.link_data_sections = true;
        try std.testing.expect(tables.link_data_sections);
        try std.testing.expect(!tables.link_function_sections);
        try std.testing.expect(obj.link_function_sections);
        try std.testing.expect(obj.link_data_sections);
    }
}
