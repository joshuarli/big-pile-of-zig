export error E =
  Bad |
  Other(version: Int, message: Str)

pure mk(message: Str) -> E {
  .Bad(message)
}

pure f(value: Str) -> Result[Int] {
  guard value == "x" else {
    return Err(mk("a"))
  }
  Err(mk("b"))
}

pure g(value: Str) -> Result[Int, Error] {
  if value == "" {
    return Err(mk("a"))
  }
  Ok(1)
}
for v in ["x", "y", ""] {
  if let Err(e) = f(v) { print "f failed $v" } else { print "f ok" }
  if let Err(e) = g(v) { print "g failed $v" } else { print "g ok" }
}
