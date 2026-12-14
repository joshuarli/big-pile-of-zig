pure noop(value) { }
pure keep(value) { value }
let first: Unit = noop(1)
let y = keep(first)
print "ok"
