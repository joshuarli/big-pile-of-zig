# Semantic rebase review against the reference retarget

Source-only review, no merge, compile or candidate admission. Exact commits:

- true common base: `e5cf0eae5a22092e9033cd3f337409a6ecf9b39c`
- main at review: `7abd9d1b394a548e29559d563f3f44bd406c757c`
- semantic batch `dot/zxsh-semantic-batch-7abd9d1b`: `ba1412ffe39dc161295d798fd5c6d417322792d3`
- experimental #198 candidate: `5ede56077bb4ad90232b7aa54f4775842647c6e4` (100 commits ahead, 17 behind main, retargets to b293)
- semantic target before rebase: 6aa5; reference candidate target: `b29303014216eda9e3ec3625f37d1b89d9003c34`

Fetched the exact four trees with Git and compared all paths changed by both
campaigns plus cli.zig. Every one of the 11 relevant base blobs is exactly
equal to its main blob. Dry-ran `git merge-file --diff3` with reference as
current, common base, and semantic as incoming. No merged tree was committed.
The 25 new semantic paired case files and cli.zig are non-overlapping;
the 10 shared paths are listed below.

| Path | Base/main blob | Semantic blob | Reference blob | Dry-run result |
| --- | --- | --- | --- | --- |
| src/ast.zig | `119a91c3e2983598467f9010504c71774fcc84ec` | `65bb716b67c3213125c8021203882f9e32ed46af` | `d02466868c6cd583533455c98a1efe6ecf7434ce` | `CLEAN 4f9079d73ff1c45769fbbda7086770c000a65d9a` |
| src/check.zig | `fddebebb496c98dbb2d0e4671131fb7205511d80` | `88731226edf890ed7df41a8d10d3b018fde31ded` | `f4331249ea957d21dbbf5cb6ad88a4dab7eadfd8` | `CONFLICT 7` |
| src/eval.zig | `f63df9e96f287c75e70340503565e35acae40944` | `e391b5fc38bba0bacb467ac79a42e45de461bcc2` | `52217b7601a38eb3019f33b639be5fb0b649403d` | `CONFLICT 1` |
| src/ir.zig | `e95e15b57979cb683468cbf69180b3276c98391e` | `890925fba254031d33f18a8441ccf07e7bfe340b` | `d9291f818e9e2ae2e08e9eb478828042a70813b0` | `CLEAN dc9fccbf01ba84721cafe28f02b01326384a32ce` |
| src/lower.zig | `fe9c074a4df5cbc632ae68ee83866f58a73b46fb` | `42d7e467edbfcbb0a0971988a04feb1fca116009` | `65212b11f63c165c96d4bf8209ec7c1148a84a62` | `CONFLICT 1` |
| src/parser.zig | `37c5c1c0e198ea256747c46712c73b711b62834b` | `5c9ad4fb1ad3c77e29b64e3eddec3d443ee0aa72` | `5803a2820b28eb02479657cee1fa6e563159470d` | `CONFLICT 1` |
| src/tests.zig | `6946c17ba545064ff7a0428f804a125c005b947a` | `4838e9217185945b648609c390053a0c1e01a49e` | `dea969549635f5d17d44a8e94dd05a4a0aa651c4` | `CLEAN 7a9f05b089af1a72dc1565de66363f568a622240` |
| src/types.zig | `b5f887f3a0aa5e49a5bfc7f93ae3c903c271ce7b` | `f69b7bf2c056f909177e264e6287e3b3afa21198` | `3c0a3dbd8af8b3bb9e9d7121c6e15e1ae8dfca20` | `CLEAN 3f91933f6ddc7e00474f8c6e50ab5cece0ddd4c4` |
| src/verify.zig | `1233ce0578679b48f00fa663a7b9bdc39aad60cd` | `8a43c66f3108f4a665d560a50f3423ee8cbb2ccc` | `fc906ff2c5593d6f5aa598425b3097ffbf6e3ef2` | `CLEAN 2b66468eb64c7d5a2451dbcfe860644c905b9a26` |
| parity/selection.tsv | `2b6a8ea17e3f6e91a0cc2b5c5994e19d35662d5b` | `4b2ffde6057fd8a3922fe1861e46dd87aa6225a0` | `d8e851b466a394af8b30558ff8ab04bc20dddfb5` | `CLEAN 1e75b2020949817c5f81d08ff61c92acfbb7bb40` |
| src/cli.zig | `2541d9118df496b799662b9c3f77c04a0c182685` | `3a9a52b7118465ebbd4046c180d4be3e1a4b9e7f` | `2541d9118df496b799662b9c3f77c04a0c182685` | `CLEAN 3a9a52b7118465ebbd4046c180d4be3e1a4b9e7f` |

