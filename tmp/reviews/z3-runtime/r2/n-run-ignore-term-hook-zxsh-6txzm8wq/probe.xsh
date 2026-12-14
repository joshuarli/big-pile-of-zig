on TERM [io, process] { print "hook"; exit 42 }
defer { print "cleanup" }
p"ready".write("")?
run /bin/sh -c "trap '' TERM; sleep 2; touch late"
print "after"
