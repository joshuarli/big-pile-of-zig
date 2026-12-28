# BPOZ-336 priority heap source candidate (HOLD: performance)

- Baseline source: `7abd9d1b394a548e29559d563f3f44bd406c757c`.
- Candidate code: `4789de92adea70ceeb54779aaed5488b1210a2c7`.
- Pinned Zig 0.17.1.
- Candidate removes 57 physical source lines, including the independent
  sift-up, sift-down, arbitrary-index pop and update implementation, while
  preserving the existing embedded queue representation and public API.

The candidate relies on the pinned std.PriorityQueue's unmanaged public
`items/cap/context` fields and its existing heap mutations. Its view is an
ephemeral, non-owning value that never deinitializes or changes capacity;
push is guarded by the original bound and receives the standard failing
allocator. No external dependency or persistent self-pointer is added.
The comparator adapter reads the original live context and the original
compact count is changed before the comparator can observe it.

Native Linux/musl ReleaseSafe parity passed. ReleaseFast matched timing did
not qualify performance because same-product noise overlaps the candidate
effects and update/legacy workload trend slower. No promotion. See
`qualification.md` for the exact test, codegen and timing evidence. Do not
merge until dedicated quiet-host performance qualification passes. The integration gate should retain existing platform
qualification; the prototype itself does not change exported APIs.

## Reproduction

In an isolated directory, extract the baseline and candidate
`libs/stdx/src/priority_queue.zig` files into `baseline/priority_queue.zig`
and `candidate/priority_queue.zig`. Copy the two harness files beside these
directories. Run using the exact repository launcher and pinned payload:

```text
./zig fmt --check candidate/priority_queue.zig
./zig test -OReleaseSafe -target x86_64-linux-musl priority_parity.zig
./zig build-exe -OReleaseFast -target x86_64-linux-musl heap_bench.zig
```

The corrected parity harness checks 32,768 deterministic mixed-operation
rows across four nonzero capacities, two zero-capacity representation checks,
min and max ordering, exact element and
heap storage order (including priorities with distinct tied IDs),
comparator invocation trace including live count, iteration, layout and
move semantics. It also checks the actual heap invariant independently.
For the benchmark executable, run `measure.py <absolute-binary> receipt.json`
on an exclusive, quiet host. It compares baseline/candidate digest for
`push_pop`, `update`, `mixed`, and `existing_push_pop`, calibrates operation
counts, and alternates baseline/candidate and baseline/baseline controls.
