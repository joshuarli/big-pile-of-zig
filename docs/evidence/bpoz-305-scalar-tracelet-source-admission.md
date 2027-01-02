# BPOZ-305: source admission HOLD

The experimental recognizer at `1d4b6fd683c41acb90830f3c34f2e1963f515a24` recognizes synthetic shapes, but admits none of the six unchanged, canonical lowered counter workloads in this source proof. No evaluator changes, execution experiment, timing or release.

## Reproduce

From `apps/zxsh`, using the repo-pinned Zig 0.17.1 on Linux AMD64:

```sh
../../zig build test-scalar-plan -Dtarget=x86_64-linux-musl -Doptimize=Debug -j1
```

The six embedded sources are byte-for-byte `functional/work/{byte-at,byte-iter,range-sum}-{64,4096}.xsh` from artifact 18109463204, run 52434792043, SHA-256 `35db6b11e9a49209435fab4ec6c0b9d70676010f6209f709695c647b9236c1a1`. Archive CRCs passed. Code base `7a091b2c1ef55f1330291661565b3791ab18abe8` (tree `ecc7d0b7fb6b3c86912419c1ad5d56a2a56cea2f`). Recognizer unchanged blob `bffc82d9847960a7e42c6c66ef3cdbbff1553888`. Exact toolchain archive SHA-256 `ad95fc0936d90300fbedd1f58afc65ff58bc1a51b14b15dc5e9354eacf4ad335`. Native static x86-64 test ELF SHA-256 `ab5ab0875bb596dcc85e920395389284084597c6a963f6e94daa615078f90643`, build and direct replay both **9/9**.

| Fixture (both sizes) | Loop PCs | Lexical rows | Front groups | Proposed motifs |
| --- | --- | ---: | ---: | ---: |
| Indexed byte-at | 7–34 | 28 | 28 | 0 |
| Direct Bytes iteration | 9–19 | 11 | 11 | 0 |
| Range sum | 10–20 | 11 | 11 | 0 |

Each source goes through the actual parser, checker, lowerer and verifier. The test independently reruns verification and confirms the refusal at every loop PC. Indexed lexical rows include both optional paths; the historical non-null path measured 25 rows, not 28. No dynamic counts were collected here.

Each script has a canonical forward `jump` with `c = ir.block_end` immediately after the loop and after the terminal assertion. The whole-function whitelist disallows nonzero jump modes, though those jumps lie outside the motifs. The range also has a setup `neg` at PC 9 outside the whitelist. These are sufficient causes for whole-function refusal. The evaluator's `stopPoint` treats a `block_end` jump as an interruption boundary: simply treating it as a plain jump would be unsound. Any next proposal must retain these rows untouched on the canonical route.

## Bounded source-only repair

The immutable refusal witness above is commit `15e5e9a3cb7acb04b01faec4f9b3c4eb0db22c00`. The successor retains the exact artifacts, checker, verifier, IR and evaluator. Admission now allows the two *canonical-only* boundary shapes: a forward, next-PC loop exit backed by its actual test and backward edge, and the next-PC exit of the terminal conditional assertion. No tracelet contains either `block_end` mode. The single permitted range negation must have the exact typed range bounds and unit stride, sign guard, loop comparison and matching stride update/backedge; any foreign control transfer into the guarded setup refuses it. The negation itself stays canonical.

| Unchanged verified fixture (both sizes) | Logical rows, lexical | Front groups, static | Compare/checked add/step motifs |
| --- | ---: | ---: | --- |
| Indexed byte-at | 28 | 21 | 1 / 2 / 0 |
| Direct Bytes iteration | 11 | 6 | 1 / 1 / 1 |
| Range sum | 11 | 6 | 1 / 1 / 1 |

The source proof accounts for every existing PC exactly once and checks that grouped rows borrow the original instructions, with unchanged PC, span and checkpoint bits. Both block-end boundaries, scope enter/leave, range setup and the complete indexed optional branch stay canonical. Five mutated programs still pass the original IR verifier but refuse the candidate: the wrong jump boundary mode, a block-end jump to a non-next target, an inverted range guard, a non-unit initial stride, and a foreign interior backedge. The original five synthetic controls still pass.

Native static Linux AMD64 proof, 11/11 build tests and 11/11 direct test replay. Compiler SHA-256 `54e29a48fdfb0bc37d4252742b8a9d21112e9f7a1e578236dd321a022e6a5a35`. Proof test ELF 151,480,684 bytes, SHA-256 `b35eb102123f17396e6cf3ceb249967c9f8563901ec36b71c4061e5d3d8e8f54`, no interpreter or DT_NEEDED. Recognizer blob `a0edba8e8ebfaaf3e4355bffae9a4a0b475567c7` (SHA-256 `f393b079686f79d4f957fd1d6a4fe7ab088a1799980903269b695b3670312404`). Same reproduction command using the successor; exact direct test outputs are in [the native receipt](bpoz-305-scalar-tracelet-source-admission.txt).

**Admission passed; runtime integration and timing are still held.** These counts are a structural witness, not executed dispatch totals. Before attempting speed measurements, a transient executor must observe the actual machine state and execute the original preamble per PC, with the untouched evaluator as oracle. Independently compare stop/worker/deadline/trace/coverage and cleanup events, including partial groups and exact-PC deoptimization. This proof neither executes fused ops nor changes cache schema, pin, ratchet, release, or production evaluator behavior.
