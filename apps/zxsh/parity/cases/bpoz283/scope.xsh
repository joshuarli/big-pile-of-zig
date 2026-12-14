error E = Missing(file: Str) | Bad(message: Str)
proc probe(e: E) [io] {
  if e is .Missing {..} { print "missing" }
  print ${e is .Bad {..}}
}
probe(E.Bad(message: "bad"))
