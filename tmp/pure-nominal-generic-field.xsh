error Failure = Bad
pure choose(flag: Bool, value) { return Err(Failure.Bad()) when flag; value.x }
print "before"
let _ = choose(false, {x: 7})
