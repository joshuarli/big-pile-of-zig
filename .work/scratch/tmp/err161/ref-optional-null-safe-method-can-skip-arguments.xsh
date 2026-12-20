err[check.missing-return]: function can fall through without returning its declared type
  /home/josh/repos/big-pile-of-zig/.work/tmp/run252/tmp/xsh-test-2-1797793298194764637-4-test_expression_order_and_checked_exits/flow-cases-1/optional-null-safe-method-can-skip-arguments.xsh:1:44
  pure choose(source: Map[Str, Int]?) -> Int { let ignored = source?.get(if true { return 1 } else { "key" }) }
                                             ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ function can fall through without returning its declared type
xsht check: 1 file in 0.00s (thread time by stage: discover 0.00s, load 0.00s, check 0.00s)
