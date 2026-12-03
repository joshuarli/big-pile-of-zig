error OuterError = Bad
error InnerError = Bad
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
