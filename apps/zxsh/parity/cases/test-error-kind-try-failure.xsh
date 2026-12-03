let invalid: Any = true
test.error_kind(invalid.require(Int), "wrong")?
print "unreachable"
