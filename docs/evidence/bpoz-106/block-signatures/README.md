# BPOZ-106 pure block-signature scanner

Source-only integration candidate (no host block operations). Base BPOZ main 9decd4a6cbade1e78235ef3d85b0fccfa15f2ba6. Exact published Rust XSH b29303014216eda9e3ec3625f37d1b89d9003c34, source `src/modules/linux/block_control.rs` Git blob 00ef3a272cc28c635c6582296c33a1e60cdaf899, executable SHA256 4c98d578490d755316c8922bc7d582004b96dd26af490d204b3b36361b0b016f.

The existing `detectSignature` is a single-result legacy heuristic, not the XSH multi-signature contract; four incorrect length guards can index beyond the provided prefix. Preserve its legacy classification (including naked MBR marker), changing only actual bounds and adding an exhaustive short-prefix test. The new scanner is independently callable and returns all sorted exact offset/type/kind/magic matches, with a caller-supplied positioned read contract. Stack fixed at one 4096-byte GPT header, one 4096-byte CRC chunk, one 512-byte boot sector, ten-byte magic buffer, and bounded match array of 24 (23 possible probe invocations, before mutually exclusive/dedup checks). Offsets/ranges checked for overflow; no heap, device opening, mounts, writes, or privilege. Reader faults/budgets propagate rather than silently dropping a signature. Real device admission/read policies and ZXSH runtime wiring remain separate.

## Oracle and native focused verification

`oracle.py PUBLISHED device_signatures_fixture.zig oracle.json` independently constructs zero-filled sparse **regular files** in an isolated temporary directory from exact offsets and bytes, obtains XSH's read-only actual `linux.block_signatures` record list, and emits a generated Zig fixture array. It never invokes a write-device/partition/mount operation. Actual 92 independent regular-file observations include exact and truncated magic, all ext variants, FAT label/BPB/MBR partition validation negatives, all five supported swap page sizes and both magics, three btrfs superblock copies including 256 GiB sparse hole (maximum actual allocated file bytes: 16,384), multi-signature sorted output, independent GPT primary/backup header and array checksums, 19 valid-CRC malformed header field/range/overflow controls, and partial final sector. Four extra 4 KiB logical-sector cases use separate pure model controls, explicitly not real hardware results.

Reproduction: regenerate fixture and then `./zig fmt device_signatures_fixture.zig`; the native tests consume the exact generated fixture. Oracle raw JSON SHA256 082536e660631854edfee563524af9c93b72569eb862dcec7fc3f4e38a14f89e; generator SHA256 c7cc09a62f0b1e3f93a3dcf73656a49ffa81c87259546a4ab035066653121cab.

Native actual pinned Zig launcher 0.17.1 stable payload SHA256 aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051. `./zig test -OReleaseSafe -target x86_64-linux-musl --cache-dir <isolated> device_signatures.zig` and independently `device.zig`. Both actual tests executed on Linux AMD64. `zig fmt --check` and retained pinned ziglint on all three candidate source files exit 0. No full native app, real block/namespace actions, or ARM64 runtime claims.

Source-only commit 5fe8aa28471c0dbf88e6c0708828edb8811cfeac, exactly three changed files, all three tested Git blobs verified after push:
- `libs/sys/src/linux/device_signatures.zig` f70de6d8f4ca0d287ff96e951cbe533fce5b790d
- `libs/sys/src/linux/device_signatures_fixture.zig` 1fca5b811f205879a5153155c24be47b6de77b02
- `libs/sys/src/linux/device.zig` e27110d70382d9c17b993c730095c2eb956b941e

Integrator adds explicit `pub const device_signatures = @import("linux/device_signatures.zig");` in `libs/sys/src/linux.zig` and registers `src/linux/device_signatures.zig` plus `src/linux/device.zig` as standalone test roots in the existing `libs/sys/build.zig` test_files list so actual test declarations are exercised, not merely exported through a dependency module. Root owns shared export/build files and final native matrix. Do not infer ZXSH command readiness or close device-capability backlog from this pure fixture slice.

## Raw native test logs

```text
1/5 device_signatures.test.regular-file signatures exactly match all pinned XSH fixture records...OK
2/5 device_signatures.test.4 KiB logical-sector geometry model controls are independent of device access...OK
3/5 device_signatures.test.read budget failure during primary GPT array cannot yield partial success...OK
4/5 device_signatures.test.bounded bytes reader handles every short prefix and exact magic...OK
5/5 device_signatures.test.invalid sector geometry and reader failure are explicit...OK
All 5 tests passed.
1/1 device.test.legacy signature heuristic bounds every short input...OK
All 1 tests passed.

```
