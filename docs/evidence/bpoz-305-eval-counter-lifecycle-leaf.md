# Exact outer-entry observer focused qualification

Candidate source `545a9df212478d94a977d1d0ad92de870cb9003e`.
The actual full evaluator candidate was reconstructed from exact a0989
base blob `52217b7601a38eb3019f33b639be5fb0b649403d`, verifying the
remote candidate blob `038b098b5698ed883353b84dd17612acfc959e69`.
The counter module matched blob `8fe0c503934da9e4d758399b77e77e3f69b2dd54`;
actual a0989 ir.zig imported directly from its verified source capsule.

Pinned Zig 0.17.1 complete installation payload SHA-256
`aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051`;
actual `zig ast-check src/eval.zig`, `zig ast-check src/eval_counts.zig`
and `zig fmt --check src/eval_counts.zig` succeeded.

Both native local ReleaseSafe focused module invocations
(`zig test -lc -O ReleaseSafe --test-filter 'counter ' --test-filter
'observer writes' --dep zxsh_options -Mroot=src/eval_counts.zig
-Mzxsh_options=off.zig`, and equivalent on.zig) passed 3/3. Both raw
logs SHA-256
`96d65d90c0fc6b54e79287338b432e1129a18dfa4e3cdba26ed154eacd297723`.

```text
1/3 eval_counts.test.counter snapshot records events, opcode counts and slot classes...OK
2/3 eval_counts.test.counter arithmetic saturates and off-build hooks are no-ops...OK
3/3 eval_counts.test.observer writes a fresh enabled record and never overwrites one...OK
All 3 tests passed.
```

The updated third test specifically exercises a nested entry token,
ensures it is not the owner, calls its no-op finish, records a share
after the nested finish, and verifies the actual Linux JSON snapshot
includes both outer dispatch and postnested share values. Reentry cannot
overwrite the exclusive file; the feature-off build with the same
environment selector creates no file. No full application compile,
feature-off executable text equality, actual workload counters, trace,
coverage, interruption or native shipping qualification is claimed yet.
