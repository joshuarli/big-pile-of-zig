# BPOZ-106 current-source residual audit (read only)

Audited main `c9e95c213b86a92c36691a361ddb84b65c8ce99d` tree
`0fff2a28452e7b263d7a99acf29626fb9065bf92`, open mirror #63 and Z6
roadmap. Original issue cites f08f543d and describes missing pure package
writers, fake replay, discovery and supervisor. The pure foundation is
now materially ahead of that text; do not interpret the stale mirror as
an instruction to reimplement it.

- `libs/sys/src/linux/partition.zig` blob4206e7eeaab0354e9f3d451611d730236f8d2454:
  typed sparse bounded DOS/GPT Plan and `prepare`/in-memory writeFixture.
  Existing exact six native tests, three byte-exact 512-sector regular-file
  Rust cases (including invalid replacement left unchanged) and 4096-sector
  independent in-memory goldens. See `bpoz-106-partition-goldens.md`.
- Block discovery cb3093f3a5d28c402b29c19a41d89e7defef7a55: bounded caller-supplied
  sysfs scan, owned snapshot and device paths as names only. Actual 70-device
  mock; lint-corrected evidence documented. Package discovery's XSH-compatible
  saturating size is not physical geometry.
- PID1 2d874456bf164c6c1194322ac641ead83b23f5e5: flag observation and
  OwnedChild reducer preserving running/stopped/terminated, rejects foreign/
  malformed input atomically, four tests. Does not spawn, reap or own
  lifecycle. No actual supervisor claim.
- Existing pure signature scan 92 pinned Rust private regular-file cases,
  four 4096-model controls, and swap layout eight Rust private regular-file
  cases. `bpoz-106-pure-foundation.md` aggregate native21/21 and cross-module
  consumer2/2; no device operations.
- App `test_linux_storage.zig` blob039515cd383bc0638c6175c590587778ff19a946
  has prepare + bounded fixture replay with malformed/unknown/absent response
  checks; `test_linux_fake.zig` blob3c37be47bf70ddc11e731e157e3daf8a34d55c3d
  supplies test settings and deterministic event log. App private fake
  dispatcher exists, not equivalent to real privileged scenarios.
- `host_partitions.zig` blobeaaf949ce656f75dca5cd5eec557a1023a6271c3
  implements app read/write, regular-file or block-device descriptor handling,
  geometry and actual I/O publication. A previous exact c92bbc88 integrated
  app runtime observation passed eight private regular/fake controls on
  both arms including partition roundtrip/invalid atomicity, XFS signature/
  ENOTTY/ENOENT/unchanged bytes, fake discovery, fake child wait. Latest
  combined graph52679531269 applet gate red (not an applet completion;
  root-owned causal harness repair under way). Do not infer current
  integrated qualification from these older receipts.

## Potential nonprivileged source-only subtraction, dependency held

The app still duplicates pure DOS/GPT extent validation, GUID conversion,
UTF16 encoding and header/entry construction despite the package sparse
Plan. After the exact current applet replay clears, consider replacing
the encoding/validation **only** with `sys.linux.partition.prepare`.
The expected reduction is one canonical bounded metadata constructor,
not a rewrite of the device-adapter or supervisor.

Prerequisites: map every package error variant to the pinned app diagnostic
(including role-specific GPT GUID and invalid type), compare error precedence
when multiple input fields fail, avoid eager entropy acquisition changing
error/side-effect order; retain exact geometry and validation-before-publication.
Keep app descriptor and existing operational contract unchanged: DOS
first512 mutable bytes, trailing sector preserved at 4KiB, retire only
recognized primary/backup GPT header sectors; GPT whole-sector zero padding
and both independently checked arrays/headers; no unchecked offset
arithmetic, giant buffer or partial write on validation failure. An in-memory
fake sink may record planned metadata order, so all pure assertions remain
nonprivileged. Exact private ordinary-file fixture bytes can establish
only its file contract; no live block devices, mount, namespace, swap,
kernel reread, PID1 or elevated operation. Do not substitute new fake
results for the real capability gate. Do not change the operational
adapter until the coordinator assigns that source scope and actual old
and new app paths are compared against the pinned oracle.

`linux_storage_candidates.zig` blobee8d457e680d1aab64bd70fc59908468b54c85d7
is a distinct SCSI/NVMe controller+namespace discovery view with different
sort order, optional controller metadata and sysfs 512-byte sectors.
Do not conflate it with generic package discovery merely to reduce lines.

## Residual

Full fake compatibility/ZXSH integration and exact current native app
replay still need closure. Real device writes/sync/kernel reread, actual
mount/loop/swap and owned genuine supervisor fork/exec/wait evidence remain
Z6 named-capability items. No authorized quiet or privileged host was
accessed; no test was newly run, no implementation was changed. Do not
start the adapter ahead of applet replay. No BPOZ-106 closure or release
promotion follows.
