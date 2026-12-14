error Failure = Bad
pure integer(n: Int) { return Err(Failure.Bad()) when n == 1; return Ok(3) when n == 2; 7 }
print "x"
