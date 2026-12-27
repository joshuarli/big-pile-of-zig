# Third-party code

| Path | Donor | Commit | License |
| --- | --- | --- | --- |
| `donor/` | `pedronaugusto/spectra` | `70a532630a891d5d9e78f999aed03cb16e19da45` | MIT; re2 BSD, regex MIT and test262 BSD notices under `donor/LICENSES/` |
| `src/Backtrack.zig` | XSH `third_party/regex-lite` | `6aa5a740ab1fb218bad6ec161c96edbfda9d99c8` | MIT, notice in `src/BACKTRACK-LICENSE`; a port to Zig |
| `deps/aegis/` | `pedronaugusto/aegis` | `f52eabef3ec6534c3a74bea3a3b7d95a91ce2581` | MIT |
| `deps/xenoglyph/` | `pedronaugusto/xenoglyph` | `ab4d38189cb723e4f102b611ed818380da56c750` | MIT |
| `deps/ladar/` | `pedronaugusto/ladar` | `ee89780739434a8a1e1e7a9d94fceedc63ab0238` | MIT |

Each snapshot keeps its unmodified `LICENSE` and `.donor` marker. The rest
of `src/` is first-party code. The spectra snapshot carries a local regex-lite
mode in `Syntax.zig`, `syntax/parse.zig`, and `hir/translate.zig`. The mode
matches Unicode scalars with ASCII shorthands, boundaries and case folding.
As in regex-lite, a group under `{0}` is no group, and a count after inline
flags repeats what is before them. `Regex.zig` reads a group number in a
template as Rust does. `donor/src/fuzz.zig` and `test/property.zig` run the
donor's properties on the fuzzer; three donor tests give their memory back, and
one runs more cases to meet its own count.
