proc skipped() -> Bool { print "unexpected right operand"; true }
assert false and skipped(), "left failed"
