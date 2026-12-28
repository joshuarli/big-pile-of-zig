# Shared-donor integration plan and holds

No production action is recorded here. The BPOZ claim remains #213, while
the existing XSH owner retains production/release authority.

## Exact staging

- Counted-only XSH branch `codex/xsh-718-counted-repeat-positions`, commit
  3823a6c6940495ba00265ba901d395484b787a39 (reviewed isolated v2).
- Anchor-dependent XSH branch
  `codex/xsh-718-nullable-anchors-after-counted`, commit
  7f722ed0a3e4e535a6b0ffd253070d9504ce6002, exact parent 3823a6c.
  C/H Git object IDs:
  `regcomp.c` a7f08ec6317cc6d686cfd97a853d302b9c173a5b,
  `regexec.c` 69a3bd6975faea91718c306f79d32c1e25879101,
  `tre.h` 2ca3aab88507325ae3529e416ff4e172a81466f4.
  Four added wrapper-test blocks in
  `tests/xsh/stdlib/regex-nullable-anchors.xsh` (blob
  4de2de30d9b48d844b5975178cc8f5aa31ff1e54) are not yet compiled,
  checked, linted, or executed.
- Baseline tested XSH source c24530c4; live master inspected at
  9ea4cafc250700d9d51f1b156a8665940874d3a8 still had identical three
  donor source blobs. The two staging refs deliberately retain the
  tested ancestry rather than claiming qualification of a moving tip.

Neither staging branch is a PR or a release. No BPOZ donor file was
replaced by the new proposals.

## Four residual differences (GNU libc 2.41 vs the joint candidate)

| Pattern and input | Existing and candidate donor | GNU | Disposition |
| --- | --- | --- | --- |
| `(([ab]{2})?.){2}.`, `abcbaa` | whole [0,5), group 1 [3,4), group 2 absent | same whole/parent but group 2 [0,2) | Keep parent-local subcaptures; GNU's returned inner span is outside its own reported parent. POSIX nested-submatch rule scopes that capture to the parent's reported substring. This is not a defect in the new donor and not a generic GNU byte-parity claim. |
| `[`, `a` | REG_EBRACK (7) | REG_BADPAT (2) | Keep current specific rejection code. |
| `a{`, `a` | REG_BADBR (10) | REG_EBRACE (9) | Both reject; preserve existing error normalization and backend-specific diagnostics. |
| `a{256}`, `a` | REG_BADBR (10), pinned RE_DUP_MAX 255 | compile accepted; REG_NOMATCH (1) | Explicit existing count capacity policy, not a false match and not part of the nested-repeat correction. Increasing the cap needs its own bounded resource/compatibility decision. |

The source-derived complete diagnostic vectors in the original fixed row
order (`[`, `(`, `a{3,2}`, `a{`, `a{256}`) were authenticated by
reproducing the SHA-256 digest of their newline-delimited outputs from the
actual recorded probe receipt, without rerunning during an isolated timing
window. Donor:
`c7,c8,c10,c10,c10`; LF-delimited digest
68bded476cb5bee36cb701133f4bda7652eec96870e42672ad55fa059d1acb8e.
GNU: `c2,c8,c10,c9,r1`; LF-delimited digest
97258f8c4efb2d31a92680d2ed949aa9b9299821b6bc98a06a61e88036e3d740.
This identifies the four existing differences, not an additional execution.

## Integration ordering: one writer

Current XSH PR #1727 (inspected head e4fbdb8ff68b3b7697396f6043442682a757226e)
also edits the shared matcher. Its new REG_AFTER flag carries the preceding
byte across an offset search. Its WB/WB_NEG checks no longer treat an
outer input boundary itself as a word boundary; they test the actual
previous/current word inequality. The anchor staging mask deliberately
models the older predicate including the outer-boundary bit. Combining
these independently would make the compile-time nullable mask and the
runtime assertion test disagree, especially on offsets and optional
word-boundary groups.

Coordination is recorded on XSH #1727 in comment 8138781676.
Do not edit that owner's branch, promote either staging ref blindly,
or duplicate their word-boundary additions. Obtain the production
owner's chosen order first. Counted-only changes regcomp.c (currently
disjoint from #1727), so it can be reviewed independently. For the
anchor tranche, reconcile the final WB/WB_NEG context definition and
REG_AFTER handling in *one* integrated writer; once new word semantics
are adopted, derive both guard-table entries from the same word-character
predicate used by matching. Then each exact combined revision needs fresh
verification. The frozen proof on the old word-boundary policy is not
a substitute.

## Required review and promotion controls

1. Inspect the exact combined branch against current authorized master.
   Keep the existing leftmost correction; independently verify the
   position-span arithmetic including shared class/case IDs, zero-count
   holes, nested optional/star/plus counts, overflow and dummy-final
   reservation. Recheck the historical leftmost capture corpus.
2. Review conditional nullability/guard invariants: 32-context finite
   masks (or a deliberately reduced equivalent after the word-policy
   change), correct BOL/EOL and REG_NOTBOL/REG_NOTEOL/REG_NEWLINE,
   disjoint selected alternatives, deterministic tag precedence, no
   illegal empty-group participation, correct last iteration, and
   transition deduplication that does not discard different guarded
   paths. Include unguarded/control expressions, raw non-UTF bytes,
   class/case-fold positions and the supported BRE backtracking route.
3. Replay the bounded corpus and retain all 22,594 counted rows and
   15,488 independent anchor whole spans, the separate 20 directed
   capture checks, and the rejected variants. Add actual GNU word-boundary
   and offset controls against the final #1727 policy (including word
   versus non-word edges at offset zero and nonzero, empty input,
   nullable repetitions, no-subcapture and supported BRE backrefs).
   Do not count the 557 GNU/model-disputed newline/flag rows as proof of
   GNU parity. Establish actual release-wrapper check/lint and execute
   the new XSH fixture together with existing regex/stdlib and affected
   command tests on the reconciled source; run the repo's exact native
   product gate as prescribed by XSH AGENTS.md. Preserve current
   diagnostic and capacity contracts, and record any skip.
4. Before accepting the broader anchor delta, inspect compile/resource
   growth and runtime overhead versus counted-only, particularly ordinary
   unanchored expressions, simple anchors and multiple nested guarded
   alternatives. Current source prunes dead-mask combinations and has
   checked transition counts; that does not constitute a production
   memory/performance result. Use controlled stable-toolchain native
   measurements on a separate timing slot.
5. After production XSH owner approval, review and qualify the exact
   source/PR; no speculative merge or release. Establish a matching
   published official reference and owner-approved refresh policy for
   BPOZ/ZXSH. Do not silently change the frozen Rust reference, weaken
   golden contracts, or merely vendor a divergent C branch.
6. Once matched XSH reference and vendor source are approved, copy the
   source closure exactly into BPOZ, updating .donor/provenance and
   reference receipts as required, keep GNU independent witnesses and
   native package tests, and qualify on the actual BPOZ Linux musl
   matrix including amd64/arm64 and ZXSH product-contract tests. Record
   native macOS as deferred, not passed. Close BPOZ-335 only when its
   stated reference and runtime contract are satisfied.

This is the next concrete integration sequence, not a request to reopen
compiler research or create a separate orchestration mechanism.
