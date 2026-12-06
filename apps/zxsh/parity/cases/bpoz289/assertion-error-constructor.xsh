proc f(c: Str) [error] {
  if c == "x" {
    return Err(AssertionError.Failed(f"unknown {c}"))
  }
  Ok()
}
let r = f("x")
match r {
  Ok(_) => print "fine"
  Err(_) => print "caught"
}
f("x")
print "after"
