error Failure = Bad
error Other = Worse
pure integer(n: Int) { return Err(Failure.Bad()) when n == 1; return Err(Other.Worse()) when n == 2; 7 }
print "x"
