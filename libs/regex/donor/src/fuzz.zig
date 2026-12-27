//! The donor's tests that hold a property, for `zig build fuzz`. This file is
//! ours: `tests.zig` needs packages that are not in this snapshot, and so does
//! `ecma_verdicts_test.zig`.
test {
    _ = @import("syntax/parse_test.zig");
    _ = @import("syntax/ecma_test.zig");
    _ = @import("hir/ranges_test.zig");
    _ = @import("hir/translate_test.zig");
    _ = @import("nfa/compile_test.zig");
    _ = @import("regex_test.zig");
    _ = @import("set_test.zig");
    _ = @import("automaton_test.zig");
    _ = @import("oracle_test.zig");
    _ = @import("lookaround_test.zig");
}
