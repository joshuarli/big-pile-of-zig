error Failure = Missing
pure wrapped(flag: Bool) -> Result[Str, Failure] { if flag { Ok("kept") } else { Err(Failure.Missing()) } }
pure widened(flag: Bool) -> Result[Str?, Failure] { return wrapped(flag) }
let local: Result[Str?, Failure] = wrapped(true)
let expected: Result[Str?, Failure] = Ok("kept")
assert local == expected
assert widened(true) == expected
assert widened(false) is Err(_)
