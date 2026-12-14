error Failure = Bad
pure integer(n: Int) { return Err(Failure.Bad()) when n == 1; return Err("s") when n == 2; 7 }
print "x"
