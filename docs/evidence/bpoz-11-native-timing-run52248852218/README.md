# Hosted native bounded timing diagnostic (BPOZ-11)

Exact test-only timing executable source
`479b395fc1384c5102c60571e0ad18a6bce42f1c`, inert workflow
`7ce73e1788915beaa493d6708eba1848f65629fe`, job run52248852218.
The predeclared controller and policy are in the exact workflow commit.
Previously verified static binary bytes from current correctness proof
52244554668 (evidence96fa574) were reused; no native provider or pin changed.
Only synthetic inputs, no user/application secrets, no network during
measurement. This is a guest-level hosted diagnostic, not physical-core
exclusivity or a formal side-channel/dudect result.

## AMD64

Original artifact 18030103487, 79,009 bytes, SHA-256
`3c93fc22f32a441e7e66b9a584fbaabf49efa60afa639830860f097a0638ff90`.
All 41 manifest members independently verified. Exact prior static binary
SHA `30ab212fdcf5a4d4b8c95ee124b109c3a2051df73a5e0afff2f03adeace41e38`,
source/manifest and native ELF verified in the pinned QA image.
Predeclared schedule `8,1,8,8,1,8,8,1,1,1`; target guest CPU 2,
monitor CPU0, visible target SMT sibling3. All ten process reports have
all four complete finite rows; no threshold/control failures. Maximum
absolute t by operation: X25519 2.171, ChaCha20-Poly1305 1.466,
AES-256-GCM 1.701, SHA repeatability control 2.262. All 16 same-arm
drift controls pass, maximum pairwise drift 1.84%.

However **only 2/10 attempts passed all predeclared guest admission
controls** (attempts8 and9, both batch size1). Eight exceeded the
involuntary context-switch threshold; size8 had 19–22 switches, size1
failures had 4 versus floor3. All other guest admission controls pass,
including exact child affinity, initial/sibling and target accounting,
CPU/wall ratio 99.50–99.93%, no recorded steal or cgroup throttle.
Do not filter or retry: the declared overall result is
`HOLD_GUEST_NOISE_OR_SCREEN_FAILURE`. The apparently stable
aggregate timing is useful diagnostic evidence, but not an admitted
quiet-host pass or a claim of no leakage.

ARM64 one sequential attempt pending. Production owner signoff, formal
dudect/security audit and physically quiet deployment-host timing
remain held.
