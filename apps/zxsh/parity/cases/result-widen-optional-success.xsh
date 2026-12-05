type Row = {name: Str}
pure wrapped(flag: Bool) -> Result[Row] {
  if flag { Ok({name: "kept"}) } else { Err(error.failure("gone")) }
}
pure widened(flag: Bool) -> Result[Row?] { return wrapped(flag) }
let local: Result[Row?] = wrapped(true)
let expected: Result[Row?] = Ok({name: "kept"})
assert local == expected
assert widened(true) == expected
assert widened(false) is Err(_)

error Failure = Missing
pure typed(flag: Bool) -> Result[Str, Failure] {
  if flag { Ok("kept") } else { Err(Failure.Missing()) }
}
pure widen_typed(flag: Bool) -> Result[Str?, Failure] { return typed(flag) }
let expected_typed: Result[Str?, Failure] = Ok("kept")
let expected_failure: Result[Str?, Failure] = Err(Failure.Missing())
assert widen_typed(true) == expected_typed
assert widen_typed(false) == expected_failure
