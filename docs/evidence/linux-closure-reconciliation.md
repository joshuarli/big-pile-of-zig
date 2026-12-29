# Test-only Linux closure reconciliation

This candidate reconciles `d3419296a201b57b5c910c7d429edbe0ebfda7d6`
with exact canonical main `206614de655095048f04902648684975af17d694`.
The original seven test/evidence commits are retained in merge ancestry.
Both descend from `0c0ffc27324aa0c93fc170335646b64cdd4d8862`. Since that
base, canonical main changed only fleet policy, owner decisions, reference
promotion documentation and TODO. All old test/fixture source blobs and
modes preserved unchanged. No canonical source, reference pin, provider,
or peer package/image pin changed.

| Work | Exact previous qualification | Disposition |
| --- | --- | --- |
| BPOZ-317 sparse regular-file observation | Native x86-64 run 52242561997 passed, rootfs and complete prior contract registry; source e1c00c0c. Original Mac bytes unchanged. | Ready for exact integrated narrow registry check, no ARM64/macOS claim. BPOZ-317 remains open meanwhile. |
| BPOZ-337 Dropbear fixture | Native run 52242915728, source 5e7192ae: 8 pass / 1 explicit immediate cancellation skip / 0 fail, 4/4 rekey. The workflow is correctly red on strict 9/9. | Fixture repair separately demonstrated; preserve published skip and unchanged original test. BPOZ-337 remains open pending integrated fixture scope acceptance. |
| BPOZ-11 native crypto | Native AMD64/ARM64 run 52244554668 green, test-only source 479b395f; hosted timing run 52248852218 red on both architectures. | Correctness only. Quiet timing, independent audit and owner production decision remain held. |

Sparse probe/case/expected bytes, registry blob
`097af1697a9798d56ac6103680b68facf0fa2f3c`, xsh oracle script, rootfs
test consumer and rootfs root implementation match the qualified
`e1c00c0c` blobs. The combined pilot test uses seven explicitly compared
stable-library API renames already in the modernization line; its
aggregate assertions remain 157/151 (146 behavior, 11 fixture registry
rows). The exact combined graph itself has not been re-run here.
The Dropbear consumer blob `e9cc23a9148d29d835ff5447698f3683fe0ddf7e`,
Dockerfile and all four repair scripts are exact source match to the
earlier proof; the helper is deliberately mode 100644 and invoked with
`sh` (not chmod'd or executed directly). Crypto comparator, oracle,
timing helper and primitive harness source matches the earlier exact
test-only proof. Both timing jobs refused guest-noise admission; no
formal constant-time or production conclusion follows.

Canonical BPOZ-338/reference and BPOZ-11/production decisions/issue records
are preserved byte-for-byte. As of this preparation the canonical TODO
next ID is 339 and no mirrored 339 issue exists. The older unmerged
proposed Dropbear residual ticket 338 is therefore staged as BPOZ-339
(Next340); the original document is retained in history and the current
named evidence is [BPOZ-339](bpoz-339-dropbear-donor-provenance.md).
Revalidate current Next and owner decisions at actual integration before
creating/closing any mirrored issue; this preparation creates none.
The immediate cancellation remains a real unresolved race hypothesis;
post-RxData diagnostic PASS is not a substitute.

After canonical reference delivery, rebase/reconcile any intervening
main changes first. For this exact combined tree, run only the needed
native `./zig build test-xsh-contract` and rootfs scoped test
`./zig build test-unit -Dmodule=rootfs` on regular-file fixtures,
and final focused disposable peer/rekey fixture checks with the original
cancellation skip visible. Scope closure to observed qualification,
not a new full matrix or physical device operations. Do not mark the
original cancellation as a pass. BPOZ-11 stays open with owner decision
and quiet deployment-host evidence required.
