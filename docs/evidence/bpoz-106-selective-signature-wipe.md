# BPOZ-106 pure selective signature wipe prerequisite

Independent from #226 and the ordinary swap writer/adapter. New
`libs/sys/src/linux/signature_wipe.zig` only; existing matcher,
exports, test registration and app/evaluator untouched. Base BPOZ
main `44b0297e52d57ae644a6d5c0f3ca8c832d8e1a53`, tree `8ae6ac3bba23496911d80dbe2ba7dcbcc1bb7af7`.
Candidate module blob `11d11daace36aaca6248d44061a8601106869c75`,
SHA-256 `4b3e459ac917a7d7bbfc507f855a73dbc494d477b4002c479240fbd49904a35c`.

## Source contract

Pinned Rust XSH b29303014216eda9e3ec3625f37d1b89d9003c34,
`src/modules/linux/block_control.rs` blob
`00ef3a272cc28c635c6582296c33a1e60cdaf899` lines 126–159:
validate all requested signed offsets before opening, recognize
all signatures once, resolve every requested selection or fail,
reread all selected actual magic before the first write, zero
only each requested magic span in the original request order
(including duplicates), and sync. Empty selection still scans
and syncs. First I/O errors are propagated; a late partial write
does not roll back earlier bytes. Unknown selection takes priority
over a potentially changed otherwise valid signature.

The pure module provides pre-acquisition `validateOffsets` and
a driver-only `wipeWith` for this order. Its sole recognition
mechanism is exact existing `device_signatures.zig` blob
`f70de6d8f4ca0d287ff96e951cbe533fce5b790d`. The bounded immutable
match set is looked up in three passes; no unbounded selected-vector
allocation, no duplicated scanner, no ambient path, device, fd,
privileged call or actual file/image I/O. Every selected match
must be within exact supplied geometry and bounded magic storage.
No selection mismatch or stale preflight can trigger a write.
The driver owns positioned reads/writes, sync and any partial failure.

## Actual native focused proof

Pinned Zig 0.17.1 executable SHA
`54e29a48fdfb0bc37d4252742b8a9d21112e9f7a1e578236dd321a022e6a5a35`.
Exact source trio isolated: module above, scanner blob above and
`device_signatures_fixture.zig` blob
`1fca5b811f205879a5153155c24be47b6de77b02`.
Executed `zig test -target x86_64-linux-musl -O Debug signature_wipe.zig`.
Native Linux 6.18.64 x86-64, UID1000, CapEff zero. Actual static
test ELF SHA `ef8676f24dd78b3e93ba86dbac7ad6bf346ca0eafe5958fbaa0ce5113c1e6db6`
with no PT_INTERP/dynamic section. Full-rule Ziglint output empty
(SHA `e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855`)
and fmt green. The first local compile caught a fixture variable
name shadowing; fixed only the fixture symbol before tests. The
first executed suite 11/12 failed because a test incorrectly
expected 96 in the 92-row Rust array; the other four are explicitly
separate geometry_cases. Corrected only the fixture inventory
iteration and added visible actual counters; final 12/12 passed:

```text
1/12 signature_wipe.test.recognition and selective wipe preserve request order duplicates and untouched bytes...OK
2/12 signature_wipe.test.negative and unknown selections cannot mutate a partially valid request...OK
3/12 signature_wipe.test.all selected magic is checked before the first zero write...OK
4/12 signature_wipe.test.every first read write and sync fault stops in order without rollback...20 injected first-fault positions plus partial-write control
OK
5/12 signature_wipe.test.empty selection still scans and syncs; invalid geometry never writes...OK
6/12 signature_wipe.test.selective wipe derives only the exact recognized magic spans over all sparse scanner fixtures...92 pinned + 4 model sparse recognized fixtures, 204 exact ordered zero spans
OK
7/12 signature_wipe.test.selective GPT wipe does not erase the other valid header...OK
8/12 device_signatures.test.regular-file signatures exactly match all pinned XSH fixture records...OK
9/12 device_signatures.test.4 KiB logical-sector geometry model controls are independent of device access...OK
10/12 device_signatures.test.read budget failure during primary GPT array cannot yield partial success...OK
11/12 device_signatures.test.bounded bytes reader handles every short prefix and exact magic...OK
12/12 device_signatures.test.invalid sector geometry and reader failure are explicit...OK
All 12 tests passed.
```

Raw final log SHA
`6816097539e8c94e81cf8996a4b5c76252aba074de2d09b8d1ae3e7451d82d79`.
All 20 actual injected positions include original scanner reads,
selected preflight rereads, writes and sync; the completed prefix
of the operation trace and every affected/untouched byte checked.
Separate partial-write injection preserves the one completed byte
and stops immediately. Unknown, negative, changed and short magic
cases have no writes; invalid geometry refuses before driver calls.
The sparse memory driver uses existing actual b293 *recognition*
oracle fixtures and four separately named 4-KiB model fixtures
(204 exact ordered zero spans, each selected twice in reverse
order; even large btrfs offsets require no actual image allocation).
The GPT selection test preserves the independently valid backup
after zeroing only primary magic. No claim of actual Rust wipe
execution, physical disk, device, actual owned image writes or
integrated runtime. All test mutations are to private in-memory
arrays or symbolic zero-span overlays.

## Held integration and next gate

After #226 converges the actual scanner/runtime and #241 merges the
writer, consider the ordinary-file-only pinned acquisition seam of
the separately staged swap adapter. Factor that seam only after
review; do not duplicate or relax it. The future caller validates
all signed offsets before acquisition, supplies actual ordinary
file size and 512-byte effective sector, implements exact bounded
positioned reads/writes plus sync on the verified regular inode,
then maps outcomes to reference kind linux-wipe-signatures:
negative `offset must be nonnegative`; unknown
`no recognized signature at offset N`; changed
`signature changed before removal`; raw I/O errors via first-error
mapping. Retain the existing fake route and non-Linux disposition.
Add the module export/existing native storage test root only with
that actual integration. The currently unhandled real
`linux_wipe_block_signatures` grouped dispatch in the semantic
candidate must remain unchanged until then.

The pinned `tests/xsh/stdlib/linux_block_control.xsh` blob
`169d9be768fea6bac03eb3207fb7d04d9b63bf4e` has explicit
owned-image missing-path, all-offset validation, duplicate selection,
known offset and validated GPT primary/backup tests. Re-run those
actual native ordinary-file tests on matched pinned products after
safe caller wiring and ordinary-file acceptance; no real block,
loop, mount or privileged qualification. Use existing normal CI,
not another parallel full matrix. BPOZ-106 remains open.
