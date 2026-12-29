# BPOZ-305: hot/cold dispatcher artifact replay (hold)

Source `41faf33292d3c0f9c9ff29e286985e30f026b40b`, tree
`c3efb1535e54c9024c5f5e081aeab3c464f8e025`, evaluator
`e41c35ca9b784976c2beb8688b547ec98c82540c`, based on independently
qualified scalar corridor `8c45cd114873fde91fbd75b9d3351e15c2c9fd24`.
No production merge or timing qualification.

[Run 52552673195](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52552673195)
(job 162598833899, driver `bd8fc904d72a097686c3f7e8e50c594ae23bd8df`)
**failed** at structural verification. Exact source admission and shipping-profile
package build succeeded; all 51 behavior control pairs passed. Focused native
unit tests were skipped by step ordering and remain a separate hold.

The immutable correctness archive (artifact 18158917484, 503,427 bytes,
SHA-256 `d76fc6477df6fc6ff8f5aef1c8b7df363e8f9e9659ea7dfd56d27fadddc08da9`)
retains the failure and raw hosted disassembly; all 488 names unique, all CRCs
valid. The immutable product archive (artifact 18160036316, 57,848,486 bytes,
SHA-256 `c0a2f0e6ec83029ab7a904b82dc59fcf52dd09afde339cc44a7eef412d16957d`)
contains a single 58,038,259-byte tar with SHA-256
`2461fac0fbb2df96c2f5a9a6c54fd9d08620dfa8794be11777c2acbed6d342f1`.
Manifest matches the hosted receipt byte-for-byte; exact Zig 0.17.1,
x86_64-linux-musl, x86-64-v3+aes+pclmul+adx, ReleaseSafe, native_tests=false,
XSH b293. Every executable hash was independently recomputed; all three
ELF64 x86-64, no PT_INTERP.

| Product | Bytes | SHA-256 |
|---|---:|---|
| zxsh | 79,129,736 | `6160f57051ce7913d17c547bf4547f4458a8e692a131ab7208fa176567c76887` |
| zxsht | 94,421,744 | `e8e1abe96e0476a976f714a5d404202c89ec27e247f61283cda823465c5c700f` |
| helper | 4,720,560 | `ac7ec065e5046a6dbd5a58d48dec945f5f6a4060594f67b8cc549d3847ac91c4` |

## Structural gate

The failed parser used `sub\s+(?!\$0x).*%rsp`: backtracking the whitespace
could falsely classify the actual `sub    $0x128,%rsp` as dynamic. This is
a driver error, not a large candidate frame. The corrected inert verifier
captures and strips the entire operand before checking the immediate,
checks all hot stack subtractions (not only the prologue), and requires
actual direct call targets. It passes 13 positive/refusal controls, including
dynamic subtraction, malformed stack-probe sequences and wrong call targets.

Artifact-only replay of the exact 8c45 and 41faf binary bytes accepted
all six original structural constraints. No rebuild or measured speed claim.

| Symbol | Machine-code bytes | Explicit stack reserve | Probe |
|---|---:|---:|---|
| 8c45 dispatcher | 156,073 | 84,184 | yes |
| 41faf hot dispatcher | 868 | 296 | no |
| 41faf cold dispatcher | 157,174 | 84,072 | yes |
| 41faf driveLocal | 68,981 | 54,424 | yes |

The original `driveLocal` direct call now targets the 868-byte thin wrapper,
never the cold dispatcher directly. The wrapper calls the cold dispatcher
only on fallback, and the scalar corridor remains a separate 2,432-byte
symbol with no large stack-probe prologue. This is structural evidence,
not end-to-end CPU attribution.

Reproduce with the already archived 8c45 product (artifact 18156387644;
exact zxsh SHA-256 `ea64efb89961b3d98c944eccf533f36ec6ba6cc5a490c72f74fad8fd80bd4536`)
and 41faf product above extracted to `products/baseline/bin/zxsh`
and `products/opt/bin/zxsh`. Run
`python3 -I -B .github/proof/bpoz305-hot-cold-structure.py evidence products`.
The corrected replay's JSON receipt is adjacent to this document.

## Behavioral verification

Independently regenerated all 45 ordinary test source/stdin pairs (43
frozen archive cases and two new scoped ownership witnesses), checked every
record digest against actual raw stdout/stderr and expected status/diagnostic,
and recomputed match for 13 unchanged IR profiles. Ten raw trace events
matched with only start/duration time normalization. Both coverage result
pairs and three real external TERM-after-readiness pairs (ordinary, hook,
registered defer) matched exact bytes and status. No timing samples.

**Hold.** The original hosted job remains failed; independent artifact replay
is not a retroactive green CI result. The exact-source native unit controls
including synthetic admission, cancellation state, worker/deadline observers,
scope transitions, registered action and OOM PC order must still execute
before this prototype can advance to quiet-host evaluation. No production
promotion, no absolute speed claim, no shared-host timing.
