error Failure = Bad
pure choose(flag: Bool, value) { return Err(Failure.Bad()) when flag; value }
let result: Result[Int, Failure] = choose(false, 7)
assert result == Ok(7)
assert choose(true, "text") is Err(_)
