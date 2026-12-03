proc fail() -> Result[Unit] { fail "failed" }
proc attempt(callback) { assert true; callback(); 1 }
match attempt(fail) {
  Err(_) => print "failed"
  Ok(value) => print $value
}
