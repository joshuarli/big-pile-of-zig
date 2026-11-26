pub const Entry = @import("Entry.zig");
pub const Limits = @import("Limits.zig");
pub const Diagnostic = @import("Diagnostic.zig");
pub const tar = @import("tar.zig");
pub const zip = @import("zip.zig");

test {
    _ = @import("Entry.zig");
    _ = @import("Limits.zig");
    _ = @import("Diagnostic.zig");
    _ = @import("Bounded.zig");
    _ = @import("Checked.zig");
    _ = @import("time.zig");
    _ = @import("text.zig");
    _ = @import("codec.zig");
    _ = @import("tar/header.zig");
    _ = @import("tar/pax.zig");
    _ = @import("tar/Reader.zig");
    _ = @import("tar/Writer.zig");
    _ = @import("zip/format.zig");
    _ = @import("zip/Record.zig");
    _ = @import("zip/Archive.zig");
}
