error Failure = Bad
pure integer(failed: Bool) { return Err(Failure.Bad()) when failed; 7 }
let a = integer(true)
print ${a ?? 3}
