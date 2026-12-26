//! The WBMP encoder's 64-pixel blocks in optimized code. LLVM 23 compiled the
//! earlier packing wrong for AVX2, in release builds alone, so the Debug unit
//! tests passed over it. build.zig builds this file and `image` ReleaseFast.

const std = @import("std");
const image = @import("image");

test "each pixel of a 64-pixel block sets its own bit" {
    for (0..64) |x| {
        var pixels: [64]u8 = @splat(0);
        pixels[x] = 255;
        const src = try image.PixelBuffer.init(&pixels, .gray8, 64, 1);
        var file: [16]u8 = undefined;
        var w: std.Io.Writer = .fixed(&file);
        try image.wbmp.encode(&w, src, .{}, &.{});

        // Type 0, no extension headers, 64 by 1, then a bit per pixel.
        var want = [_]u8{ 0, 0, 64, 1, 0, 0, 0, 0, 0, 0, 0, 0 };
        want[4 + x / 8] = @as(u8, 0x80) >> @intCast(x % 8);
        try std.testing.expectEqualSlices(u8, &want, w.buffered());
    }
}
