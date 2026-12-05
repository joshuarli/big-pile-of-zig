pure unit() -> Unit {}
proc f() {
  let u = unit()
  u
  print "unreachable"
}
f()
