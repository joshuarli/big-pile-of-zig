# Current Buildlib trial: module-graph blocker

BPOZ-339 is the next consumer implementation and qualification step after the b293
reference promotion. The existing opt-in Buildlib trial now uses the published
`f95f0d4047e7d72aabe1813d836346b7701e498c` archive via
[Buildlib #211](https://github.com/laputa-systems/buildlib/pull/211), merged as
`fbc60d78fb003b8314c4cc1ed1fd2599426ac943`. Its main branch
[comparison](https://github.com/laputa-systems/buildlib/actions/runs/52901965544)
matched **614/628 native cases and 10/10 commands**, with exactly 14 known
differences, no NEW/GONE, and a saved release cache. Twelve nested
package/bootstrap/setup cases are missing `xsht module-graph`; the other
two are unsupported `module.path` and a different archive refusal diagnostic.
Production remains on Buildlib's locked Rust XSH/XSHT `05cec99bc39763b404473e53a82a91b471a5f492`.

This integration slice brings the hermetic module graph and regular-file
acquisition to BPOZ main independently of the broad #226 convergence branch.
It does not publish or promote a successor archive; BPOZ-342 still gates that.
The post-pin oracle's fixture blob is unchanged at XSH master
`6bfee0967a2d1020d6071af23c0c384d4eda1560` (1,018 commits ahead of b293).
The module graph command was not in the b293 reference, so its current-consumer
qualification remains separate from the immutable native ratchet.

## Standalone integration candidate, December 31

The staged-only archive for source `18cec804c884f16e0a942e98a1cca1b303094827`
(tree `75c5da31f30ae0862d4d47cf96c88bae96d7230c`) was built and checked in
[run 52907060484](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52907060484).
Archive SHA-256 `5fd90749c2e211d04239128a0f6f8cf7b2fa9afa574ac69d36baff0b4dfd7aa0`;
[raw verification artifact](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52907060484/artifacts/18306102385)
ZIP SHA-256 `acdc35e2210480815e28b54991471fd20625cf04cde12898422fc19f99288c36`.
The unchanged full Buildlib comparison against `fbc60d78fb003b8314c4cc1ed1fd2599426ac943`
reported **626/628 native cases and 10/10 commands**; all twelve required
module-graph differences were GONE, the two unrelated listed gaps remained,
and no NEW differences appeared. The verification job remained red.

The independent native AMD64 artifact replay authenticated all three extracted
static binaries against the archive manifest, and used the same Buildlib tree
`519ba39426374070277ca66aa652313f5ad3d3ea` and pinned Rust pair. A JSON exact-ID
selection and ordinary regular executable aliases corrected the focused
consumer runner precondition; the twelve nested cases passed 12/12 on both
arms. Replaying the unchanged nine-case donor blob under a standard tests/
discovery directory gave Rust 9/9 and ZXSH 7/9. The remaining differences are
explicit holds:

- The entry symlink outside the root is refused before opening external
  source. The donor expects the name of a subsequent import from that outside
  source. Do not read external module contents to manufacture that diagnostic.
- The graph command already reports cycle members, but normal script
  execution reports the original b293 cycle diagnostic without members.
  Direct replay with the exact b293 verification executable confirmed that
  the canonical reference also omits this note; the current post-pin Rust
  executable includes it. This is not a canonical-reference regression.

Neither difference is waived. Ordinary CI also remains red (new deprecated
print alias in rootfs and an unchanged walk allocation-failure test); the
rootfs alias is corrected in the follow-up source, for which these binary
receipts are not a new qualification. No release or ratchet promotion.

## Historical exact proof (pre-adoption)

[Run 52539828907](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52539828907),
job `162554470706`, [artifact 18151398676](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52539828907/artifacts/18151398676)
(18,071 bytes, SHA-256 `ee844fe01fa152ec83ecb5e74f7b2cb8469fde402c88580fe5f3fdcbacf13e15`).
Independent verification checked all 42 ZIP members and retained comparison stdout, direct
graph results, typed package case events, both runtime identities and the exact NEW/GONE
list in the [immutable machine receipt](https://github.com/joshuarli/big-pile-of-zig/blob/11da1b65f272a572ef4da8b45df3e28e131c9432/docs/evidence/buildlib-current-f95-trial.json).

- Buildlib `03db65ffba87e79d87d8baa8cd0d95d4f1dc4bbc` (tree `5bdaa0fc49507c825e2fd1e22f2683c1d5987595`), production Rust pair as above, unchanged comparison script `a80fab2a0862bef047e984ed4cda51566136bb84`.
- ZXSH `f95f0d4047e7d72aabe1813d836346b7701e498c`, exact experimental ReleaseSafe package, `native_tests=false`, canonical b293 pin, producer artifact `18150893484` inner SHA-256 `635a23e4bd7f023c34ad050e6828c115ad929490900019ec2463cc0a378ecf92`. The package was staged-only in this proof.
- Unchanged Buildlib comparison: **577/588 native cases and 10/10 commands**, exit 1. All 16 old listed difference IDs were GONE, 11 NEW. Two file-level GONE rows (bootstrap and package) now report individual nested-case failures; this is not complete closure of those files.

The direct command `xsht module-graph --root src/buildlib/xsh --entry tool_install.xsh --format json`
exited 0 under Rust with schema 1, its real runtime revision and seven modules
(`elf_file`, `http_status`, `image_bytes`, `lock_text`, `targets`, `tool_cache`,
`tool_install`). ZXSH returned 2, empty stdout and
`xsht: unknown command 'module-graph'`.

The unchanged package test file passed 11/11 on Rust, 4/11 on ZXSH; each of the
seven failing typed case reasons includes that exact missing-command diagnostic.
The other four NEW cases are the nested bootstrap consumer tests, whose shared
`nested_consumer` helper first calls the same package command and asserts it
succeeds (source attribution, not additional raw failure diagnostics). The
pair-identity refusal test and all ten old commands already match.

## Acceptance

Implement the schema-1 graph via ZXSH's own loader, with an explicit hermetic root
and real runtime revision. Replay the nine [current Rust controls](https://github.com/laputa-systems/xsh/blob/1e120b4f4ded33c6279bcdfa881cb00241e5298c/tests/xsh/module-graph.xsh)
(blob `5f5d45c39507ed0e223c0321f1ef7fd92d6f378e`), the actual seven-module graph,
all previously identified nested cases, and the latest bound consumer comparison.
The current 628-case denominator has twelve module-graph-dependent failures;
require their closure, keep other known failures exact, and report all NEW/GONE.
The two other differences remain separate compatibility gaps, not a waiver or
completion of the ticket's full consumer acceptance.
Remove only actually GONE allowlist entries; if Buildlib moves, bind and qualify the
new denominator. This post-b293 consumer work does not change the canonical
ratchet. Do not move the Buildlib trial until the exact product is published and
qualified, and do not change production Rust.
