err[check.missing-return]: function can fall through without returning its declared type
  /home/josh/repos/big-pile-of-zig/.work/tmp/run252/tmp/xsh-test-2-1797793298194764637-4-test_expression_order_and_checked_exits/flow-cases-1/result-receiver-propagates-before-method-argument.xsh:1:58
  … choose(source: Result[Map[Str, Int], Error]) -> Int { let ignored: Result[Unit, Error] = try { let _ = source?.get(if true { return 1 } else { "key" }) } }
                                                        ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ function can fall through without returning its declared type
xsht check: 1 file in 0.01s (thread time by stage: discover 0.00s, load 0.00s, check 0.00s)
