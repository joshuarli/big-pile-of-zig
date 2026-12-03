proc fail(value) -> Result[Unit, Str] { return Err("failed: " + value) }
proc attempt(callback, value) { callback(value); 1 }
match attempt(fail, "now") {
  Err(message) => { print $message }
  Ok(_) => { print "unexpected" }
}
