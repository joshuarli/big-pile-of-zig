error OuterError = Bad
error InnerError = Bad
pure attempt(x: Int) -> Result[Int] {
  if x == 1 { Err(InnerError.Bad("recovered")) } else { Ok(x) }
}
proc outer() [error] -> Result[Int, OuterError] {
  let outcome = try {
    [1] |> fold(0) { |acc, item| attempt(acc + item)? }
  }
  Ok(outcome ?? 7)
}
assert outer()? == 7
pure unit(fail_attempt: Bool) -> Result[Unit] {
  if fail_attempt { Err(InnerError.Bad("recovered")) } else { Ok() }
}
proc preserve(fail_attempt: Bool) [error] -> Result[Int, OuterError] {
  let outcome = try {
    unit(fail_attempt)?
    5
  }
  Ok(outcome ?? 7)
}
assert preserve(true)? == 7
assert preserve(false)? == 5
