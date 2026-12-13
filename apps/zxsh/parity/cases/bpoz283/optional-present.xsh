error E = Missing(message: Str) | Bad(message: Str)
proc probe(e: E?) [io, error] {
  if e != null {
    assert e is .Bad
    print $e.message
  }
}
probe(E.Bad(message: "present"))
