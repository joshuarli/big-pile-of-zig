error E = Missing(file: Str) | Bad(message: Str)
proc probe(e: E) [io] {
  if e is .Missing {..} { print "missing" } else { print ${e is .Missing {..}} }
}
