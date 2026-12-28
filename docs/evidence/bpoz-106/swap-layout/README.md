# BPOZ-106 pure swap layout and integrated storage contracts

Candidate source stage a86c873dbabe300b72bcc65f6deb9a985c1c2693, generated against the exact combined pure foundation ea7ba41aa530ed107b0bcebb29543d6fa4c64c4b. Source branch wip/bpoz-106-swap-layout is based on signature code stage, so root integrates the three exact new files into its combined foundation instead of replacing shared files. No real block device or privileged action was run.

## Actual independently verified regular-file Rust oracle

Published b29303014216eda9e3ec3625f37d1b89d9003c34, `src/modules/linux/real/device.rs` Git blob cd1a180735c6e1ade0ce81bf31ca13dac7f90e24. Exact published executable SHA256 4c98d578490d755316c8922bc7d582004b96dd26af490d204b3b36361b0b016f. Oracle script SHA256 34ee909566ce46f2206e8965883b697c970b887f40b8fef08c17c8e6a57e495a, raw output receipt SHA256 9a328af09a1cb98bcd5a9aae8f8a39b72e35dc0f6600deaf5184fa05d5e97641.

`oracle.py PUBLISHED oracle.json` creates each disposable regular file with exclusive creation under a private temp directory, verifies regular mode, nlink=1, inode and length before/after, and invokes XSH `linux.mkswap` on that owned file only. Actual 8/8 native regular-file rows: 0, one page, 10 pages minus one byte (all failures, unchanged), exactly 10 pages, 10 pages+1, 11 pages−1, exactly 11 pages, 1 MiB (success). Exact whole-file bytes match independent byte model except 16 UUID entropy bytes normalized to fixed caller bytes; header gap/trailing data unchanged. No swap activation, external device, mount, symlink, FIFO or host privilege. Actual page4096 only. The pure candidate also verifies all five supported page sizes, but those are pure layouts rather than actual non-4K host evidence.

The layout retains exact 1024-byte zero prefix, 516-byte header, version1/floored final page, caller-supplied unmodified entropy and 10-byte magic at end-of-page. All geometry validated before the first in-memory write. Intentionally refuse on-wire last_page > u32 instead of the Rust cast truncation; this hardening is source-confirmed and tested in pure candidate, not an actual enormous reference file experiment. No allocation, file access, random source or privilege in candidate.

## Actual combined pinned Zig focused tests

Verified foundation source blobs: partition 4206e7eeaab0354e9f3d451611d730236f8d2454, strict signature f70de6d8f4ca0d287ff96e951cbe533fce5b790d, signature fixture 1fca5b811f205879a5153155c24be47b6de77b02, legacy device e27110d70382d9c17b993c730095c2eb956b941e, PID1 2d874456bf164c6c1194322ac641ead83b23f5e5, foundation linux exports 91c3c77719546e82da48537f841ab80e22ceb569. Local tested overlay added only `pub const swap_layout = @import("linux/swap_layout.zig");` after device_signatures, exact local combined linux blob 3a823602967d3505ce3f139fed11d66b7360cff4; root owns shared source final integration.

Actual pinned launcher Zig0.17.1 stable validated Linux x86-64 musl payload SHA256 aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051. `zig fmt --check` and pinned ziglint clean. Standalone actual `zig test -OReleaseSafe -target x86_64-linux-musl src/linux/storage_tests.zig` discovered all 21 tests: one aggregate import root, four PID1, six partition, one legacy device, five strict signatures, four swap. All passed; no duplicate scanner tests in the swap root. Separate actual `zig test -OReleaseSafe -target x86_64-linux-musl --dep sys -Mroot=tests/device_storage_contract.zig -OReleaseSafe -target x86_64-linux-musl -Msys=src/root.zig` passed 2/2 with the actual combined module exports.

- `libs/sys/src/linux/swap_layout.zig` blob ab6f490d16eb2b44028f181d100374089b3ec632
- `libs/sys/src/linux/storage_tests.zig` blob ef2701b87754374a8c03946b8905457598b4b44a
- `libs/sys/tests/device_storage_contract.zig` blob da2855410f927709584a94401ec81ea730d3aead
All exactly verified from the pushed branch after actual test execution.

Root integrates:
1. `linux.zig` export swap_layout after device_signatures, exact local overlay tested.
2. Replace four standalone pure test root registrations (`src/linux/pid1.zig`, `partition.zig`, `device.zig`, `device_signatures.zig`) in `libs/sys/build.zig:test_files` with a single `src/linux/storage_tests.zig`. New swap tests already discovered by this root. Keep existing linux_test.zig block-discovery test suite and register `tests/device_storage_contract.zig` independently for actual named-module import coverage.
3. Existing test runner, target/cwd rules remain; no new CI lane, no privilege claims. Combined exact native matrix still required. This reduces redundant compiler invocations without dropping any prior test declarations.

## Raw native receipts

```text
1/21 storage_tests.test_0...OK
2/21 pid1.test.subreaper query consumes the pointed-to int and checks syscall success...OK
3/21 pid1.test.subreaper query matches a read-only current-process kernel observation...OK
4/21 pid1.test.owned child preserves every exit code and signal without confusing stops with death...OK
5/21 pid1.test.owned child reducer rejects foreign and invalid observations atomically...OK
6/21 partition.test.DOS 4096-byte sectors preserve boot and trailing data and encode sparse slots...OK
7/21 partition.test.GPT matches full independent golden images and retires both headers on DOS replacement...OK
8/21 partition.test.GPT generated identifiers and UTF-16 names match 4096-sector golden...OK
9/21 partition.test.partition validation is atomic on bad DOS geometry, indices, extents and metadata...OK
10/21 partition.test.GPT rejects malformed UUIDs, duplicate identifiers, invalid names and ranges without any write...OK
11/21 partition.test.large and minimal geometry plans stay bounded without allocating a disk image...OK
12/21 device.test.legacy signature heuristic bounds every short input...OK
13/21 device_signatures.test.regular-file signatures exactly match all pinned XSH fixture records...OK
14/21 device_signatures.test.4 KiB logical-sector geometry model controls are independent of device access...OK
15/21 device_signatures.test.read budget failure during primary GPT array cannot yield partial success...OK
16/21 device_signatures.test.bounded bytes reader handles every short prefix and exact magic...OK
17/21 device_signatures.test.invalid sector geometry and reader failure are explicit...OK
18/21 swap_layout.test.swap layout preserves all unowned bytes for each page size and partial tail...OK
19/21 swap_layout.test.oracle regular-file lengths match exact independent layout and no partial failure...OK
20/21 swap_layout.test.swap bounds and invalid geometry refuse before writes...OK
21/21 swap_layout.test.swap fixture is recognized by the independent block-signature scanner...OK
All 21 tests passed.
1/2 device_storage_contract.test.partition writer and independent scanner agree on exact GPT and DOS transitions...OK
2/2 device_storage_contract.test.4 KiB logical-sector writer/scanner model and swap layout remain independent...OK
All 2 tests passed.

```
