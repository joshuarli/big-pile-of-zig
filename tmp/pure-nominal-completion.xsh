error Failure = Bad
pure value(failed: Bool) { return Err(Failure.Bad()) when failed; 7 }
let ok: Result[Int, Failure] = value(false)
assert ok == Ok(7)
assert value(true) is Err(_)
