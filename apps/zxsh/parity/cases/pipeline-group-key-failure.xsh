var pulls = 0
var closed = 0
stream input(value) {
  defer { closed += 1 }
  pulls += 1
  yield value
  pulls += 1
  yield value
}
proc key_failure() -> Result[Unit, Str] { Err("key failed") }
proc failed_group(value) {
  input(value) |> group-by { |item| let _ = key_failure()?; item }
}
match try { failed_group(7)? } {
  Err(error) => assert error == "key failed"
  Ok(_) => assert false
}
assert pulls == 1
assert closed == 1
