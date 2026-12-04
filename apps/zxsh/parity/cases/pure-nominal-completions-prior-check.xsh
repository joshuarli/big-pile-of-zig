error Failure = Bad
pure choose(flag: Bool, value) { return Err(Failure.Bad()) when flag; value }
let invalid: Int = "bad"
print "before"
