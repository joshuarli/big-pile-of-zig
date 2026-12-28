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

## ARM64

Original artifact 18029684347, 77,261 bytes, SHA-256
`734dee9e2b5eca9ae0685ffa8fade58c4a2fec5e0880f047a6c13ade3b4726fa`.
All 41 manifest members independently verified. Exact prior static binary
SHA `f8c0199ae5ac00dda6536d7391776f874a66df00d26afb85c8f28e4ed28f4c98`,
source/manifest and native ELF verified in the pinned QA image.
Same predeclared schedule; target guest CPU0, monitor CPU1, visible
siblings list [0]. All ten runs produce four complete finite passing
rows; maximum absolute t X25519 1.809, ChaCha20-Poly1305 1.014,
AES-256-GCM 1.266, SHA repeatability 2.195. All sixteen same-arm
drift controls pass, worst pairwise drift 1.10%.

**Only 4/10 attempts passed all guest-admission gates** (attempts5,8,9,10,
all batch size1). Six exceeded the declared involuntary context-switch
threshold (size8: 7–16 switches; one batch size1 had 64).
All other guest gates passed; actual process CPU/wall ratio
98.90–99.87%. No admitted dual-batch proof. Overall
`HOLD_GUEST_NOISE_OR_SCREEN_FAILURE`.

Both architectures completed the exactly scheduled 20 process attempts;
all 80 operation summaries passed the in-tree bounded threshold and all
32 same-arm drift comparisons passed. Nevertheless only 6/20 attempts
met all admission criteria (none at size8), so no hosted quiet timing
acceptance or selective subset inference is made. No retries or filtered
samples. Timing evidence remains explicitly held pending a genuinely
quiet physical deployment host under unchanged or independently
predeclared controls. Production owner signoff, formal
dudect/security audit and physically quiet deployment-host timing
remain held.
