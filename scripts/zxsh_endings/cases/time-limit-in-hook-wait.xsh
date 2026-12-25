# 3 [hook|defer]
# The time limit ends the hook. Then the stop, or the timeout, stays, whatever a `defer` exits with.
on TERM [process, error, io, time] {
  print "hook"
  time.sleep(400ms)?
  print "late"
}
run sh -c r"(sleep 0.1; kill -TERM $PPID;) >/dev/null 2>&1 &"
defer {
  print "defer"
  exit 0
}
let h = spawn run sleep 0.8 ?
within 300ms { let _ = wait h ? }
print "never"
