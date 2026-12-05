error StepError = Failed(message: Str)

proc fails() -> Result[Unit] {
  Err(error.failure("boom"))
}

proc step(fail: Bool) -> Result[Int] {
  defer { print "defer 1" }
  errdefer { print "errdefer 1" }
  defer { print "defer 2" }
  errdefer { print "errdefer 2" }
  if fail { fails()? }
  1
}

proc by_statement() {
  errdefer { print "statement-position Result[Unit]" }
  fails()
}

proc by_unit_tail() -> Result[Unit] {
  errdefer { print "Result[Unit] tail" }
  fails()
}

proc by_assert() {
  errdefer { print "assert" }
  assert 1 == 2
}

proc by_return(fail: Bool) -> Result[Int, StepError] {
  errdefer { print "function" }
  {
    errdefer { print "block" }
    return Err(StepError.Failed(message: "returned")) when fail
  }
  return 1
}

proc by_tail(fail: Bool) -> Result[Int, StepError] {
  if fail {
    errdefer { print "tail" }
    Err(StepError.Failed(message: "tail"))
  } else {
    errdefer { print "never" }
    1
  }
}

let bad = step(true)
print "--"
let good = step(false)
print "--"
let a = try { by_statement() }
let b = by_unit_tail()
let c = try { by_assert() }
print "--"
let d = by_return(true)
let e = by_return(false)
let f = by_tail(true)
let g = by_tail(false)
print "end"
