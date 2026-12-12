error E = Missing(file: Str) | Bad(message: Str)
proc probe() [io, error] {
  var e: E = E.Missing(file: "x")
  assert e is .Missing {..}
  e = E.Bad(message: "bad")
  print ${e is .Bad {..}}
}
probe()
