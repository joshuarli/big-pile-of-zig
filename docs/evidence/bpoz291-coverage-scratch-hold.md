# BPOZ-291/302 coverage scratch discovery hold

Based on the exact final #226 source
`6004364f498fcf6badcc3744778751944e47bbf5` and tree
`bcc5016a0c6bcd3673d0d98bfb4f53ae90160354`. No production/runtime
source changes, comparator exceptions, coverage claims or PR mutations.

## Retained real failure and limits

The two final hosted native inventories (artifacts 18160933269 and
18162302390) report the same known-gap transition unsupported→differ for
`tests/xsh/tooling-test.xsh::test_runner_cov_exact_prints_coverage_sections`.
Each nested call returned an error about a sibling temporary test root:

```text
xsht: ./tmp/xsh-test-262088-1798561053322136427-0-test_process_output: No such file or directory (os error 2)
xsht: ./tmp/xsh-test-262019-1798561341068319798-0-test_process_output: No such file or directory (os error 2)
```

Raw surrounding stdout SHA-256 values
`f1f8196f6888e316824c0005ebab49a5893051a2b90d00219af4f7e0b0219dd0`,
`39cd1922d3f4facf2ca83b94656a3102c464c0cdef6ec53de6f7e5f41fea51eb`.
Exact artifact 18159263094 supplied the final static products (zxsh
`d58e6103ee8f1a2ef32718a84041219953385e8722bd35bed16f07f2231618ac`,
zxsht `ec88bab108bdf55d2219c72e808e776266e9867e0e57b3247a35a9a5cdcd4b44`).
The separate controlled local final-product receipt at
`b2b0493c84b32b7149e5317acefd14a33a3ff23a`,
`docs/evidence/zxsh-b293-semantic-native-checkpoint.json`,
field `final_raw_qualification.native_checkpoints.known_gap_analysis.local_coverage_probe`,
did **not** reproduce ENOENT (serial and 8/8 ZXSH two-case parallel probes
instead returned existing static-plan refusal; Rust 4/4 simultaneous pairs
passed). No invented deterministic full-product race result.

Source attribution:

- `Coverage.zig` blob
  `0d847a803900f9575d6f312b89fdc6c98243bd55` calls
  `Discovery.scripts(&.{}, .scripts)`, discovering the project and configured
  inclusions before reading actual files and constructing source coverage.
- `xsht_discovery.zig` blob
  `12876cc07ad8e9bd98e6a3c95d8dd22c21498bdf` collects `.`; the
  walker failure's path and FileNotFound are translated to the exact observed
  message and DiscoveryFailed. The separate applet NUL/path rejection at
  lines 150–168 must remain unchanged.
- `libs/walk/src/xsh.zig` blob
  `b13d58455dd3398890df83e8725342111461d3c2` buffers listed entries in
  `drain`; `next` later tries to open directories. A disappearing
  previously listed root can yield DescendFailed. The ordinary missing
  directory contract must remain; suppressing arbitrary ENOENT is incorrect.
- `main_xsht.makeTempRoot` creates one sibling directory per test in
  TMPDIR; workers remove their own roots while other tests execute nested
  coverage. This strongly explains the observed path but the full race
  was not reproduced under local probes.

## Actual pinned reference rejects selected-only and stale snapshots

A private four-file ordinary project with no imports was tested using actual
Rust XSH b293 products (`xsh`
`f9686660f7979bb1007248a260c663f24ce8d44f6965281bf6f90ced1f7737bc`,
`xsht` `31195b588f95abbe7d0a9678a82fcfe165e9e5ca032b5eac3f4054b7f39a0b6c`).
See `bpoz291-coverage-snapshot-reference.json` for exact input text,
parsed source reports, exit outcomes and raw report hashes. TMPDIR was
outside the private project.

| Invocation | Exit | Files / observed | AST lines covered / total |
| --- | ---: | --- | --- |
| Exact one selected test | 0 | 4 / 1 | 1 / 7 |
| Repeat after adding unrelated ordinary source | 0 | 5 / 1 | 1 / 9 |
| Repeat with configured missing include | 2 | no report | no report |

