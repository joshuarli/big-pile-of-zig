err[check.missing-return]: function can fall through without returning its declared type
  /home/josh/repos/big-pile-of-zig/.work/tmp/run252/tmp/xsh-test-2-1797793298194764637-4-test_expression_order_and_checked_exits/flow-cases-1/evaluated-condition-and-guard-breaks-reach-loop.xsh:1:35
  pure choose_if(stop: Bool) -> Int {
                                    ^ function can fall through without returning its declared type

err[check.missing-return]: function can fall through without returning its declared type
  /home/josh/repos/big-pile-of-zig/.work/tmp/run252/tmp/xsh-test-2-1797793298194764637-4-test_expression_order_and_checked_exits/flow-cases-1/evaluated-condition-and-guard-breaks-reach-loop.xsh:6:38
  pure choose_guard(stop: Bool) -> Int {
                                       ^ function can fall through without returning its declared type
xsht check: 1 file in 0.01s (thread time by stage: discover 0.00s, load 0.00s, check 0.01s)
