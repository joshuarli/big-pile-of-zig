pure noop(value) { }
let first: Unit = noop(1)
assert first == first
print "eq"
