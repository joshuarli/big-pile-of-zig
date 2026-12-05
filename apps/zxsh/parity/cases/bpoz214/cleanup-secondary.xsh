error StepError = Failed(message: Str)

proc undo() {
  error.fail("undo failed")
}

proc step() -> Result[Int, StepError] {
  errdefer { print "still runs" }
  errdefer undo()
  return Err(StepError.Failed(message: "primary"))
}

match step() {
  Ok(_) => print "ok"
  Err(failure) => print f"failed: {failure.message}"
}
