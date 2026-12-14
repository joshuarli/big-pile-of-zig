let h = spawn run /bin/sh -c "trap '' TERM; sleep 3; touch late" ?
p"ready".write("")?
let st = wait h?
print "after"
