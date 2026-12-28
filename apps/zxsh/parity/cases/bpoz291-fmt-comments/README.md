# BPOZ-291 authored declaration formatting

Independent source-only follow-up to experimental combined candidate
e1e194090bdf4dbbab25f7bbc2606852f66d062b, tree c387d1fa0df8418c8bb8b38fe6005ba76c530ab4; no canonical pin, proof, ratchet,
or selection changes. Actual production Rust target b293 comment syntax
differs from historical 6aa5, so this is not an old-pin promotion.

Actual b293 test sources:
- tests/xsh/formatter-layout.xsh blob 378f8f8c821ee07a62e42068546aee15ecf97d16
- tests/xsh/lint2-expressions.xsh blob e19cbd00c04b09da437cb5b4fac4c15dd5cdeff8

The archived fmt-oracle.json records 162 actual commands
(18 exact authored fixtures × source check/format/stable check ×
published b293, canonical source-built 6aa5, fresh diagnostic 5ede).
SHA-256 20ca71c0e29ff6360d46aedb33b6fede425dd5432d9ca0a27343f7fef5fc72e0,
Git blob 035b6188957989e600942277ebb22ac9929a940e.
All product hashes, source, argv, output bytes/hashes, statuses and
post-command source bytes are embedded. All commands were isolated
syntax/format checks, never executed as scripts.

b293 formatted **18/18** and checked the second pass **18/18**.
Its source check is 17/18 because root-only exported type documentation
is not required by fmt. The old diagnostic checks 15/18 but formats
**1/18** (ordinary function body-comment control); 15 comment-bearing
declaration controls refuse layout, the module type and non-literal
wire enum are semantic checker refusals. 6aa5 rejects the newer
comment-bearing parameter/record grammar, formats only 5/18 and
passes the stable check 3/18. Exact b293 output is the target.

## Source

The separate written-syntax layout parser now admits comments beside
schema fields, before/after parameter separators, on empty/defaulted
parameter lists, and at module entry boundaries. The checked runtime
parser is not changed. A comment-bearing type/record/module/callable
declaration preserves the authored header, as existing enum/error
handling does. A function preserves only its authored comment-bearing
header through the body opening (export handling remains the existing
canonical route), then formats its body normally. Kept definitions
trim the horizontal margin before a trailing comment, whose writer
owns exactly one space. Desugared output may not retain raw source
which contains sugar.

Normal formatFrom sameProgram, essential code/comment identity,
semantic checks and idempotence gates are unchanged. No semantic
admission is weakened. The 18 exact b293 layout outputs and their
second-pass bytes are frozen in xsht_layout.zig for focused actual
execution. Native application proof remains necessary, especially the
two held semantic checker refusals for module value types and
non-literal wire strings. No full formatter parity claim.

## Runtime-stats contract held, not a fake report

The separate runtime-oracle.json (36 actual invocations) and
runtime-cli-oracle.json (36 actual invocations, corrected script args)
record truthful b293/6aa5 report bytes, exact CLI/status/output,
missing-report/invalid-option failures, nonzero script status,
unwritten-report failure after script output, and parallel/empty
worker cases. SHA-256 respectively
483057dcce0f1220dab4bc09fd69c9acf756923a6cab9e8d01e99241e77a0d9f
and 5e8ed5436b5df772f99d08b47f881f1f344c85a228289d13c0763e135aa8ad51.
Git blobs ad64e35d2ebfc9eca396db31926d8b6c51c2ac2a and
26de5cd126f8939d3ee8b060219e55fa8a205be7.

Rust's documented report tracks actual thread-local phase allocation
traffic (construction/controller/execution), four specific worker
attribution scopes, and actual process CPU/monotonic wall observation
boundaries. Native eval.Stats counts only actual allocator requests
through its evaluator heap; parallel paths may allocate through a
synchronized parent or smp allocator, and there is no corresponding
per-worker attribution contract. Existing prep_profile reports measured
native phase CPU/RSS but not the Rust allocator balance/worker schema.
Frontend-stats similarly describes Rust AST arena/semantic inference
tables, and ir-tags lists its own full-instruction schema. Do not
manufacture any of these Rust metrics from native RSS, bytes, AST
counts, timing, or empty worker placeholders. No new provisional public
flag or fake schema; native runtime-stats stays explicitly refused
until real backend-neutral measurement is designed.

## Actual focused native evidence

Exact candidate source leaves xsht_layout.zig
63e525bda39f06eba28652d4bf51869892ddf127 and xsht_syntax.zig
f5b7c1cada44a14d4abafab82dcd5923623e9b78 passed pinned AST checks.
Syntax fmt0; layout's only exact formatter drift is the pre-existing
backing-int modernization at HashContext.hash (not a new hunk).

The initial actual exact combined dependency closure failed before
any layout test: types.zig 99fd528cc00b87447a05ac219c09c0f5a43de622
line 1245 captured `field` and shadowed the existing Table.field
method at 1763 (pinned result log SHA-256
d09ef314bf5218fafcbf3f4eb99b1715f6daaf6d1954c228eb06823773ab2c24).
The semantic writer separately corrected that capture; this formatter
branch did not alter it.

Since this written layout only references ast.Effect rather than the
new semantic type-table functions, an independently isolated leaf test
used exact pre-semantic types.zig
3c0a3dbd8af8b3bb9e9d7121c6e15e1ae8dfca20, with all other dependency
blobs matched to the combined base: ast d02466868c6cd583533455c98a1efe6ecf7434ce,
ir d9291f818e9e2ae2e08e9eb478828042a70813b0,
source 060555f25856acf3a21b6f0733771bf4fb2c5168,
cli_form 72d966a7f200837192bb3290941de6aa70cb7f7f,
cli 2541d9118df496b799662b9c3f77c04a0c182685,
xsht_grouping 46fd1b8e417945778d264ee3d6405fbda2015e4c.

Pinned Zig 0.17.1 x86-64 Linux musl payload
aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051.
Actual `zig test xsht_layout.zig -O ReleaseSafe -target x86_64-linux-musl`
returned 0. SHA-256 of log
059629879c71afe0932149970385e32df3f555a343f9459a8ced59f1164c1f15.

```
1/1 xsht_layout.test.authored declaration comments retain exact pinned layout and idempotence...OK
All 1 tests passed.
```

This one test executes all 18 exact b293 formatted-byte controls and
all 18 second-pass stable output-byte checks; no fixtures were removed
or weakened. Full native checker+formatter path and semantic module/
wire enum qualification remain outstanding. The layout leaf's isolated
pass does not establish the combined application compiles.
