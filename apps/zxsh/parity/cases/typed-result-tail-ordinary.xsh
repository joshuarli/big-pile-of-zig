proc problem(bad: Bool) [error] -> Result[Int] {
  if bad { fail "bad" }
  Ok(4)
}
proc describe(bad: Bool) [error] -> Str {
  match problem(bad) {
    Ok(value) => f"ok {value}"
    Err(failure) => failure.message
  }
}
assert describe(false) == "ok 4"
assert describe(true) == "bad"
