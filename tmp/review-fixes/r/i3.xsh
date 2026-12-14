error Failure = Bad
pure integer(n: Int) { return Err(Failure.Bad()) when n == 1; Ok(3) }
print ${integer(2) ?? 0}
