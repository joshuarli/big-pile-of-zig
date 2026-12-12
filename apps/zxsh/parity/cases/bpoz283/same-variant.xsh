error E = Missing(file: Str) | Bad(message: Str)
proc probe(e: E) [io, error] {
  assert e is .Missing {..}
  print ${e is .Missing {..}}
}
probe(E.Missing(file: "x"))
