proc g() -> Result[Int] { fail "bad" }
proc f() -> Result[Unit] {
  match g() { Ok(v) => { print $v }; Err(e) => Err(e) }
}
match f() { Ok(_) => print "ok"; Err(e) => print $e.message }
