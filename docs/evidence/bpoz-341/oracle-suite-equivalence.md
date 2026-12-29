# BPOZ-341 maintained qualification oracle equivalence

This additive test tranche is based on `e8b74537b787c7c673294cc74c6d034f74e32872` (tree
`8ae6ac3bba23496911d80dbe2ba7dcbcc1bb7af7`). No live CI entrypoint, shipped checker, qualification
image, gate script, pinned runtime, frozen Python oracle, TLS/drift
fixture, or production caller changes. The old Python tests deliberately
remain available until the independent equivalence evidence has been
reviewed and the existing aggregate CI can be switched.

All suites used the exact published native Linux x86-64 b293 XSH
SHA-256 `4c98d578490d755316c8922bc7d582004b96dd26af490d204b3b36361b0b016f`.
The final maintained tests ran through the existing authenticated
Buildlib launcher and verified cached runtime, with a fresh private
fixture root per suite; the actual XSH helper and checker CLIs were
executed, not mocked. Pinned xsht check/lint/fmt passed; the unchanged
qualification-image helper has two existing informational
empty-sentinel notes and zero lint findings. Only private fake
Docker/APK and owned subprocesses were used; no real package mutation,
namespace operation, or hosted matrix.

| Suite | Result | Independent retained paired receipt |
| --- | --- | --- |
| Single record | 93/93 (29 exact legacy, 64 strict malformed) | `oracle-record-receipts.jsonl` |
| Sharded record | 51/51 historical CLI and graph, 2/2 additive cross-shard inventory, 6/6 actual native artifact controls | `oracle-sharded-receipts.jsonl` |
| Image and package lock | 14/14 original recipe/installer/save-load and 7/7 additional exact image refusal/interruption controls | `oracle-image-receipts.jsonl` |

The 173 paired JSONL records retain actual legacy and native exit
status, stdout and stderr. Temporary scratch paths are represented by
`{root}` or `{installer}`; the single/sharded usage program name is
`CHECKER` as in the frozen comparison. The image empty-tar temporary
filename preserves its observed PID; only that PID is normalized in
comparison. The old image helper's real SIGTERM exit was -15, the
native handler's shell status was 143, and both independently proved
actual partial-tar creation, owned child reap, temporary cleanup and
preservation of the prior tar. No other output normalization except
the historical parser-detail contract or the explicitly hardened
non-string target. The receipt SHA-256 values are:

- record `75a27423d423cdd6c15bd3ecfd85139805e0babc66d502f3ab0a883c027af13d`
- sharded `103814504fbc209aea606ff20b52220cdb3003f644a7c09b96d5352d9f02e2fb`
- image `4057d3b19393da25d52eceae38dbfe8a1417bdbfbe601113819fc8c99234e32c`

## Single record

The unchanged historical migration harness `ba2acec865b6ea328f3f77dd58160b3e2b97bd94`
at `1c22b902124f0af5de662ab07c608460c00600e8` passed 93/93 with the
actual pinned reference. Its exact IDs, raw JSON payloads, historical
CLI inputs, environment and expected contract are frozen in
`test_check_record_cases.jsonl`. The maintained test reconstructs actual
file/dir/dangling/chained symlink setup and lexical paths, executes the
real `check_record.xsh`, and checks exact legacy outputs or the existing
strict malformed contract (including duplicate fields, signed
overflow, booleans/floats, NaN and trailing data). The independent
legacy CLI was rerun separately for all 93 rows; the 64 strict rows
retain its actual old behavior even when the original oracle
permissively accepted an invalid input.

## Sharded record

The unchanged frozen structured-primary migration corpus
`88199247564ca65df059dea16c4fd69fb7a19d5e` at the same historical
commit was rerun in a private reference-only adaptation (optional
diagnostic argument, one actual pinned reference arm; no substitute
diagnostic product) and passed 57/57 (51 synthetic/CLI and six actual
archive). The maintained XSH suite builds the current registry-derived
module inventory independently of the actual checker, creates all
10 synthetic shards and the shared-node run graph, recreates the 51
historical exact fixture IDs, and exercises the old unit inventory
count2 and unexpected-lane checks through actual independent
cross-shard graph mutations. Count0 and valid inventory are already in
the historical corpus. The distinction between execution receipt and
presentation is preserved; no test log counts are trusted as evidence.

