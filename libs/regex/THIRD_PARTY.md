# Third-party code

| Path | Donor | Commit | License |
| --- | --- | --- | --- |
| `donor/` | `pedronaugusto/spectra` | `70a532630a891d5d9e78f999aed03cb16e19da45` | MIT; re2 BSD, regex MIT and test262 BSD notices under `donor/LICENSES/` |
| `deps/aegis/` | `pedronaugusto/aegis` | `f52eabef3ec6534c3a74bea3a3b7d95a91ce2581` | MIT |
| `deps/xenoglyph/` | `pedronaugusto/xenoglyph` | `ab4d38189cb723e4f102b611ed818380da56c750` | MIT |
| `deps/ladar/` | `pedronaugusto/ladar` | `ee89780739434a8a1e1e7a9d94fceedc63ab0238` | MIT |

Each snapshot keeps its unmodified `LICENSE` and `.donor` marker. The wrapper
in `src/` is first-party code; the donated sources keep their own module
imports and are never modified by the wrapper.

The spectra snapshot carries a local Rust text mode for regex-lite. It keeps
scalar matching while using ASCII shorthands, boundaries and case folding.
