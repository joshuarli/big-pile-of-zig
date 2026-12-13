error E = Missing(file: Str) | Bad(message: Str)
proc probe(e: E) [io] {
  let missing = e is .Missing {..}
  if missing { print ${e is .Bad {..}} }
}
