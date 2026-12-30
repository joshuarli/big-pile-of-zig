const std = @import("std");
const parser = @import("parser.zig");
const diag = @import("diag.zig");
const Source = @import("source.zig").Source;
const den = @import("coverage_denominator.zig");
fn check(comptime path: []const u8, expected_lines: []const u32, expected_procs: usize, expected_branches: []const den.Branch) !void {
    var area: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer area.deinit();
    const a=area.allocator();
    const text=@embedFile(path);
    const source=try Source.init(a,path,text);
    var diagnostics: diag.List=.{.arena=a};
    const parsed=try parser.parse(a,source,&diagnostics);
    try std.testing.expectEqual(@as(usize,0),diagnostics.items.items.len);
    const metadata=try den.extract(a,path,text,0,parsed);
    std.debug.print("DENOM {s}: lines {d}, procedures {d}, branches {d}\n", .{path,metadata.lines.len,metadata.procedures.len,metadata.branches.len});
    try std.testing.expectEqualSlices(u32,expected_lines,metadata.lines);
    try std.testing.expectEqual(expected_procs,metadata.procedures.len);
    try std.testing.expectEqual(expected_branches.len,metadata.branches.len);
    for (expected_branches,metadata.branches) |expected,actual| {
        try std.testing.expectEqual(expected,actual);
        var index: u32 = 0;
        while (index < actual.arms) : (index += 1) {
            const expected_name = switch (expected.key.kind) {
                .@"if" => if (index == expected.arms - 1) "else" else try std.fmt.allocPrint(a, "arm:{d}", .{index}),
                .loop, .bool => if (index == 0) "false" else "true",
                .@"try" => if (index == 0) "continue" else "exit",
            };
            try std.testing.expectEqualStrings(expected_name,try actual.armName(a,index));
        }
    }
    // Identity framing changes when path, byte content, or source identity changes.
    const other=try den.extract(a,"other.xsh",text,0,parsed);
    try std.testing.expect(!std.mem.eql(u8,&metadata.source_hash,&other.source_hash));
}
test "exact pinned denominator basic.xsh" {
    try check("basic.xsh",&.{2, 6, 7, 8, 9, 10, 12, 13, 15, 17, 18, 19, 20, 21, 23, 24, 26, 30, 31, 32, 33, 34, 35, 36, 38, 39, 40, 41, 42, 43, 44, 45, 47, 48, 49, 50, 51, 52, 53, 54, 56, 57, 58, 59, 60, 61, 62, 63, 67, 68, 69, 74, 75, 76, 80, 81, 86, 87, 93, 94, 95, 96, 102, 103, 104, 105, 106, 107, 108, 109, 110, 111, 115, 116, 117, 118, 119, 120, 121, 122, 123, 124, 128, 129, 130, 131, 132, 133, 134, 135, 136, 137, 142, 143, 144, 145, 146, 147, 148, 149, 150, 152, 153, 156, 160, 161, 162, 163, 164, 168, 169, 170, 171, 172, 176, 177, 180, 181, 182, 183, 184, 185, 189, 190, 191, 192, 196, 197, 200, 201, 202, 205, 206, 207, 208, 209, 210, 211, 212, 213, 214, 215, 216, 217, 218, 219, 220, 221, 222, 223, 224, 228, 229, 230, 231, 232, 233, 234, 235, 236, 237, 238, 242, 243, 244, 245, 246, 247, 248, 249, 250, 251, 252, 253, 254, 255, 256, 257, 258, 259, 260, 261, 262, 269, 270, 271, 272, 273, 274, 275, 276, 277, 278, 279, 280, 281, 284, 285, 286, 287, 291, 292, 293, 294, 295, 296, 297, 298, 299, 300},24,&.{
        .{ .key=.{ .start=107,.end=247,.line=7,.kind= .@"loop" }, .arms=2 },
        .{ .key=.{ .start=294,.end=431,.line=18,.kind= .@"loop" }, .arms=2 },
        .{ .key=.{ .start=663,.end=753,.line=38,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=864,.end=936,.line=47,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=1048,.end=1150,.line=56,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=2255,.end=2300,.line=93,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=2671,.end=2758,.line=102,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=2930,.end=3086,.line=115,.kind= .@"if" }, .arms=3 },
        .{ .key=.{ .start=3313,.end=3454,.line=132,.kind= .@"if" }, .arms=3 },
        .{ .key=.{ .start=3546,.end=3871,.line=143,.kind= .@"loop" }, .arms=2 },
        .{ .key=.{ .start=3584,.end=3707,.line=144,.kind= .@"if" }, .arms=3 },
        .{ .key=.{ .start=3725,.end=3807,.line=152,.kind= .@"if" }, .arms=3 },
        .{ .key=.{ .start=3964,.end=4037,.line=160,.kind= .@"if" }, .arms=2 },
        .{ .key=.{ .start=3967,.end=3984,.line=160,.kind= .@"bool" }, .arms=2 },
        .{ .key=.{ .start=3989,.end=4004,.line=160,.kind= .@"bool" }, .arms=2 },
        .{ .key=.{ .start=4253,.end=4314,.line=171,.kind= .@"if" }, .arms=2 },
        .{ .key=.{ .start=4256,.end=4273,.line=171,.kind= .@"bool" }, .arms=2 },
        .{ .key=.{ .start=4278,.end=4293,.line=171,.kind= .@"bool" }, .arms=2 },
        .{ .key=.{ .start=4512,.end=4563,.line=183,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=4577,.end=4594,.line=184,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=4727,.end=4748,.line=191,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=5034,.end=5077,.line=205,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=5159,.end=5176,.line=210,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=5250,.end=5279,.line=212,.kind= .@"if" }, .arms=2 },
        .{ .key=.{ .start=5393,.end=5420,.line=216,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=5438,.end=5472,.line=217,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=5857,.end=5884,.line=235,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=6409,.end=6468,.line=259,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=6555,.end=6583,.line=262,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=6555,.end=6597,.line=262,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=7211,.end=7515,.line=276,.kind= .@"loop" }, .arms=2 },
        .{ .key=.{ .start=7273,.end=7307,.line=278,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=7542,.end=7592,.line=284,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=8038,.end=8342,.line=295,.kind= .@"loop" }, .arms=2 },
        .{ .key=.{ .start=8100,.end=8134,.line=297,.kind= .@"try" }, .arms=2 },
    });
}
test "exact pinned denominator tooling-test.xsh" {
    try check("tooling-test.xsh",&.{9, 10, 11, 12, 13, 14, 15, 19, 20, 21, 22, 23, 24, 26, 27, 31, 32, 33, 34, 37, 38, 39, 40, 41, 42, 43, 46, 47, 48, 49, 53, 54, 55, 56, 57, 58, 59, 60, 61, 62, 63, 64, 65, 67, 68, 69, 70, 74, 75, 76, 77, 78, 82, 83, 84, 85, 86, 90, 91, 92, 93, 94, 95, 96, 97, 98, 99, 100, 101, 102, 103, 104, 105, 106, 107, 108, 109, 113, 114, 115, 116, 117, 118, 119, 120, 121, 122, 123, 124, 125, 126, 127, 128, 129, 130, 131, 132, 133, 134, 135, 136, 137, 138, 139, 140, 141, 142, 143, 144, 146, 147, 148, 149, 150, 154, 155, 156, 157, 158, 159, 160, 161, 162, 163, 164, 165, 166, 167, 168, 169, 171, 172, 173, 174, 178, 179, 180, 181, 185, 186, 187, 188, 192, 193, 194, 195, 196, 197, 198, 199, 203, 204, 205, 206, 207, 211, 212, 213, 214, 215, 217, 218, 219, 224, 225, 226, 227, 228, 229, 230, 231, 232, 233, 234, 235, 236, 237, 238, 242, 243, 244, 245, 246, 247, 248, 249, 250, 251, 252, 253, 254, 255, 256, 257, 258, 262, 263, 264, 265, 266, 267, 268, 269, 270, 271, 272, 277, 278, 279, 280, 281, 282, 283, 284, 285, 286, 287, 289, 290, 291, 295, 296, 297, 298, 299, 300, 302, 303, 304, 308, 309, 310, 311, 312, 313, 314, 315, 316, 317, 318, 325, 326, 327, 328, 329, 330, 331, 332, 333, 334, 335, 336, 337, 338, 339, 343, 344, 345, 346, 347, 348, 349, 350, 351, 352, 353, 354, 355},22,&.{
        .{ .key=.{ .start=502,.end=538,.line=19,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=541,.end=658,.line=20,.kind= .@"loop" }, .arms=2 },
        .{ .key=.{ .start=1262,.end=1323,.line=42,.kind= .@"loop" }, .arms=2 },
        .{ .key=.{ .start=1797,.end=1842,.line=62,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=1858,.end=1889,.line=63,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=2053,.end=2082,.line=67,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=2359,.end=2416,.line=74,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=2432,.end=2463,.line=75,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=2665,.end=2702,.line=82,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=2715,.end=2736,.line=83,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=3133,.end=3408,.line=96,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=3421,.end=3442,.line=105,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=4030,.end=4071,.line=126,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=4090,.end=4141,.line=127,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=4786,.end=4806,.line=139,.kind= .@"bool" }, .arms=2 },
        .{ .key=.{ .start=4811,.end=4840,.line=139,.kind= .@"bool" }, .arms=2 },
        .{ .key=.{ .start=4960,.end=4995,.line=144,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=5025,.end=5102,.line=146,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=5649,.end=5690,.line=163,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=5708,.end=5729,.line=164,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=6077,.end=6163,.line=171,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=7965,.end=8002,.line=211,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=8306,.end=8324,.line=217,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=8306,.end=8341,.line=217,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=8352,.end=8383,.line=218,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=8519,.end=8570,.line=224,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=9068,.end=9087,.line=232,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=9091,.end=9113,.line=232,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=9580,.end=9630,.line=242,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=9895,.end=9943,.line=248,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=9960,.end=9989,.line=250,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=10065,.end=10199,.line=252,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=10273,.end=10291,.line=257,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=10273,.end=10351,.line=257,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=10273,.end=10378,.line=257,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=10499,.end=10666,.line=262,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=10669,.end=10942,.line=268,.kind= .@"loop" }, .arms=2 },
        .{ .key=.{ .start=10739,.end=10768,.line=269,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=11319,.end=11364,.line=284,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=11380,.end=11411,.line=285,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=11604,.end=11640,.line=289,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=11825,.end=11916,.line=295,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=11929,.end=11965,.line=296,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=12217,.end=12279,.line=302,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=12501,.end=12781,.line=308,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=12794,.end=12849,.line=315,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=13301,.end=13573,.line=325,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=13626,.end=13735,.line=330,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=13813,.end=13831,.line=332,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=13813,.end=13861,.line=332,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=14319,.end=14669,.line=343,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=14722,.end=14831,.line=348,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=14909,.end=14927,.line=350,.kind= .@"try" }, .arms=2 },
        .{ .key=.{ .start=14909,.end=14957,.line=350,.kind= .@"try" }, .arms=2 },
    });
}
