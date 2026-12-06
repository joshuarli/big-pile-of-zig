let start = time.now()
on TERM [io, time, error] { print "hook"; let elapsed = time.now() - start; print (elapsed < 2000); exit 42 }
defer { print "cleanup" }
run /bin/sh -c "(sleep 0.2; kill -TERM \$PPID) >/dev/null 2>&1 &"
time.sleep(4s)
print "after"
