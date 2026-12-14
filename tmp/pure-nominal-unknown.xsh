error Failure = Bad
pure failure() { return Err(Failure.Bad()) }
print "before"
let _ = failure()
