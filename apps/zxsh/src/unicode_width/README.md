# Terminal width data

The cell functions port the non-CJK width rules of `unicode-width` 0.2.2,
commit `9d98411769fe13c7c18cab0b3fbbab29ba8350ea`. Rust XSH 2c92eebef uses
this version, whose tables describe Unicode 17. The crate's MIT license
applies to the port and the derived data.

The byte file concatenates the first 136 bytes of `WIDTH_ROOT`, the first
16 rows of `WIDTH_MIDDLE`, the first 163 rows of `WIDTH_LEAVES`, and all
seven rows of `EMOJI_PRESENTATION_LEAVES` from `src/tables.rs` in that
revision. The root stops at the last row reachable by a Unicode scalar.
`ranges.zig` expands the three packed range lookups for text presentation,
emoji modifier bases, and non-transparent zero-width characters into sorted
scalar pairs. The TUI layer applies the pinned shell's sanitization and
clustering policies before consulting the width rules.
