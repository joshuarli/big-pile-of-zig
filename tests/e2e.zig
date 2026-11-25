const std = @import("std");
const ac = @import("aho-corasick");
const bencode = @import("bencode");
const compress = @import("compress");
const pg = @import("pg");
const stdx = @import("stdx");
const text = @import("text");
const utf = @import("utf");

test "offline pipeline across six independently exported modules" {
    const input = "hello world";
    var compressed: [128]u8 = undefined;
    var plain: [128]u8 = undefined;
    const n = try compress.gzip.encode.compress(input, &compressed, .{});
    const decoded = try compress.gzip.decode.decompress(compressed[0..n], &plain);

    try std.testing.expect(utf.validate.utf8(plain[0..decoded]));
    const Find = ac.Matcher(&.{"world"}, .{});
    try std.testing.expect(Find.find(plain[0..decoded]) != null);
    _ = bencode.Reader;
    _ = pg.frame.Decoder;
    _ = stdx.base32.encode;
    _ = text.unicode.category;
}
