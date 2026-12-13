# Roadmap

## Status

**Winding down (2026-12-13).** No new lanes start; running lanes commit, report and stop; green work integrates on `campaign/integrate`.

**First Z5 integration batch (2026-12-12).** `campaign/integrate` merged the z5-check, z5-types, z5-codecs, z5-small and Baskingspot-deferred lanes and the BPOZ-184/193 comparison arms. BPOZ-184, 193, 264, 271 and 283 are closed. On macOS arm64 with the oracle `2c92eebef`, a ReleaseSafe `./zig build zxsh-parity` under the SSH and HTTP/2 fixtures passed on `5f06d631`. The native run matched every recorded outcome: 6,776 passed and 595 skipped as recorded, 8,506 unsupported, and 0 differ. The ratchet now holds 7,371 IDs. Five spurious getty and hwclock passes were dropped with `--drop`; the commit names each one and BPOZ-299 will restore them. Z2 is 867/867, Z3 304/304, Z4 161/161, and Z5 5,989/14,362 tests in 328/895 files. All 5,099 selected pairs matched. The frontier has 790 check-clean files and 1,880 gaps. Two gate attempts failed on races older than this batch. The `tar-codecs` fixture now pins archive timestamps, and BPOZ-312 tracks the plan-hook output race. Performance tickets (BPOZ-182, 194, 305, 310) are blocked while the owner defers performance work.

**macOS native parity (2026-12-12).** BPOZ-307 is closed. On macOS arm64 with the exact oracle `2c92eebef`, a ReleaseSafe `./zig build zxsh-parity` under the SSH and HTTP/2 fixtures passed: the native run matched every recorded outcome (6,712 passed and 595 skipped as recorded, 8,570 unsupported, 0 differ or rejected), the ratchet holds 7,307 IDs with none lost, Z2 867/867, Z3 304/304, Z4 161/161 and Z5 5,925/14,362 tests in 322/895 files; all 5,014 selected pairs matched; the sweep found 0 divergent files; the frontier has 788 check-clean files and 1,906 gaps. Debug builds sit near two time limits under the runner's load (BPOZ-310), and the frontier once recorded an unreproduced test-cat failure (BPOZ-311). The Baskingspot resync of the same day is recorded in `docs/provenance.md`; tls, quic, http and ziglint stay deferred behind the upstream tls 0.6 API.

