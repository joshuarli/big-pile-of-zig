const std = @import("std");
test {
    for (@import("builtin").test_functions) |entry| {
        if (std.mem.indexOf(u8, entry.name, ".test.") != null) break;
    } else return error.NoMatchingTests;
}
test "yes" {}
test "failed" { return error.Bad; }
