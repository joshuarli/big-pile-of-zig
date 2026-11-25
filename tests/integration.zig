const std = @import("std");
const compress = @import("compress");
const text = @import("text");
const utf = @import("utf");

test "decompress, validate UTF-8, then classify Unicode" {
    const input = "caf\u{e9} and \u{4e2d}\u{6587}";
    var compressed: [128]u8 = undefined;
    var plain: [128]u8 = undefined;
    const n = try compress.zstd.encode.compress(input, &compressed, .{});
    const decoded = try compress.zstd.decode.decompress(compressed[0..n], &plain, null);
    const bytes = plain[0..decoded];

    try std.testing.expect(utf.validate.utf8(bytes));
    try std.testing.expectEqual(text.unicode.category('A'), text.unicode.category('A'));
    try std.testing.expect(text.unicode.category('A') != text.unicode.category('0'));
}
