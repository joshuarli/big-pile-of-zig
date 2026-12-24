# 3 [defer|hook|on|error]
on TERM [process, fs, error, io, time, net] {
  print "hook"
}
errdefer { print "error" }
if args.len() == 0 {
  defer {
    print "defer"
    let _ = run sh -c r"kill -TERM $PPID; sleep 0.3" | run cat
    let _ = [(run sh -c r"kill -TERM $PPID; sleep 0.3" | run cat) is Ok(_) for n in [1, 2]]
    print "on"
  }
}
print "never"
