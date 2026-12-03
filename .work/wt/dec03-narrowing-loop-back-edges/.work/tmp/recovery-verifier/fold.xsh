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
