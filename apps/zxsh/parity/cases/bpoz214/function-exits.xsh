proc fails() {
  error.fail("boom")
}

proc step(fail: Bool) -> Result[Int] {
  defer { print "defer 1" }
  errdefer { print "errdefer 1" }
  defer { print "defer 2" }
  errdefer { print f"errdefer 2: {fail}" }
  if fail { fails()? }
  1
}

let bad = step(true)
let good = step(false)
print "end"
