# BPOZ-106 pure partition plan adapter

Independent follow-up to the already qualified pure foundation. Exact parent 173f6036065e333a9c527ceadc951725282703e6 (previous pure partition blob 4206e7eeaab0354e9f3d451611d730236f8d2454; frozen a0989daa534cfb2faf99ebbcbb8dd8b12c4f9d35 host writer blob eaaf949ce656f75dca5cd5eec557a1023a6271c3 identical on parent). No previous pure stage or shared build/agent files modified.

The app adapter now delegates header/partition-entry construction, GUID conversion and validation, UTF-16 naming, CRCs, extent ordering, and protective MBR detection to the single pure `sys.linux.partition` encoder. The source seam retains reference diagnostics and exact precedence via detailed error tags, one shared reference-ordered validation implementation, and demand-driven caller entropy. The pure DOS plan separately exposes whether to inspect old GPT headers, allowing the actual app to preserve old I/O ordering: primary read/conditional write, then backup read/conditional write, then full sector0. GPT writes complete padded MBR, primary array/header, backup array/header, sync and block kernel reread in the original order. No physical-block operation newly implemented or executed here; existing source ioctl remains only after successful sync on an actual block device, explicitly unqualified. Old allocator/UTF16 intermediate allocations are eliminated; remaining temporary sector buffers are freed and every injected OOM leaves fixture bytes unchanged. I/O/validation ordering is preserved except removed allocation failure opportunities, explicit bounded write geometry and stronger first-fault fidelity with the Rust oracle. Host read path unchanged except two pinned allocator-print API replacements and public type visibility lint correction; actual readback tested. Production host source 340→314 physical lines, pure source 355→408 (detailed seam/validation provider); net +27 justified boundary lines but duplicate metadata encoders removed. Generated fixtures/test-only code separate.

## Actual independently pinned Rust oracle

Published Rust XSH b29303014216eda9e3ec3625f37d1b89d9003c34, executable SHA256 4c98d578490d755316c8922bc7d582004b96dd26af490d204b3b36361b0b016f, exact source `src/modules/linux/block.rs` Git blob b286542d6fe6a72109d7b8781fac0c1df74087f0. `oracle.py PUBLISHED oracle.json --fixture host_partitions_oracle.zig` generated **23/23 actual ordinary owned regular-file observations**. Each case creates an exclusive new file under a private temporary directory and verifies regular status, single hardlink, unchanged inode and file length. Fixed GPT whole-image digest, invalid DOS replacement unchanged then valid DOS conversion, and independently normalized generated disk/partition UUIDs (validate original primary/backup CRCs, exact UUID version/variant/identity, then replace only GUIDs and associated CRCs with deterministic 0x10/0x20 provider outputs). Nineteen invalid-table cases compare exact Rust error messages and assert no changed bytes, including mixed overlapping/invalid slot, duplicate index before invalid extent, bad labels, geometry, GUID fields, DOS type and metadata, NUL/long name, too-small images. No block device, mount, loop or privileged operation. Raw oracle SHA256 25e48bba96aeb2f1363b71eb2d76078540148fddc27f473161e643a449ec8045; oracle generator SHA256 7a05e2a1733059e16792f197ec34501f8d3bac5d206c0fe3183b9a9950b13f87. Generated Zig fixture is formatted via pinned Zig before running tests.

## Exact focused native Linux qualification

Actual pinned Zig 0.17.1 Linux musl stable payload digest aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051. Extracted only exact parent sys source closure (no app-wide compiler). Overlay final pure source and exact leaf/fixture files. Commands:

```text
./zig fmt --check partition.zig host_partitions.zig host_partitions_oracle.zig
./zig test -OReleaseSafe -target x86_64-linux-musl --cache-dir <isolated> foundation/libs/sys/src/linux/storage_tests.zig
./zig test -OReleaseSafe -target x86_64-linux-musl -lc --cache-dir <isolated> --dep sys -Mroot=host_partitions.zig -OReleaseSafe -target x86_64-linux-musl -Msys=foundation/libs/sys/src/root.zig
```

