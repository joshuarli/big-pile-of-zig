proc fails() {
  error.fail("boom")
}

proc step() -> Result[Int] {
  defer { print "first registered" }
  errdefer { print "after failure" }
  defer fails()
  errdefer { print "before failure" }
  1
}

match try { step()? } {
  Ok(_) => print "ok"
  Err(failure) => print f"failed: {failure.message}"
}
