# BPOZ-106 ordinary-file swap adapter (held source)

The library writer from #241, exact `909bbdeb0b72f7713ce792dd3352a6cfbc112e85` tree
`27945ad5ed207730311d49adf38d7bf8587b5d03`, is the dependency
of this isolated new `apps/zxsh/src/host_swap_image.zig` module.
Its current evaluator integration basis is inspected (not changed)
at core successor `8a535ee5fe08b045a84d6b8a999ce2c0fdceb519`.
Do not import/wire the caller before #241 and #226 have actually landed
and the current core source is reconciled.

Exact adapter Git blob `5179518dca61aca8a67f20482c87df68820da52c`,
SHA-256 `a87dea04aba47fe5fbfae4e712dee072408e0e617b22845acdbe84b01ae56546`.

The only ambient image lookup is O_PATH/CLOEXEC. The actual held
inode must be regular; symlinks to a regular image resolve once.
The adapter opens a held native proc root, requires procfs type
0x9fa0, resolves self/fd through openat2 NO_XDEV, BENEATH and
NO_MAGICLINKS, checks the generated numeric proc entry is a symlink,
independently reopens that entry O_PATH and compares the actual
device/inode/type/size, then opens only that numeric descriptor
read-write (CLOEXEC, NONBLOCK, NOCTTY; never create/truncate).
The writable descriptor is checked again before entropy and every
bounded write, and before/after sync. It never reopens the ambient
pathname read-write. No physical block-device path, swap activation,
mounting, or fallback is present. Missing or unauthenticated proc
is a refusal. This is not a claim of an atomic transaction against
concurrent external mutation; observation of drift prevents further
operations and previous partial writes are not rolled back.

Uses actual native page size, exact checked library geometry,
secure native entropy and a zero-buffer positional file writer through
the previously qualified `swap_layout.writeWith`: ordered seek/write
for prefix, header and magic, then flush and sync. Bounds enforced
before writing; original size and unrelated bytes preserved by the
adapter. Too-small message is exactly `swap area needs to be at least 10 pages`.
Strict page-range/last-page bounds intentionally refuse oversize
instead of truncating header fields.

## Actual native local qualification

Pinned Zig 0.17.1 executable SHA
`54e29a48fdfb0bc37d4252742b8a9d21112e9f7a1e578236dd321a022e6a5a35`
ran `zig test -target x86_64-linux-musl -O Debug -lc --dep sys --dep rootfs -Mroot=host_swap_image.zig -Msys=sys/root.zig -Mrootfs=<exact-rootfs-root>`
with isolated source and exact production dependency modules:

| File | Exact Git blob |
| --- | --- |
| host_stat.zig | `7a19c9090aadda329f4a2848a68ad762d07aed03` |
| sys/root.zig | `e72bf2af608888e3a59c3635bdff56a4d96342a4` |
| sys/linux.zig | `3a823602967d3505ce3f139fed11d66b7360cff4` |
| sys/linux/swap_layout.zig | `f78be8763030e6af5a4201f10c9bbc31a647ae28` |
| sys/linux/device_signatures.zig | `f70de6d8f4ca0d287ff96e951cbe533fce5b790d` |
| sys/linux/device_signatures_fixture.zig | `1fca5b811f205879a5153155c24be47b6de77b02` |
| rootfs/root.zig | `427291837168904e7a7d79380762cd2470a084c7` |
| rootfs/sysstat.zig | `c749aed1f3104f9aa19e5954597698c9a5c531dd` |

Actual native x86-64 static ELF test product SHA-256
`03587fa0e4ec033110bebe3b2c40aa587f48a0ec08542dcac62ee97da8bb2972`
without PT_INTERP or dynamic section. Native Linux 6.18.64, UID1000,
CapEff zero, native page 4096. Full-rule Ziglint zero output, SHA
`e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855`;
pinned format check green. Initial incomplete scratch file-copy closure
failed before executing tests and was corrected by including the actual
existing sys dependency files. An initial deprecated formatting call
was caught by full-rule Ziglint and replaced with std.mem.printSentinel.

Final actual test log SHA
`230f708d2f2baa1544485cde46eb08c87087632f3bd44fe55e955d5f6307edee`:

```text
1/7 host_swap_image.test.actual private regular images keep size and every byte outside the reference header...OK
2/7 host_swap_image.test.prewrite identity rejects different device inode size or nonregular type...OK
3/7 host_swap_image.test.reopen uses the pinned ordinary inode after a private pathname replacement...OK
4/7 host_swap_image.test.ordinary path rejection does not create missing files or open directories for writing...OK
5/7 host_swap_image.test.ordinary symlink pins its regular target but never promotes a directory...OK
6/7 host_swap_image.test.actual private image growth after pin is refused before any header write...OK
7/7 host_stat.test.a probe tells directories, other files, links and nothing apart...OK
All 7 tests passed.
```

All nine actual regular image lengths, including three refusals, match
the earlier real source-built b293 normalized SHA-256 values from
[the library writer's reference receipt](../../libs/sys/tests/swap-writer-reference.md),
not merely a candidate-generated expected layout. Only UUID bytes are
normalized; all other bytes checked independently, and sizes unchanged.
Actual pathname replacement leaves the replacement entirely intact,
writes the already pinned inode, and verifies both descriptor CLOEXEC
flags. All physical block/character/FIFO/socket negatives are synthetic
type/identity checks; the actual controls use only private ordinary
files, directories and symlinks. Actual file growth was performed by
the private test owner to verify unchanged contents after prewrite drift
refusal, and not by the adapter. No host paths or device operations were
performed. No ARM or actual integrated script-visible runtime claim.

## Held exact future evaluator seam

Current core evaluator blob `8df5912f94ee41dd56659ad9bdfbf9a406d33223`
at `8a535ee5`: real dispatch currently includes `linux_mkswap` in
its unsupported grouped switch near lines 19654–19656.
After actual #226/#241 merges, add a distinct real Linux-only branch
for this operation, leaving the fake dispatch (near 15769) unchanged.
Call `host_swap_image.initialize(self.host.io, try self.hostPath(scratch, args.path(0)))`.
Map null to success Unit; map message to `failureValue(message,
"linux-mkswap", span)`, errno to existing `hostFailure`, and IO to
the same existing typed file-error mapping that partitionFailure uses
(OutOfMemory/Canceled propagated). The existing hostPath and actual
fake routing remain the authority; do not change host_partitions or
reuse its physical-block-admitting Device.open. Keep remaining
linux_swapon/swapoff, devices, loop and mount unsupported. Add explicit
host_swap_image test import in the existing actual test root if needed,
no separate machinery.

When the current graph permits it, qualify script-visible native ordinary
images against the actual b293 reference (all nine lengths and exact
typed too-small failure) and retained fake-branch tests; add canonical
caller rejection of regular-directory/nonregular/invalid-path inputs
without ever performing physical device operations. Run existing normal
native tests on x86 and ARM with exact source/product identity, not a
new parallel full qualification matrix. Until then, only this new
isolated module and its source-bound standalone native proof are held.
BPOZ-106 remains open for actual integration and the wider capability
scope.
