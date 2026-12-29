# Isolated ZXSH worker-retirement evidence

This is a diagnostic bundle, not a full qualification or a reference-pin decision.
The candidate is `e44735a113c5218fbffae8022410b0568c02ac55`, parent
`8dbf435a7395f410bd80535aa3b8144b60ff22da`. Keep the protected test and
promotion hold unchanged until focused and full qualification are independently accepted.

## Reproduce

- Decode original native artifact `18027959571` from GitHub Actions (run
  `52243238517`), verifying the archive SHA256 and all three product SHA256
  values in `local-results.json`. It is ReleaseSafe native x86_64 Linux-musl.
- Run `zxsh original-nested.xsh` against both exact baseline and candidate on
  one host; also use `zxsht test --exact-id
  tests/xsh/par-map-repeated-stages.xsh::test_repeated_stages_leave_no_extra_threads`
  with the exact reference file (Git blob `7c70ec1a8759d9f378c3fe47ac151023525bd55e`).
  The extracted witness is unmodified.
- Run `zxsh every-stage.xsh` with the same products. It checks exact task names
  after every one of 400 stages, rather than asserting only the final count.
  The local contended sample used two CPUs and four concurrent products.
- Run the candidate's deterministic leaf via
  `./zig test -O ReleaseSafe -lc -target x86_64-linux-musl apps/zxsh/src/worker_retirement.zig`.
- For the standalone native mechanism probe, copy `bench.zig` and the exact
  candidate `worker_retirement.zig` adjacent to one another in a temporary
  build directory, then compile through the pinned repo `./zig build-exe -O
  ReleaseSafe -lc -target x86_64-linux-musl /absolute/path/to/bench.zig`.
  Alternate `./bench baseline 2000` and `./bench fence 2000` in paired orders.
  Check zero residual TIDs, zero missing identities, and equal descriptor
  counts in fence samples. This is extreme no-op stage overhead, not XSH
  evaluator performance.

## Local outcome

The 1,040 unchanged direct baseline repetitions passed on Linux 6.18.64.
That does not erase run `52245273144`'s protected failure on its earlier host.
The every-stage probe did reproduce exact-product residual proc tasks in 4/80
programs, including three 2-to-3 transitions with a specific extra TID. The
static-musl standalone probe observed 32 residual joined workers in 24,000
baseline batches and zero in 24,000 fence batches, without a descriptor leak.
Its noisy median 1.325x no-op timing ratio is not a promotion result. Qualify
actual workloads and the unchanged protected case on the freshly built
candidate before advancing.
