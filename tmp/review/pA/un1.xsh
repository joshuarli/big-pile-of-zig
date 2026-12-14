pure noop(value) { }
let first: Unit = noop(1)
proc inspect() [io] { let seen: Unit = first; print "seen" }
inspect()
