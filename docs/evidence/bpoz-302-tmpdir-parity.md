# BPOZ-302: native runner TMPDIR path parity

Issue [#45](https://github.com/joshuarli/big-pile-of-zig/issues/45).
This is a bounded local reproduction, not a fix or entire ticket closure.
The canonical Rust source remains b293. No native consumer, reference,
discovery or host configuration was changed.

Candidate: exact #226 focused product source `6004364f498fcf6badcc3744778751944e47bbf5`,
tree `bcc5016a0c6bcd3673d0d98bfb4f53ae90160354`; actual
[run 52547211112 artifact 18159263094](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52547211112/artifacts/18159263094),
54,418,067 bytes, SHA-256
`c75ba4132f4b8ea8c1e377918d77e2a5356de198a5e72ce61c6ab3d07916a419`,
unique ZIP entries and every member CRC checked. All three products
match the exact recorded SHA-256:

* zxsh `d58e6103ee8f1a2ef32718a84041219953385e8722bd35bed16f07f2231618ac`
* zxsht `ec88bab108bdf55d2219c72e808e776266e9867e0e57b3247a35a9a5cdcd4b44`
* helper `cc96702b83c1b779fc4b813ede57d0e4e11010b086b68aa79e12ce7ae9813a86`

Oracle: actual pinned Rust b293 release (not the distinct source-built
verification profile), version `xsht 0.0.1 (b29303014216eda9e3ec3625f37d1b89d9003c34)`,
static x86-64 musl PIE xsh SHA
`4c98d578490d755316c8922bc7d582004b96dd26af490d204b3b36361b0b016f`,
xsht SHA
`8083ce60ddf32bf51e7036a4b2a30a996f99e1eebede9d4e1d82bdfced582fa7`.
The candidate zxsht/zxsh were actual native x86-64 static ELF. Native local
Linux 6.18.64 x86-64, UID 1000, CapEff zero. No host namespaces or system
operations.

## Actual observations

All cases invoked each actual runner with
`test --nocapture --exact-id tests/root.xsh::test_root`, in a separate
owned private cwd containing `tests/root.xsh`.
Minimal environment: PATH starts with the respective actual binary
directory followed by /usr/bin:/bin, HOME equals case cwd, LC_ALL=C and
the explicit TMPDIR listed below. Case root contained ordinary directories
`actual`, `existing`, `shared` (the latter explicitly mode 0777
nonsticky); relative symlink `link -> actual`; regular `not-dir` with
exact text owned. Every arm started independently with missing/nested
absent and a 20-second outer timeout not reached. Fixture bytes
SHA-256 `5f1c23e419e934136115a599f6358683d90fcac2e5dc345f6046eb538fa4a804`:

```xsh
test test_root { |ctx|
  print ctx.temp_root.display()
  assert ctx.temp_root.display().starts_with("/"), "temporary root is not absolute"
  assert ctx.temp_root.display() == ctx.temp_root.resolve()?.display(), "temporary root is not canonical"
  (ctx.temp_root / "owned-marker").write("owned")
}
```

| TMPDIR | Rust status | ZXSH status | Observed |
| --- | ---: | ---: | --- |
| actual absolute | 0 | 0 | Both canonical |
| actual relative | 0 | 1 | ZXSH relative root |
| existing/../actual | 0 | 1 | ZXSH unnormalized .. |
| link | 0 | 1 | ZXSH still symlink-relative |
| empty | 0 | 1 | Rust canonical cwd, ZXSH relative leaf |
| missing/nested | 0 | 1 | Rust created both parents; ZXSH FileNotFound |
| shared | 0 | 1 | Rust canonical unsafe-to-exempt base, ZXSH relative |
| not-dir | 1 | 1 | Rust contextual per-test failure; ZXSH global NotDir |

Rust 7/8 successful, ZXSH 1/8. The negative non-directory case is a
real remaining diagnostic mismatch, not passing parity. All 16 terminal
records retained in [JSONL](bpoz-302-tmpdir-receipts.jsonl), with only
the privately owned per-case absolute prefix replaced by
`<CASE_ROOT>`; dynamic timestamps, names, status and all output otherwise
preserved. Pre-normalization raw file SHA
`97c628254afd4f82f40f554bf1af954e401b7fa6aa6983b6a95cc11c268861ee`;
normalized JSONL SHA
`493cc11ba1f24a73a4684fbb9895f6fc4130a6844741f4d12e9990eb5b62d588`.
Every test root was absent after each invocation; the ordinary not-dir
file remained unchanged. Missing parent creation was separately observed.

## Source-bound integration seam

Rust `crates/xsht/src/xsht/test.rs` blob
`191a122ad46092b9a3e93e09200856fb17fc3eeb` at lines 1877–1881 creates
the complete temporary root with create_dir_all then canonicalizes
the actual root; it clears inherited setgid afterwards and reports
creation error as a per-test failure. Candidate `apps/zxsh/src/main_xsht.zig`
blob `6ec762f27170899f6f4663784afe1a0c3c03eb69` line 422 stores TMPDIR
verbatim (default /tmp); lines 2241–2262 join a generated leaf, create
only that leaf, clear inherited setgid, return the unnormalized path.
Descriptor-based cleanup is separate `temp_root.zig` blob
`a86588bff7be83f6249188ad551847369eaa10a1`.

Experimental runner-scratch source
`022cc455d80aeb6eb19fccb5dd72de5173885a3e` overlaps exact
`main_xsht.zig` blob `edcc1c0b0b748d234e8145aedb00486e65144bdd`:
`executeTests` creates a scope only for actual runnable cases,
`OwnedRunScope.create` canonicalizes the configured base and grants
discovery authority only for its owned exclusive inner directory.
Unsafe nonsticky parents preserve ordinary behavior without authority,
but currently retain the original lexical temp_base; missing base would
fail realPath before any per-test root. This is source inspection only:
the integrated scratch successor was not executed.

Recommend adapting this single integrated seam, not an independent
patch stack: create missing configured base only when actual runnable
cases need it, preserve empty-as-cwd and canonical ordinary root paths
independently of scratch authorization, use authentic parent/leaf
identity and exclusive ownership, fail closed without widening discovery
authority, and preserve exact cleanup and invalid-base diagnostics.
An unsafe ordinary base must not gain discovery exemption merely by
canonicalization. Keep no-run/list-only cases mutation-free. No lexical
normalization alone, no unsafe fallback authority, no base tree deletion.
Use the above eight cases, include nonsticky/relative and malformed base
controls, plus no selected cases, actual scratch identity and stale
scope negatives, existing nested runner discovery/coverage controls
and prior protected fixtures in the integration lane's native proof.

W9 semantic successor `8a535ee5fe08b045a84d6b8a999ce2c0fdceb519`
does not itself settle this conduct (its immediate change is check.zig,
not runner root handling). Scope remains held for shared scratch owner
integration. No new build or hosted run was started by this audit.
