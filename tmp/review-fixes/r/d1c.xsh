pure noop(value) { }
let first: Unit = noop(1)
proc f() { let c: Any = first
 print "ok" }
f()
