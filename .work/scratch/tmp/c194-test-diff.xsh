err[zxsh.unsupported]: external effects or nested workers in a multi-worker par-map callback are not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/core/tests/test-diff.xsh:173:18
    let verdicts = chosen |> par-map(jobs: 8) { |item| check(ctx, root, item) } |> collect()
                   ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported
note: worker reaches `test_temp` in `invoke`
xsht check: 1 file in 0.02s (thread time by stage: discover 0.00s, load 0.00s, check 0.02s)
