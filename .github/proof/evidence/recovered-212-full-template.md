# Recovered #212 strict artifact-only qualification

**Bound, staged only. No new workflow or qualification result is asserted.**
Coordinator review is required before creating the sole unique trigger
`proof/zxsh-b293-recovered-212-full`. No automatic retries or fallback builds.

## Immutable implementation and prior admission

Source `21fb08eb848e0fc3548d9dfe408572c57c458b8e`, tree `7927e3bab817df875b81b21988c4e57bb06bc8f7`.
The only source differences from the previously reviewed template candidate
are in `apps/zxsh/src/eval.zig` and `apps/zxsh/src/parser.zig`. The
comparator, selection, reference and protected inventories remain unchanged.

Producer: actual run `52594626106` attempt `1`,
runner `GitHub Actions 1000075576`, artifact `18177450569` (53,587,490 bytes,
SHA-256 `8bd8e0d66e097efbb42909ad345cf8541f89ea4e97260d43d04e82479924efca`).
All 14 ZIP members, unique member inventory, CRC, and product hashes were
independently verified directly from downloaded archive bytes.

| Product | Bytes | SHA-256 |
|---|---:|---|
| zxsh | 79,160,328 | `6e2b1b1214f7b7d58807082c010fce7c5b2a117e8cde46fe15ad43d794f4cbb4` |
| zxsht | 94,454,480 | `a24c768097c78cb34159b308322eed53da80734ae84f928ab8d48820d28c18cc` |
| xsh-test-helper | 4,720,152 | `9260da7ad67f37372f353c6f6bd862ea98639eed0d60a60097d3cba3137a4e27` |

Focused runtime admission `d22f56ca1d44f1908f9f3c1ee16b3ba57f5bbbfa` retains
the original red workflow: 12/12 paired, 34 direct exact plus two unchanged
predeclared holds, 145/145 scoped protected IDs retained, one known gap
repaired, 24 unchanged, no new or changed gap. The old local verifier
incorrectly required `ratchet: held` even though there was a genuine
new match and no protection loss.
That original result remains unedited.

Separate native unit-only run `52598500754` (driver
`2a6ca4aa74a9262a3fa57fc9ea132bad688eddd2`) passed 20/20 build and
same-binary replay. The authenticated actual ZIP `18179475133` (14,493
bytes, SHA-256 `fb6c284d266304d02eb71a86709988d5795262c38da8bc897f1ba27838e8c4f1`;
14 unique members, all CRCs verified) includes actual runner identity/log
for `eval.test.cli status preserves failed launch identity across allocation failure and transfer`
at ordinal 20, all actual statuses OK, zero skips/failures, and runner
SHA-256 `3287837d13d96cb1ed785aa0e6b50fec0d1e1a158ae23cf73f341ef9d5f67ab4`.
The binary bytes are not archived; the hash and replay identity are supported
by the actual runner evidence, not an independent rehash of that executable.

## Qualification scope unchanged

- Two independent execution runners restore the same byte-exact already
  built candidate. Independently hash actual early archive products again
  and retain checkpoint plus raw remaining reports. No candidate graph
  rebuild. Original separate test targets may build their own test
  executables without replacing the admitted comparison triplet.
- 18,939 native outcomes, 17,774 protected outcomes, original 16,797 old
  IDs and exactly 11 reviewed retirements; exact b293 archive halves
  `17962940897` and `17962114493`. Retain original 1,164-gap partition
  and refuse any new or changed gap, protection loss, or disagreement.
- Exact full paired selection 6,054: 6,053 matches and one named existing
  Darwin-only case. Original frontier, controls, 2,208-file sweep including
  real curl fixture, extraction, archive, endings, pinned Buildlib 579
  cases/10 commands, and Repomod 1,396 cases.
- No duplicate-diagnostic exception, comparator alteration, pin or
  ratchet mutation, acceptance waiver, or live PR change. The full
  aggregate keeps exact native statuses and raw retained mismatches.
- Executable driver diff versus inert template
  `68c22ac88b5c33d742d284924d7004e83f4c6bb4` is limited to literal
  source/tree/producer substitutions. Full workflow status remains
  unavailable until coordinator reviews and activates exactly once.
