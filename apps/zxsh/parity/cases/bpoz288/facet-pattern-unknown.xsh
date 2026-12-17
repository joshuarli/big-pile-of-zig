proc f() -> Result[Int] { Err(error.failure("x")) }
match f() {
  Ok(_) => {}
  Err(is NotFoud) => {}
  Err(_) => {}
}
