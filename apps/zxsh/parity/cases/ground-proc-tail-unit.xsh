proc emit() [io] { print "done" }
proc relay() [io] { emit() }
relay()?
