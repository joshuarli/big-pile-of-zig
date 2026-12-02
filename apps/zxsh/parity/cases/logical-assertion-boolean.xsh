proc skipped() -> Bool { print "unexpected right operand"; false }
assert true or skipped()
assert true and false