The first report includes `lib/unrelated.xsh`, `root_extra.xsh` and
`tests/not_selected.xsh`, each zero coverage, and the selected test
`tests/one.xsh`. The second includes `late_added.xsh`. Missing include
reports `xsht: configured include './missing_required' does not exist`;
stdout empty/no report. Reference discovery
`crates/xsht/src/cli/files.rs` blob `d639dc9e8845a40398c7b1d6991af10df3093592`
also returns genuine walk errors. Selection-driven enumeration of only
selected test files/imports would remove required unobserved source coverage;
a reuse of the outer runner's earlier project snapshot would miss legitimate
late additions. A nested-invocation source snapshot still must discover the
whole current project, and occurs after sibling scratch already exists.

## Narrow walker control attempt (not executed)

The attached `bpoz291-coverage-walker-control.zig.txt` appends two diagnostic
tests to exact production walker bytes. It deliberately drains the actual
root frame before removing a listed scratch-like directory and a separately
named ordinary required-source directory. Both should retain exact
DescendFailed/.open/FileNotFound; the live lookalike source must still be
discovered. This deterministic mechanism fixture requires no actual
thread timing or mocking. Appended control SHA-256
`9b58bc4a06d51fce8d7e266e0347ad6752b2fd22a7165bd570f7b7fad43994d5`;
complete untracked copied walker SHA-256
`e7d13e31f7baf4a5241442a8947fda400608f675fcda149ee1853fb011ca8ca0`.
Build recipe `bpoz291-coverage-walker-build.zig.txt` reconstructs the
minimal original package modules and two filtered tests; SHA-256
`f35b46bf3463d239ceec5508d4044ddf9b032952b5840b826424e8ec3680f9a5`.

One bounded standalone native build through the pinned launcher (Zig 0.17.1
payload `aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051`,
Linux x86_64 musl Debug -j1) timed out at 155s, status124; log 0 bytes,
no test executable or result. No retry and no native mechanism pass claimed.
The original source was never modified, and the disposable build copies and
cache were reclaimed.

## Authenticated runner-context design (not implemented)

A correct future implementation must avoid trusting ambient TMPDIR, a
prefix like `xsh-test-*`, or a self-asserting marker as authority. The
parent runner should exclusively create a private per-run scratch ancestor,
retain its canonical absolute path, no-follow descriptor, device/inode,
owner identity and private context token, and allocate every worker test
root there. Keep that ancestor stable through all worker/descendant joins
and retire it only after owned cleanup; preserve explicitly requested
kept roots and no ambiguous replacement-path deletion.

The private worker protocol can carry the verified owner context via
argv, separate from user-visible environment (the existing worker already
uses private argv and an assigned test-root channel). A direct nested native
`xsht` call can receive a child-private context only after exact executable
identity comparison, using the established bound child-launch pattern:
validate the exclusive directory identity against still-owned scope, consume
the context before script-visible environment, pass the canonical path
explicitly to discovery. An authenticated context transport for indirect
shell/process invocations is a separate design requirement; do not
silently add a public environment variable or arbitrary inherited descriptor.
If scope ancestry cannot be verified, leave normal discovery intact/fail
closed, never skip candidate source.

Only prune the exact validated stable scope when the current discovery root
is its ancestor; a nested project whose current root is **inside** that
scope must still discover its own real files, and explicit source/include
paths must retain their ordinary semantics. Do not use a generated `.ignore`
for this, since Rust's ignore inheritance could hide nested fixture projects.
The walker needs an exact directory pruning seam before descent, not a broad
exception to its errors.

Required future controls: ordinary disappearing directory/source still
refuses; explicit missing include still fails; unrelated scratch-like names
and late-added source are included; stale marker/forged context and
replacement/symlink identity fail closed; nested project cwd remains
discoverable; concurrent sibling cleanup in the verified scope does not
affect outer project discovery. Test two independent runs and all explicit
root/include boundaries. Retain original source IDs and whole-project
coverage reports in both native products.

A qualification environment can keep its own TMPDIR outside the scanned
project as a nonsemantic isolation measure, but that is not a production
fix and does not close the static-site-plan refusal revealed by actual
local coverage probes. No such workflow change was made.

**Disposition: HOLD.** Do not land selected-only/stale snapshot or
ambient-marker exclusion merely to turn the report green. A properly
authenticated stable owner context and exact native product proof are needed.