Pinned previously built Ziglint checked all three exact source paths with explicit sys module import; exit 0, no findings. Actual pure aggregate **22/22**, preserving all prior21 plus new provider/first-fault check. Actual host leaf **8/8** includes every actual b293 oracle row replayed through candidate fake writer, exact before/after whole-image SHA256 and expected messages, ordinary owned temp file native `Device.open/write/read` GPT→invalid DOS→valid DOS full byte goldens/readback, 4 KiB pure geometry/padded IO goldens (not actual block), exact DOS partial I/O and every GPT stop stage, in-order entropy/refusal, both allocator failure sweeps. Fake reread tests do not invoke host ioctl; real owned temp file explicitly verified `device.block == false`.

Final code stage 6db7f113725e7bca2c21fdbdcdf96c4d622e84f5:
- `libs/sys/src/linux/partition.zig` exact blob 13c713854c96b4b52074a777d5d16aeb3f931e9a.
- `apps/zxsh/src/host_partitions.zig` exact blob 13fbb182d8e5ed135409e5c0f172eab9befe5ed3.
- `apps/zxsh/src/host_partitions_oracle.zig` exact blob 429d15d4533d5d8d932e3b55514df793c157e1f0.
All independently verified again on pushed source. Integrator preserves aggregate pure test root, and should explicitly import `host_partitions.zig` in the shared app test registry if transitive discovery is not already demonstrated. Full app/reference qualification, actual kernel/device and privileged gates remain outstanding; no claim of general ZXSH release readiness.

## Raw actual native receipts

```text
1/22 storage_tests.test_0...OK
2/22 pid1.test.subreaper query consumes the pointed-to int and checks syscall success...OK
3/22 pid1.test.subreaper query matches a read-only current-process kernel observation...OK
4/22 pid1.test.owned child preserves every exit code and signal without confusing stops with death...OK
5/22 pid1.test.owned child reducer rejects foreign and invalid observations atomically...OK
6/22 partition.test.DOS 4096-byte sectors preserve boot and trailing data and encode sparse slots...OK
7/22 partition.test.GPT matches full independent golden images and retires both headers on DOS replacement...OK
8/22 partition.test.GPT generated identifiers and UTF-16 names match 4096-sector golden...OK
9/22 partition.test.partition validation is atomic on bad DOS geometry, indices, extents and metadata...OK
10/22 partition.test.GPT rejects malformed UUIDs, duplicate identifiers, invalid names and ranges without any write...OK
11/22 partition.test.large and minimal geometry plans stay bounded without allocating a disk image...OK
12/22 partition.test.reference-ordered validation and demand-driven entropy retain first faults...OK
13/22 device.test.legacy signature heuristic bounds every short input...OK
14/22 device_signatures.test.regular-file signatures exactly match all pinned XSH fixture records...OK
15/22 device_signatures.test.4 KiB logical-sector geometry model controls are independent of device access...OK
16/22 device_signatures.test.read budget failure during primary GPT array cannot yield partial success...OK
17/22 device_signatures.test.bounded bytes reader handles every short prefix and exact magic...OK
18/22 device_signatures.test.invalid sector geometry and reader failure are explicit...OK
19/22 swap_layout.test.swap layout preserves all unowned bytes for each page size and partial tail...OK
20/22 swap_layout.test.oracle regular-file lengths match exact independent layout and no partial failure...OK
21/22 swap_layout.test.swap bounds and invalid geometry refuse before writes...OK
22/22 swap_layout.test.swap fixture is recognized by the independent block-signature scanner...OK
All 22 tests passed.
1/8 host_partitions.test.partition adapter matches exact GPT then DOS bytes and operation order...OK
2/8 host_partitions.test.partition adapter preserves full 4 KiB sector buffers and generated GUIDs...OK
3/8 host_partitions.test.partition adapter preserves DOS first-fault and partial I/O ordering...OK
4/8 host_partitions.test.partition adapter preserves geometry/slot/extent and entropy failure precedence...OK
5/8 host_partitions.test.partition adapter stops on each GPT I/O failure without a later sync or write...OK
6/8 host_partitions.test.partition adapter allocation failures are atomic and temporary storage is released...OK
7/8 host_partitions.test.partition adapter actual owned regular file matches published GPT and DOS byte goldens...OK
8/8 host_partitions.test.partition adapter replays every pinned ordinary regular-file oracle row...OK
All 8 tests passed.

```
