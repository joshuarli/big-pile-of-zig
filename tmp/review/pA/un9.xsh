pure noop(value) { }
proc f() [io] {
  let u: Unit = noop(1)
  let b: Any = u
  print "in"
}
f()
