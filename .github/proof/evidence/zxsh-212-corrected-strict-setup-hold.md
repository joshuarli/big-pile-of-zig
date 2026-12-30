# ZXSH #212 corrected strict setup hold; causal admission-only proof

No candidate execution in the failed attempt. Run 52692173532 exact driver
40322efe532a05a4d9143f1f535b3e57f883e66e on source
6658d2f9d2384dc03c78796000cd37fecef5ead4. Both independent jobs exited1 at
"Authenticate and restore" after exact Rust reference products had been
hashed, before early product artifact, native checkpoint or any gate.
This is setup HOLD, not a behavior regression or acceptance result.

| Job | Official runner | Provisioner worker ID | Actual raw ZIP |
|---|---|---|---|
|163071289653 |1000078452 |de96cc78-46c6-4218-8f1b-fbeea23045ae |18215064350, 1,433,829 bytes, SHA256 4642f87e275acce6458f692962f39ff47dd051cc5c23708206e6e53228f6b20a |
|163071289886 |1000078459 |6af44b01-a208-41c4-9f6a-cd4b0df67ea9 |18215703182, 1,432,882 bytes, SHA256 f8eb564e2e5cddfa1b033893d7b49ce0bfd99ba47b2ea580e3629f330d905782 |

Both have complete 34-member raw TAR manifests, exact all-member digest/CRC
verification. First TAR b15fb82237b5b8c976165456a28c110feec65976783ae2d27ce6c03121275321
(11,397,120 bytes), manifest 360f19c45e5bf35449d2e2663f38be48034e545f089b6103343f415aeedceaf1.
Second TAR afc718e886c81131172283b0536a102cba37f8a7d0367e1da047145d15f38f75
(11,386,880 bytes), manifest cdc56b95914fcbc3bff3069e444cbe387b732bede5ffcd288f737de22422f825.
Actual decoded full job log SHA256 (connector UTF-8 with original BOM),
first829918e324b04d89c247b7a9e5590303f8ad2c9faf805b0e3672ac799bf0c3f9
(41,110 bytes), second89c63f04499bfcbaf76cb5c1de4eb35b1a02eee2da8d69523d7104448d0627d0
(41,436 bytes). Both logs only show rc1 after successful exact reference
triplet checks. Both raw archives contain the original exact producer
member receipts, including actual producer-job JSON:
`id=163046187730, run=52684470541, attempt=1, runner_id=1000078191,
runner_name=GitHub Actions 1000078191, head=1930630e3b2d6b45558afd28a855d35531a0e8b2,
name=unit, completed/success`, and original producer host runnervmee2he.
The actual executing jobs have distinct official runner and run IDs.
Neither current host nor current RUNNER_NAME was emitted before the
original silent guard, nor did products.sha256 or gates.tsv exist.
No claim about which original guard actually failed can be made from
these retained data. Subsequent install failure is less likely (would
normally log stderr) but not assumed impossible.

## Proposed bounded diagnostic (inert)

One unique trigger `proof/zxsh-212-status-corrected-admission-only`, one
native AMD64 runner, no retry, root and peer review before activation.
Use existing exact candidate source and complete same-byte product/unit
admission reader (unchanged 25219adf). Exact same first Rust reference
archive17962940897 and clone source checks plus exact three original
candidate ZIP product bytes. The runner only needs its workspace, exits
before Docker/fixture creation, no sudo, host changes, compiler or
candidate/test process. Record current official job/runner ID/attempt,
actual RUNNER_NAME/run/attempt/hostname/uname/id before admission and each
named guard. Preserve original shell tests in order: runner-name inequality,
run-id inequality, hostname inequality; then original installation into
disposable candidate workspace, all SHA/cmp checks in same order. Explicitly
guard each operation and retain first-refusal/status/stdout/actual raw
hashes on failure. Require independent exact current official runner identity
as an additional check; no independence relaxation.

If all pass, explicitly report **nonreproduction**, not causation, no
behavior result. Future strict full run requires a new root review.
No change to candidate, authoritative pin, passing/frontier, release or
active PR. BPOZ342 release hold remains independent.
