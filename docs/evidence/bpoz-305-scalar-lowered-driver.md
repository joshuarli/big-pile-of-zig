# BPOZ-305 actual lowered recognizer proof (inert)

Source `5ee042e7683b5ac840a85c9e51861c78fa4cbb91`,
tree `fcfffcc3754b413d4b8f4271593ea3453d81dcd4`, extends
the recognizer-only source 1d4b6fd6 on 41da9ed with one proof-only
test root and six byte-exact original fixtures. Recognizer blob
bffc82d9847960a7e42c6c66ef3cdbbff1553888 is unchanged. Actual checker,
lowerer, verifier, IR, evaluator and app build source are unchanged.
No live source or production integration.

The three larger inputs were independently read from original counter
artifact 18109463204 (ZIP SHA-256
35db6b11e9a49209435fab4ec6c0b9d70676010f6209f709695c647b9236c1a1).
The three small D1 controls preserve the original source bytes from
the b293 calibration receipt and D1 named unit. The proof fixture files
are bound by their complete bytes and SHA-256; case labels are solely
diagnostic names for standalone preparation, not a reconstructed program.
All six sources are prepared through actual `zxsh.prepare(...,.run)`
and independently reverified on the same Program. No fixture executes
or reads stdin, devices, network, clock, signals or deadlines.

The exact proof-only test root blob
58aac63439711fb671c17b54fd4b119f50a746b1 emits full typed local/global
inventories, actual function ranges, every logical instruction including
operand values, checkpoint flag and span, explicit branch/jump CFG
edges, each recognized motif's original-pointer and exact PC/length,
and every canonical fallback PC. It does not reconstruct IR from
counters. For direct/range demand one compare+branch, checked Int
global-update and step+jump in the actual sole backward loop, exact
11 logical rows to six *static* group/front entries. For indexed demand
one compare and two Int global-update groups; optional/cleanup rows
stay canonical, and indexed alternative-path counts are not dynamic
dispatch counts. All original code/slot/global rows must be unchanged.
Any missing or refused motif, extra control flow, unexpected count,
or verifier failure remains HOLD, with raw output retained. No recognizer
broadening, rewrite or execution is part of this proof.

One native x86-64 Linux musl ReleaseSafe test graph, exact pinned Zig
0.17.1, native-tests=true, original app dependency/import prefix intact.
Build overlay f9d2f865534f299cb2cdbd793358cc0a23a95c59 replaces only
the original product/test declarations for the duration of the build;
restores and verifies byte-identical source manifest before/after.
No zxsh/zxsht/helper products, test_paths, broad app matrix, privileged
host operations or timing. Actual compiler argv, exact dependency
target exceptions, native ELF identity, raw build and run statuses,
raw source and explicit CFG/motif records are independently validated
and retained. One graph-emitted unit run, no retries. The validator
checks the six source hashes again, exact code and slot denominators,
branch targets and canonical-PC partition, original typed motif rows and
fixed acceptances directly from the emitted evidence, not from counters.

The local executor had ~36 MB disk free, /dev/shm <5 GiB, and ~3.8 GiB
available memory. The independently proven prior direct source unit
admitted at least 5 GiB free before building; no local full app graph or
other-lane cleanup was attempted. Pinned compiler formatting of the
test root and overlay passed; validator Python AST and workflow YAML,
all five bash bodies syntax checks passed. No typecheck, graph execution,
lowered Program, or result is asserted here.

The sole potential activation branch is
`proof/bpoz305-scalar-tracelet-lowered`. Exact coordinator and peer
review before activation; one attempt. A successful unit only establishes
actual lowered recognition, not evaluator correctness, speed, release or
production approval. Follow the recognizer receipt's separate integration
gates after coverage ownership clears.
