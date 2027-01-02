# BPOZ-305: observation-free product comparison design (held)

The compare execution pilot `adde1fcb9924a55585dbff08ed28a0d6f75aaffd` passed its named focused controls, but it is not a valid timing product. The exact static Debug proof ELF SHA-256 `3dae301c10561b01977dfc17d0b562d194518b54542764c7ff4fbfe68cedb153` contains ordinary dispatcher calls to `beginInstruction` (symbol 0x10a3 bytes) and `scalarComparePlan` (0xa37 bytes), and a 0x48a-byte observation helper. A null probe still required a runtime test. Debug codegen is not an optimized cost measurement.

The successor provides a single build boolean, `-Dexperimental-scalar-compare`, default **false**. Native CLI entry, checked IR, type system, corpus, toolchain, production options and package inputs are unchanged; no CLI argument or environment switch enables it. Compile-time modes select one routine per non-test build: canonical OFF or comparator ON, with neither observation code nor counters. Under tests only, the observed mode retains the original bounded probe and injection seams. The default build's cache and test fields have type void; the canonical per-row loop has no plan check at all by construction. The shared preamble and branch helper are inline to prevent an obligatory helper call. This is a source argument, not a claim of identical generated ReleaseFast code or zero cost. ON performs a bounded lazy scan once per machine, and checks root context again only at the cached candidate PC; it still must pay its cache/PC test on other rows. No additional motifs were enabled.

## Three-arm measurement, only after independent qualification

Use an exact unmodified integration base **A** (for this source experiment, `7a091b2c1ef55f1330291661565b3791ab18abe8`; rebase the experiment onto the current admitted semantic integration head before qualifying products). **O** is the candidate source with the option omitted/OFF. **N** is that *same source and tree* with the option ON. The original instrumented pilot must not substitute for any arm.

From `apps/zxsh` in each isolated exact worktree, execute the otherwise identical native product build using the existing pinned launcher:
```sh
../../zig build -Dtarget=x86_64-linux-musl -Doptimize=ReleaseFast -Dsource-revision="$EXACT_HEAD" -j1 --prefix "$PRODUCT_PREFIX"
# N only: append -Dexperimental-scalar-compare=true
```
Set separate absolute prefix/cache directories for A/O/N, same CPU floor, compiler checksum, native-tests setting (false), library sources and all other build inputs. Record the actual complete build command/environment and sha256/size/ELF identity of each `bin/zxsh`; reject interpreter or dynamic NEEDED, wrong architecture, different non-revision source or optimization flags. Version identity must correspond to each real tree, not a forged uniform version. Retain the exact symbols/disassembly and stack evidence for the actual optimized dispatchers. In particular check O has no hook into the experiment or proof observer; measure O vs A separately even if the source states match. N contains no test probe. These are future ReleaseFast builds, not available in this run.

