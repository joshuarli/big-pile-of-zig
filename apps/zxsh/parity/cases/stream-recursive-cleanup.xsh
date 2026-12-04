var closed = 0
stream descend(n) {
  defer { closed += 1 }
  if n > 0 { yield @descend(n - 1) }
  yield n
}
proc main() {
  for value in descend(150) { assert value == 0; break }
  assert closed == 151
}
