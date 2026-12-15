proc f(error: Int) -> Result[Int] {
  Err(error.failure(f"n={error}"))
}
match f(3) {
  Ok(v) => { print "ok $v" }
  Err(e) => { print (e.message) }
}
