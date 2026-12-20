err[check.missing-return]: function can fall through without returning its declared type
  /home/josh/repos/big-pile-of-zig/.work/tmp/run252/tmp/xsh-test-2-1797793298194764637-4-test_expression_order_and_checked_exits/flow-cases-1/joined-comparison-later-operand-is-conditional.xsh:1:36
  pure choose(a: Int, b: Int) -> Int { let ignored = a < b and b < (if true { return 1 } else { 0 }) }
                                     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ function can fall through without returning its declared type
xsht check: 1 file in 0.01s (thread time by stage: discover 0.00s, load 0.01s, check 0.00s)
