error Failure = Bad | Worse
pure integer(n: Int) { return Err(Failure.Bad()) when n == 1; return Err(Failure.Worse()) when n == 2; 7 }
print ${integer(3) ?? 0} ${integer(2) ?? 0}