## Sequencing and resolutions

Land and independently qualify the reference retarget first. Then rebase
the semantic work onto that exact landed revision. The six clean shared paths
are not automatically qualified merely because their text merged; recheck
the whole batch against the new target. Do not alter reference pins, retirements,
protection or ratchets from the semantic work.

1. **Seven checker conflicts and one lowerer conflict (BPOZ-288).** Both branches
   independently implemented reordered structural-list captures. Reference
   uses `scalar_list_alternatives`, `samePlaces`, `declareCaptures`, and
   re-tests pure structural conditions to publish the first complete arm.
   Semantic uses `scalar_list_alternative_bindings`, checked per-alternative
   references and a single selected ordinal. Reference did not implement
   the semantic recursive closed record patterns, ordinary additional literal
   types, or complete precise list refusal diagnostics. Replay the focused
   alternatives on actual reference-retarget binary before deciding. If
   reference's existing positive cases pass, retain its already compiled
   machinery, conservatively make `samePlaces` false for the new record
   element, incorporate semantic recursive record/literal parsing and lowering,
   check duplicate and test-only bindings of **every** alternative, compare
   resolved capture types, and emit precise mismatch diagnostics. Drop the
   duplicate ordinal/map plumbing in that case. If actual evidence calls for
   single evaluation, choose the semantic family as a whole and remove
   reference-only helper/map users (no other checker callers found).
   Preserve first-complete binding, subject/guard once and non-publishing
   failed alternatives; never keep both pathways.

   **New target diagnostic:** exact published b293 xsht replayed all nine
   BPOZ-288 negative fixtures. All returned 2. The three pattern-test-binding
   cases now contain the note `to use the value, bind it with `if let PATTERN = VALUE { ... }``.
   This note was absent from the earlier 6aa5 reference. The reference branch
   already centralizes it in `patternTestBinding(span)`; use that helper
   rather than the semantic stage's old bare `err` for these cases.
   The alternative mismatch, three invalid subjects and two invalid rest
   cases retained the previously observed codes/messages/spans.
   Published b293 is not the source-built native reference proof.

2. **One parser conflict (#212).** At the command scanner's spawn termination,
   apply semantic `propagates(text_all, pos)` instead of raw `c == '?'`,
   then retain reference's new byte-pipeline termination:
   ```zig
   if (mode == .spawn and (c == '|' or propagates(text_all, pos))) break;
   if (mode == .byte_pipeline and !grouped and c == '|' and self.commandTokenAt(pos).tag == .pipe_gt) break;
   ```
   Keep the separate semantic command word changes and reference byte-pipeline
   parsing. Test both a literal question-mark command word and propagation.

3. **One evaluator conflict (#212).** The reference-added
   `CredentialsFailed` handling and `use.capture != null` routing to
   `spawnFailure` belong outside the noncapture status switch. Preserve both.
   Move semantic `error.InvalidExe` explicit branch into the noncapture inner
   switch: `accept == null` → `singleStatus(target, .exec, ExecFailure.invalid_executable, null)`;
   explicit accept retains the prior synthetic launch status. Preserve
   other launch errors, Cgroup handling, ownership and trace cleanup.
   All other status/child-event and closed module value source hunks merge
   textually cleanly. Re-run every relevant status and module contract pair.

4. **Selection** merges cleanly: 6043 base entries, 6042 reference entries,
   6068 semantic entries, and expected 6067 combined entries. Reference adds
   pipeline-table-stream-argument-error and cli-descriptor-positional-order;
   reference removes the three old helper.py bytes-echo/prefix/sink-marker
   selections. Retain those reference changes: semantic adds 25 unique
   IDs and removes none; no ID collisions. No duplicate fixture paths.

5. **BPOZ-287 / BPOZ-289.** Loop flow and empty-literal equality do not have
   conflicting text; reference has no `LoopFlow` or `emptyLiteralList`.
   Closed module value getter/initialized snapshot implementation also
   textually merges. Both still need actual new-target native verification,
   including allocation-failure and generation-reload controls.

Run the entire combined paired selection and exact Linux native/ratchet
gates only after the reference retarget's own proof is accepted and the
rebased candidate has an independent build. No acceptance claim or actions
against main are implied by the dry-run hashes.
