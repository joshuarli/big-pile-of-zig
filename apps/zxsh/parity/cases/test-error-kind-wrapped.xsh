let invalid: Any = true
test.error_kind(Ok(invalid.require(Int)), "schema")
print "ok"
