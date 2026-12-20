proc emit() { print (codec.encode("json", true)?); Ok() }
proc show(machine: Bool) { if machine { emit() } else { print "normal" } }
show(false)
