proc g() -> Result[Int] { fail "g" }
proc f() -> Result[Unit] {
  with root = fs.open_root(p".")? {
    let v = g()?
  }
  Ok()
}
match f() { Ok(_) => print "ok"; Err(e) => print "err" }
