let h = spawn run /bin/sh -c "while ! test -e go; do sleep 0.01; done; kill -TERM \$PPID; sleep 3" ?
defer { print "cleanup" }
p"go".write("")?
let st = wait h?
print "after"
