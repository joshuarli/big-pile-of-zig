let a = spawn run /bin/sh -c "while ! test -e go; do sleep 0.01; done; sleep 0.2; kill -TERM \$PPID; sleep 3" ?
let b = spawn run /bin/sleep 3 ?
p"go".write("")?
let st = wait [a, b]?
print "after"
