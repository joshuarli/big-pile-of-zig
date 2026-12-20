err[check.missing-return]: function can fall through without returning its declared type
  /home/josh/repos/big-pile-of-zig/.work/tmp/run252/tmp/xsh-test-2-1797793298194764637-4-test_expression_order_and_checked_exits/flow-cases-1/captured-result-slice-error-can-fall-through.xsh:1:54
  pure choose(values: Result[List[Int], Error]) -> Int { let ignored: Result[List[Int]?, Error] = try { values?[if true { return 1 } else { 0 }..] } }
                                                       ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ function can fall through without returning its declared type
xsht check: 1 file in 0.01s (thread time by stage: discover 0.00s, load 0.00s, check 0.00s)
