pure handle(p: Error?) -> Result[Str, Error] {
  if p != null { return Err(p ?? error.failure("unused")) }
  Ok("clean")
}

pure message(p: Error?) -> Error {
  if p != null { return p ?? error.failure("unused") }
  error.failure("clean")
}

proc main() {
  let bad = error.failure("bad")
  let expected: Result[Str, Error] = Err(bad)
  assert handle(bad) == expected
  assert handle(null) == Ok("clean")
  let wrapped: Result[Str, Error] = Err(message(bad))
  let clean: Result[Str, Error] = Err(error.failure("clean"))
  assert wrapped == expected
  assert wrapped != clean
  print "ok"
}
