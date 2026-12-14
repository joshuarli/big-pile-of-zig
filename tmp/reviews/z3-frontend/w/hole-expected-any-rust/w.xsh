pure keep(value) { value }
let expected: Result[Any, Str] = Err("x")
print "not reached"
assert keep(Err("x")) == expected
