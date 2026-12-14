# Foundation replay on Linux x86-64 musl

Foundation: `88c37ad65c5261e6b0ca11ace62347496119a425`.
Target: `065c8f9889fd66af89a88f73cb46bd0fcc00a312`.
The exact-pin Rust replay reproduced 154 of 156 committed observations.
The two differences below are not passes; the foundation is unchanged.

| Case | Classification | Evidence |
| --- | --- | --- |
| `toml/input-forms` | Intentional target behavior change (BPOZ-316) | Foundation XSH's `test_toml_arrays_of_tables_and_explicit_representation_limits` expects date, time, and timestamp decoding to return `CodecError.UnsupportedValue`. XSH commit `a49b767da967fdca2c443a80a20d117342d46127` replaced those assertions with `test_toml_calendar_values_decode_as_strings` and maps TOML calendar atoms to strings. Both target-native tests pass; the unchanged foundation probe exits 3 at its first obsolete error assertion. |
| `rootfs/metadata-sparse-copy` | Filesystem requirement (BPOZ-317) | The replay reports source holes, retained holes and estimated hole bytes as true; the foundation reports all three false. Size and content still match. The host ext4 file reports a hole at offset 4,096 and data again at 4,190,208. Running the same target probe with its temp directory on ext4, Docker overlayfs and tmpfs returns all five booleans true in each case. XSH's native sparse-copy test skips if the source filesystem reports no holes. The hole-reporting environment was exercised, but the foundation replay did not reproduce; the no-hole case is **Needs environment**. |
