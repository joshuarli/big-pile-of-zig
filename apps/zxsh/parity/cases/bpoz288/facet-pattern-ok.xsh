proc f() -> Result[Int] { Ok(1) }
match f() {
  Ok(is NotFound) => {}
  Err(_) => {}
}
