const std = @import("std");
const ac = @import("aho-corasick");
const compress = @import("compress");

test "compression and pattern search over one in-memory buffer" {
    const input = "image plus compression";
    var compressed: [128]u8 = undefined;
    var plain: [128]u8 = undefined;

    const n = try compress.gzip.encode.compress(input, &compressed, .{});
    try std.testing.expect(n > 0);
    const decoded = try compress.gzip.decode.decompress(compressed[0..n], &plain);
    try std.testing.expectEqualStrings(input, plain[0..decoded]);

    const Keywords = ac.Matcher(&.{ "image", "compression" }, .{});
    try std.testing.expect(Keywords.find(plain[0..decoded]) != null);
}
