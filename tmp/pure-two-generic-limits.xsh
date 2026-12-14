error Failure = Bad
pure alpha(flag: Bool, value) { return Err(Failure.Bad()) when flag; value }
pure beta(flag: Bool, value) { return Err(Failure.Bad()) when flag; value }
print "before"
