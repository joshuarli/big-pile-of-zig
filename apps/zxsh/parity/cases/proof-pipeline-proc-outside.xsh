proc child() [io] { print "child" }
proc parent() [io] { child() }
parent()
