error Failure = Bad
pure choose(flag: Bool, value) { return Err(Failure.Bad()) when flag; [value] }
print "before"
let _ = choose(false, 7)
