# 3 [hook|defer]
# The second signal ends the command in the `defer`, and the `defer` with it.
on TERM [process, error, io, time] {
  print "hook"
  time.sleep(400ms)?
  print "late"
}
run sh -c r"(sleep 0.1; kill -TERM $PPID; sleep 0.5; kill -INT $PPID) >/dev/null 2>&1 &"
defer {
  print "defer"
  let _ = run.status sleep 0.9
  print "never"
}
within 300ms { run sleep 0.8 }
print "never"
