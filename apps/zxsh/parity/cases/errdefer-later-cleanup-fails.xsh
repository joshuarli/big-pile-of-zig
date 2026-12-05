proc fails() -> Result[Unit] {
  Err(error.failure("boom"))
}

proc step() -> Result[Int] {
  defer { print "first registered" }
  errdefer { print "errdefer" }
  defer fails()
  1
}

proc undo() -> Result[Int] {
  errdefer { print "still runs" }
  errdefer fails()
  return Err(error.failure("primary"))
}

match try { step()? } {
  Ok(_) => print "ok"
  Err(failure) => print f"failed: {failure.message}"
}
match undo() {
  Ok(_) => print "ok"
  Err(failure) => print f"failed: {failure.message}"
}
