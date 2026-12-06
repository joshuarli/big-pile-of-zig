let h = spawn run /bin/sh -c "trap '' TERM; while ! test -e go; do sleep 0.01; done; kill -TERM \$PPID; sleep 3; touch late" ?
p"go".write("")?
let st = wait h?
print "after"
