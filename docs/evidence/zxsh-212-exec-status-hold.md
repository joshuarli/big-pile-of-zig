# Recovered #212: strict full proof held; exact stale unit expectation isolated

Actual strict [run 52668183565](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52668183565) remains failed. Source `21fb08eb848e0fc3548d9dfe408572c57c458b8e`, tree `7927e3bab817df875b81b21988c4e57bb06bc8f7`, producer artifact 18177450569. Independently rehashed both complete final ZIP/tar archives (first 4,244, second 4,032 members), CRC and every member SHA/size, all gate before/after product identities. The actual aggregate gap artifact 18210988656 is 24,673 bytes, ZIP SHA08284f51a00dd49fe5d4c75374493c3e16c8bb046cea59ca2016794036d53024 and raw JSON SHA8683b39bec6149ff5653e46524273e373c3831f2b4f154e5eaf5221237939f1b.

- Both actual native inventories agree on all 18,939 distinct IDs and file verdicts, digest e93fce69194c2328901f405f186182076690f52c293f7bad32603057d57d31d5; all 17,774 protected unchanged; 17,422 pass, 354 skip, 1,072 unsupported, 86 different, four spurious, one environment. Zero new/changed known gaps; only `tests/xsh/run.xsh::test_status_of_a_program_that_cannot_start_is_exec_data` changed from differ to passed.
- Both frontier receipts agree exactly on 938 failed-case classifications, 1,338 files, 582 gaps (baseline583; 1 fewer, 0 more), 1,307 check-clean unchanged. Raw failing-file sets 237 versus committed238 test-only gap files, uniquely missing `tests/xsh/run.xsh`. The raw gate remains red for stale progress; full internal frontier label map not archived, so no offline claim that every same-count label is reconstructible.
- First controls597/0; paired 6053 match and exactly one previously held kernel/Darwin environment case, 0 diff/invalid; sweep2208 with zero diff/invalid, named curl fixture matches exactly; extract archive8 required contracts, endings7177 with zero hangs/diffs; second Buildlib579/579 plus10/10, Repomod1396/1396, workflow-lint help gate0.
- **Substantive blocker:** first `zxsh-archive=1`, actual 1354/1355 app tests passed, failed process-plans unit with no original output (seed 0xf6258829, raw log SHA41dbf873f10595af63a6af2d13dd6452d36cbb302cae72479e1d5f7c7b205ced). Aggregate failed due the two frontier statuses plus that app unit. No acceptance or waiver.

## Causal ordinary replay

The previously green f95 and candidate 21fb exact Zig literal test body is byte-identical prior to the correction. A generated local diagnostic used only its seven non-signal assertions (source SHA973b697ea80f0b81d10e767eb2ae5c9a6232fb2e267cf9c64ae6ac6df84018cd; removed signaled block before staging). Both archived native products and their exact matching helpers admitted, no product rebuild. First setup failed before executing any case because exact-id and positional FILTER were combined; second setup failed before any cases because an invented PT_DYNAMIC prohibition rejected the legitimate pinned Rust static PIE. Final corrected admission used the actual canonical no-INTERP/no-NEEDED plus musl startup symbol rule and all three exact artifacts. Both setup failures preserved in adjacent JSON, not hidden.

| Exact ordinary assertions | f95 | 21fb |
| --- | --- | --- |
| command and chosen argv0 helper | pass | pass |
| missing executable | pass | pass |
| raw argv byte | pass | pass |
| redirection failure | pass | pass |
| shared output | pass | pass |
| path environment | pass | pass |
| missing working directory | pass | **assertion failed** |

The six common successes have byte-identical raw stdout and stderr. Actual 21fb failure says left `the program did not start: executable not found: "/bin/sh"`, right `status was not an exit`. The pinned Rust xsht exact selection of this diagnostic's top-level t.xsh::command was rejected (no reference test execution; no retry). Instead actual pinned Rust `xsh` and actual candidate `zxsh` executed the same direct ordinary phase diagnostic and both returned status0, byte-identical stdout SHA823aa4c49c9247f8f7071f8af77328767af3551c4a6ac0dba7b4c054d71991c6 and empty stderr:

- valid `/bin/sh`, missing cwd: kind=exec, ok/exited/signaled=false; **all** exit/signal/shell methods return `the program did not start: executable not found: "/bin/sh"`.
- missing executable `/does-not-exist`, valid cwd: same status shape and exact failure messages with `"/does-not-exist"`.

Actual f95 gives generic method-specific messages in both cases. The sharper cwd diagnostic blaming the executable is the pinned Rust behavior, not a novel candidate error; changing that API would be a separate future reference design decision. No status runtime reversal is warranted for this stale unit. Local comparison is ordinary CLI replay under observed dash, not an in-process unit graph or cross-platform qualification; signal case was neither staged nor invoked.

## Exact current-main source correction (inert only)

Base `c9e95c213b86a92c36691a361ddb84b65c8ce99d`: all four added fixture paths absent; five changed preimages identical to original a1ef. Intermediate `58e607484e0fe045ae8409c600ee59efd41ab7fc` tree875312c8 transplants exact nine original postimages. Final source `stage/zxsh-212-c9e-pinned-status-unit` at `6658d2f9d2384dc03c78796000cd37fecef5ead4`, tree1eed10b16dc15b8e25201d6faeea6d81782d58b1. Only additional change tests.zig +8/-2 (blob f71d2cd4da40a581cd345c3a3eb4cf3e936cd1c9), strengthens both existing missing/missing_cwd cases to exact observed b293 status shape and all three failure method strings. All other original case code, repaired native ID, status-equality and command witnesses remain unchanged. No progress/pin/inventory modifications; no PR or workflow activation.

## Next qualification (not activated)

Recheck exact main base before integration; if ordinary lint merges meanwhile, re-audit all nine preimages. One exact source-bound native x86-64 musl ReleaseSafe/native-tests focused unit graph, using existing approved fixture/toolchain and `apps/zxsh/../../zig build test-focused -Dtest-filter='process plans preserve argv, environment, streams, and exit status' -Dnative-tests=true -Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe -Dsource-revision=6658d2f9d2384dc03c78796000cd37fecef5ead4`. Preserve the existing eight original unit cases (no signal/deadline experiment outside that approved ordinary unit graph); require actual link/execute success and the named test, not merely compilation. Retain raw gate status and actual exact source/toolchain identities.

Only after that focused unit closure run the existing exact full app archive unit gate and the appropriate same-product independent native qualification on the corrected current source; the prior raw proof holds do not become green retroactively. Do not run a full matrix solely to erase stale frontier progress. If the actual corrected product proves the same native monotonic status gain and archive acceptance with no new non-progress failures, propose the minimum source-bound progress delta for review: add the newly matching status ID to passing (17,775), retaining the unrelated preexisting unprotected ss filter ID as-is; frontier `tests/xsh/run.xsh\t0`, all other rows byte-identical, total582. Current canonical writer disables updates in the presence of disagreed cases, so do not claim an actual `--update-baseline` execution when proposing this exact independently evidenced subset. No waiver, pin/inventory edits, implicit qualification or release.

Full source-bound evidence, actual raw outputs/events, product admission and all setup failures are adjacent in JSON.
