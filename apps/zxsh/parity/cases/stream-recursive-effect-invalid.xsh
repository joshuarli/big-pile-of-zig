stream values(n) {
  defer { let _ = e"XSH_TEST" }
  if n > 0 { yield @values(n - 1) }
  yield n
}
proc forbidden() [] { print "before"; let producer = values(1) }
forbidden()
