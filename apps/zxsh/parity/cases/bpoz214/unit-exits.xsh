proc fails() {
  error.fail("boom")
}

proc by_statement() {
  errdefer { print "statement" }
  fails()
}

proc by_unit_tail() -> Result[Unit] {
  errdefer { print "tail" }
  fails()
}

proc by_assert() {
  errdefer { print "assert" }
  assert 1 == 2
}

proc by_run() {
  errdefer { print "run" }
  run false
}

let a = try { by_statement() }
let b = by_unit_tail()
let c = try { by_assert() }
let d = try { by_run() }
print "end"