The independent actual archive was the preexisting natural
[run 52563982504](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52563982504)
aggregate artifact 18166736795, 59,373 bytes, SHA-256
`2d8c8c047ef31cbc54b8da50e4d8226687522e713bb3508e6fdf1e45630d9bc7`.
All 66 unique ZIP entries and CRCs were checked before copying the
actual raw native shard roots; all 9 AMD64 and 10 ARM64 results have
actual revision `6d4007308a2d2fae422808a38542c15fa1dc757d`.
Both the frozen reference-only harness and the maintained native suite
accepted pristine records and arbitrary/misleading/non-UTF-8 log
presentation, then rejected an actual cached-run mutation on each
private copy. No archive or source mutation and no further CI run.

## Image cache and locked packages

The unchanged `test_qualification_image.py` (blob
`ca71ad30e770489bd678043100f2b98d7c267d91`) passed its original
controls independently. The maintained suite tests the actual
`qualification_image.xsh` with the original private fake Docker
protocol plus exact argv, malformed configuration not invoking
Docker, preservation of a prior image on a failed or empty save, child
signal mapping, and actual armed TERM/reap cleanup. It independently
checks the same complete 41 qualification and 2 build APK inputs
for both architectures, all five malformed recipe controls, and the
original extracted actual installer plus exact set, extra, missing and
removed mutations using private fake APK state only.

The old Python image helper was separately run with the same fake
Docker controls and observed 11/11 identical stable helper status,
stdout and stderr outcomes including the armed interruption.
The original recipe and installer were also replayed individually;
all 21 image-suite records include paired actual observed output.

## Staged aggregate wiring and caller audit

The existing aggregate can now use three one-line commands through the
same authenticated launcher: image suite, single-record suite, and
sharded suite with the existing downloaded roots `.` and the actual
GitHub qualification revision. Existing per-architecture production
validators and combined evidence upload are unchanged and run after
the new tests. The suite writes mutations only to its private copied
fixture root, never the production evidence directories.

The exact three CI commands were replayed under Bash using the actual
authenticated aggregate copied into the same relative directory layout
and the observed 6d4007308a2d2fae422808a38542c15fa1dc757d revision.
All 21 image, 93 single-record and 59 sharded controls passed; both
unchanged production validators independently accepted the 9 AMD64
and 10 ARM64 raw shards afterward. Source scratch manifest (22
authenticated selected source files), all 66 actual shard files, all
111 shard file/directory names, and the original aggregate ZIP were
byte-identical before/after:

- source manifest SHA-256 `b9dd5ec5bacc5c8e95342e91057a3d71353c488060ac990578fb469beafde338`
- shard contents manifest SHA-256 `530cc91f6ceb9d4b2916d4f1a07a6030633482ed03563f5f3309d384da9799c5`
- shard paths manifest SHA-256 `cbe578b2d08b4a6622916cab148f8cedc579156087e4e8b09f0f21785595b0de`
- original aggregate ZIP SHA-256 as above.

An exact-source caller scan covered 268 selected files under root
build/configuration, scripts, workflows, the qualification gate and
related tools/support, including two empty files. The only active
frozen Python suite entrypoints were the two old aggregate commands.
Other actual Python references are inside the frozen tests:
`test_qualification_image.py` invokes `qualification_image.py`;
`test_check_sharded_record.py` invokes/imports the old
`check_sharded_record.py`, which imports `check_record.py`. The
classification fixture in `scripts/ci/test-table.sh` names
`check_record.py` as an example path, not an execution; move that
witness to the maintained XSH checker if retiring the old file.
Documentation `docs/linux-qualification.md` and
`docs/linux-record-checker-migration.md`, and the canonical TODO's
path list, still reference the old helpers and need scoped
reconciliation upon retirement. No real caller of `capabilities.py`
or `probe.py` was found in the scanned current gate/build/workflow
paths. This was an exact authored-callsite surface scan, not a claim
about all vendored text or external repositories.

## Remaining gate

The normal CI for this candidate must independently complete using the
new commands; no separately duplicated native package matrix. The old
Python helpers/frozen suites have **not** been deleted by this change.
Delete dead helper files only after actual aggregate acceptance, caller
review and documentation/classification cleanup. The historical Python
socketpair probe has a distinct transport contract from the admitted
XSH named AF_UNIX stream probe, and is not claimed equivalent or
retired here. Unrelated TLS/drift Python fixtures remain outside this
tranche.
