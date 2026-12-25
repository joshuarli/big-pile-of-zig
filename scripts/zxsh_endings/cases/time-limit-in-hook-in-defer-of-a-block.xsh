# 3 [block|hook]
# The `?` leaves the whole `defer` with the error of the `wait`. The `within` doesn't catch it.
on TERM [process, error, io, time] {
  print "hook"
  time.sleep(400ms)?
  print "late"
}
run sh -c r"(sleep 0.1; kill -TERM $PPID;) >/dev/null 2>&1 &"
if args.len() == 0 {
  defer {
    let _ = within 300ms {
      let h = spawn run sleep 0.8 ?
      let _ = wait h ?
    }
    print "never"
    exit 0
  }
  print "block"
}
print "never"
