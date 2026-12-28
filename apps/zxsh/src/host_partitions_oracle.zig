//! Generated from the exact published b293 owned regular-file partition oracle.
pub fn Cases(comptime Table: type) type {
    return struct {
        pub const Case = struct { name: []const u8, size: usize, fill: u8, previous_gpt: bool, table: Table, status: []const u8, input_sha256: []const u8, output_sha256: []const u8 };
        pub const rows = [_]Case{
            .{ .name = "fixed-gpt", .size = 131072, .fill = 165, .previous_gpt = false, .table = .{ .label = "gpt", .id = "01234567-89ab-cdef-8012-3456789abcde", .sector_size = 512, .partitions = &.{
                .{ .index = 128, .start = 200, .end = 210, .size = 11, .kind = "c12a7328-f81f-11d2-ba4b-00a0c93ec93b", .uuid = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee", .name = "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx" },
                .{ .index = 3, .start = 64, .end = 127, .size = 64, .kind = "0fc63daf-8483-4772-8e79-3d69d8477de4", .uuid = "11223344-5566-7788-99aa-bbccddeeff00", .name = "root🚀" },
            } }, .status = "ok", .input_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4", .output_sha256 = "0f7a2959bf975bd2e17cfd1e317a2a9ce0afeb615ce173ead0ea2fab152fc865" },
            .{ .name = "invalid-dos-after-gpt", .size = 131072, .fill = 165, .previous_gpt = true, .table = .{ .label = "dos", .id = "invalid", .sector_size = 512, .partitions = &.{
                .{ .index = 4, .start = 64, .end = 127, .size = 64, .kind = "83", .uuid = "", .name = "" },
            } }, .status = "invalid DOS disk identifier", .input_sha256 = "0f7a2959bf975bd2e17cfd1e317a2a9ce0afeb615ce173ead0ea2fab152fc865", .output_sha256 = "0f7a2959bf975bd2e17cfd1e317a2a9ce0afeb615ce173ead0ea2fab152fc865" },
            .{ .name = "valid-dos-after-gpt", .size = 131072, .fill = 165, .previous_gpt = true, .table = .{ .label = "dos", .id = "0x87654321", .sector_size = 512, .partitions = &.{
                .{ .index = 4, .start = 64, .end = 127, .size = 64, .kind = "83", .uuid = "", .name = "" },
            } }, .status = "ok", .input_sha256 = "0f7a2959bf975bd2e17cfd1e317a2a9ce0afeb615ce173ead0ea2fab152fc865", .output_sha256 = "d07c801663604731f0b648336a8cd8c71c05932117e74411a6e02cf31104d5f9" },
            .{ .name = "generated-disk-and-part-uuid", .size = 131072, .fill = 115, .previous_gpt = false, .table = .{ .label = "gpt", .id = "", .sector_size = 512, .partitions = &.{
                .{ .index = 1, .start = 64, .end = 80, .size = 17, .kind = "0fc63daf-8483-4772-8e79-3d69d8477de4", .uuid = "", .name = "generated🚀" },
            } }, .status = "ok", .input_sha256 = "97feab15b0226dc35a78389c3b1058dc16828bac49c14ada7a450d2f5acfea35", .output_sha256 = "e9f919917ba8e7994b923a2f393e61e16228fe5c1f26d37a948fbc32f8921895" },
            .{ .name = "geometry-before-label", .size = 131072, .fill = 165, .previous_gpt = false, .table = .{ .label = "wrong", .id = "", .sector_size = 1024, .partitions = &.{} }, .status = "table sector size does not match device geometry", .input_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4", .output_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4" },
            .{ .name = "label", .size = 131072, .fill = 165, .previous_gpt = false, .table = .{ .label = "wrong", .id = "", .sector_size = 512, .partitions = &.{} }, .status = "partition-table label must be `dos` or `gpt`", .input_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4", .output_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4" },
            .{ .name = "small-dos", .size = 512, .fill = 165, .previous_gpt = false, .table = .{ .label = "dos", .id = "", .sector_size = 512, .partitions = &.{} }, .status = "device is too small for DOS", .input_sha256 = "2ea16988ca9a3b973ff11693e6de4bd078775655cd6715c5a06a120f71b3e827", .output_sha256 = "2ea16988ca9a3b973ff11693e6de4bd078775655cd6715c5a06a120f71b3e827" },
            .{ .name = "small-gpt", .size = 16896, .fill = 165, .previous_gpt = false, .table = .{ .label = "gpt", .id = "01234567-89ab-cdef-8012-3456789abcde", .sector_size = 512, .partitions = &.{} }, .status = "device is too small for GPT", .input_sha256 = "615cca7ac31785a5736092f672d8ff47e6d0fd19acde10e2d2139f52427020a9", .output_sha256 = "615cca7ac31785a5736092f672d8ff47e6d0fd19acde10e2d2139f52427020a9" },
            .{ .name = "dos-index", .size = 131072, .fill = 165, .previous_gpt = false, .table = .{ .label = "dos", .id = "", .sector_size = 512, .partitions = &.{
                .{ .index = 5, .start = 64, .end = 80, .size = 17, .kind = "83", .uuid = "", .name = "" },
            } }, .status = "partition index is invalid or duplicated", .input_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4", .output_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4" },
            .{ .name = "duplicate-index-before-extent", .size = 131072, .fill = 165, .previous_gpt = false, .table = .{ .label = "gpt", .id = "01234567-89ab-cdef-8012-3456789abcde", .sector_size = 512, .partitions = &.{
                .{ .index = 1, .start = 64, .end = 80, .size = 17, .kind = "0fc63daf-8483-4772-8e79-3d69d8477de4", .uuid = "11223344-5566-7788-99aa-bbccddeeff00", .name = "" },
                .{ .index = 1, .start = 90, .end = 95, .size = 0, .kind = "0fc63daf-8483-4772-8e79-3d69d8477de4", .uuid = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee", .name = "" },
            } }, .status = "partition index is invalid or duplicated", .input_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4", .output_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4" },
            .{ .name = "extent", .size = 131072, .fill = 165, .previous_gpt = false, .table = .{ .label = "gpt", .id = "01234567-89ab-cdef-8012-3456789abcde", .sector_size = 512, .partitions = &.{
                .{ .index = 1, .start = 64, .end = 80, .size = 0, .kind = "0fc63daf-8483-4772-8e79-3d69d8477de4", .uuid = "11223344-5566-7788-99aa-bbccddeeff00", .name = "" },
            } }, .status = "partition extent is invalid or outside the usable LBA range", .input_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4", .output_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4" },
            .{ .name = "overlap", .size = 131072, .fill = 165, .previous_gpt = false, .table = .{ .label = "gpt", .id = "01234567-89ab-cdef-8012-3456789abcde", .sector_size = 512, .partitions = &.{
                .{ .index = 1, .start = 64, .end = 80, .size = 17, .kind = "0fc63daf-8483-4772-8e79-3d69d8477de4", .uuid = "11223344-5566-7788-99aa-bbccddeeff00", .name = "" },
                .{ .index = 2, .start = 70, .end = 90, .size = 21, .kind = "0fc63daf-8483-4772-8e79-3d69d8477de4", .uuid = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee", .name = "" },
            } }, .status = "partition extents overlap", .input_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4", .output_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4" },
            .{ .name = "later-index-before-earlier-overlap", .size = 131072, .fill = 165, .previous_gpt = false, .table = .{ .label = "gpt", .id = "01234567-89ab-cdef-8012-3456789abcde", .sector_size = 512, .partitions = &.{
                .{ .index = 1, .start = 64, .end = 80, .size = 17, .kind = "0fc63daf-8483-4772-8e79-3d69d8477de4", .uuid = "11223344-5566-7788-99aa-bbccddeeff00", .name = "" },
                .{ .index = 2, .start = 70, .end = 90, .size = 21, .kind = "0fc63daf-8483-4772-8e79-3d69d8477de4", .uuid = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee", .name = "" },
                .{ .index = 129, .start = 100, .end = 110, .size = 11, .kind = "0fc63daf-8483-4772-8e79-3d69d8477de4", .uuid = "11223344-5566-7788-99aa-bbccddeeff00", .name = "" },
            } }, .status = "partition index is invalid or duplicated", .input_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4", .output_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4" },
            .{ .name = "dos-type", .size = 131072, .fill = 165, .previous_gpt = false, .table = .{ .label = "dos", .id = "", .sector_size = 512, .partitions = &.{
                .{ .index = 1, .start = 64, .end = 80, .size = 17, .kind = "zz", .uuid = "", .name = "" },
            } }, .status = "invalid DOS partition type", .input_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4", .output_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4" },
            .{ .name = "dos-extended-type", .size = 131072, .fill = 165, .previous_gpt = false, .table = .{ .label = "dos", .id = "", .sector_size = 512, .partitions = &.{
                .{ .index = 1, .start = 64, .end = 80, .size = 17, .kind = "05", .uuid = "", .name = "" },
            } }, .status = "empty and extended DOS partition types are unsupported", .input_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4", .output_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4" },
            .{ .name = "dos-uuid", .size = 131072, .fill = 165, .previous_gpt = false, .table = .{ .label = "dos", .id = "", .sector_size = 512, .partitions = &.{
                .{ .index = 1, .start = 64, .end = 80, .size = 17, .kind = "83", .uuid = "11223344-5566-7788-99aa-bbccddeeff00", .name = "" },
            } }, .status = "DOS partitions cannot store UUIDs or names", .input_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4", .output_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4" },
            .{ .name = "gpt-disk-id", .size = 131072, .fill = 165, .previous_gpt = false, .table = .{ .label = "gpt", .id = "invalid", .sector_size = 512, .partitions = &.{
                .{ .index = 1, .start = 64, .end = 80, .size = 17, .kind = "0fc63daf-8483-4772-8e79-3d69d8477de4", .uuid = "11223344-5566-7788-99aa-bbccddeeff00", .name = "" },
            } }, .status = "invalid GPT id GUID", .input_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4", .output_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4" },
            .{ .name = "gpt-type-id", .size = 131072, .fill = 165, .previous_gpt = false, .table = .{ .label = "gpt", .id = "01234567-89ab-cdef-8012-3456789abcde", .sector_size = 512, .partitions = &.{
                .{ .index = 1, .start = 64, .end = 80, .size = 17, .kind = "invalid", .uuid = "11223344-5566-7788-99aa-bbccddeeff00", .name = "" },
            } }, .status = "invalid GPT type GUID", .input_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4", .output_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4" },
            .{ .name = "gpt-zero-type", .size = 131072, .fill = 165, .previous_gpt = false, .table = .{ .label = "gpt", .id = "01234567-89ab-cdef-8012-3456789abcde", .sector_size = 512, .partitions = &.{
                .{ .index = 1, .start = 64, .end = 80, .size = 17, .kind = "00000000-0000-0000-0000-000000000000", .uuid = "11223344-5566-7788-99aa-bbccddeeff00", .name = "" },
            } }, .status = "invalid GPT type GUID", .input_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4", .output_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4" },
            .{ .name = "gpt-part-id", .size = 131072, .fill = 165, .previous_gpt = false, .table = .{ .label = "gpt", .id = "01234567-89ab-cdef-8012-3456789abcde", .sector_size = 512, .partitions = &.{
                .{ .index = 1, .start = 64, .end = 80, .size = 17, .kind = "0fc63daf-8483-4772-8e79-3d69d8477de4", .uuid = "invalid", .name = "" },
            } }, .status = "invalid GPT uuid GUID", .input_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4", .output_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4" },
            .{ .name = "gpt-duplicate-id", .size = 131072, .fill = 165, .previous_gpt = false, .table = .{ .label = "gpt", .id = "01234567-89ab-cdef-8012-3456789abcde", .sector_size = 512, .partitions = &.{
                .{ .index = 1, .start = 64, .end = 80, .size = 17, .kind = "0fc63daf-8483-4772-8e79-3d69d8477de4", .uuid = "01234567-89ab-cdef-8012-3456789abcde", .name = "" },
            } }, .status = "GPT UUIDs must be distinct", .input_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4", .output_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4" },
            .{ .name = "gpt-long-name", .size = 131072, .fill = 165, .previous_gpt = false, .table = .{ .label = "gpt", .id = "01234567-89ab-cdef-8012-3456789abcde", .sector_size = 512, .partitions = &.{
                .{ .index = 1, .start = 64, .end = 80, .size = 17, .kind = "0fc63daf-8483-4772-8e79-3d69d8477de4", .uuid = "11223344-5566-7788-99aa-bbccddeeff00", .name = "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx" },
            } }, .status = "GPT name exceeds 36 UTF-16 units or contains NUL", .input_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4", .output_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4" },
            .{ .name = "gpt-nul-name", .size = 131072, .fill = 165, .previous_gpt = false, .table = .{ .label = "gpt", .id = "01234567-89ab-cdef-8012-3456789abcde", .sector_size = 512, .partitions = &.{
                .{ .index = 1, .start = 64, .end = 80, .size = 17, .kind = "0fc63daf-8483-4772-8e79-3d69d8477de4", .uuid = "11223344-5566-7788-99aa-bbccddeeff00", .name = "bad\x00name" },
            } }, .status = "GPT name exceeds 36 UTF-16 units or contains NUL", .input_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4", .output_sha256 = "3f2d4db28a65f20104b452d76d08e6bb4fcb8626487add9210e55162d62c37f4" },
        };
    };
}
