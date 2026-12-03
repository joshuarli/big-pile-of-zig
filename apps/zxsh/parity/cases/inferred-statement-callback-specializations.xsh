proc typed() -> Result[Unit, Str] { return Err("typed") }
proc ordinary() -> Result[Unit] { fail "ordinary" }
proc attempt(callback) { callback(); 1 }
match attempt(typed) {
  Err(message) => print $message
  Ok(value) => print $value
}
match attempt(ordinary) {
  Err(_) => print "ordinary"
  Ok(value) => print $value
}
