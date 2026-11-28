proc outer(v: Str) {
  middle(v)
}
proc middle(v: Str) {
  assert v == "expected", f"middle saw {v}"
}
outer("expected")
print "first call passed"
outer("got \"quoted\"\n")
