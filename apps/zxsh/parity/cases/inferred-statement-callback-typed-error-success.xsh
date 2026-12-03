proc maybe(value: Bool) -> Result[Unit, Str] { if value { return Err("failed") }; return Ok() }
proc attempt(callback, value) { callback(value); 1 }
match attempt(maybe, false) {
  Err(message) => print $message
  Ok(value) => print $value
}
match attempt(maybe, true) {
  Err(message) => print $message
  Ok(value) => print $value
}
proc parenthesized(callback, value) { (callback(value)); 2 }
match parenthesized(maybe, true) {
  Err(message) => print $message
  Ok(value) => print $value
}
