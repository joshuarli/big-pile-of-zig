pure noop(value) { }
proc f() [io] {
  let u: Unit = noop(1)
  print ${u == u}
}
f()
