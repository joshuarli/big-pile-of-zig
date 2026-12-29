# Current Buildlib trial: module-graph blocker

BPOZ-339 is the next consumer qualification step after the b293 reference promotion.
The experimental trial remains pinned to `d319a678ca0fd423f745a537fe3870c5d174c2a0`;
production stays with Buildlib's pinned Rust XSH/XSHT
`1e120b4f4ded33c6279bcdfa881cb00241e5298c`.

## Exact proof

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
all 11 NEW cases, and the current comparison at 588/588 plus 10/10 with no NEW.
Remove only actually GONE allowlist entries; if Buildlib moves, bind and qualify the
new denominator. This post-b293 consumer work does not change the canonical
ratchet. Do not move the Buildlib trial until the exact product is published and
qualified, and do not change production Rust.
