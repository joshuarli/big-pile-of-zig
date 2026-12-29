# Literal empty for-loop reachability

Status: isolated source-only correction against combined `6004364f498fcf6badcc3744778751944e47bbf5`; no native candidate build, no qualification score, no changes to the frozen product or canonical selection.

## Exact regression

The unchanged Rust b293 test `tests/xsh/checker-control-flow.xsh::test_loop_no_break_uses_only_reachable_breaks` (source blob `c7ec665ec98c27f5af2ff0e4ed325b1c119875a7`) includes:

```xsh
pure never_returns() -> Int { loop { for _ in "" { return 1 } } }
```

It must report `check.loop-no-break` and exit 2. Both exact combined candidate reports from run 52557248060 accepted with zero diagnostics (artifacts 18160933269 and 18162302390; source graph archive 18159263094). This is a safety/correctness gap rather than a protected count change.

The checker already typechecks all foreach bodies in `checkStmt`; it diagnoses an unconditional loop that cannot exit via `loopMayExit` after checking its body. But `loopStatementMayExit` has no `for` arm, and its conservative fallback reports that every `for` may exit the surrounding loop, even if its literal source has no items.

## Narrow correction

Add one explicit arm only for `for`: an ordinary (nonpipeline, noncomprehension) decoded empty Str or Bytes literal, or an actual zero-item list literal, cannot reach its body. Parentheses are removed by existing `unparen`; the AST parser's Str and Bytes payloads are decoded byte slices, so a nonempty escape (including a zero-valued byte) is not mistaken for emptiness. Nonempty literal lists and list spreads are not pruned, nor are unknown names, calls, formatted strings, ranges, indexed/pipeline sources, comprehensions or effectful expressions. No body typechecking, effect checking, control flow, lowering, verifier or evaluator changes.

Consequently, reachable statements after an empty loop are still visited, including an outer break or return. An unreachable return in its body no longer supplies an exit from the enclosing loop. The conservative behavior for all other for forms is unchanged. The checker diff is eight added lines, source blob `ad7825ae170fc89813e5bece5ec0717ab51d150b`.

## Actual oracle controls and held work

The [raw source-bound ledger](evidence/zxsh-literal-empty-loop-reachability.json) includes 36 checker-only witnesses on exact Rust b293 and 1e120: both agree on all statuses (17 accept, 19 refuse). The direct unchanged false-acceptance source is also available at `apps/zxsh/parity/cases/loop-literal-empty-reachability.xsh`. Decoded newline and zero-byte escape, nonempty Str/Bytes/List and spread, unknown string, outer break/return, iterable block/proc transfers, and validation inside the unreachable body are explicit controls. The additional auxiliary earlier candidate 5e388 results show historical errors, not a reproduction of exact 600 beyond the supplied source-bound proof.

Wider reachability gaps remain: empty bindings and zero ranges, nested empty splices (the historical 5e388 binary panicked during lowering in this probe), nonempty inner break/continue and bodies with no outer exit, and standalone definitely nonempty for return. These require separately qualified reachability analysis and are not claimed fixed. The ledger preserves them with actual outcomes.

When native build is authorized, rerun `xsht check` on each ledger witness (never execute potentially infinite scripts); compare exact status, diagnostic codes, source spans and text, ignoring only fixture prefix and normal checker timing summary. Require all intended literal corrections plus the unchanged upstream reachability test, all existing passing checks, and no new false positives on nonempty/unknown/effectful controls. Retain broader gaps explicitly rather than score them as fixed. Pinned Zig 0.17.1 formatter parsed the exact diff; no compile or product qualification has occurred. No default selection or protected inventory changes.
