pure noop(value) { }
proc f() { let first: Unit = noop(1)
 assert first == first
 print "eq" }
f()
