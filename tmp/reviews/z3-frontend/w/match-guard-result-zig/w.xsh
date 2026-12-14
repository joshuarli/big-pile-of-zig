proc ok() -> Result[Bool] { Ok(true) }
proc f() -> Result[Unit] {
  match 1 { 1 if ok() => print "a"; else => print "b" }
  Ok()
}
f()?
