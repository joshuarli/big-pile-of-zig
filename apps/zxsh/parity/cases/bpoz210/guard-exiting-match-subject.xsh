error FzErr = Bad(message: Str)
pure classify() -> Result[Int, FzErr] {
  match ctx "m" {
    guard false else { return Err(FzErr.Bad(message: "stopped")) }
    [1, 2]
  } {
    [head, ..rest] => head
  }
}
match classify() {
  Ok(value) => print ${value}
  Err(failure) => print ${failure.message}
}
