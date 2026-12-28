# Corrected #215 integrated native Linux artifact verification

Corrected PR head `d5d78f073c26db562b1b0c82d12f43aa2776ed2f`,
exact synthetic source checkout `b58e94c22aaa4d86a59113d97cd9d5846b41c3df`.
All 22 hosted checks passed in
https://github.com/joshuarli/big-pile-of-zig/actions/runs/52227037761.

Combined `qualification-linux-b58e94c22aaa4d86a59113d97cd9d5846b41c3df`
artifact ID `18021779280` (52,848 bytes) was independently downloaded.
GitHub digest and actual downloaded ZIP SHA-256 both
`64f19b45035ce3884169e9765d998fabde858a494997b5f12865e3e3031146ed`.
ZIP contained 60 unique, path-safe entries; CRC checks passed.

Exact source validation files, fetched from the synthetic checkout and
verified by Git blob identity, are:

- `tests/gates/linux/check_record.py`:
  `723930429f5318201558a6e2787c9145744fbbac`
- `tests/gates/linux/check_sharded_record.py`:
  `c90e8cf79331f8bc781249044321731debbdff64`
- `tests/xsh-contract/registry.tsv`:
  `8ac649ad80cec435f4f0a8e494a6420a17ae9b00`

Ran the exact source validator separately on the extracted
`qualification-shards-amd64` and `qualification-shards-arm64` trees,
with the synthetic revision above and matching `QUALIFICATION_ARCH`.
AMD64 nine shards, ARM64 ten shards; each exactly 11 required profiles,
23 required module-unit and three fixed steps (26 total) once, every
required step has nested executed `run test` evidence, all records refer
to the exact source revision and Zig 0.17.1 with `execution:native`.
Actual target identities `x86_64-linux.7.0...7.0-musl` and
`aarch64-linux.7.0...7.0-musl`. No emulated or unavailable records.
The attached independently generated manifest includes each shard's
results hash, profile records, complete lane count map and nested
execution flags.
