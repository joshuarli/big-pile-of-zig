# BPOZ-305 D1: inert implementation, not qualification

Source-only `3f5943468c827136f8d55746122f25f83b6da5bb`, exact parent C
`41faf33292d3c0f9c9ff29e286985e30f026b40b`. Only evaluator blob changed:
e41c35ca9b784976c2beb8688b547ec98c82540c →
c0660cd1681dfdf4db8d4d9c283fc2321fc84463. Exact remote text readback matched.
Design remains `5711378fbe84fafcaa9a48ff3458a8a2e014fc4b`.

The pinned Zig0.17.1 executable SHA256
54e29a48fdfb0bc37d4252742b8a9d21112e9f7a1e578236dd321a022e6a5a35
ran `zig ast-check --color off` on the entire exact source stream
(2125524 UTF-8 bytes) with status0. This is syntax and
AST validation only, not target semantic analysis or a linked test.
An initial AST-check rejected a test capture shadowing the existing
report method; renamed the capture and reran the complete source.

Three new tests are staged, not claimed executed:
- nested empty scope specialization matches actual generic report and failure state
- nested empty scope admission preserves allocation and rejects nonlocal state
- nested empty scope source programs match canonical evaluator

The only test-only Host field is a probe erased to void in non-test
builds; it selects generic versus specialized actual driveLocal,
observes real shared endBlocks calls and stops direct-machine tests
before the next original PC. The shared test seam injects one report
error before the write, in both actual driver paths. The precise
pinned std/Io/Writer.zig lines625–628 implement writeAll as
`while (index < bytes.len) index += try w.write(bytes[index..]);`;
empty report calls do not enter the writer, so this is deliberately
synthetic failure-state testing rather than an externally reproduced
empty-writer failure. Canonical beginUnwind allocation is retained.
Program controls independently prepare small range/indexed/direct
byte fixtures and require actual eligible path use plus exact report
counts, output/status. They are distinct from the original archived
large workload and do not replace any qualification.

No actual product-linked controls run in this environment. Shared
cloud work and only 2.5GB workspace free / 24MB tmpfs free make
a second app build inappropriate; preserve exact planned native test
replay and matched-product admission for an authorized later run.
The existing HOLD_HOST / BPOZ342 release holds are unchanged.
No timing run, workflow activation, promotion, or production edit.
