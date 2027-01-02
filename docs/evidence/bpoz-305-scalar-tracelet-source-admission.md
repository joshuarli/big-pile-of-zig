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