**Linux parity (2026-12-11).** With the exact Rust XSH oracle `2c92eebef`, [PR 27](https://github.com/joshuarli/big-pile-of-zig/pull/27) records 161/161 Z4 closing IDs with the verified Rustls Python fixture and 55/55 current composed witnesses, the latter with exit 0. [PR 28](https://github.com/joshuarli/big-pile-of-zig/pull/28) admits one literal file in nested `xsht test` and raises Linux Z3 from 295/304 to 304/304. Its exact CI and lint passed, and the fix merged at `f87d8d3`. The Z4 replay documentation merged at `6645f428` (main CI and lint passed). The filtered closing runs still refused unrecorded gains; neither changes the ratchet, qualifies the native macOS gate, nor accepts a milestone. Standalone borrow checking starts with a real repository ownership contract and a separately gated Linux slice, not a rewrite of the ZXSH checker.

**Priority:** Continue the XSH port and its parity gates. Standalone Zig borrow-checker
work is resumed as a separate lane: use isolated paths and gates, and sequence any shared
changes after the corresponding ZXSH work. Ownership behavior required for ZXSH parity
continues in the port lane. Keep macOS-only work pending until the owner's laptop is available.
The compiler-side work is owned by [zig-build's ownership campaign](https://github.com/laputa-systems/zig-build/blob/master/docs/roadmap.md#campaign-ownership-checked-zig), currently at O7. BPOZ supplies the [pinned consumer pilot](#zig-ownership-consumer-lane). Keep the existing `stdx.intern.Pool` growth/use-after-teardown replay pinned to its recorded checker and BPOZ revisions; do not create a separate checker or treat the historical pair as O7 acceptance.

[PR 22](https://github.com/joshuarli/big-pile-of-zig/pull/22) integrated Z3–Z5 work on `main`. On Linux it recorded Z3 at 282/304 and Z4 at 150/161. [PR 23](https://github.com/joshuarli/big-pile-of-zig/pull/23) raised those results to **Z3 295/304** and **Z4 158/161** against the same pinned oracle (`2c92eebef`). These are integration results, not milestone acceptance.

- **Z3:** PR 28 resolved the nine nested-test refusals on Linux; the closing replay matches 304/304, but the recorded baseline still refuses 128 unrecorded gains. Do not change the baseline from a filtered receipt.
- **Z4:** The pinned Rustls Python fixture resolved the three outstanding TLS cases on Linux. The closing replay matches 161/161 and the composed probe 55/55; the closing run still exits 1 on unrecorded gains. The filtered replay and composed probe do not replace full-inventory or native macOS qualification.
- **macOS:** `gate-z0` passed natively on macOS 26.6.2 arm64 (Xcode 26.6) on 2026-12-09 at `54c69097` plus the fix below: the exported `zxsh` checked, verified and ran a script, and the fresh and relocated consumers each passed with egress denied and an independent empty cache. The first run failed: the fresh consumer could not open `../digest`, because the gate's export closure omitted `digest`, `ini` and `patch`, which `apps/zxsh/build.zig.zon` depends on; `scripts/gate.sh` now exports them. Close the remaining parity gaps before claiming acceptance. Z5 remains proposed; merged implementation does not qualify it.

**Earlier gate evidence (2026-12-06):** The native run on `32ef6027` matched 2,843 IDs against a baseline of 1,206, with none lost, differing, rejected or spurious: all 867 Z2 IDs, all 304 Z3 IDs and all 161 Z4 IDs (`20261206T133230Z-native-40459.json`), and all 52 Z4 witness IDs under the SSH and HTTP/2 fixtures (`20261206T135727Z-native-61395.json`). The frontier has 556 check-clean files and 2,841 gaps, from 213 and 4,930. Both ratchets are committed on `campaign/gate` (`772fb48e`). The paired selection matched 4,582 of 4,583 cases on `9b8b2035`; the one differing case, an `ArchiveError` message field, is fixed in `32ef6027`. The qualifying gate run on `772fb48e` was invalid: a lane at the same source rebuilt `zxsh` into the shared `.zig-cache` and the gate's self-test lost its artifact mid-run, so the gate now runs with its own `ZIG_LOCAL_CACHE_DIR`. The independent Z4 gate review ran as two reviewers on native Claude Opus (runtime adapters; front end and gate honesty). It found no trust, host-key or path-traversal hole, and confirmed that pins and inventory are unchanged and that both closing-set changes follow the rules. Its findings are BPOZ-274 to BPOZ-282 in Z5, ahead of its other work: a negative archive count (BPOZ-274, merged), whole-archive decoding in memory (BPOZ-275), a possible HTTP/2 use after free (BPOZ-276), a panic on a `Proc` call of a Unit function (BPOZ-278), the type-size limit at inferred sites and for enum payloads (BPOZ-279), a run option without `=` (BPOZ-280), the `module.load` doc check (BPOZ-281), and low findings (BPOZ-277, BPOZ-282). The review also found that the gate's SSH submitted-transport-error witness was missing; BPOZ-273 added it with two host-key refusal IDs, so the witness file has 55 IDs, all matching. One Rust XSH defect is filed upstream, `laputa-systems/xsh#74` (a stats-shaped record built in a function fails `is Record`).

Z2 (language and ownership) is done. Z3 (useful local commands) is open at the same compatibility target. The compatibility target advances from `389b6ab57` to `2c92eebef`, the upstream default-branch tip at the time of the update. The foundation oracle stays at `88c37ad65`. All 156 foundation cases reproduced at the new target. The regenerated macOS receipt records 15,877 IDs, including 14 reference failures outside the closing set.

At the previous pin, `c4d581c8` matched 854/856 Z2 IDs and 128/130 closing-set files. Both unmatched tests also pass on Rust XSH `2c92eebef`: the guarded recovery in `full-inference-callables.xsh` and the required-field import in `typing-imported-pure.xsh`. The first paired run at the new target matched 840 of the 867 IDs and 123 of the 130 fixed files. Rust passed all 867 IDs. The default diagnostic repair subsequently matched all 25 unchanged IDs in `default-parameters.xsh`. The paired selection also verified direct indexed and collected list receivers and generic Result success completions, which no longer reproduce old Rust refusals (`61b65ec79`, `535e454ed`).

After the regex capture change, the paired selection matched 2,696 cases, including all focused regex comparisons. All 13 unchanged IDs in `stdlib/text.xsh` match. With `Path.resolve()`, the closing-set probe matched 862 of 867 IDs across 125 of 130 files, without a ratchet loss. The subsequent Int bitset and closed callable-list changes match all four unchanged IDs in `full-inference-callable-lists.xsh`; the closing-set probe then matched 863 of 867 IDs across 126 of 130 files. Checking captured script arguments at the dynamic-call boundary matches all eight unchanged IDs in `full-inference-ground-captures.xsh`, plus three paired controls for empty arguments, rejection after argument evaluation, and a branch that does not make the call. The closing-set probe now matches 864 of 867 IDs across 127 of 130 files, without a ratchet loss. Specializing an implicit `main` with text arguments matches all nine unchanged IDs in `main-callable-path.xsh` and the focused supplied, empty-rest, and missing-argument cases. The guarded-recovery projection change matches all 33 unchanged IDs in `full-inference-callables.xsh`. The full native run matched 866 of 867 closing IDs across 129 of 130 files, without a ratchet loss. The remaining closing-set gap at that checkpoint was the required-field import in `typing-imported-pure.xsh`. Keep all 130 closing-set files.

The explicit native Z2 gate passes: all 867 closing IDs across all 130 files match, with no native mismatches and no ratchet changes on the verification run (`20261205T081353Z-native-41618.json`). Staging working-directory-relative fixtures and correcting the record-schema diagnostic removed four mismatches outside the closing set. Recursive `.require` conversion for wire enums in records, lists, maps, and optional values removed the remaining three in `tests/xsh/wire-enums.xsh`. The app suite passes 456 tests, including allocation-failure coverage for partial conversion and input alias preservation. The runner regenerated both ratchets at that checkpoint.
Parked lane branches, each pushed with a `wip(zxsh)` tip whose gate did not pass or did not finish; their earlier commits are already on `main` by cherry-pick:
- `campaign/z2-imported` `640fd179`, `365b0648`: optional spread fields, record-valued `if` branches, and `require` of Str-backed enums are now in the working tree. Focused parity passes and the unchanged import reproduction no longer reports the 20 spread-field refusals or three enum-schema refusals. Result success widening now matches the paired ordinary and typed cases, including rejection when the failure type changes. The paired selection matched 2,716 cases after `json.decode` and positional three-argument `json.get`. Later focused comparisons match `json.set`, `json.remove`, and optional schemas such as `require(Int?)`; the import reproduction no longer reports errors in `system_report.xsh`. The native runner now stages imports at the start of embedded raw scripts, with a control for `core/lib/sys_source.xsh`. The full paired selection then matched 2,720 cases. The candidate now recognizes `FsRoot` and opens a reference-counted directory descriptor through `libs/rootfs`; the focused `fs.open_root` comparison matches success, aliasing, and an open failure. The bounded, confined `FsRoot.read_result` matches normal reads, truncation, missing files, and invalid limits. Contextual typing for same-shape record literals in `if let` fixes both type mismatches in `sys_source.xsh` without changing width projection. `FsRoot.metadata` and `FsRoot.readlink_result` now observe the opened object or link parent through confined descriptors. Contextual `RelPath` interpolation admits whole, slash-delimited `RelPath` components and refuses unchecked or joined fragments. The unchanged native `typing-imported-pure.xsh` now matches all eight tests. This was a single-file probe; the full Z2 gate is separate.
- `campaign/z2-tooling` `6f7d7a6d`: the BPOZ-165 filesystem Result propagation patch is integrated in the working tree. All eight paired filesystem cases match at the current pin, including fatal propagation outside a Result-returning frame. The app suite passes 458 tests, including malformed mutation destinations, and the explicit native Z2 gate passes (`20261205T082614Z-native-8810.json`). The clean Z2 qualification supersedes the lane checkpoint.
- `campaign/z2-streams` is fully on `main` by cherry-pick and can be deleted.
BPOZ-113 closes on paired SQLite ownership and cleanup-order tests, including unchanged `examples/sqlite-settings.xsh`. The unchanged `tests/xsh/par-map-stop.xsh` remains outside Z2: it starts real children with `run`, stops them under `within`, and launches `xsht` within a `cd` scope. Keep this consumer for process-milestone verification; the paired language witnesses do not count as passes in that file.

BPOZ-136 is blocked by its closing-set trigger: Unit as data is still refused, but no fixed Z2 file needs it. BPOZ-139 closes as superseded at `2c92eebef`: Rust and zxsh both accept the original 119-layer materialization witness, even when the result is used. A separate 140-layer probe still diverges on Rust's generic argument nesting limit (`checked_argument_type`, depth greater than 128); review that difference separately from the old work bound.

The clean reviewed tree `3aaee2bc` passed `./zig build zxsh-parity`. Qualifying receipts: `20261205T092639Z-native-46249.json`, `20261205T093010Z-selection-58528.json`, and `20261205T093623Z-sweep-76181.json`. The native gate matched all 867 IDs in 130 fixed files. The selection matched all 2,743 cases. The sweep reported no divergences or invalid cases, 1,096 unsupported files, and six unchanged unmeasured files. The check and lint gates, 459 app tests, and the fresh and relocated offline export also passed. BPOZ-107 closes on the collection and live-resource witnesses. The independent review confirmed the closing scope and filed BPOZ-168 through BPOZ-170 for Z3. The clean rerun addresses the review's Z2 receipt-provenance question.

Keep `full-inference-membership.xsh` in Z2. The owner authorized its scoped PATH behavior. The four prior file moves to Z3 stand. Upstream XSH issues laputa-systems/xsh#54 and #59–#62 record the BPOZ-163 defects. zxsh matches the pin on each.
The other unmerged local and remote `campaign/*` and `archive/zxsh-dec03-*` branches come from earlier sessions. `dec3-set-inference` (`ce37f763`), `dec3-generic-membership` (`4f11ba8e`) and `dec3-value-blocks-current` (`e5c78aa5`) hold overlapping prototypes; compare before reimplementing. The rest preserve earlier revisions only.

## Zig ownership consumer lane

The owner clarified the delivery scope and cadence on 2026-12-12. The product is
an opt-in Zig compiler check for lifetime and allocation errors, with explicit
contracts, conservative refusals and an audit of trusted boundaries. Its
[delivery stages](https://github.com/laputa-systems/zig-build/blob/master/docs/roadmap.md#delivery-stages)
are owned by `zig-build`; BPOZ supplies realistic consumers and later adopts the
qualified toolchain. ZXSH's Z2 ownership semantics govern XSH programs. Checking
the Zig implementation is a separate capability with separate acceptance.

**Pilot.** Fix the checker, exporter, BPOZ revision, target, roots and contract
inventory before comparing results. The pilot covers `std.ArrayList`,
`stdx.intern.Pool` and multi-leaf `stdx.btree`, retaining SQLite boundary pairs
where they already exist in the ownership corpus. Each slice needs a valid
consumer and its invalid counterpart, reported verdicts, source diagnostics and
trusted boundaries. Existing captures remain evidence only for their recorded
inputs. The first preview closes on this fixed pilot; broader library/tool
adoption and checking `apps/zxsh` are separate later scopes, accepted one
dependency closure at a time. The full compiler release retains the existing
application checks as `zig-build` O12-ZXSH: checked tests and executable plus
`zxsh-parity` at a fixed revision. This does not require finishing every later
ZXSH feature milestone before ownership work can proceed.

**Cadence.** Run ownership alongside ZXSH under the
[coordination rules](https://github.com/laputa-systems/zig-build/blob/master/docs/roadmap.md#coordination-with-zxsh).
It does not wait for the XSH port to finish. ZXSH keeps priority when lanes
compete for shared files, compiler artifacts or native build capacity. Use
separate worktrees, caches and gates; serialize shared library or build changes
after the corresponding ZXSH work. Keep the ownership pilot on frozen pins
while ZXSH advances, and coordinate a pin change with its replay and affected
consumer gates. Ownership evidence does not advance ZXSH's ratchet or close a
ZXSH milestone.

Use cloud capacity for checker development, unit tests and replay of preserved,
verified inputs. Exporter or consumer changes that alter the facts require new
captures from a suitable native Linux executor. Missing captures or executors
block the gates that need them; platform and release qualification wait for
their specified native hosts. This lane follows `zig-build`'s sequence rather
than the XSH sequence below.

## Repository and pins

This repository is the library foundation for `zxsh`, a Zig implementation of
XSH (`laputa-systems/xsh`), and from Z0 on it also holds `zxsh` itself under
`apps/zxsh/`. The two stay separated by dependency direction:

- `apps/zxsh` owns syntax, checking, indexed IR, verification, evaluation,
  XSH values, effects, resource semantics and XSH diagnostics. Its host
  adapters translate XSH contracts into public BPOZ APIs.
- `libs/*` own reusable system functionality and never depend on `apps/`.
  Library gate consumers use only generic library APIs: no XSH AST,
  evaluator state or `Value` type.
- `core/*.xsh` and `core/lib/*.xsh` stay XSH source. Running them unchanged is
  a central success criterion; rewriting a utility in Zig hides a missing
  interpreter feature and moves policy into the wrong layer.

Co-location buys the ability to land a library repair together with the
consumer that shows it is needed. The isolated product build (BPOZ-100) keeps
proving that the library interfaces stand alone.

Two XSH pins, moved only by the owner:

| Pin | Revision | Governs |
| --- | --- | --- |
| Foundation oracle | `88c37ad65c5261e6b0ca11ace62347496119a425` | Provenance of the existing `tests/xsh-contract` cases and the M0–M4 library contracts |
| `zxsh` compatibility target | `2c92eebef38921a7177569b86d12e3c5a4bd7936` (Z2 qualified) | The Rust implementation, standard library, commands and tests being ported |

The initial target was XSH `95e01dd7`, 108 commits past the foundation oracle with a
SQLite module, plus 11 commits that made its own suite pass on macOS (Z0, at
the owner's request that the reference be green there first). Those commits
fix `xsht`'s non-Linux build and tests that depended on the host, and file
XSH-198 for a descriptor race on macOS; the language and runtime are
unchanged.
On 2026-11-30 the owner moved the target to `4f9f9569`, 105 commits past
`abfcce22`. It fixes upstream issues filed during Z2 (laputa-systems/xsh#19
to #24) and accepts optional-union cells that `abfcce22` refused with
`compact.indexed-build`. Its own suite fails 7 tests on macOS, all in
`tests/xsh/system-report-collect.xsh` (outside the Z2 closing set); the
reference record keeps them as failed.
On 2026-12-01 the owner moved the target to `3b22d0a44`, 51 commits past
`4f9f9569`. Rust now accepts top-level string compound assignment and
stored non-null field proofs across top-level statements. It also corrects
the contract defaults behind the seven previous macOS failures. That
reference run recorded nine failures in `dev/tests/test-gates.xsh` outside
the Z2 closing set.

On 2026-12-03 the owner moved the target to `389b6ab57`, 434 commits past
`3b22d0a44`. The range defines extrema ordering, nested callable and module
schema ownership, producer-scope environment rules, par-map captured-write
refusals, effect call-chain diagnostics, empty block-pipe rejection, and
module initializer operand retention. `tests/xsh/par-map-result.xsh` leaves
the Z2 closing set because its new tracing test invokes `run.capture`, a
process form owned by Z3; the move leaves 134 files.

`apps/zxsh/compat/` holds the pin, the inventory of the target and the macOS
reference record.

The foundation registry (156 cases: 145 required behavior, 11 supplementary
fixtures) is a set of library contracts, not a denominator for the interpreter;
report no readiness percentage from it. A foundation case changes only through
BPOZ-97's classification of the delta between the pins, with oracle evidence at
the target.

## Decisions

These are settled. Do not reopen them during the campaign.

- **Co-location:** `zxsh` lives in `apps/zxsh/` with the boundaries above.
- **Architecture:** `zxsh` keeps current XSH's pipeline from the first slice:
  parse with retained source structure, check the whole program, publish
  semantic facts, lower to indexed IR, verify it independently of the
  checker, and execute only the verified program. Stages grow together; no
  temporary tree-walking evaluator.
- **Crypto:** the pure-Zig `native` backend of `libs/tls` is the only production
  backend. No libcrypto ships. OpenSSL, AWS-LC and BoringSSL are allowed only as
  test-lane oracles. `laputa-systems/graviola` is the differential and performance
  oracle (BPOZ-11).
- **TLS 1.2:** a narrow client-only addition to `libs/tls`, with `ianic/tls.zig` as
  the reference and `lalinsky/ztls`'s harness as the tests (BPOZ-59).
- **Codecs:** native Zig first. Vendored C codecs are fallbacks and oracles.
- **macOS trust:** preserve XSH exactly, including that SPKI blocking does not
  apply to native anchors the peer omitted (BPOZ-61).
- **Gating:** each milestone is gated on its own dependency closure. Unrelated
  findings outside that closure, such as the QUIC and HTTP/3 tickets, stay
  visible but do not block it.
- **Runtime:** `zio` is the only runtime. No donor may bring another scheduler or
  event loop.
- **Oracle:** Rust XSH is the behavioral oracle: the foundation oracle for
  foundation cases, the compatibility target for `zxsh`. When XSH's observed
  behavior and a ticket's text disagree, XSH wins.
- **SQLite:** part of the port inventory. `libs/sqlite` over `vendor/sqlite3`
  (see `docs/bun-supplement.md`) is the mechanism; XSH's `sqlite` module
  contract is implemented in a `zxsh` adapter (BPOZ-104).
- **Scope of a full implementation:** `xsh`, `xsht` (test runner, check,
  lint, fmt, trace and the rest of its subcommands) and the feature-enabled
  interactive `xshi`, not only the stub the target's default distribution
  ships, on macOS arm64 and Linux arm64. The interactive shell remains its
  own later stage after the script and tooling surface.
- **Diagnostic parity is structural for now:** the paired runner compares a
  rejection or runtime failure by its diagnostic codes and their
  line:column, runtime error kinds, `at` ranges and call-path frames, not by
  wording, labels, excerpts, notes or help. Program output, exit status and
  effects are still compared exactly. `--diagnostics exact` restores the
  byte comparison.
- **Tooling evolves with the campaign:** `tools/ziglint` and the Zig coding
  standard (`~/usr/dotfiles/base/.agents/standards/zig.md`, repository
  `joshuarli/usr`) are in scope. See [Evolving the tooling](#evolving-the-tooling).
- **Forks:** agents may create `laputa-systems` forks and push draft branches
  there. Opening a pull request outside `joshuarli` and `laputa-systems` needs the
  owner's approval for that pull request.

## Foundation qualification status

The M0–M4 statuses record implementation and gate wiring, not production
qualification. The review of `4626b36e` found concrete defects behind them;
the repair campaign BPOZ-73 through BPOZ-87 closed every independently
actionable finding, so the earlier pause on interpreter work is lifted. What
remains is integration work the port will exercise (BPOZ-103 through
BPOZ-106), not a prerequisite for Z0 or Z1. Native crypto production approval
(BPOZ-11) is a separate, explicit owner step that bounds only the production
claim. A milestone being "done" never means its advertised contract was
verified on every supported platform or by an independent peer.

`docs/qualification.md` is the authoritative per-case map from contract cases
to their implementation-driving runners, targets and capabilities; it
separates fixture validation from behavior execution and records which claims
remain unqualified. The committed registry in `tests/xsh-contract/registry.tsv`
names every case's origin and aggregate coverage, and `verify` invokes the
required runners with negative controls. Receipts come from local native
runs of `verify`; BPOZ-98 records the first one for the `zxsh` campaign.

## Working the campaign

"Continue the campaign" means this loop:

1. Run `todo list --json`. The current milestone is the first one in
   [Sequence](#sequence) with an open ticket that is not blocked or parked.
   A milestone whose remaining tickets are all blocked or parked does not hold
   back the next one. A milestone whose status is `proposed` is opened by
   the integrator at the end of the previous gate (see
   [Milestone gates](#milestone-gates)).
2. Pick the first open ticket in that milestone's sequence whose `after` tickets
   are all closed and that is not blocked or parked. Independent tickets may run in parallel
   lanes, each in its own `.work/wt/<ticket>` worktree, under the `orchestrate`
   skill. Only the integrator edits `TODO.md`. When a `zxsh` milestone has no
   such ticket but its closing set is not yet met, file the next slice by the
   rule in [Closing sets](#closing-sets) and work it.
3. Write the cases first, then implement until they pass. A library ticket
   ports the XSH cases it names into `tests/xsh-contract/<lib>/`, recorded
   with `scripts/xsh-oracle.sh`. A `zxsh` ticket selects existing XSH tests
   from the target inventory (BPOZ-97) and runs them unchanged through the
   paired runner (BPOZ-101). When a `zxsh` ticket needs a library repair, land
   the repair and the `zxsh` use that shows it in the same change.
4. Import donors with the [import procedure](#import-procedure).
5. Meet the [definition of done](#definition-of-done), commit with
   `Closes BPOZ-<n>` in the body, push `main`, and run `todo close BPOZ-<n>`.
   A `zxsh` commit that is not a ticket's last still passes
   `./zig build zxsh-progress` and records its progress (see
   [Progress ratchet](#progress-ratchet)).
6. When a milestone's gate command passes and each of its tickets is
   closed or blocked, run its [gate procedure](#milestone-gates) instead of
   picking more work.
7. Repeat.

Work outside the sequence is out of scope except for the separately sequenced
[Zig ownership consumer lane](#zig-ownership-consumer-lane). Other `TODO.md`
tickets are done only when they block a campaign ticket.

### Lanes and integration

The owner set these on 2026-12-05. They hold until the owner changes them.

- **Routing.** Lanes run in the Codex CLI with the owner's tiers of 2026-12-12:
  `gpt-6.2-sol` at medium effort for worker slices, `gpt-6.3-astra` at medium
  effort for expert slices and at high effort for the hardest slices only.
  `gpt-6.1-terra` and `gpt-6.2-astra` are banned: in that day's lanes Terra
  stopped early with work left five times, and a same-task comparison on
  BPOZ-184 and BPOZ-193 is recorded in `~/usr/docs/model-profiles.md`. Codex's
  content filter refuses work that reads fuzzer crash output or network
  protocol failures; such lanes run as native Claude subagents instead.
  The integrator is the only Fable session; no lane runs on Fable.

- **Driving Codex.** `codex exec -C <worktree> -m <model> -c
  'model_reasoning_effort="<effort>"' --json -o <last-message file> - < <brief>`
  runs one lane to its final report, and `codex exec resume <thread id>`
  continues it. The brief carries the worktree, base revision, scope, proof and
  stop conditions that `orchestrate` requires of any lane.
- **Capacity.** The integration host has 10 cores. Size the number of lanes so
  that builds and gates still finish: a gate that times out from load proves
  nothing.
- **Lane checks.** A lane runs its own paired cases, the whole paired selection
  at the gate's default diagnostic level, the native files it owns
  (`--native-only`), the app tests and `./zig build check lint`. It also runs
  the sweep on its base and final builds, and may not add a divergent file,
  and the whole native inventory once on its final build: no test may differ,
  no file may be rejected, and the run may not stop. A file that a change makes
  reachable counts: when it starts to differ, the lane fixes it or refuses the
  construct again. The Z5 lanes that ran only their own files left 20
  divergent swept files and eight failing native files for integration
  (BPOZ-306, BPOZ-307). A lane does not run `./zig build zxsh-parity` and does
  not commit `passing.txt` or `frontier.tsv`.
- **Host load.** Lanes take builds and full native runs through the
  integrator's slot wrappers, which hold four build and two native slots and
  give each worktree its own `ZIG_GLOBAL_CACHE_DIR`: concurrent builds sharing
  `~/.cache/zig` deadlocked for two hours on 2026-12-12. Full runs under a
  load average above about 30 time out in `dd`, `od`, `tee`, `chmod` and
  `stat`; the integrator pauses the slots before a gate.
- **Integration.** The integrator merges finished lanes in batches,
  regenerates both ratchets, and runs `./zig build zxsh-parity` on the clean
  batch head. The batch head is what meets the `zxsh-progress` line of the
  [definition of done](#definition-of-done). A regression found there goes
  back to the lane that caused it.

### When to stop or skip

These are not stops: a construct another ticket owns (record the file, the
label and that owner, and continue), a reference contradiction the
reference-limits rule below decides, and build wiring or gate plumbing the
change needs (do it in the same lane). A lane brief lists its stop
conditions as plain conditions; an instruction to record and continue is
never written as one.

Skip a blocked ticket and continue with the next unblocked one. Record the block
by editing the ticket's problem to begin with `Blocked:` and the reason. A ticket
is blocked when it needs one of these:

- The owner's production sign-off for the native crypto backend (BPOZ-11).
- A pull request on a repository outside `joshuarli` and `laputa-systems`.
- A change of either XSH pin, or a deliberate difference from XSH behavior.
  Editing `apps/zxsh/compat/pins.json` or anything under
  `apps/zxsh/compat/inventory/` is a pin change: the recorded outcomes are
  the oracle, so no ticket changes them.
- A host capability that native macOS and the Linux arm64 container cannot
  supply, such as native Linux x86_64 (deferred by the owner), real mounts,
  namespaces, privilege changes, devices or boot. Write and cross-compile the
  code anyway; only the runtime evidence waits.

When Rust XSH at the target refuses an input it is documented to accept,
crashes on it, or contradicts its own docs (BPOZ-115 met its compact runtime
refusing some user-declared optional unions with `compact.indexed-build`),
zxsh matches what Rust XSH observably does, and the ticket records the input,
Rust's output and the doc it contradicts. Accepting what Rust refuses is a
deliberate difference from XSH behavior, so it blocks.

File every defect found in Rust XSH as an issue in `laputa-systems/xsh`,
following the `bug-report` skill: confirmed at the tip of its default
branch, minimal and self-contained, one defect per issue. A wrong or
internal-only diagnostic, a crash, a hang, or a contradiction with its own
docs is a defect; a deliberate limit is not. The zxsh ticket links the
issue. zxsh still matches the pinned target until the pin moves.

Park a ticket that is not moving. A commit moves the ratchet when it adds ids
to `apps/zxsh/compat/progress/passing.txt`, lowers the total gap count of
`apps/zxsh/compat/progress/frontier.tsv`, or makes a paired case that the
ticket's acceptance names match Rust for the first time. Only commits that
change zxsh or a library it repairs count; build wiring, gate tooling and
ticket records do not. After three consecutive counted commits for one
ticket that move none of these, stop working it: edit its problem to begin with
`Parked:`, followed by what was tried, what each attempt showed and the
smallest open question, then continue with the next ticket. Parked tickets
wait for the next [gate review](#milestone-gates), which unparks or re-scopes
each one. Infrastructure a ticket names as its own deliverable (a runner, a
ratchet, a witness) is exempt; say so in each such commit body.

A test that asserts zxsh refuses a construct as `zxsh.unsupported` (in
`apps/zxsh/src/tests.zig`) uses that construct as an example of the
refusal path. A new refusal is tested there, never as a paired case: Rust
accepts the construct, so a paired case cannot match. When a ticket implements the construct, it turns the case
into a test of the construct's behavior and replaces it in the refusal test
with a construct still unsupported, of the same kind where the test is about
a kind (a literal form, an operator). That is not weakening a test; deleting
the refusal case without a replacement is.

Never weaken an acceptance criterion to close a ticket. If a criterion is wrong,
amend the ticket with the XSH oracle evidence and say so in the commit body. A
donor that fails its own tests, has a non-permissive license, or cannot meet the
runtime decision is replaced by another candidate or by new code; record why in
the commit body. A new donor not listed below is allowed with the same import
procedure and a rationale in the commit body.

Stop the loop when every remaining ticket is blocked or parked, or when the
next milestone is `proposed`. Report the blocked and parked tickets and what
unblocks each one.

### Import procedure

1. Add the donor to the `donors` array in `provenance.json`: URL, commit, license,
   notices, destination, included and excluded paths.
2. Snapshot the included paths unmodified at the pinned commit with
   `scripts/import-donor.py` (BPOZ-29), committed as
   `chore(import): snapshot <donor> at <short-sha>`. Keep fixtures within 5 MiB
   per donor unless the ticket says otherwise. Justify anything larger in the
   commit body.
3. Port to Zig 0.17.1 in its own commit. Run the donor's own tests and record
   pass, fail and skip counts in the commit body.
4. Register the library: local path dependency in `build.zig.zon`, an entry in
   `build/catalog.zig` and its edges in `build/graph_data.zig`. Confirm with
   `./zig build graph`.
5. Make semantic changes in later commits, never in the snapshot or port commits.

New libraries use the homes in the milestone tables. A donor's code lives in the
library that uses it, never under `vendor/`. Only third-party C sources and data
outside the Zig ecosystem live under `vendor/`.

### Definition of done

A ticket is done when all of these hold:

- Its acceptance criteria pass as automated tests registered in the build, and
  the selection runs a nonzero number of tests.
- Its ported XSH contract cases pass, and each case names its origin.
- Its failure paths are tested where they apply: short I/O, cancellation,
  allocation failure, partial progress, and the [qualification
  seams](#qualification-seams).
- `./zig build check`, `./zig build lint` and
  `./zig build test-unit -Dmodule=<lib>` pass. Linux-specific behavior also passes
  in the Linux Docker lane (BPOZ-12).
- An exported library is covered by `./zig build export-check`.
- The library's README states its contract and every known difference from XSH.
- A `zxsh` ticket's selected XSH tests pass unchanged through the paired runner
  against the compatibility target, including their rejection, failure and
  cleanup observations (diagnostics compared structurally, per the
  decision above), and the isolated product build still passes. A test
  that cannot run is listed with its reason; none is silently excluded.
- When a ticket accepts on "the unchanged files" exercising its features,
  that means the files whose remaining refusals are all owned by that
  ticket in the Z2 gap owners table (or the milestone's equivalent). A file
  that also needs another ticket's construct is listed with that label and
  owner, not worked around; an authored case is the witness where no
  unchanged file qualifies.
- A `zxsh` change passes `./zig build zxsh-progress`, with any progress it
  made recorded in the same commit (see [Progress ratchet](#progress-ratchet)).
- The coding standards gate passes (`standards select --base <revision>`).

### Checks for a `zxsh` change

Before each `zxsh` commit, with `<base>` the revision before your work:

```
./zig build check
./zig build lint
(cd apps/zxsh && ../../zig build test)
./zig build gate-z0
./zig build zxsh-parity
standards select --base <base>
```

`zxsh-parity` runs the negative controls, the selection, the sweep and
the [progress ratchet](#progress-ratchet). Its runtime includes any native
watchdog retries. On native macOS, `gate-z0` takes about two minutes. A
`zxsh`-only change has no `test-unit -Dmodule` lane; a library repair it
carries runs that library's. A script that exits 2 hit a setup error (a
missing binary, a reference that did not build): fix the environment and
rerun. Never record a baseline from such a run. Exit 1 is a disagreement:
a regression to fix, or progress to record.

The runners put the fixture tools that the reference had on PATH when it
recorded its outcomes (`python3`, `python3.15`, `openssl`) on PATH for each
file or case that launches one by name. Each is resolved once from the
invoking PATH and recorded with its version in the receipt. A missing tool
fails a paired case or witness. A native file or frontier row that needs it
fails the run when it would otherwise score a difference.

The native runner gives each file 120 seconds and kills the test session,
including nested process groups, if the watchdog fires. It then times the
pinned Rust `xsht test` on the same staged file with a 15-minute watchdog.
If Rust completes in at least 60 seconds, the runner retries the candidate
once with a limit of three times Rust's measured wall time. Files that use
the scaled limit are marked slow in the reference, with both wall times in
the per-file output and receipt. A second candidate timeout, a fast Rust
run, or an incomplete Rust run leaves the file rejected.

A test the reference failed when its outcomes were recorded is scored
against a reference run of the same staged file once the candidate runs it:
the two outcomes must agree, and a failure must carry the same message. The
record alone is not enough there. Four `sed` tests are recorded as failed
because the recording checkout's files were mode 600; staged with the modes
Git records, the reference passes them.

The sweep compares three kinds of file under a named rule in the runner.
A file that prints the wall clock (`SWEEP_WALL_CLOCK`) has its `date` line
compared as present. A file whose children share one stderr
(`SWEEP_CONCURRENT_STDERR`) has that stream compared as the bytes written,
in any order, because the reference's own runs order them differently. The
core commands are not run, since one run with no arguments acts on the host:
each is checked with the reference's `xsht check` and `zxsht check`, and
must check the same or be refused as unsupported.

### Progress ratchet

Progress is recorded in `apps/zxsh/compat/progress/`, never in prose:

| File | Holds |
| --- | --- |
| `passing.txt` | Every native test id that matches its recorded macOS outcome |
| `frontier.tsv` | Per native test file, the distinct constructs `zxsht check` refuses on that file and its module closure: each `zxsh.unsupported` label, and `ERR <code>` for any other error; `test: ` prefixes labels from failed test reports in check-clean files |
| `Z<n>.closing.txt` | A milestone's closing set (see [Closing sets](#closing-sets)) |
| `Z<n>.witnesses.txt` | Test ids a milestone needs from files outside its closing set, each with the fixture variables it reads |

`./zig build zxsh-progress` builds `zxsh` and `zxsht` and runs both checks
(about a minute; `./zig build zxsh-parity` runs them too):

```
python3 -I scripts/zxsh-parity.py --native apps/zxsh/zig-out/bin/zxsht
python3 -I scripts/zxsh-parity.py --frontier apps/zxsh/zig-out/bin/zxsht
```

Each fails when its run differs from the committed file: a lost pass, a
file whose gap set changed, or a crashing check. After a change that makes
progress, record it in the same commit by rerunning both commands with
`--update-baseline`. The update refuses to record a lost pass or a file
that checked clean and no longer does; fix the regression instead. A file
can legitimately gain gaps when a construct that hid later ones becomes
supported; the update prints each such file, and the commit body lists
them with the construct that unmasked them. Never edit these files by hand.

A pass can be spurious: an expected-failure test passes because zxsh emits
the expected code for the wrong reason. A ratchet id may leave
`passing.txt` only when the commit shows its pass rested on a diagnostic
that diverges from Rust and that the commit removes. Record it with
`--native ZXSHT --update-baseline --drop ID`, which refuses an id the run
did not lose and still fails on any other loss. The commit body names the
id, zxsh's wrong diagnostic, Rust's diagnostic, and the ticket that will
make it pass again.

For check-clean files, the frontier also runs tests, as the native runner
does, with `xsh` and `xsht` on PATH and `--stop-on-unsupported`, and
prefixes each failed test report label with `test: `. A nested script's
refusal reports every construct it refused. A failure without a diagnostic
has the label `test: FAIL without a diagnostic`. The check-clean guard uses check labels only.
A test run that outlives the frontier's 60 s limit is timed in the reference
and, when the reference takes at least half the limit, rerun under three times
the reference's wall time, the native gate's rule for a slow file.

The frontier is a lower bound. After a refusal, the parser skips the rest
of that statement, so a statement shows only its first refused construct;
`zxsht check` on the file is the full list. A change to how zxsh recovers
or reports (not to what it supports) moves the gap total without progress.
Its commit body states the old and new totals and how much is noise
removed versus constructs now hidden, and it does not count as movement
for the park rule. Such a change may remove noise but never hide a
construct: a label leaves a file only when the construct works there or
is reported under a narrower label. Moving a refusal to a later stage, so
that it no longer fires when an earlier stage stops, hides it; BPOZ-146's
first commit did this to 248 `defer` labels and was reverted.
`--self-test` holds negative controls for both ratchets.

`--native` prints each closing set's progress; `--milestone Z<n>` fails
unless every test id in that milestone's closing set matches and every
witness id it lists matches. `--native ZXSHT --witnesses Z<n>` runs only
the witness ids. Each id runs alone under `zxsht test --exact-id` and the
pinned `xsht test --exact-id`, which name single tests of an unchanged file.
An id matches only when both runs report it passed. A skip in either run, a
refusal, an id either run lacks, a test it did not name, or a fixture
variable unset in the runner's environment fails it; the runner passes the
listed variables through to both runs. When zxsh refuses part of a file,
`zxsht` prepares only the named tests and the helpers whose names they
still mention, so an unrelated body cannot reject them; a file it fully
prepares is checked whole, as XSH checks it. A witness file names only ids
with a recorded outcome in `tests.tsv`. The witness controls in
`--self-test` fail on each of those cases.
For a passing native test with a failing nested script, `--native` compares
the diagnostic codes and primary locations with Rust. When a test depends on
an unmatched code, its pass is spurious and cannot satisfy the passing ratchet.

A native test whose nested `xsh` or `xsht check` refused any part of its
subject counts as unsupported, even when another file or diagnostic in the
same invocation was checked. The refusal reaches the test through any
non-zxsh process that inherits the observation descriptor, such as `sh -c`,
and through each zxsh, which passes the descriptor on to the `zxsh` and
`zxsht` processes it starts. A refusal at any depth therefore marks the
test, even when a process between them ignores the refused exit status. A
descendant that fails without a refusal, or a process the test did not
start, never marks it.

The ratchets accept three recorded limits:

- Scoring a refusal never consults Rust's exit status. A construct Rust
  rejects and zxsh refuses scores unsupported, not differ. It never counts
  as a pass, and the frontier keeps its label until zxsh reports Rust's
  rejection.
- The native comparison checks diagnostic codes and primary locations, not
  message text or span ends. Wording and spans are compared only by paired
  cases run with `--diagnostics exact`, so a ticket that changes a message
  pairs it there.
- Only nested script runs are replayed against Rust. A nested `xsht check`
  that zxsh fully prepares is trusted to the test's own assertions.

### Closing sets

A `zxsh` milestone closes on a fixed list of native test files, committed
before its work starts, plus the milestone's own tickets and witnesses. A
file is in milestone Z<n>'s closing set when, at the frontier baseline the
set was drawn from, all of these hold:

- It is a language test under `tests/xsh/` for Z2. Core command tests under
  `core/tests/`, showcases and dev tests join from Z3 on.
- Its tests pass on macOS in the reference (`tests.tsv`). From Z5 on, a test
  recorded as skipped also counts: the native runner matches it only when
  zxsh skips it too. A file with a test that failed in the reference stays
  out.
- Its source, including nested script text, calls no module owned by a later
  milestone. Z2 allows `bytes`, `cli`, `env`, `error`, `map`, `module`,
  `path`, `random`, `set`, `test`, `time` and `utils`. Each later milestone's
  proposal names the modules it adds.
- Its frontier labels include none owned by a later milestone. For Z2 these
  are the process and directory forms: `run`, `run` forms, `spawn`, `wait`,
  `cd`, `cd` scopes and `env` scopes.
- Its source outside comment lines, including nested script text, uses none
  of those forms as a command: no `run`, `run.<form>`, `spawn`, `wait` or
  `cd` followed by an operand. Stage pipelines over values (`[1, 2] |> where(keep)`) and
  `retry` are language, not process forms.

Z5 is the last milestone drawn from the macOS inventory, so the two source
conditions above do not apply to it: it owns every remaining module as Rust
XSH behaves on macOS, including the `linux` module's signatures and what its
calls do there. Z6 owns the same files' Linux outcomes.

The set changes only in two ways. A file moves to a later milestone's set
when a commit cites the refusal or failure that shows it needs a capability
owned by that milestone. A file is added when the owner says so. Nothing is
removed otherwise.

When a milestone's sequence has no open ticket to pick and its closing set
is not met, file the next slice. Choose the closing-set file with the
fewest gaps in `frontier.tsv` (ties: more test ids, then path order). The
slice's consumer is that file, it advances the tickets that own its labels,
and it closes when the file's tests all match.

### Milestone gates

A milestone's tickets are those whose `area` is `XSH campaign Z<n>`. When
its gate command passes and each of them is closed or blocked, do these in
order:

1. **Independent review.** Run the `review` skill in a fresh-context
   reviewer at the expert tier of `orchestrate`. Review the diff since the
   previous gate, the value representation, IR and verifier, and the early
   semantic witnesses against Rust XSH at the target. Each finding becomes a
   ticket in the next milestone, ahead of its other work. Each parked ticket
   is unparked, re-scoped or recorded as blocked. The reviewer also confirms
   that `git diff <previous gate>..HEAD -- apps/zxsh/compat/pins.json
   apps/zxsh/compat/inventory apps/zxsh/compat/progress/*.closing.txt` is
   empty, or that every change in it follows the closing-set rules.
2. **Close.** Set the milestone's status to `done`.
3. **Propose the next milestone.** File its tickets from the target
   inventory, draw its closing set by the rule above into
   `apps/zxsh/compat/progress/Z<n>.closing.txt`, and set its status in
   [Sequence](#sequence) to `proposed`. State the closing set's file count,
   test id count and how many ids already match.
4. **Open the next milestone and continue.** On 2026-12-05 the owner directed
   the campaign to run through Z7 without waiting at each gate. Record the
   review findings and the proposal in [Status](#status), set the proposed
   milestone's status to `open`, and continue the loop. Stop only when every
   remaining ticket is blocked under [When to stop or skip](#when-to-stop-or-skip).

The owner may reorder, re-scope or close a milestone at any time.

### Evolving the tooling

When the same defect class appears in two campaign changes, or review catches
something a rule could have caught, encode it:

- Prefer a `tools/ziglint` rule with positive and negative fixtures and an
  explanation. Run `./zig build lint-proof` and fix or justify every new finding in
  the tree in the same change.
- When the lesson is a judgment a linter cannot check, amend the Zig standard in
  `joshuarli/usr`. Commit and push it there under that repository's own
  instructions. Keep the rule general Zig practice, not campaign bookkeeping.
- An improvement to the Baskingspot `ziglint` that upstream would want is an
  [upstream draft](#upstream-drafts).

### Upstream drafts

A change to a Baskingspot library that qualifies under `docs/provenance.md`
becomes a draft branch in the library's `laputa-systems` fork. List each draft
here with its branch and one line on what it fixes. The owner decides which to
open.

The December 2026 resync found no previously staged Baskingspot drafts. Two
downstream fixes were verified against current upstream and sent for review.

| Upstream pull request | Fork branch | Change |
| --- | --- | --- |
| [crypto #1](https://github.com/baskingspot/crypto/pull/1) | `laputa-systems/crypto:fix/native-entropy-without-libc` | Use the Linux entropy syscall when libc is absent. |
| [ziglint #40](https://github.com/baskingspot/ziglint/pull/40) | `laputa-systems/ziglint:fix/invalid-source-status` | Return failure when the CLI cannot access an explicit source path. |

## Sequence

Tickets run in this order within a milestone. `after` lists tickets that must
close first.

**M0 — export and qualification.** Status: done. Gate: BPOZ-27.

| Ticket | After |
| --- | --- |
| BPOZ-1 exported build semantics | — |
| BPOZ-5 consumer isolation | BPOZ-1 |
| BPOZ-25 export `zio` | BPOZ-1 |
| BPOZ-26 optional `http` → `quic` edge | BPOZ-1 |
| BPOZ-12 native Linux gates | — |
| BPOZ-27 gate harness and M0 gate | BPOZ-5, BPOZ-25, BPOZ-26 |

**M1 — local interpreter substrate.** Status: done. Gate: BPOZ-51.

| Ticket | After |
| --- | --- |
| BPOZ-28 XSH oracle and contract cases | — |
| BPOZ-29 donor import procedure | — |
| BPOZ-30 fault injection and test utilities | BPOZ-29 |
| BPOZ-45 `libs/digest` | BPOZ-28, BPOZ-29 |
| BPOZ-31 `libs/process` | BPOZ-30 |
| BPOZ-32 `libs/rootfs` confinement and publication | BPOZ-30 |
| BPOZ-33 `libs/rootfs` metadata | BPOZ-32 |
| BPOZ-34 `libs/rootfs` transfer | BPOZ-33 |
| BPOZ-35 `libs/sys` | BPOZ-12, BPOZ-28 |
| BPOZ-36 `libs/json` | BPOZ-28 |
| BPOZ-37 `libs/yaml` | BPOZ-36 |
| BPOZ-38 `libs/toml` 1.1 | BPOZ-36 |
| BPOZ-39 `libs/ini` | BPOZ-36 |
| BPOZ-40 `libs/csv` | BPOZ-36 |
| BPOZ-41 `libs/regex` | BPOZ-28 |
| BPOZ-42 `libs/posix-regex` | BPOZ-28 |
| BPOZ-43 `libs/walk` | BPOZ-32 |
| BPOZ-44 `libs/patch` | BPOZ-32 |
| BPOZ-46 `libs/dirs` | BPOZ-28 |
| BPOZ-47 `libs/datetime` | BPOZ-28 |
| BPOZ-48 gzip and zstd parity | BPOZ-28 |
| BPOZ-49 Unicode policy | BPOZ-28 |
| BPOZ-50 conformance drivers | BPOZ-28 |
| BPOZ-51 M1 gate | every M1 ticket, BPOZ-27 |

**M2 — archives and remaining codecs.** Status: done. Gate: BPOZ-58.

| Ticket | After |
| --- | --- |
| BPOZ-52 XZ and LZMA-alone | BPOZ-48 |
| BPOZ-53 bzip2 | BPOZ-48 |
| BPOZ-54 TAR and ZIP | BPOZ-29 |
| BPOZ-55 CPIO | BPOZ-54 |
| BPOZ-56 verified extraction | BPOZ-34, BPOZ-54, BPOZ-55 |
| BPOZ-57 differential codec fuzzing | BPOZ-52, BPOZ-53 |
| BPOZ-58 M2 gate | every M2 ticket |

**M3 — network, TLS 1.2 and trust.** Status: done. Gate: BPOZ-66.

| Ticket | After |
| --- | --- |
| BPOZ-11 native crypto qualification | — |
| BPOZ-59 TLS 1.2 client | — |
| BPOZ-60 `libs/trust` | BPOZ-28 |
| BPOZ-61 macOS SecTrust | BPOZ-60 |
| BPOZ-62 h2 over TLS | BPOZ-27 |
| BPOZ-63 origin pool | BPOZ-62 |
| BPOZ-64 network runtime and deadlines | BPOZ-30 |
| BPOZ-65 DNS queries | BPOZ-64 |
| BPOZ-66 M3 gate | every M3 ticket except the BPOZ-11 sign-off |

**M4 — native SSH.** Status: done. Gate: BPOZ-72.

| Ticket | After |
| --- | --- |
| BPOZ-67 `libs/ssh` transport | BPOZ-29 |
| BPOZ-71 OpenSSH and Dropbear lane | BPOZ-67 |
| BPOZ-68 agent signing and key parsing | BPOZ-67 |
| BPOZ-69 `known_hosts` | BPOZ-67 |
| BPOZ-70 command execution semantics | BPOZ-67, BPOZ-30 |
| BPOZ-72 M4 gate | every M4 ticket |

The `zxsh` campaign follows. BPOZ-11 stays open as an owner step; it bounds
only the Z7 production claim and does not hold back Z0–Z6.

**Z0 — baseline and build.** Status: done. Gate: BPOZ-101 and BPOZ-98: the
paired runner's negative controls pass and a current native macOS receipt is
recorded.

| Ticket | After |
| --- | --- |
| BPOZ-97 freeze and inventory the compatibility target | — |
| BPOZ-98 native macOS qualification receipt | — |
| BPOZ-99 Rust reference run on macOS | BPOZ-97 |
| BPOZ-100 `apps/zxsh` build wiring and isolated product build | BPOZ-97 |
| BPOZ-101 paired runner | BPOZ-97, BPOZ-99 |

**Z1 — first verified execution.** Status: done. Gate: BPOZ-102.

| Ticket | After |
| --- | --- |
| BPOZ-102 check, lower, verify and execute a first instruction set | BPOZ-100, BPOZ-101 |

**Z2 — language and ownership.** Status: done. Gate:
`python3 -I scripts/zxsh-parity.py --native apps/zxsh/zig-out/bin/zxsht
--milestone Z2` passes, every Z2 ticket is closed or blocked, and the early
semantic witnesses each have a passing test. The closing set,
`apps/zxsh/compat/progress/Z2.closing.txt`, was drawn on 2026-11-28 by the
rule in [Closing sets](#closing-sets): 145 files, 951 test ids, 13 of them
matching. The owner delegated its review on 2026-11-28; the review moved
`|>` stages and `retry` into Z2 and excluded files whose nested scripts run
processes. It changes only as [Closing sets](#closing-sets) allows.
On 2026-11-29 two files moved to Z3's set because their nested scripts run
processes through `run.<form>`, which the draw did not match:
`tests/xsh/process-stream-proof.xsh` (`run.stream`) and
`tests/xsh/statement-value-contracts.xsh` (`run.status`). A scan of every
remaining file's source for `run.<form>` then moved five more:
`tests/xsh/assertions.xsh` and `tests/xsh/sugar-conditionals.xsh`
(`run.status`), and `tests/xsh/enum-declarations.xsh`,
`tests/xsh/generic-proc-statement-bodies.xsh` and
`tests/xsh/guarded-control.xsh` (`run.text`), and a scan for every process
form followed by an operand moved `tests/xsh/operand-order-collections.xsh`
(`cd (root) {`). At that pin the set contained 137 files and 855 test ids.
On 2026-12-03, `tests/xsh/optional-access-diagnostics.xsh` moved to Z3. Its
command-reference test checks optional field and index expressions as the
operands of `cd` scopes in nested scripts. The other three tests continue
to match in the native inventory. The move left 136 files and 859 test ids.

At pin `3b22d0a44`, Z2 contained 135 files and 857 test ids.
`tests/xsh/expression-continuations.xsh` moved to Z5 because its projection
test calls `test.run_xsht_trace` at line 34. The pinned harness starts
`xsht trace --raw`; the test checks two module calls and two result events.
Both original test IDs remain in the global inventory. Selected parity
exercises the projection script and the leading-operator script in Z2.

At pin `389b6ab57`, the owner assigned two additional files to Z3 after checking the scripts each native test loads. `tests/xsh/guarded-row-null-input.xsh` runs `tests/fixtures/runtime/guarded-row-null-input.xsh`, which sets `LD_PRELOAD` in a scoped `env` block and checks restoration. `tests/xsh/resource-scope-failure-tail.xsh` loads `tests/fixtures/runtime/resource-scope-failure-tail-runtime.xsh`, which uses `tempdir`, `fs.lock` and `fs.unlock` to verify the lock has already been released after failure and cleanup. The move takes Z2 from 134 files and 861 IDs to 132 files and 859 IDs. Both original IDs remain in the global native inventory and belong in the Z3 proposal.

The owner also assigned `tests/xsh/generic-env-values.xsh` and `tests/xsh/resource-scope-return.xsh` to Z3. The former loads `tests/fixtures/runtime/generic-env-values.xsh`, which checks conversions inside scoped environment overrides. The latter loads `tests/fixtures/runtime/resource-scope-return.xsh`, which acquires and releases filesystem locks inside a temporary directory and checks cleanup on return. The three original IDs remain in the global inventory. The fixed Z2 closing set now has 856 IDs across 130 files.

The owner retained `tests/xsh/full-inference-membership.xsh` in Z2. Its first embedded program exercises membership in a PATH list under a scoped PATH override. That environment behavior belongs to this file’s acceptance. The other seven tests remain in the same file and the full Z2 denominator stays fixed.

Work comes from the slice table, in order. Parent tickets are never picked
directly: after each slice, close every parent whose acceptance now holds.
A closed slice stays listed as a record. When no slice is open, file the
next one by the rule in [Closing sets](#closing-sets).

BPOZ-107 through BPOZ-113 are
parent goals filed from the Z1 corpus sweep, which ranks the first unsupported
construct in each refused unchanged XSH file. They share one value
representation, checker facts, IR and verifier, so they are not worked as
independent implementations: each advances through the slices below, and
each stays open until all of its own acceptance criteria hold. A slice is
driven by one unchanged XSH program, with the later blockers in that program
counted when it is chosen; the first-unsupported histogram is a hint, not
the plan.

| Slice | Consumer | Advances | After |
| --- | --- | --- | --- |
| BPOZ-114 owned values, `List[Int]`, `env.int`, `?`, effect clauses | `tests/fixtures/runtime/list-append-scaling.xsh` | BPOZ-107, BPOZ-108, BPOZ-110, BPOZ-111 | BPOZ-102 |
| BPOZ-115 optionals, unions, `null`, `is`, indexing, field access | the row reading in `examples/sqlite-settings.xsh` | BPOZ-107, BPOZ-108, BPOZ-109 | BPOZ-114 |
| BPOZ-116 `Path` values and `cli main` | the entry of `examples/sqlite-settings.xsh` | BPOZ-111 | BPOZ-114 |
| BPOZ-117 statement `Result` calls, named arguments, target-typed variants, `fail` | the transaction calls in `examples/sqlite-settings.xsh` | BPOZ-108, BPOZ-110, BPOZ-111 | BPOZ-115 |
| BPOZ-118 `with` scopes and the `sqlite` module | `examples/sqlite-settings.xsh` | BPOZ-113, BPOZ-104 | BPOZ-115, BPOZ-116, BPOZ-117 |
| BPOZ-122 name every syntax refusal | the `ERR` labels on Z2 closing-set files | — | BPOZ-102 |
| BPOZ-121 float values and literals, suffixed number, triple f-string, regex and `@` literals | the Z2 closing-set files that use them | — | BPOZ-115 |
| BPOZ-128 nested scripts zxsh wrongly rejects | the `test: ERR` labels on Z2 closing-set files | — | BPOZ-127 |
| BPOZ-129 record destructuring | `tests/xsh/typed-scalar-route-oracles.xsh` | BPOZ-107 | BPOZ-128 |
| BPOZ-130 assertion failures in Result functions, `fn` | the probes in the ticket | — | BPOZ-129 |
| BPOZ-131 an empty `{}` | `tests/xsh/assertions.xsh`, moved to Z3 before work began | BPOZ-107 | BPOZ-130 |
| BPOZ-132 inferred returns, quantified parameters without a type | `tests/xsh/full-inference-constructors.xsh` | BPOZ-111 | BPOZ-134 |
| BPOZ-133 `test.temp_dir` named arguments | `tests/xsh/operand-order-collections.xsh`, moved to Z3 before work began | BPOZ-108 | BPOZ-130 |
| BPOZ-134 Str methods | `tests/xsh/lowered-scanners.xsh` | BPOZ-108 | BPOZ-130 |
| BPOZ-135 the later parameter inference increments, one slice each | the closing-set file each increment's rule pick names | BPOZ-111 | BPOZ-132 |
| BPOZ-140 nested scripts zxsh wrongly rejects, round 2 | the `test: ERR` labels on Z2 closing-set files | — | BPOZ-138 |
| BPOZ-142 an Int literal for a UInt record field | the probes in the ticket | BPOZ-107 | BPOZ-140 |
| BPOZ-143 no cascade after a refused inferred body | the projected-fallback witness in the ticket | BPOZ-111 | BPOZ-140 |
| BPOZ-138 a bound on type depth | the witnesses in the ticket | BPOZ-111 | BPOZ-132 |
| BPOZ-137 `Str.replace`, then the file's unmasked test labels | `tests/xsh/full-inference-recursive-components.xsh` | BPOZ-108, BPOZ-111 | BPOZ-138; the rest after BPOZ-135 increments 2-7 |
| BPOZ-144 block statements and record field shorthand | `tests/xsh/parametric-records.xsh` | BPOZ-107 | BPOZ-142 |
| BPOZ-145 destructuring after a failed initializer | the probes in the ticket | BPOZ-107 | BPOZ-144 |
| BPOZ-146 `assert` requires the error effect | the probes in the ticket | BPOZ-111 | BPOZ-145 |
| BPOZ-147 module types and `module.load(...).require`, slices S0-S1 in the ticket | `dev/tests/test-stage-runner.xsh`, then the ticket's S1 witnesses | BPOZ-112 | BPOZ-146; S1 after BPOZ-108's `test.temp_dir` named arguments |
| BPOZ-149 an export alias of a function is refused, not unknown-field | the probe in the ticket | BPOZ-112 | BPOZ-148 |
| BPOZ-150 test helper argument forms | `tests/xsh/yield-delegation.xsh` | BPOZ-108 | BPOZ-149 |
| BPOZ-148 assignment to record fields and list indexes | `tests/xsh/proof-provenance.xsh` | BPOZ-107 | BPOZ-146 |
| BPOZ-151 direct integer range iteration | `tests/xsh/default-parameters.xsh` | BPOZ-126 | BPOZ-102 |
| BPOZ-152 collect blocks and lexical yields | `tests/xsh/full-inference-metamorphic.xsh` | BPOZ-107 | BPOZ-102 |
| BPOZ-153 record destructuring in list loops | `tests/xsh/record-update.xsh` | BPOZ-111 | BPOZ-129 |
| BPOZ-154 empty lists inferred from sibling items | `tests/xsh/signature-cli-metadata.xsh` | BPOZ-107 | BPOZ-129 |
| BPOZ-124 CLI subcommands and signature metadata | `tests/xsh/signature-cli-metadata.xsh`, then the subcommand probes | BPOZ-111 | BPOZ-116 |

| Parent | After |
| --- | --- |
| BPOZ-107 collection values | BPOZ-102 |
| BPOZ-108 methods, field access and postfix operators | BPOZ-102 |
| BPOZ-109 type, record and enum declarations | BPOZ-102 |
| BPOZ-110 Result values, error declarations and matching | BPOZ-102 |
| BPOZ-111 effect lists, inference and parameter forms | BPOZ-102 |
| BPOZ-112 modules | BPOZ-102 |
| BPOZ-113 managed resources and cleanup | BPOZ-102 |

Each frontier label in a Z2 closing-set file belongs to one ticket, and a
parent ticket's acceptance includes that no closing-set file still has a
label it owns. A `test: X` label has the same owner as `X`, except that
BPOZ-140 owns every `test: ERR` label (BPOZ-128 held them until it closed). A label not listed goes to the
ticket whose scope covers it, added here in the commit that first meets
it, or to BPOZ-126 when none does.

| Owner | Frontier labels |
| --- | --- |
| BPOZ-107 | the `|>` operator, `collect`, comprehensions, slicing, an empty `{}`, an empty list without a declared type, this record or map literal, this map type, destructuring, argument spreads, `set.*`, set operators |
| BPOZ-108 | this method, `Regex.<method>`, `?` on this expression, a record field of this type, assignment to this target, a block after a field, this TestContext field, `<name>` on a module value, `env.PATH`, `test.expect` with `env:`, `test.temp_dir` with named arguments, `test.run_xsh` with these arguments, `test.run_script` with these arguments, every other `<module>.<function>` label |
| BPOZ-109 | this type, generic types, a generic schema argument, a non-scalar schema argument, a record schema with a non-scalar field, a non-scalar type pattern, `enum`, an enum variant with a payload, a target-typed variant with a payload, this `is` pattern |
| BPOZ-117 | target-typed variants, named arguments to this method |
| BPOZ-110 | `error` declarations, `match`, `if let`, `when` clauses, `try`, `retry`, a `Result` value that is not propagated with `?` |
| BPOZ-111 | a parameter without a type, an untyped proc parameter, an untyped entry parameter, an inferred parameter with a default, an inferred rest parameter, an inferred return variable absent from the parameters, an inferred type left unbound by a concrete call, an inferred nested or null optional type, an inferred value in nullable storage, an open argument to a nullable parameter, a var store involving an inferred type, field access on an inferred type, indexing an inferred type, iteration over an inferred type, destructuring an inferred type, display of an inferred type, an inferred assertion operand, a boolean use of an inferred compound type, negation of an inferred type, `<operator>` on an inferred type, method `<name>` on an inferred type, a generic function used as a value, a call before an inferred signature declaration, recursion with an inferred signature, this `for` binding, statement modifiers, `else if` in an expression, an `and` or `or` assertion |
| BPOZ-112 | a module type |
| BPOZ-113 | `defer`, `errdefer` |
| BPOZ-116 | this `p"` string literal, this `fp"` string literal |
| BPOZ-124 | cli subcommands, cli signature metadata |
| BPOZ-125 | `stream`, `export stream`, `yield`, `@` after `yield` |
| BPOZ-121 | this float literal, this `<suffix>` number literal, this `f"""` string literal, this `rx"` string literal, this `@` expression, this main argument spread |
| BPOZ-122 | every `ERR parse.*` and `ERR check.*` label |
| BPOZ-140 | every `test: ERR` label |
| BPOZ-126 | this regex pattern, regex equality, this `$` expression, calling an indexed value, a function used as a value, every label no other row lists |

Progress is measured by the [progress ratchet](#progress-ratchet). Passes
are the lagging indicator. Native tests are integration tests: most run a
nested script or a core applet through `test.run_xsh`, `test.run_script` or
`run`. A test passes only when its file, its nested sources and everything
they reach are supported, so passes stay near zero until Path values,
`Result` and error declarations, `match`, maps, parameter inference and the
`run` forms exist together. The leading indicator is `frontier.tsv`: the
distinct constructs each native file still lacks.

`core/true` is not an easy first command: it imports `core/lib/gnu.xsh`, and
the whole module closure must check unchanged. A command is chosen from its
real dependency closure.

The owner opened one concurrent Z3 consumer on 2026-12-03. Acceptance requires unchanged `core/echo.xsh`, its complete unchanged `core/lib/gnu.xsh` import, all ten original `core/tests/test-echo.xsh` test bodies, and a paired checked write/flush failure. Preserve raw argv, invoked name, environment, module resolution and process status. GNU output policy lives in the XSH helper. Z2 keeps its fixed closing set and independent review. Propose the remaining Z3 scope at that gate.

**Z3 — useful local commands.** Status: open. Gate: run the full parity gate and the native runner with `--milestone Z3`. The [closing set](../apps/zxsh/compat/progress/Z3.closing.txt) had 31 files and 315 test IDs at the proposal, 175 of them matching; it has 30 files and 304 IDs since `par-map-result.xsh` moved to Z5 at the gate. Every ID passed on macOS at the pinned reference. Z3 adds local `fs`, `io`, `process`, `unix` descriptor operations, `json` used by command fixtures, and the Darwin `system.uname` surface used by `timeout`. The owner opened Z3 on 2026-12-05 at target `2c92eebef`. The 41 later upstream commits, mostly performance work, are considered at the Z3 gate rather than re-pinning mid-milestone.

| Ticket | Consumer or gate | After |
| --- | --- | --- |
| BPOZ-168 symlinked import identity | paired enum and error-family fixtures | Z2 |
| BPOZ-169 generic argument nesting | pinned boundary probes | BPOZ-168 |
| BPOZ-175 generic argument work bound | pinned fan-out probes | BPOZ-169 |
| BPOZ-170 receipt provenance | clean-checkpoint and stale-source controls | BPOZ-169 |
| BPOZ-136 Unit as data | `sugar-conditionals.xsh` | BPOZ-168 |
| BPOZ-103 capture and process policy | bounded capture, timeout, and launch-policy witnesses | BPOZ-170 |
| BPOZ-171 launch and redirected I/O | `test-tr.xsh`; retain `echo`, `true` and `false` | BPOZ-103 |
| BPOZ-172 scoped directories and environments | `test-pwd.xsh` and the moved environment and directory fixtures | BPOZ-171 |
| BPOZ-173 applet file and descriptor ownership | `test-bb-cat.xsh`, `test-bb-head.xsh` | BPOZ-172 |
| BPOZ-174 deadline and child cleanup | `test-timeout.xsh`, `par-map-stop.xsh`, `error-resource-ownership.xsh` | BPOZ-173 |
| BPOZ-119 SIGTERM relay and cancellation cleanup | paired signal witnesses during `run` | BPOZ-103 |
| BPOZ-181 `run.stream` line delivery | `process-stream-proof.xsh` | BPOZ-103 |
| BPOZ-189 cli GNU mode | `core/cat.xsh`, `core/head.xsh` behind `test-bb-cat.xsh`, `test-bb-head.xsh` | BPOZ-173 host calls |
| BPOZ-190 `unix.exec_env` | `core/tests/support/uu-launch.xsh` | BPOZ-173 host calls |
| BPOZ-192 signal relay for every child-owning form | paired signal witnesses per form | BPOZ-119, BPOZ-171, BPOZ-174 |
| BPOZ-187 `ctx` match arm against an optional-element list | `ground-producer-contracts.xsh` | BPOZ-176 |
| BPOZ-195 to BPOZ-201 diagnostics and checker divergences exposed by the run forms | the 50 causes classified in the body of `e782212e`; the native gate with no differing test | BPOZ-171 |
| BPOZ-202 nested `xsht check` refusal recording and operand staging | `effects.xsh`, `lint-notes.xsh`, `parser-diagnostics.xsh` | BPOZ-171 |
| BPOZ-213 to BPOZ-219 regressions and differs found on `0a9103b7` | three lost ratchet IDs and the `as` conversion cases; `errdefer.xsh`; the `diff`, `od`, `seq`, `tee` and `tail` applet tests; cascade, mistake and migration diagnostics; `test-bench.xsh`, operand-order oracles and env path sinks; `system-report.xsh`; `wait` and the refusing path of `xsht trace` | BPOZ-171 to BPOZ-211 |
| BPOZ-207 to BPOZ-211 last closing-set refusals and the differs found on `d4813b70` | `par-map-result.xsh`, `test-declarations.xsh`, `operand-order-collections.xsh`, `assertions.xsh`; tooling check sessions, project module paths, guarded statements, showcase and repository-contract tests | BPOZ-195 to BPOZ-206 |
| BPOZ-203 to BPOZ-206 applet and corpus tests that differ once process plans run | the checksum, `expr`, `cut`, `dirname`, `basenc`, `fmt`, `nproc`, `uniq`, `tr` and `pwd` applet tests and six corpus files; the native gate with no differing or rejected test | BPOZ-173, BPOZ-189, BPOZ-190 |
| BPOZ-176 try blocks and retry attempts | `assert.xsh`, `defer-blocks.xsh`, `ground-producer-contracts.xsh`, `statement-value-contracts.xsh`, `assertions.xsh` | BPOZ-136 |
| BPOZ-177 defer, loop-exit and guarded control flow | `defer-blocks.xsh`, `guarded-control.xsh`, `sugar-conditionals.xsh`, `statement-value-contracts.xsh` | BPOZ-176 |
| BPOZ-178 test declarations and assertion helpers | `test-declarations.xsh`, `assertions.xsh` | BPOZ-177 |
| BPOZ-179 remaining language refusals | `enum-declarations.xsh`, `operand-order-collections.xsh`, `statement-route-oracles.xsh`, `statement-value-contracts.xsh`, `ground-producer-contracts.xsh`, `command-operation-boundaries.xsh` | BPOZ-178 |

The Z3 set retains process-related carryovers. `resource-ownership.xsh` needs `net.start` and belongs to Z4. `try-capture.xsh` and `typed-causes.xsh` need `test.run_xsht_trace` with raw JSONL output and belong to Z5. `par-map-result.xsh` joins them at the Z3 gate: ten of its eleven tests match, and `test_par_map_tracing_rejects_an_erased_write` runs `xsht trace` on a script that prepares cleanly and expects exit 3 with `par-map-captured-write` from the traced execution, which zxsht refuses until Z5 adds tracing. These files remain in the native inventory. BPOZ-136 moves to Z3 because `sugar-conditionals.xsh`, in the closing set, exposes the Unit-as-data refusal.

**Z4 — portable adapters.** Status: proposed. Gate: run `./zig build zxsh-parity` and `python3 -I scripts/zxsh-parity.py --native apps/zxsh/zig-out/bin/zxsht --milestone Z4`. Run the module parity and composed witnesses below. The [closing set](../apps/zxsh/compat/progress/Z4.closing.txt) has 14 files and 161 test IDs. All passed on macOS at XSH `2c92eebef`. At proposal, 0 IDs matched in the baseline recorded at `e1f1676b`. The findings of the Z3 gate review, BPOZ-222 to BPOZ-233, run ahead of the adapter tickets. Z4 adds `archive`, `compression`, `sqlite`, `net` (HTTP, HTTPS, trust and jobs), `dns` and `ssh`. It also adds the `test.mock` and `test.calls` behavior exercised by those adapters.

| Ticket | Consumer or gate | After |
| --- | --- | --- |
| BPOZ-222 to BPOZ-233 Z3 gate review findings | Witnesses in the two review reports, one paired case per branch of each rule | Z3 |
| BPOZ-235 checker and parser differs left by the review fixes | One paired case per item with `--diagnostics exact` | BPOZ-233 |
| BPOZ-236 runtime and runner differs left by the review fixes | Paired cases with ready files and the grandchild refusal control | BPOZ-233 |
| BPOZ-237 constructs still refused after the review fixes | Native tests each refusal blocks in `frontier.tsv` | BPOZ-235 |
| BPOZ-251 `try` forms and `is` patterns | `test-curl.xsh`, `test-wget.xsh`, `net_redirects.xsh`, `runtime-type-contracts.xsh` past their first refusals | Z3 |
| BPOZ-252 tar applet and archive test constructs | `test-tar.xsh` (10 IDs), `archive.xsh` and `test-archive-unpack.xsh` past their first refusals | Z3 |
| BPOZ-253 ownership, duration and effect-bound constructs | `resource-ownership.xsh`, `duration-arithmetic.xsh`, `test-wait-for.xsh`, `lexical-effect-bounds.xsh` past their first refusals | Z3 |
| BPOZ-254 constructs found unowned by the second wave | `export nominal` for the curl and wget applets, then `runtime-type-contracts.xsh`, `resource-ownership.xsh` and the SSH witnesses past their next refusals | BPOZ-251, BPOZ-253 |
| BPOZ-238 native test selection | Paired witness IDs in the unchanged SQLite, DNS, net and SSH files | Z3 |
| BPOZ-242 archive file compression | `core/tests/test-tar.xsh` (10 IDs) and selected `tests/xsh/stdlib/archive.xsh` cases | BPOZ-238 |
| BPOZ-241 compression transform | `tests/xsh/stdlib/compression.xsh` (5 IDs), gzip response in `core/tests/test-curl.xsh` | BPOZ-238 |
| BPOZ-240 DNS adapter | `core/tests/test-host.xsh` (2 IDs) and selected `tests/xsh/stdlib/dns.xsh` cases | BPOZ-238 |
| BPOZ-239 root-bundle validation | `tests/xsh/stdlib/net_trust.xsh` (2 IDs) | Z3 |
| BPOZ-243 archive creation | `test_archive_create_evaluates_named_operands_in_written_order` in `tests/xsh/stdlib/archive.xsh` | BPOZ-238 |
| BPOZ-244 archive listing | `test_archive_omits_pax_global_headers_from_tar_listing` in `tests/xsh/stdlib/archive.xsh` | BPOZ-238 |
| BPOZ-104 SQLite adapter | 19 non-trace IDs in `tests/xsh/stdlib/sqlite.xsh` and the existing `examples/sqlite-settings.xsh` witness | BPOZ-238 |
| BPOZ-245 SSH session admission and ownership | Selected `tests/xsh/ssh-connect.xsh` and `tests/xsh/ssh-session.xsh` cases | BPOZ-238 |
| BPOZ-246 HTTP and HTTPS transfers | `core/tests/test-curl.xsh`, `core/tests/test-wget.xsh`, `tests/xsh/stdlib/net_redirects.xsh`, `tests/xsh/duration-arithmetic.xsh`, `showcase/tests/test-wait-for.xsh` (78 IDs) | BPOZ-239, BPOZ-240, BPOZ-241 |
| BPOZ-105 verified extraction | `tests/xsh/stdlib/archive.xsh`, `showcase/tests/test-archive-unpack.xsh` (22 IDs) | BPOZ-243, BPOZ-244, BPOZ-242 |
| BPOZ-247 adapter test mocks | `tests/xsh/lexical-effect-bounds.xsh`, `tests/xsh/runtime-type-contracts.xsh` (13 IDs) | BPOZ-246, BPOZ-240 |
| BPOZ-248 network job ownership | `tests/xsh/resource-ownership.xsh` (29 IDs) and selected `tests/xsh/stdlib/net.xsh` cases | BPOZ-246, BPOZ-247 |
| BPOZ-249 bounded network batches | Request and download batch cases in `tests/xsh/stdlib/net.xsh` | BPOZ-246 |
| BPOZ-250 SSH command execution | `tests/xsh/ssh-exec.xsh`, `tests/xsh/ssh-argv.xsh` and the session cases that execute commands | BPOZ-245 |
| BPOZ-255, BPOZ-262, BPOZ-268 differs and regressions unmasked by the merged constructs | The native gate with no differing, rejected or lost test | BPOZ-251 to BPOZ-254 |
| BPOZ-256 to BPOZ-258, BPOZ-261 constructs in the closing files | `test-curl.xsh`, `test-wget.xsh`, `runtime-type-contracts.xsh`, `resource-ownership.xsh` in full | BPOZ-254 |
| BPOZ-259 HTTP/2 transfers | The three H2 witness IDs in `tests/xsh/stdlib/net.xsh` under `scripts/zxsh-h2-fixture.sh` | BPOZ-246, BPOZ-248 |
| BPOZ-260 witness failures | Three DNS IDs and one net mock ID | BPOZ-240, BPOZ-247 |
| BPOZ-265 runner run-directory cleanup | A self-test control with an unreadable directory | BPOZ-238 |
| BPOZ-267 Rust defects upstream | `laputa-systems/xsh#74` | BPOZ-257 |
| BPOZ-269 linear type size walk | `checker-boundaries.xsh` inside the frontier limit | BPOZ-262 |
| BPOZ-270 Linux cross-build | `zxsh-cross` in `./zig build check` for both musl targets | BPOZ-105, BPOZ-246 |
| BPOZ-273 SSH submitted-transport-error witness | `ssh_lost_connection_after_submission_is_a_submitted_transport_error` and two host-key refusal IDs under `scripts/zxsh-ssh-fixture.sh` | BPOZ-250 |
| Z4 gate | Fixed closing set, selected SQLite, DNS, HTTPS and SSH IDs, and the composed witnesses below | Every Z4 ticket closed or blocked |

Counts credit each complete closing-set file to one ticket. Archive creation, listing and file compression also unlock cases in the shared archive file. Its 17 IDs are counted with BPOZ-105.

Keep independent lane changes in adapter-specific files and the named libraries. In particular, archive creation and listing use separate writer and reader files, file compression and transform use separate adapters over `libs/compress`, and DNS, root validation, SSH and SQLite edit their own bindings. Keep network job ownership, transport, batches and test mocks in separate files. Serialize changes to the shared checker, lowerer, IR, verifier, evaluator dispatch, build files and parity baselines at integration. Register each lane there before accepting its paired evidence.

BPOZ-104 starts from the SQLite adapter already landed for BPOZ-118. At this baseline `check.zig` accepts positional `sqlite.open` and argument-free `sqlite.memory`, and `eval.zig` sets a 5 s busy timeout. Finish named `mode` and `busy_timeout`, scoped raw paths, deadline propagation and typed errors using the unchanged SQLite cases. The frontier records `cd`, `with`, `within` and ``this `is` pattern``. Check transaction, result ownership and engine compile options against the pin.

BPOZ-105 owns the extract adapter over `libs/extract`, `libs/archive`, `libs/cpio`, `libs/compress` and `libs/rootfs`. The archive fixture exercises seekable ZIP, TAR and CPIO streams, CRC and outer decoder corruption, collision, traversal, hard links and extraction limits. Its first refusals are `cd`, `match`, `run`, interpolation width specs and ``this `is` pattern``. Keep validation before publication. Use the pinned Rust `crates/xsh-archive/tests/extract.rs` special-file cases and `tests/rooted.rs` privileged owner and device cases for those BPOZ-105 modes.

At the gate, use the unchanged H2 sibling-cancellation ID in `tests/xsh/stdlib/net.xsh` with its required fixture. Use the archive corruption and showcase staging-cancellation IDs, the SQLite lock recovery and rollback IDs, and the SSH timeout and submitted-transport-error IDs against an owned peer. Confirm that a fixture case executes before counting it. The full-file gate uses the pinned macOS inventory.

**Z4 scope decisions.** The baseline is `e1f1676bcc3a18c828c3f84c3b1583c4ebd632db`. Z5 owns the remaining portable corpus and tooling. A Z4 consumer has a Z4 adapter in its source, an import, a generated script or the XSH applet it launches. The frontier describes the first visible refusals. Read the pinned source closure for calls those refusals hide.

| Held for later work | Pinned evidence |
| --- | --- |
| `tests/xsh/stdlib/sqlite.xsh`, `tests/xsh/fs-path-frame-oracles.xsh`, `tests/xsh/stdlib/net.xsh` | Raw JSONL `test.run_xsht_trace` at lines 240, 147 and 341 respectively. Use individual non-trace IDs as Z4 witnesses. The network file also records fixture skips, including the Linux TLS root-directory test. |
| `tests/xsh/effects.xsh`, `tests/xsh/without.xsh`, `dev/tests/test-archive-discovery.xsh` | The tests invoke `xsht` for tooling behavior, including lint, formatting or test discovery. |
| `tests/xsh/expression-route-oracles.xsh`, `tests/xsh/named-argument-spreading.xsh` | Nested `codec.decode_as` and `template.render` plus unrelated `shlex.join` need the Z5 stdlib. |
| `tests/xsh/stdlib/source_locks.xsh`, `showcase/tests/test-release-pack.xsh` | `stdlib/source_locks.xsh` calls `hash.sha256`. `showcase/release-pack.xsh` needs the Z5 digest methods `Bytes.sha256` and `Digest.hex` to write its manifest. |
| `tests/xsh/lowering-coverage.xsh`, `core/tests/test-network-slices.xsh` | The frontier reports ``test: `linux.run_in_namespaces` with named arguments`` in the first file. The second imports `core/lib/icmp.xsh` and `core/lib/net_sockets.xsh`, which call `linux.socket` and `linux.netlink_request`. |
| `showcase/tests/test-hosts-ping.xsh` | The usage case launches `showcase/hosts-ping.xsh`, which runs external `ping`. The showcase has no Z4 DNS or transport call. |
| `tests/xsh/stdlib/dns.xsh`, all four `tests/xsh/ssh-*.xsh` files | The pinned receipt skipped one DNS ID and 28 SSH IDs for missing fixtures. Keep unchanged selected IDs as Z4 witnesses. |
| `core/tests/test-compress.xsh`, `test-cpio.xsh`, `test-dig.xsh`, `test-hostname.xsh`, `test-nslookup.xsh`, `test-nc.xsh`, `test-ping.xsh`, `test-pinky.xsh`, `test-ss.xsh`, `test-traceroute.xsh`, `test-who.xsh`, `tests/xsh/basic.xsh`, `tests/xsh/stdlib/fs_root_methods.xsh`, `tests/xsh/within.xsh`, `dev/tests/test-gates.xsh`, `dev/tests/test-targets.xsh` | At least one non-pass in `inventory/tests.tsv`. The dev gates and release tooling also exercise later milestone behavior. |

`libs/net/src/dns.zig` provides explicit UDP and one-address host resolution. There is no `libs/dns`. XSH's full host list, reverse lookup and `/etc/resolv.conf` nameserver handling need mechanisms in `libs/net`. `libs/ssh` supplies transport and the exec state machine. The adapter still needs an I/O driver. Test mocks need evaluator support. `libs/extract` lacks seekable ZIP, other outer codecs, owner application and special-file creation at its verified entry point.

Native macOS arm64 qualifies the portable witnesses with their fixtures. Linux system roots, namespace, mount and device behavior require Linux runtime evidence with the requisite capabilities. Cross-builds establish compile, link, target layout and packaging properties. Native Linux x86_64 appliance, architecture and performance qualification is owner-deferred. Emulation supplies supplementary evidence. Z7 production qualification also needs the BPOZ-11 sign-off.

The script that derives the closing set from the inventory, the frontier and these exclusions is in `docs/z4-proposal-draft.md` at commit `79d4cd45`.

**Z5 — portable corpus and tooling.** Status: proposed. Gate: run `./zig build zxsh-parity` and `python3 -I scripts/zxsh-parity.py --native apps/zxsh/zig-out/bin/zxsht --milestone Z5`, and run the sweep with no unsupported file outside its committed unmeasured list. The [closing set](../apps/zxsh/compat/progress/Z5.closing.txt) has 895 files and 14,362 test IDs: every native test file outside the Z2, Z3 and Z4 sets with no failed test in the macOS reference. 13,049 IDs passed there and 1,313 were skipped. At proposal 1,511 IDs match (`772fb48e`). Z5 adds every remaining module as Rust XSH behaves on macOS, the stage pipeline and inference forms the corpus uses, and the `xsht` commands the tests drive: `trace`, `fmt`, `grammar`, `highlight`, `ast`, `grep`, `help` and test listing.

The findings of the Z4 gate review run first, then the tickets in the order of files they unblock. Counts are files of the closing set that carry the ticket's labels in `frontier.tsv` at `32ef6027`; a file usually carries several.

| Ticket | Consumer or gate | After |
| --- | --- | --- |
| BPOZ-274 to BPOZ-283 Z4 gate review findings and what BPOZ-273 left | Witnesses in the two review reports, one paired case per branch of each rule | Z4 |
| BPOZ-284 `test.skip` in every form | 112 files; the only label on 37 (1,477 IDs) | Z4 |
| BPOZ-285 identity functions | `unix.id` on 76 files; 26 files carry only identity labels | Z4 |
| BPOZ-287 check and parse errors Rust does not report | 58 files with `ERR check.type-mismatch`, 36 with `ERR check.local-inference` | BPOZ-279 |
| BPOZ-288 types, methods and match forms | `this method` on 110 files, `this match subject` on 61, `this type` on 59 | BPOZ-284 |
| BPOZ-286 stage pipelines | `the |> operator` on 72 files | BPOZ-284 |
| BPOZ-289 inferred-type forms | assignment targets on 52 files, value conditionals on 30 | BPOZ-287 |
| BPOZ-290 Result statements and boolean assertions | 19 lint test files that carry only these labels | BPOZ-284 |
| BPOZ-300 `linux` module on macOS and `test.linux_fake` | 46 files; `test.linux_fake` is the only label on 16 | BPOZ-284 |
| BPOZ-294 rest of the `fs` module | 88 files | BPOZ-285 |
| BPOZ-292 terminals, sessions and process groups | `unix.open_pty` on 23 files (815 IDs) | BPOZ-285 |
| BPOZ-293 descriptors, credentials and host state | `unix.cpu_features` on 23 files | BPOZ-285 |
| BPOZ-295 rest of the `bytes` module | 64 files | — |
| BPOZ-296 compiled regex values and pattern syntax | 46 files | — |
| BPOZ-297 `hash` module and digest methods | 36 files, the checksum applets | BPOZ-293 |
| BPOZ-298 data codecs | `json.read`, `json.write` and `json.encode_lines` on 21 files; `codec`, `csv`, `yaml`, `ini`, `toml` and the rest | — |
| BPOZ-299 process, system, time, applet and `tui` functions | 17 files for `process`, 16 for `system`, 15 for `applet`, 12 for `tui` | BPOZ-285 |
| BPOZ-291 `xsht` commands and traces | `test.run_xsht_trace` on 18 files; `tooling-commands.xsh`, `tooling-config.xsh`; the trace files held from Z3 and Z4; both tests of `expression-continuations.xsh` | BPOZ-284 |
| BPOZ-301 sweep over the whole inventory | The sweep with no unsupported file | every ticket above |
| BPOZ-235 to BPOZ-237, BPOZ-263, BPOZ-264, BPOZ-266, BPOZ-271, BPOZ-272, BPOZ-275 to BPOZ-277, BPOZ-282 differences recorded by lanes and reviews | One paired case per item | — |
| BPOZ-184, BPOZ-185, BPOZ-186, BPOZ-188, BPOZ-191, BPOZ-193, BPOZ-194 carried from Z3 | The witness in each ticket | — |
| Z5 gate | The closing set, the sweep, and the tool commands compared with Rust `xsht` | Every Z5 ticket closed or blocked |

When a ticket's labels leave a file and other labels remain or appear, the lane reports them and the next slice is filed by the rule in [Closing sets](#closing-sets). Three files stay out of the set because a test failed in the reference: `core/tests/test-sed.xsh` (4 of 50), `dev/tests/test-gates.xsh` (9 of 116) and `tests/xsh/stdlib/process_prims.xsh` (1 of 17). Their other IDs are measured by the ratchet.

Decision recorded under the owner's standing delegation of 2026-12-06, open to reversal: the Z5 set counts a test skipped on macOS and takes files that call the `linux` module, where the rule for Z2 to Z4 would have left 287 files with 7,010 IDs, most of them ordinary applet tests with one platform skip, to Z6. Matching Rust on macOS for those files is portable work; Z6 then repeats them on Linux.

The numbers above come from the inventory and the ratchet files:

```bash
compat=apps/zxsh/compat
awk -F '\t' '
  FILENAME != ARGV[4] && FILENAME != ARGV[5] { if ($0 !~ /^#/) earlier[$0] = 1; next }
  FILENAME == ARGV[4] { passing[$0] = 1; next }
  FNR == 1 { next }
  { split($1, id, "::"); total[id[1]]++; if ($2 ~ /^failed/) reject[id[1]] = 1; if (passing[$1]) matched[id[1]]++ }
  END { for (f in total) if (!earlier[f] && !reject[f]) { print f; ids += total[f]; m += matched[f] }
        printf "# %d IDs, %d matching\n", ids, m > "/dev/stderr" }
' $compat/progress/Z2.closing.txt $compat/progress/Z3.closing.txt $compat/progress/Z4.closing.txt \
  $compat/progress/passing.txt $compat/inventory/tests.tsv | LC_ALL=C sort
```

Run it on the commit whose `passing.txt` is the proposal's (`772fb48e`) to reproduce the matching count.

**Z6–Z7.** Each is proposed at the previous milestone's [gate](#milestone-gates) from the pinned inventory and opened there: Z6 Linux application behavior, then Z7 product qualification (see [zxsh campaign](#zxsh-campaign)). BPOZ-106 (`libs/sys` partition writers, block devices, supervisor) is filed for Z6.

**Campaign tooling.** Status: open. This track runs beside the current `zxsh` milestone and never holds its gate. It is not a milestone for step 1 of the [loop](#working-the-campaign): pick its tickets whenever a lane is free.

| Ticket | Consumer or gate | After |
| --- | --- | --- |
| BPOZ-182 lane build and test loop across worktrees | measured first build, rebuild after one edit, and gate times | — |
| BPOZ-183 load timeouts on slow test files | `test-uniq.xsh` and `diagnostic-rendering.xsh` within the runner limits under load | BPOZ-182 |
| BPOZ-212 app test suite duration | the suite under two minutes with the same test names | BPOZ-182 |

## Milestones

The foundation milestones M0–M4 are done; the tables below record what each
added and where. Each has its own dependency closure and its own gate. A
milestone's gate is one or more standalone consumer programs. They are built from exported
packages outside the development checkout and use only generic library APIs: no
XSH AST, evaluator state or `Value` type.

| Milestone | Adds | Gate consumers |
| --- | --- | --- |
| M0 | Export and qualification repairs | An exported `tls`, `http` and `zio` consumer making an h2 request over TLS |
| M1 | Local interpreter substrate | Filesystem tool, process supervisor, streaming data transformer |
| M2 | Archives and the remaining codecs | Package unpacker: decompress, list, verified rooted extraction |
| M3 | Network, TLS 1.2 and trust | Package downloader: pooled HTTPS over h2, cancellation, hash check, extraction |
| M4 | Native SSH | Remote runner: strict host checks, authentication, rekey, uncertain submission |
| Later | Interactive shell (`xshi`) | A separate campaign after Z7 |

### M1: local interpreter substrate

| Capability | XSH requirement | Starting point | Home |
| --- | --- | --- | --- |
| Process ownership | Process groups, sessions, terminal handoff, redirections, concurrent pipe draining, bounded capture, reaping, SIGPIPE, signal dispositions, cancellation escalation, descriptor hygiene. Post-fork setup allocates nothing and takes no lock. | `pedronaugusto/conduit` child ownership, pipes, PTYs, deadlines, reaping, descendant cleanup and its tests. Add stop notification, joining an existing process group, supplementary groups, and a single status owner shared with every other reaper. Process-group, signal-mask and terminal-handoff code from `rockorager/rush` `src/host/RealHost.zig`, plus its job-control test scenarios. Ghostty's `src/pty.zig` and `src/Command.zig` as reference. | `libs/process` |
| Rooted filesystem | Descriptor-relative operations confined by `openat2` on Linux and `O_RESOLVE_BENEATH` on macOS. Staged publication, metadata, ACLs, xattrs, hardlinks, sparse files, collision planning, recovery journal. | `pedronaugusto/airlock` for publication, sync and identity primitives. `pmarreck/xattr_stream` for xattr adapters and size-race handling, with descriptor-based operations added. `pmarreck/difz` `src/native_sparse.zig` and `src/native_acl.zig`, with an explicit allocator ownership contract and descriptor-based ACL operations. Confinement, restoration order and recovery are new. | `libs/rootfs` |
| Linux system surface | Mounts, namespaces, capabilities, cgroups, Landlock, netlink, ioctls, scheduling and limits, accounts. | New. Port only the surface XSH calls. | `libs/sys` |
| Strict JSON | Strict encode and decode, duplicate rejection, numeric ranges, JSON Lines streaming. | `std.json` plus an event adapter. `json5` is not a substitute. | `libs/json` |
| YAML 1.2 | Aliases and merge as XSH supports them, multi-document streaming, bounded input. | `kmoneil/yaml.zig` grammar and emitter, plus a document framer that understands directives, scalars and markers. | `libs/yaml` |
| TOML | TOML 1.1 input forms. | `libs/toml` | `libs/toml` |
| INI | XSH value policy and an emitter. | `ziglibs/ini`, with configurable line limits. | `libs/ini` |
| CSV and TSV | Streaming records, malformed-input errors. | `matthewtolman/zig_csv`, migrated to Zig 0.17.1. | `libs/csv` |
| Text regex | regex-lite syntax, captures, empty matches, replacement. | `zoptia/zoptia0regex` and its Go-derived corpora, adapted to regex-lite semantics. Compare with `pedronaugusto/spectra` and its imported Rust regex corpus before committing to one engine. | `libs/regex` |
| POSIX regex | Byte-oriented BRE and ERE with leftmost-longest matching, as in musl. | The musl-derived engine behind a narrow Zig interface. Never the host `regcomp`. | `libs/posix-regex` with C in its `vendor/musl-regex` |
| Ignore-aware walking | `.gitignore` hierarchy, global excludes, `.ignore`, `.fdignore`, hidden-file policy, lazy traversal, raw-byte paths. | `dmtrKovalenko/zlob` | `libs/walk` |
| Diff and patch | Unified and git patch parsing, modes, rooted application. | `pedronaugusto/parallax` for computation. Git header policy and rooted mutation are new. | `libs/patch` |
| Hashes and crypt | MD5, SHA, BLAKE, SHAKE, SM3, checksums and crypt formats. | Pinned `std.crypto`, `deatil/zig-sm3`, and the needed schemes from `jcollie/zig-passlib`. | `libs/digest` |
| Known directories | XDG and platform directories with Rust `directories` naming: qualifier, organization and application, templates, data, state and runtime locations, and unset, empty or relative variables. | `ziglibs/known-folders` plus a naming adapter. | `libs/dirs` |
| Date and time | Calendars and time zones. Locale and `mktime` stay host adapters. | `rockorager/zeit` | `libs/datetime` |
| Gzip and zstd parity | Gzip levels 0–9 with default 6, concatenated members, filename and mtime read and write. Zstd levels −131072 to 22 with default 6. | `libs/compress`. `pedronaugusto/warp` donates gzip metadata and the wide-range zstd encoder. | `libs/compress` |
| Unicode policy | Width, whitespace, case and invalid-byte behavior matching XSH. | `libs/text`, `libs/utf` | existing |

### M2: archives and remaining codecs

| Capability | XSH requirement | Starting point | Home |
| --- | --- | --- | --- |
| XZ and LZMA-alone | Encode and decode, levels 0–9, multiple blocks, filter chains, concatenated members, bounded workspace. Unknown checks are rejected. | `pedronaugusto/warp`. Change its skip of unknown checks to rejection. | `libs/compress` |
| bzip2 | Encode and decode, levels 1–9, concatenated streams. | Single-threaded core of `pmarreck/bzip2z`. | `libs/compress` |
| TAR | Read and create, GNU long names and links, PAX, raw-byte paths. | Low-level reader and writer of `pedronaugusto/hold`. | `libs/archive` |
| ZIP | Read, list, extract, STORE and DEFLATE, seekable input. | Low-level reader of `pedronaugusto/hold`. | `libs/archive` |
| CPIO | Read newc and CRC-newc with payload checksum validation, create newc. | `pedronaugusto/preflight` `src/vm/cpio.zig` newc reader and writer as a seed. Add streaming input, CRC-newc payload validation, metadata, and checks for the filename NUL and 32-bit size fields. | `libs/archive` |
| Verified extraction | Stage privately, publish only after the archive and outer decoder both validate, under entry, output and index budgets, cancellable. | New, on the M1 rooted filesystem. Not `hold`'s extractor, which publishes before the archive is validated. | `libs/archive` |

Vendored C codecs (libbz2, liblzma, libzstd 1.6.0 or later) are fallbacks and
independent oracles, not the plan of record.

### M3: network, TLS 1.2 and trust

| Capability | XSH requirement | Starting point | Home |
| --- | --- | --- | --- |
| TLS 1.2 client | TLS 1.2 and 1.3 with ALPN. | Add a narrow TLS 1.2 client to `libs/tls`: ECDHE, AEAD suites, extended master secret required, no renegotiation, no RSA key exchange. Use `ianic/tls.zig` as the reference implementation. Use the interoperability, BoGo and TLSfuzzer setup in `lalinsky/ztls` as the test harness. | `libs/tls` |
| Certificate trust | Strict root loading, Linux root selection, macOS platform verification, SPKI block policy, root-change detection that rejects new admissions. | macOS: the SecTrust service and verification-job ownership in `pedronaugusto/cloak` (`src/services/macos.zig`, `src/services/Job.zig`). The caller owns the deadline and abandonment. Keep XSH's accepted-policy behavior, and do not extend SPKI blocking to newly visible native anchors. The rest is new, above `libs/tls`. | `libs/trust` |
| h2 over TLS | Concurrent streams on one TLS connection. Cancelling one stream keeps siblings and the connection. | `h2.client.Connection` and `h2.client.Driver`, driven by a single owner of the TLS connection. `h2.client.mux` stays h2c-only. | `libs/http` |
| Origin pooling | Reuse across requests to one origin. | New. | `libs/http` |
| Deadlines and cancellation | Bounded active and pending operations. Deadlines cover admission queues, DNS, connect, handshake and transfer. Exactly one terminal completion per operation. | `zio`, `libs/http` connector. Add a DNS deadline to the plain connector. `LilithSemi/zurl` `lib/zurl-net/bounded.zig` shows how to close a connection that completes after its caller cancelled. | `libs/http` |
| DNS | Host resolution plus explicit UDP A and AAAA queries. | `zio` resolver plus a bounded UDP stub resolver. | `libs/http` |

### M4: native SSH

Home: `libs/ssh`. Starting point: `cataggar/sshz`. From `LilithSemi/zurl` `lib/zurl-ssh/`, take the
agent wire codec and signer interface, the `known_hosts` matcher and the OpenSSH
private-key parser. Apply XSH's policy at that boundary: the explicitly requested
agent identity, one deadline across connect and exchange, rejection of hashed and
certificate-authority records, and file-permission checks in the file-admission
layer. XSH requires the subset in its `docs/ssh.md`:

- Hybrid ML-KEM-768 and X25519 key exchange, plus classical X25519.
- Mandatory strict key exchange. `sshz` negotiates it but also accepts peers that
  do not.
- Rekey thresholds, with the host key verified again at rekey.
- Authentication by an explicit unencrypted OpenSSH Ed25519 key, or by signing
  through a local agent socket. `sshz` only forwards agents today.
- Host trust by explicit fingerprint or `known_hosts` with wildcard, negation,
  port and `@revoked` rules. No trust on first use.
- One command per session, reusable sessions, bounded captures.
- A distinction between not-submitted and submitted commands. No automatic replay.
  A session whose state is uncertain is poisoned.
- Remote termination on cancellation, with bounded cleanup.
- No unconditional C zlib link.

Tests run against pinned local OpenSSH and Dropbear peers plus malformed-peer
fixtures. The shipped client never shells out to either.

### Later: interactive shell

Candidates for the `xshi` profile: `libghostty-vt` (vt-1.0.2) as a terminal
emulator and test oracle, `libvaxis` for terminal input and rendering, and
`gmontana/stanza` for line editing.

## zxsh campaign

Dependency milestones, not a requirement to finish every language feature
before touching a real program. Z2 and Z3 overlap through small vertical
slices; one unchanged local XSH program drives each next addition. SQLite
starts once values and managed resources exist, without waiting for the
network surface. Linux code is written and cross-compiled long before Z6 can
close its runtime gates.

| Milestone | Deliverable | Evidence to close it |
| --- | --- | --- |
| Z0 — baseline and build | Co-location, both pins, target inventory and delta, initial export proof, paired runner | A current native macOS receipt; the runner's negative controls catch a wrong result, a missing case and a hang |
| Z1 — first verified execution | A small checked script runner: diagnostics, indexed lowering, verification, execution | Matches Rust on the supported scripts; an invalid program produces no effects; malformed IR is rejected |
| Z2 — language and ownership | Values, functions, modules, errors, effects, inference, resource semantics | Every test id in the Z2 closing set matches, and the ownership witnesses pass |
| Z3 — useful local commands | Files, data transformations, external commands, streams, pipelines | An initial set of unchanged `core` commands works on macOS, including failure and cleanup cases |
| Z4 — portable adapters | Archive, SQLite, HTTPS, DNS, trust and SSH at the target's surface | Module parity plus composed cancellation, corruption and failure tests |
| Z5 — portable corpus and tooling | All applicable language, stdlib and `core` coverage; progressive `xsht` replacement | Explicit inventory closure, current tool and API behavior, no silent exclusions |
| Z6 — Linux application behavior | Linux adapters and the target's service and appliance scenarios | Real Linux execution with named capability, architecture and device requirements |
| Z7 — product qualification | Offline distributable, bounded resources, comparative performance, platform receipts | Replacement claims tied to the products and platforms actually tested; BPOZ-11 signed off |

Z5 tooling coverage includes the unchanged `tests/xsh/expression-continuations.xsh` file. Run both tests through the native runner when `xsht trace` is available.

### Early semantic witnesses

These can force representation changes if found late, so each gets a test in
the slice that first touches it:

- Whole-program rejection before effects: an invalid later declaration
  prevents an earlier print or file write.
- The verifier rejects deliberately malformed indexed programs on its own,
  independent of the checker.
- Collections have value semantics; live resource aliases share identity,
  close state and cursor state.
- Module aliases preserve type and error identity.
- Stream declarations defer their body and defaults until the first pull;
  other functions returning streams may run immediately.
- XSH's eager and lazy pipeline distinctions survive the port.
- Cleanup order and error precedence match Rust.
- `par-map` is bounded and ordered, and selects a failure deterministically.

### Platforms

| Environment | Establishes |
| --- | --- |
| Native macOS arm64 | Language, checker and runtime correctness; the portable corpus; SQLite; codecs; real Darwin processes, files and terminals; available network and SSH fixtures |
| Linux cross-builds from macOS | Compilation, linking, target layouts and packaging |
| Linux arm64 container (OrbStack) | Linux kernel behavior for the capabilities the container provides |
| Emulated Linux x86_64, if usable | Supplementary functional evidence, labelled as such and never a pass |
| Native Linux x86_64 (owner-deferred) | Architecture-specific runtime, appliance and performance qualification |

XSH's `docs/TESTING.md` at the target documents Darwin-specific process,
signal and filesystem behavior; the paired runner follows it.

### Completion claims

Each is claimed separately, with the platforms it was tested on:

- **Useful `zxsh` on macOS:** meaningful existing XSH programs run correctly.
- **Portable XSH compatibility:** the applicable language, stdlib and `core`
  corpus at the target is accounted for and passing.
- **Toolchain replacement:** the tracked `xsht` surface is complete.
- **Linux appliance readiness:** real Linux system and application scenarios
  pass on the required targets.
- **Production qualification:** platform receipts, packaging and BPOZ-11's
  native-crypto approval are all in place.

## Qualification tooling

These tools test this tree's components, and the external ones test Rust XSH and
the Zig implementation against the same behavior. Bring them in with the first
component they qualify.

| Tool | Use |
| --- | --- |
| `pedronaugusto/shakedown` (`libs/shakedown`) | `FaultIo` and `everyFault` over real `std.Io`: injected errors, short I/O, cancellation, allocation failure, errors after the effect. First targets are archive publication, file replacement, pool cleanup and process collection. |
| `yottayoshida/sideeye` (`tools/conformance/sideeye`) | Process-death exploration of real executables, including raw-syscall static binaries on Linux. Run against both implementations. Its judge does not check mode bits, so add metadata checkers. |
| `jcollie/zig-expect` (`tools/conformance/expect`) | Bounded PTY and child automation for terminal conformance against both implementations. |
| `tigerbeetle/tigerbeetle` (into `libs/testingx`) | Extract `src/testing/exhaustigen.zig`, `src/stdx/testing/snaptest.zig` and the frozen PRNG in `src/stdx/prng.zig`. |
| `squeek502/zig-std-lib-fuzzing` | Port the DEFLATE-versus-puff and zstd-versus-reference differential harnesses. |
| `sb2bg/marionette` | Deterministic `std.Io` simulation. Pilot against Shakedown on one network or storage component, then keep one. |

## Donor code

Each donor is imported as a snapshot and becomes maintained code in this tree.
Heavy modification is expected. Upstream maturity is not a selection criterion.
Code quality and test assets are. Record each import in `provenance.json` with its
URL, commit, license and notices. Import source and a chosen fixture subset only:
`warp` alone is about 144 MiB, mostly fixtures.

| Donor | Commit | License |
| --- | --- | --- |
| `ianic/tls.zig` | `bd22bcb73f423389441a1de80bf031ef1b623cce` | MIT |
| `lalinsky/ztls` (test harness only) | `4acfdd9f4669d81bce21a6928ce47049fbab15d0` | MIT, AWS-LC notices |
| `jcollie/zig-passlib` (git.jcollie.dev) | `21058855110f88a3b4e5b9fe04cad0a999142cf0` | check at import |
| `laputa-systems/graviola` (crypto oracle, Rust, never shipped) | `6c519493cbb3289f2d9421afaa1f990f727eea01` | Apache-2.0, MIT or ISC |
| `cataggar/sshz` | `fd8b35288b68dcc911408e2ecaa63b1de96fe432` | MIT |
| `pedronaugusto/warp` | `3e4b0131a15fec2fab7d581db4dc9c135f5d986d` | MIT |
| `pmarreck/bzip2z` | `ba7990df85653a2440e5e99b1dc4bbad3345d567` | MIT |
| `pedronaugusto/hold` | `a54a7a0fc1b2174f08bfd4a5f7d552544feb623a` | MIT |
| `pedronaugusto/airlock` | `8019c0e6ed24aa620c62420a98da958a950e5083` | MIT |
| `pedronaugusto/parallax` | `6a2e6d1b8c9f1ad48950f69f456d3d28559f2ac6` | MIT |
| `kmoneil/yaml.zig` | `93c8a60fcf0515d49e5d010596a9389796bb61be` | MIT |
| `matthewtolman/zig_csv` | `06b18644ef293b9b2def9885a9b460026fc420c4` | MIT |
| `ziglibs/ini` | `d5b82337a2a61fd5c985e126ab5e8739660a0e94` | MIT |
| `zoptia/zoptia0regex` | `a8127d6cc368f40f5d60a12c9ce1d62506d4f3ae` | Apache-2.0, Go and Unicode notices |
| `dmtrKovalenko/zlob` | `50335fe9600b196441e846df5c3fa545dce0633d` | MIT |
| `deatil/zig-sm3` | `2d7ae4cfcc608eeac99436d3605e07af12495533` | Apache-2.0 |
| `rockorager/zeit` | `da336369d4e05f9ea38d86c481f269bc2a435560` | MIT |
| `pedronaugusto/conduit` | `17c327065bd2a5b9995654f0c9d6384e89cc9ab8` | MIT |
| `rockorager/rush` | `1da97fbd47cc032fe53c055aa5b51ccb1daa0546` | MIT |
| `pmarreck/xattr_stream` | `e721f368faa9e6e94caf7f1d9bedb5618380f7a4` | MIT |
| `pmarreck/difz` | `7f621a7e6bc79b0f01ed67956366fc57d90facf0` | BSD-3-Clause |
| `LilithSemi/zurl` | `05e334d0dce80cd3e7ce0ca0a8392b79f746da93` | Apache-2.0 |
| `pedronaugusto/cloak` | `cd72aa75da922623af276d5fcec15230acc9640f` | MIT |
| `ziglibs/known-folders` | `c7a8a1974ccf8b5b022ee7f4b13fd734cdd89ae1` | MIT |
| `pedronaugusto/preflight` (CPIO only) | `a496f993e8f6aa74b1818a025b93635624446799` | MIT |
| `pedronaugusto/spectra` | `70a532630a891d5d9e78f999aed03cb16e19da45` | MIT |
| `pedronaugusto/shakedown` | `30e11346e853b9b76beb1f659f07cbca2c18040e` | MIT |
| `yottayoshida/sideeye` | `fdc8c9de6c3ce84153f360fcb19c4c94d36c7dca` | Apache-2.0 |
| `jcollie/zig-expect` (git.jcollie.dev) | `070c6218ebdb37a50f669af5cb532eaddbf685eb` | MIT |
| `tigerbeetle/tigerbeetle` (extracts) | `7d7d78c46bdca3eeeff0ba4e435ed591ca8a397e` | Apache-2.0 |
| `squeek502/zig-std-lib-fuzzing` | `5d75ea81718f0f10f7df810efc4e32c986006f2b` | 0BSD, vendored C licenses separate |
| `sb2bg/marionette` | `a0e2d39eb28c1bcfdbae5c3af21f4e680bb687c8` | MIT |

The commits are the revisions a source audit inspected on 2026-11-25. None was
built here. Rebuild and run each donor's own tests at import before changing it.

`zio` is the only runtime. Conduit depends on `pedronaugusto/reactor` (an evented
`std.Io`) and `pedronaugusto/shuttle` (stackful coroutines), which duplicate
`zio`. Run Conduit over `zio`'s `std.Io`. If it cannot run without `reactor`,
extract its child lifecycle code instead of importing the dependency.

About a dozen donors share one author and were created between September and
November 2026. They share helpers and test infrastructure, so agreement among them
is one source of evidence, not several. Corroborate their behavior with real OS
tests, OpenSSH and Dropbear peers, native trust evaluation, independent codec
implementations and the executable-level tools above.

These were inspected and not adopted:

- `zoptia/zoptia0netlink`: a wire and test donor at most. Its receive path does not
  detect truncation, accumulation has no bound or deadline, and interrupted dumps
  clean up twice.
- Bun: retired. Frozen Zig-era source (`bun-v1.2.23`, `cf13671`) was audited
  and its test suites mined. No code was imported, and the useful scenarios
  are BPOZ tests now. See `docs/bun-supplement.md`; do not reopen Bun as a
  donor without a named defect it would address.
- `werewolf-linux/werewolf`: its mount broker is a reference for mount-descriptor
  operations and credential ordering. Its ACL subset and runit handoff do not cover
  the metadata or PID1 contract.
- `jcollie/zig-dns-client`: TCP connect is outside its timeout and durations
  refresh across retries.
- `safdafang/tape`: requires per-task OS-thread identity and records randomness,
  so authenticated TLS captures can be decrypted.

## Qualification seams

Each donor saves implementation work. Each of these tests decides whether the
resulting component meets XSH:

- A cancelled h2 stream shares a TLS connection with live siblings.
- A later YAML document in a stream is malformed after earlier documents were
  delivered.
- A final archive trailer or outer checksum is corrupt after entries were read.
- An SSH connection fails immediately after command submission.
- A filesystem operation fails after partial progress.
- A codec context's scratch memory is multiplied by concurrent tasks.

## Rust and Zig comparison

The interpreter comparison reports three separate outcomes:

- Compatibility: accepted and rejected programs, outputs, effects, errors, cleanup.
- Product quality: startup, throughput, tail latency, RSS, allocations,
  descriptors, binary size.
- Development experience: clean and incremental builds, edit-to-test time,
  diagnostics, ownership bugs.

Run two comparisons where they apply. A matched-backend comparison uses the same
backend in both implementations, for example graviola for crypto, to isolate language and runtime effects. An
idiomatic comparison uses each ecosystem's native components. State the CPU,
target, optimization and safety mode, allocator and concurrency of every run.

## Out of scope

HTTP servers, WebSocket, HTTP/3, gRPC, DNSSEC and DoH are off this campaign's
critical path. So are ZIP creation, encrypted ZIP, general sparse TAR, SSH
password and keyboard-interactive authentication, SSH PTY, SFTP, forwarding, X11,
`ProxyCommand`, and hashed or certificate-authority `known_hosts` entries.
