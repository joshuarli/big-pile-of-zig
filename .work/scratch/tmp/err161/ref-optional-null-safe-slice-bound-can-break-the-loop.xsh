err[check.missing-return]: function can fall through without returning its declared type
  /home/josh/repos/big-pile-of-zig/.work/tmp/run252/tmp/xsh-test-2-1797793298194764637-4-test_expression_order_and_checked_exits/flow-cases-1/optional-null-safe-slice-bound-can-break-the-loop.xsh:1:40
  pure choose(values: List[Int]?) -> Int { while true { let ignored = values?[if true { break } else { 0 }..]; return 1 } }
                                         ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ function can fall through without returning its declared type
xsht check: 1 file in 0.01s (thread time by stage: discover 0.00s, load 0.00s, check 0.00s)
