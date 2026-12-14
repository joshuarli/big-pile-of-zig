proc g() -> Result[Int] { Ok(1) }
proc f() -> Result[Unit] {
  match g() { Ok(v) => { print $v }; Err(e) => { print "e" } }
}
f()?
