# Post-#218 exact frozen artifact proof

The graph-build source is `8dbf435a7395f410bd80535aa3b8144b60ff22da`, tree `6cbf2fb53e5944a5047bc7dd11f5e8c81dfe6887`.
It is the isolated experimental b293 target on top of the exact current #218
merge; the canonical side branch still uses 6aa5. One native x86-64 musl
ReleaseSafe build with native-tests enabled ran on independent GitHub runner
`GitHub Actions 1000072491` in run 52243238517. Artifact
18027959571 (size 53560994 bytes, SHA-256 `17ecf9b601db66ce650fc5c03c6a0227ca3723ae9636e4279becabc65e6f1741`)
was downloaded separately, verified for ZIP CRC, actual product digests,
source/tree, static ELF architecture and absence of PT_INTERP/DT_NEEDED.
See `post218-frozen-products.json`. This is a build-only receipt, not a native
semantic verification or pin/release decision.

The actual earlier second execution (on a0989) saw 18939 tests, 17774 protected,
zero lost and one new, 87 differ and 4 spurious. All 91 differ/spurious IDs
matched the earlier independently retained observed 5ede artifact. Frontier
1307 check-clean /583 gaps; Buildlib 579/579 and 10/10, Repomod 1396/1396.
This **does not** recover the missing historical #198 raw per-ID partition.
The runner could not upload its complete evidence: Actions rejects nested
path names containing colon (actual original receipt paths include `::`).
The actual old second native rc1 remains visible, and cannot be called a green
product gate; those open residuals were the documented step-4 frontier.

This successor keeps the same native and remaining gate commands, product
binding and fixture. It splits only the evidence transport so the raw native
receipt is uploaded before running frontier/consumers. Both distinct clean
runners restore the exact same graph-built triplet, separately authenticate
the bytes, and use the two independently built source reference artifacts.
Every original evidence file is packed under its actual nested name into a
deterministic tar (product triplet separately retained in the original early
artifact). A per-member SHA/size manifest and outer tar SHA are verified
before upload, and after download before manual regular-file-only extraction.
The aggregate also verifies that all checkpoint files persist byte-for-byte
in the final report, except the status TSV which must preserve its exact
earlier prefix and append later gates. Raw native exit1 stays in the final
status. The strict aggregate still validates all required gates, per-ID
agreement, surviving historical and candidate protected results, the 11
reviewed retired IDs, 18939 identities, non-native gates, and explicit
gap deltas versus the earlier observed actual partition; no historical
allowlist is invented or ratchet changed.

Local source-only controls: shell syntax; both Python scripts compile; YAML
parsed; two deterministic archive bytes agree, original colon/long nested
paths restored, 11/11 traversal, membership/hash, symlink refusal controls.
Hosted proof remains the authority for native execution.
