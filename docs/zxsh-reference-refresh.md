# Moving ZXSH to a current XSH reference

Measured December 26, 2026 on native Linux x86-64. This is a proposal: the pin in
`apps/zxsh/compat/pins.json`, its inventory and its ratchet stay at `6aa5a740` until the owner approves
the move in step 5 below. The Buildlib trial stays at ZXSH `d319a678`. The
[historical step 4 qualification](#qualification-of-b2930301-step-4) is
revision-specific; it is not evidence that a newer integration product or
the old reference gate passes.

## Steps 2–4 review branch and atomic step 5 hold

The reconciled source candidate `4b885ddb` retains the exact worker-retirement
and curl fixture repairs. Its fresh qualification uses the isolated b293 pin.
The mechanically prepared review branch restores the canonical 6aa pin and
incorporates the current structured owner decision from #222, without
changing the qualifying source paths, action lock, or either ratchet. The
12 unrelated existing repository caches inherited unchanged from main are out
of scope; the stale `scripts/__pycache__/zxsh-inventory.cpython-313.pyc`
introduced by the old #198 branch is absent.

**Do not merge the review branch alone.** The current canonical gate cannot
hold with the new contract implementation. For example, the exact previously
protected `tests/xsh/api-tool.xsh::test_api_core_explains_redundant_parentheses`
from `6aa5a740` (file blob `aab0507ac7c531463570a1cb0f3487884398a2e9`,
ratchet blob `311b2cde0a4e3335fe857589c47cc95063021231`) was actually rerun
on the verified 4b885ddb archived graph product
([run 52438179033](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52438179033),
artifact 18110411735, ZIP SHA-256 `42f46bcb505df7e692ff9861df5903b86a6a2f380330d87ede56fc5ea007edc2`,
zxsht SHA-256 `228976ce88e49f69a5a386ecfd263146e548de1da7744b0aa9acc4a8610407ae`).
It failed at exit 1, zero passed, one failed, missing `check.redundant-parens`;
the actual `xsht api language:core.parentheses` command exited 0 and documented
`lint.redundant-parens` instead, as intended by the b293 implementation.
Its raw event SHA-256 is `29d9348927bfff45a25e1b601f2a30bbaffc9891d5aa9a7634233e3a5f11e852`. This is one real old
protected failure, not a measurement of all 60 historical changed outcomes.
The embedded help, API, grammar, lint metadata and implementation must not
misrepresent the same product as an old contract.

After independent complete qualification and owner review of the exact
promotion PR, make the separate step 5 commit change only the target in
`pins.json` to b293, thereby selecting the already recorded candidate
inventory and 17,774-ID ratchet (no hand-edited protection), retaining the
old inventory and ratchet. Land that commit **atomically with the reviewed
steps 2–4 runtime implementation**, not as an intermediate main revision
with a false canonical claim. Keep consumers and production Rust unchanged
until their separate revision-bound trial gate. No compatibility modes,
relaxed old protection, or premature source/consumer release are authorized.

## Candidate

**XSH `b29303014216eda9e3ec3625f37d1b89d9003c34`**, published December 25, 1,980 commits after `6aa5a740`.

| Consumer | XSH it pins | Commits before the candidate |
| --- | --- | --- |
| Buildlib runtime and `xsht` | `b2930301` | 0 |
| Stuff (`fleet/xsh-runtime.toml`), usr | `5490e600` | 115 |
| Big Pile of XSH, Stuff's Buildlib tasks | `93f6b993` | 187 |

It is the newest pin and a descendant of the others, and Buildlib is the first consumer to complete. The
test lists of `5490e600` and the candidate differ by 53 of 18,939 IDs, so the choice between them
changes little. The candidate holds the fix for the HTTP/2 crash XSH-627 (`e6c39c6ba`), as do the other
two pins. XSH `master` was 130 commits further, and no project pinned it when the candidate was frozen.

## How it was measured

Both `xsht` programs ran every native test file alone, as uid 1000, on the same machine: the retained
`6aa5a740` reference, the published `b2930301` executables and the qualified `d319a678` archive. A test
counts as matching when its outcome (passed or skipped) equals the outcome of XSH `b2930301`.

This is an exploratory comparison, not a qualification:

- It did not use the `Dockerfile.test` image. 225 of the 18,939 tests fail here under XSH `b2930301` itself,
  because a tool, a kernel feature or the native-test build is missing. They are **not measured**.
- The published `xsh` has no native-test support, and no `xsh-test-helper` is published for it, so the
  helper came from `6aa5a740`.
- Outcomes were compared, not the nested diagnostics that `scripts/zxsh-parity.py` replays.
- Each comparison ran once. The 62 files that hold a lost or gained protected test ran twice under ZXSH,
  and also at `6aa5a740` as a control.

## Native inventory

| Area | At `6aa5a740` | Added | Removed | Edited |
| --- | --- | --- | --- | --- |
| `tests/xsh`, top level | 4,598 | 614 | 8 | 80 |
| `tests/xsh/stdlib` | 1,355 | 213 | 0 | 35 |
| `core/tests` | 10,374 | 209 | 12 | 118 |
| `formal/tests` | 45 | 52 | 0 | 2 |
| `dev/tests` | 1,216 | 32 | 5 | 50 |
| `bench/codemode` | 74 | 13 | 0 | 2 |
| `showcase/tests` | 88 | 2 | 0 | 0 |
| **All** | **17,829** | **1,135** | **25** | **287** |

"Edited" means that the ID stayed and its body changed. The total is now 18,939. The public API grew from
1,067 to 1,138 items: 71 added, none removed, 63 with a changed signature or description.

11 of the 25 removed IDs are protected:

| Protected ID that is gone | XSH change |
| --- | --- |
| `test-cargo-steps`: `test_native_dist_forwards_linker_args_to_both_cargo_builds` | `79eed5b88` |
| `test-gates`: `test_interactive_feature_harnesses_do_not_share_the_product_target` | `5ccfb8e02` |
| `test-performance-par-map`: `test_setup_counts_repeated_workers` | `105b4988d` |
| `test-release-ci`: `test_automatic_release_waits_for_both_checks_in_either_order` | `7b10b6f61` |
| `test-targets`: `test_release_validation_requires_exactly_the_nine_expected_products` | `3e142cc19` |
| `checker-boundaries`: `test_checker_reports_the_conflicting_standard_record_name_once` | `0c8be0177` |
| `scalar-routes-live-contexts`: two deadline tests, the owned-children test and the signal-hook test | `85b5591f6` |
| `tooling-check`: `test_check_annotate_uses_xsht_config_line_width` | `defb2de99` |

## Behavior drift

XSH `6aa5a740` itself fails 622 of the added and edited tests. Sorted by the kind of the commit that
brought each test:

| Kind | Tests | Commits | ZXSH `d319a678` already matches |
| --- | --- | --- | --- |
| Intended change or new feature | 232 | 51 | 1 |
| Bug fix | 311 | 183 | 45 |
| Unclear: speed, test or documentation commits | 79 | 50 | 7 |

The kind comes from the commit's own title, so a commit titled "fix" that changes a contract on purpose
counts as a bug fix. The [raw results](#raw-results) name the commit for every test.

**Changes to existing programs.** These are the ones that ZXSH should follow, and not work around:

| Change | Kind | XSH commit |
| --- | --- | --- |
| Parentheses without effect are accepted; `check.redundant-parens` became `lint.redundant-parens` | Intended | `29d59d074` |
| `result ?? null` has type `T?` | Intended | `21ee20eaa` |
| A file may declare a type named like a library record | Intended | `0c8be0177` |
| Host operations require every effect that the registry classifies | Bug fix by title, but it refuses programs that checked | `e4a1c6583` |
| Every pull of a stream needs the `error` effect and must fit the error type | Intended | `1044df3c4` |
| A script-level empty list takes its type from all its uses | Intended | `384004289` |
| `fs.scan` returns an `FsTree` | Intended | `118779e02` |
| `require` and `require_exact` fill an absent `T?` field with `null` | Bug fix | `d69e415df` |
| Positional fields of a `cli` schema out of name order are refused | Bug fix | `eafa6b7ab` |
| `status.exited_with(9)` is false for a process that signal 9 ended | Bug fix | `8d1491705` |
| Archive links are resolved through other staged links, and refused if they escape | Bug fix | `11def3fcd` |
| A failed launch in a namespace carries its `errno` | Bug fix | `7d7076f16` |
| `xsht test` with a filter that selects nothing exits 2 | Bug fix | `366ee5ca8` |
| A tree removal accepts entries that something else removed first | Bug fix | `30f507a05` |

**New operations.** The larger groups are HTTP/2 connections (`1becdf207`), client TLS and `net.open`
(`440f259db`), `par-map(settle:)` (`3dd1fe878`), SQLite rows and migrations (`2961efccb`), Unix listeners
(`27205f3bc`), `process.capture` (`233c41a0e`), duplex children (`0f04ab90b`), `FsFile` and range locks
(`73f5b01a4`), `json.schema` (`f89a4196c`) and the embedded `stdlib.git` (`37ff34bd8`).

**Unclear.** 34 of the 79 come from speed commits and mostly hold a cost limit, 40 from test commits that
pin behavior without saying whether it changed. Read each before it becomes a requirement for ZXSH.

**What the newer XSH gave up.** Run on the `6aa5a740` tests, XSH `b2930301` no longer gives **60 of the
protected outcomes** that the old reference still gives on this machine. In 43 of them the newer tree keeps
the same test and changes the program or fixture it reads, 15 have an edited test, and 2 are gone. Among the
measured tests, only these may have to be given up on purpose. The causes are:

| Outcomes | Cause | XSH commit |
| --- | --- | --- |
| 35 | Host calls such as `test.expect`, `ssh.exec` and `cpu.count` now require every effect they have | `e4a1c6583` |
| 7 | `lint --fix` and `check --annotate` keep the layout and leave formatting to `fmt` | `945e04bce`, `defb2de99` |
| 6 | A pull of a stream that can fail needs the `error` effect | `1044df3c4` |
| 3 | Parentheses without effect are accepted | `29d59d074` |
| 9 | One each: the API listing, the API guide, a gate, a type name, a pattern diagnostic, a mistake's code, a lint fix with a comment, a lint fix for `assert`, and an absent optional field | see the raw results |

## ZXSH `d319a678` against the candidate

**16,618 of the 18,714 measured tests match (88.8%).** XSH `6aa5a740` matches 17,661 of the same tests.

| Tests | Total | Match | Do not match | Not measured |
| --- | --- | --- | --- | --- |
| Protected today, still present | 16,786 | 16,179 | 430 | 177 |
| Open gaps today, still present | 1,018 | 20 | 962 | 36 |
| New | 1,135 | 419 | 704 | 12 |

Of the 430, 28 fail in the same way on the `6aa5a740` tests: this machine allows namespaces that the
qualified fixture refuses. So **402 protected results would no longer hold**, and 11 are gone.

No open gap closes because of the move. The 20 that match also match on the `6aa5a740` tests: ZXSH closed
them after the last promotion.

### The 402 protected results

One construct that ZXSH refuses takes a whole file with it, so there are few causes.

**109 are ZXSH gaps today.** XSH `6aa5a740` passes these tests; newer sources only use the construct more.
They can be fixed now, against the current reference.

| Lost | Gap | Where |
| --- | --- | --- |
| 61 | A variable that starts as an unannotated `null` has no type in an `if` branch | `core/comm.xsh`: `test-uu-comm`, `test-comm`, `test-bb-comm`, `test-gnu-misc` |
| 21 | A `stream` passed to `archive.list` or `archive.extract` | `stdlib/archive.xsh` |
| 16 | A list that holds two kinds of error | `test-unshare.xsh` |
| 10 | A record spread with nested optional fields set to `null` | `test-dhcp-store.xsh` |
| 1 | `split` needs more memory than the test allows | `test-gnu-split.xsh` |

**293 need newer XSH behavior.** XSH `6aa5a740` fails or refuses them too, except where noted.

| Lost | First cause | XSH commit |
| --- | --- | --- |
| 53 | `stderr:` for a logged process group; `process.with_credentials` | `b973482b8`, `3214f1cf8` |
| 39 | An optional callable in a record field (`bench/codemode`) | `2fe59b6d1` (likely) |
| 33 | `FsFile` and `mode:` for `fs.lock` | `73f5b01a4`, `a04cd5efc` |
| 31 | `net.parse_request_head`, `net.open`, TLS options | `12b8d5369`, `440f259db`, `89664821a` |
| 23 | `rights:` and `credentials:` for `linux.sendto` | `754a75f6b` |
| 22 | `sqlite.rows`, `sqlite.migrate` | `2961efccb` |
| 15 | `par-map(settle:)` | `3dd1fe878` |
| 15 | `Float.acos`, `asin`, `atan` | `fa2295930` |
| 11 | `bytes.pack_signed`, `unpack_signed` | `71a762fdb` |
| 10 | An inferred function used in `par-map` in one new test; XSH `6aa5a740` fails only that test | not traced |
| 9 | `Int.word_and` and the other word operations | `96e924f47` |
| 4 | `crypto.hmac_sha256`, `random.secure_bytes` | `80f99dd4a`, `959e5bd2e` |
| 28 | Single tests on tool output, diagnostics and examples | see the raw results |

### New work

Of the 704 new tests that do not match, 161 pass at `6aa5a740`, so they are gaps that ZXSH has today. More
than 30 of these look inside the Rust prepared cache, which ZXSH does not share; decide for each whether it
is a contract. The other 543 need newer behavior.

## Complete Buildlib compatibility

At Buildlib `27b1edea`, ZXSH `d319a678` matches 515 of 579 cases. XSH `6aa5a740` matches 516. So **63 of the
64 differences are the version gap first**, and one is ZXSH alone.

| Cases | First cause | Kind |
| --- | --- | --- |
| 30 | `map.get(name) ?? null` (`c_build_test` 27, `zxsh_test` 3) | Version gap, `21ee20eaa` |
| 25 | Parentheses without effect (`bootstrap_test` 17, `package_test` 8) | Version gap, `29d59d074` |
| 8 | An archive with an escaping link chain is refused with another message | Version gap, `11def3fcd` |
| 1 | A background process survives SIGINT | ZXSH, #171 (PR #179) |

To see what lies behind the first cause, the refused spellings were rewritten in a scratch copy of
Buildlib. All 57 tests of the four files pass there under `b2930301`. ZXSH then passes 34 and fails 23:

| Cases | Next cause | State |
| --- | --- | --- |
| 16 | `syntax.inspect`, and `Regex.captures` in the same script | #170 (PR #180); `captures` has no ticket |
| 4 | `linux.run_confined` | No ticket |
| 1 | `process.script_path()?.name` | No ticket |
| 2 | A step whose runner was killed finishes its output anyway | Not traced |

Two more things wait behind these:

- `scripts/package_xsh.xsh` reads a 40-digit XSH revision from `xsh --version`. ZXSH prints `xsh 0.0.1`.
  XSH `6aa5a740`'s verification build prints none either, and five cases fail on it for that reason.
- `zxsh_test` also needs a comment inside a method chain (#173, PR #181).

Of Buildlib's ten commands, nine match. `stage-xsh-release` needs the `package_xsh.xsh` causes above.
`tools-install` was not run again here; it matched on December 26 in Buildlib's own comparison.

## Plan

Nothing before step 5 changes the canonical reference, the baseline or a production pin.

1. **Close today's gaps on `main`.** The four checker and stream gaps above (108 protected results), then
   Buildlib's: `Regex.captures`, `linux.run_confined`, `process.script_path()?.name`, the killed runner and
   the revision in `--version`, beside the open PRs #179, #180 and #181. The current gate checks all of it
   against `6aa5a740`. This helps whether or not the reference moves.
2. **Build the new reference beside the old one.** On a side branch, build `b2930301` in its own
   `Dockerfile.test` image, run the suite twice as uid 1000, and add
   `compat/inventory/linux-x86-64-musl/b2930301…/`. The two runs must agree. Publishing the binaries needs
   a release on this repository.
3. **Port contract changes on that branch, by consumer value.** First the three that Buildlib needs
   (`?? null`, parentheses, archive links): 63 cases. Then the causes of the 293 results, largest first.
   Then new operations that a fleet project calls. Tests of the Rust cache's internals come last or are
   ruled out. Do not keep an old behavior behind a switch.
4. **Qualify the branch.** Two complete native runs that agree; no protected result lost except the 11
   removed IDs and a reviewed list from the 60 that the newer XSH gave up; Buildlib 579 of 579 cases and
   ten of ten commands; Repomod 1,396 of 1,396.
5. **The owner decides: `decision:BPOZ-338/reference`.** One pull request changes `pins.json` and starts the new ratchet. It shows the
   results of step 4, every retired ID with its XSH commit, and the open gaps. Until it is approved,
   `6aa5a740` stays canonical. Its inventory and ratchet stay in the repository afterwards too.
6. **Move the trial.** Qualify a ZXSH revision on the new reference, then change Buildlib's
   `bootstrap/zxsh.lock` in its own pull request.

Freeze the candidate at step 2. If Buildlib has moved its pin by step 4, list the difference and let the
owner choose between finishing and refreshing. XSH gained 1,980 commits in six days, so a target that
follows each release would never be reached.

## Qualification of `b2930301` (step 4)

Measured December 26 and 27, 2026, on pull request #198, where `pins.json` still names `6aa5a740`. The runs used a
clean clone with one more commit that changes the target. The pair ran at `90c8eaeda`.

| Gate | Result |
| --- | --- |
| The new reference, built from source twice on GitHub | Same bytes; both runs agree in all 18,939 tests (18,584 passed, 1 failed, 354 skipped) |
| Two complete native runs of ZXSH | Agree in all 18,939 tests: 17,747 match, 1,072 refused as unsupported, 87 differ, 4 pass where the reference does not, 29 not measurable on the machine |
| Protected results still in the list, 16,786 | None lost: 16,759 match in both runs, and the other 27 need IPv6, `/proc/modules` or `mountpoint --show` and match on GitHub (`scripts/zxsh-unmeasured.sh`) |
| Paired scripts | 6,041 of 6,042 match; the other one runs on Darwin only |
| Sweep of 2,208 files | 2,087 as the reference, 114 refused as unsupported, 0 different, 7 not measurable |
| Open gaps per file, counted twice | 1,307 of 1,338 test files check clean; 583 gaps in all, the same both times |
| The gate's own controls | 597 of 597 |
| Script endings | 7,177 scripts, 0 differ, 28 listed as known, 32 refused |
| Buildlib at `27b1edea` | 579 of 579 cases and 10 of 10 commands, on GitHub (run 52062303412) |
| Repomod at Stuff `3bc0b34c` | 1,396 of 1,396 |

The gate promoted the pair: `progress/linux-x86-64-musl/b2930301…/passing.txt` protects 17,774 results, 988 more than
today. A third run, on another kernel, gave the same. After it, `main` was merged in, and the final revision
`a0f00f1e0` (with `main` at `1887818e`) ran in full once more against that baseline: 17,747 match and none is lost. The
rows below the pair are for `a0f00f1e0`.

**Retired protected results: 11.** They are the 11 removed tests in the table under "Native inventory", each with its
XSH commit. Nothing else is given up. The 60 outcomes that newer XSH gave up belong to the old text of tests: 2 are
among the 11, and ZXSH matches the other 58 in their new text.

**The 225 tests that had not been measured** all have an outcome in the test image: 210 pass and 15 are skipped,
because the image's kernel settings refuse the namespaces that they need.

**Changes to ZXSH that go beyond the new contract.** The pool threads have 1 MiB of stack, so
that `ulimit -v` has the same effect in every run. Two crashes that no test showed are fixed: a limit that runs out in
a signal hook, and a function where a process and a network call can both fail. The gate gives `dev/tests/test-gates.xsh`, which starts
several hundred commands and takes the reference 80 seconds on four cores, six minutes instead of two.

### Archive safety beside `main`

`main` rewrote the same code in #199, #202 and #203 while this branch followed XSH's rule for links. The branch has all
three merged in. `libs/extract` (#202) is byte for byte `main`'s. `apps/zxsh/src/archive_extract.zig` was joined by hand.

| Guarantee | Kept | Shown by |
| --- | --- | --- |
| No link leads out of the destination, also over several archives (#199) | Yes | 6,000 random folders with up to five archives each, beside `main`'s ZXSH: none leads out |
| An extraction that stops or is refused changes nothing (#199) | Yes | #199's tests unchanged, with a stop at every check and every allocation; the same random folders |
| Following links takes little memory (#203) | Yes | #203's test unchanged (under 3 MiB); 100 links of 4,000 bytes take the whole process to 20 MiB and `main`'s to 23, 1,000 links to 28 and 31, 7 to 16 MiB over an idle start (debug builds). It grows with the archive's size; before #203 the first took 11.5 GB |
| `libs/extract` follows links and undoes a stopped merge (#202) | Yes | Its 23 tests, and 204,076 fuzz inputs with seed 0 |

The archive tests pass as root and as an ordinary user. Five expectations in #199's tests changed, because the branch
accepts two things that `main` refuses. In the random folders, no other kind of archive was accepted that `main` refuses.

1. **A link with `..` after a name that is missing or no directory**, such as `t -> s/..` without an `s`. XSH `b2930301`
   accepts it and Buildlib's own check counts on that. The target stays inside as written. An archive that later brings
   an `s` that would lead `t` outside is refused, whatever the collision mode. `main` refuses `t` itself.
2. **A file in the place of a link that a kept link goes through.** Nothing goes through a file. A link that takes the
   file's place later is checked again.

Neither rule sees a link that another program makes, nor one from an extraction with `links: .Verbatim`, which checks no
links on purpose. After one of those, `t` from the first case can lead outside; with `main`'s rule it would not exist.

Reading the join found one hole, in the branch and in XSH `b2930301`: a first archive with `t -> ../s/..` in a directory
of mode 0311, and a second with `s -> .`. The check could not list the directory and passed over it. It now stops the
extraction, unless the directory belongs to another user (`a0f00f1e0`). One flaw is `main`'s too: a refused archive that
has a directory of such a mode leaves its hidden staging directory behind, and the error says so.

### Open gaps

Of the 18,939 tests, 1,163 do not match and 29 could not be measured on this machine (no IPv6, no `/proc/modules`,
no `mountpoint --show`). None of the open ones is protected today.

- **Refused, 1,072 tests.** ZXSH says that it does not support something, and runs nothing. The largest groups:
  module contracts and functions that a loaded module returns or generalizes; types inferred over several calls, and
  what follows from them in callbacks, streams and patterns; `par-map` with several workers whose items have effects;
  the faked kernel answers that the tests of `iw`, `lslocks`, `sensors` and the netlink calls use; `procps` and
  `hardware.xsh`; `xsht profile`, coverage and `trace --syscalls`; list and text patterns, `match` in some positions,
  splices and argument spreads; HTTP/2 peers; `fs.watch`; `RelPath.ext`.
- **Different, 87 tests.** ZXSH runs and does something else. About half are what `xsht` prints: lint findings,
  coverage, traces and test selection. Eight look inside the Rust prepared cache, which ZXSH does not have, as
  agreed. The ones that a script can meet: an optional Result does not take a wider item type; a condition still
  narrows a variable that its loop overwrites; an appended `UInt` record is not checked; a regex search does not stop
  at a deadline inside one call; a confined ZXSH does not start below a project config that it may not read; a script
  reached through a symlink looks for its imports beside the link; a program that cannot start gives another message;
  mocks of a test do not reach the workers of `par-map` (`tests/xsh/mock-workers.xsh`).

### What the owner decides

1. Whether `b2930301` becomes the reference. The switch is one line, `target` in `pins.json`; the inventory and
   the baseline of `b2930301` are in place, and the files of `6aa5a740` stay.
2. Whether to go on to a newer XSH afterwards. Buildlib's `main` has moved to XSH `1e120b4f`, 130 commits after
   the candidate, and its `scripts/package_xsh.xsh` now calls `xsht module-graph`, which `b2930301` lacks. Others of
   those commits that a program can see: compression of bytes in memory (`79f91403b`), waiting for descriptors and
   commands in a cgroup (`af3fbbb78`), a planned confined child (`237c1a6a7`), a shared memory map (`2c30bba5c`), a
   program's interface as JSON (`ea665448c`), and one that refuses more: a command confined without `tcp` may only
   open Unix sockets (`525d08d5b`).

**Stricter than XSH on purpose.** XSH judges an archive's links among themselves. ZXSH also refuses an archive
whose links would lead a link from an earlier extraction out of the target.

### After the approval

1. Take current `main` into #198. In a clean isolated checkout select the frozen candidate pin and qualify the
   exact integrated source: two complete independent native runs that agree, no loss of surviving historical or
   candidate protection, the paired scripts, Buildlib and Repomod, and archive, diagnostics and lifecycle review.
   Keep the verified Rust source builds distinct from the Buildlib release products. Reuse the two source-built
   artifacts only after checking their exact build identity, fixture, digests and complete agreeing event ledgers.
2. Only after the runs are independently reviewed, make the target change and new scoped ratchet effective in
   one revision. The old target inventory and ratchet remain present. The current merge preserves #208's
   leftmost POSIX regex correction, which is newer than the frozen Rust source. If its observed results differ,
   record them explicitly before deciding whether they are compatible with this gate. Do not change a recorded
   denominator or accept a protected loss.
3. Add `xsht module-graph` to ZXSH. Buildlib's `main` calls it since #187 (XSH `71ecc3273`, after the candidate), and it
   is the one cause of all 11 cases that differ there: 571 of 582 cases and 10 of 10 commands match with ZXSH
   `a0f00f1e0` and an empty list of known differences (Buildlib run 52062322670).
4. In Buildlib, one pull request moves `bootstrap/zxsh.lock` to the merged ZXSH, passes the revision to the build
   (`-Dzxsh-source-revision`, which `package_xsh.xsh` reads back), empties `scripts/zxsh-differences.txt` of its 16
   entries, and takes `continue-on-error` off the comparison, so that a new difference fails the check. It is
   ready on a branch but for the revision and the last step.

Rust XSH stays the default everywhere. Nothing here changes a production pin.

## Raw results

Kept in the project's shared folder, `zxsh-reference/`: one row for every test with its protection, the
outcome under the three programs, the kind of change and the XSH commit (`outcomes-b2930301.tsv`), the
inventory and API changes, the refusals behind each lost file, small programs that reproduce the ZXSH
gaps, and the scripts.
