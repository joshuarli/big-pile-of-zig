err[check.missing-return]: function can fall through without returning its declared type
  /home/josh/repos/big-pile-of-zig/.work/tmp/run252/tmp/xsh-test-2-1797793298194764637-4-test_expression_order_and_checked_exits/flow-cases-1/captured-cd_setup_failure-keeps_function_fallthrough.xsh:1:42
  proc choose(root_dir: Path) [env] -> Int { let ignored: Result[Int, Error] = try { cd (root_dir) { return 1 }? } }
                                           ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ function can fall through without returning its declared type
xsht check: 1 file in 0.02s (thread time by stage: discover 0.01s, load 0.00s, check 0.02s)