Use existing BPOZ-305 native A/C/B quiet-host driver at commit `f1493960289cb7e87e10b13dcf5dfadd7fd80e03` as the starting harness; do not create another timing framework. Bind its arms to A/O/N and compare A↔O, O↔N, then A↔N with the existing frozen order/count rules before executing. Require the previously specified 72 AB/BA/AA/BB plan, same-arm pairs included (18 of each if using 72 paired rows; retain the existing protocol's unit of sample and freeze exact schedule in the receipt before any run). No retry or filtering. Do not compare a profiled/observed product with an uninstrumented product. No `ZXSH_PREP_PROFILE_FILE` in timed runs; use separate untimed copies for profile/IR count. Functional correctness, output bytes, status/signal, trace/coverage, allocation counts and failure behavior must be independently qualified first.

No admission without native AMD64, dedicated CPU and its SMT sibling exclusive throughout, recorded affinity, scheduler load, cgroup throttling/steal, system and clock identities. Hold at any missing prerequisite. The current cloud session reports Linux x86_64 and CPUs 0-8, but CPU topology is unavailable (`lscpu` cannot read the possible CPU list) and physical exclusivity is unestablished. It is shared with ongoing work. **HOLD_HOST, no timing executed.**

## Corpus and accounting

Source archive artifact 18109463204 from run 52434792043, SHA-256 `35db6b11e9a49209435fab4ec6c0b9d70676010f6209f709695c647b9236c1a1`; preserve CRCs and original scripts exactly. Primary direct Bytes/range and canonical indexed controls at 64 and 4096 are already embedded and individually checked by the prior source proof. Bring across unchanged append/concat/comprehension controls from the same archive; verify their paths and SHA-256 before launch:

| Source under functional/work | SHA-256 |
| --- | --- |
| append-64.xsh | c9d298a96b8fc7872295ae0303e7951852b8d5ed756c6f188107cdb156efb823 |
| append-4096.xsh | 11b3a9e84224fdea43f9480d21e2b0bed63ac27d00946947fd218bd4defa83b7 |
| concat-64.xsh | 0488d60c6ab085b3799c8f752a440efe7b185951de4eef21caafaa4d177e492d |
| concat-4096.xsh | 20ab60dc05343d5d85c190b62030ff102248a6c5dd547d5ab18209ff3ea642be |
| comprehension-64.xsh | d244b3308f927c0e18b04bcddb8e4d9f4a84b9d044449c44dd48a53331d28871 |
| comprehension-4096.xsh | 47904a6a3e5c5c4a36d3ec8cb019f246c87200df5c57f4dc01829556543bdaab |

Historical archive did not contain the original stdin bytes. For an explicitly *new matched-input* experiment, run `scalar_plan_fixtures/prepare-stdin.xsh` in the empty measurement input directory using a pinned XSH binary; this producer is SHA-256 `5bbbda18d32ddbe54b892ec8437de3b0db99e660da594f07acb669c3b5d484eb`. Generator already exercised on the pinned runtime. Feed every Bytes arm the exact vector; other scripts use empty stdin. No claims across original historical byte inputs.

| Input | SHA-256 |
| --- | --- |
| stdin-64.bin (64 bytes; sum 6321) | e2cef7f5e77775dd349f245e99fa2a155a26fca47490e4eed284f4cb1ebfb4b6 |
| stdin-4096.bin (4096 bytes; sum 399441) | b084337f261a2c591aee73d70d395a9a1435f74db8b515d5c4aa57d5790f4197 |

Pair independent launches with identical cwd, argv, stdin, cache regime and environment. Keep cold and warmed unchanged-cache schedules separate; isolate cache roots per arm, prepare and validate their histories equally, and never time a warm/cold mismatch. Retain each complete stdout/stderr, status/terminating signal, input/exec SHA-256, CPU affinity/host admission, elapsed monotonic wall, child user+system CPU, peak RSS, faults and context switches. No truncation or ignored failed runs. Report matched E2E CPU and wall, with exact untimed profile and allocator-control accounting from all three arms when available. Distinguish fixture prep overhead from eval time; do not subtract it from an E2E result.

Same-arm drift <=5% per prior plan, and mixed effects must clear that measured bound. OFF vs A and all unaffected consumer controls must also stay within the prior 3% admitted noise budget; do not let N vs O hide a regression in O relative to A. Full prior structural/behavioral controls, actual cut/concat consumers and no loss of protected outcomes remain gates. Prior material direct/range target was >=20% median CPU for the larger multi-motif proposal; this one-motif tranche may not meet it. Report the actual result and HOLD if it cannot beat the prior threshold, don't reduce it silently. Indexed stays canonical here, not a claimed win. No timing or shipping decision follows from these focused tests.

## Focused native result and codegen audit (not ReleaseFast)

The successor focused test passes **9/9**, including the original seven controls plus full six-script observation-free OFF/ON comparisons (statuses, stdout/stderr, and exact runtime allocator accounting) and actual root Machine cache selection (unplanned in OFF, populated in ON). Source codegen was audited only using the exact already-built Debug test binary; no separate product build or timing. The test uses all three variants, called from `eval.Machine.step` in source order ON, observed, OFF:

| Debug test symbol suffix | bytes (hex) | direct planner/observer calls |
| --- | ---: | --- |
| runInstructions__func_9639 (ON) | 0x68b68 | recognizer present, observer absent |
| runInstructions__func_9640 (observed) | 0x68cb0 | recognizer and observer present |
| runInstructions__func_9641 (OFF) | 0x663b8 | neither recognizer nor observer present |

This verifies the actual test binary separates the lanes without timing the observed mode; it does not prove optimized product sizes, Machine layout costs in non-test builds, or identical OFF vs previous baseline text. Direct native ELF64 AMD64 statically linked, 176,007,654 bytes SHA-256 `ecbe00d48da9b6c56f5392728babc17456404677fbbb00e3d87335c4c2812c10`, no interpreter/DT_NEEDED; eval source SHA-256 `19e2c55c99e9d9a9f785caf1e0e8fa1d05ec85eb29c57e1461d8d18e1f9477cf`, test SHA-256 `37787efabe125f4e9a2815c690cecf771ba74a7f84d08387edf8f1c5f3e32398`, build.zig SHA-256 `d3585a7d41065205f4f4f6f6f9e065abed44d75cc478ca3699aa4a94f9743e03`. Reproduce using the same focused `test-scalar-executor` command from the earlier experiment; raw direct test [receipt](bpoz-305-scalar-unobserved-proof.txt) included. Production ReleaseFast specialization must still be built, reviewed and compared only on the next admitted quiet host.
