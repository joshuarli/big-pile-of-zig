let start = time.now()
on TERM [io, time, error] {
  print "hook"
  time.sleep(3s)
  print "hook done"
  exit 42
}
defer {
  let elapsed = time.now() - start
  print (elapsed < 2000)
}
run /bin/sh -c "(sleep 0.2; kill -TERM \$PPID; sleep 0.3; kill -TERM \$PPID) >/dev/null 2>&1 &"
time.sleep(4s)
print "after"
