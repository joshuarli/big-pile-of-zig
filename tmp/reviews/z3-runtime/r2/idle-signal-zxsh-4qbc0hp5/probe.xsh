on TERM [io, process] { print "hook"; exit 42 }
on INT [io, process] { print "interrupt"; exit 43 }
defer { print "cleanup" }
run touch ready
time.sleep(1s)
print "continued"
