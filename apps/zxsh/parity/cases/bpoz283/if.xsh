error E = Missing(file: Str) | Bad(message: Str)
proc probe(e: E) [] {
  if e is .Missing {..} {
    print ${e is .Bad {..}}
  }
}
