# 3 [defer|hook|on|error]
on TERM [process, fs, error, io, time, net] {
  print "hook"
}
errdefer { print "error" }
run mkfifo f
run sh -c r"sleep 0.4 >f 2>/dev/null &"
if args.len() == 0 {
  defer {
    print "defer"
    let _ = run sh -c r"kill -TERM $PPID; sleep 0.3" | run cat
    run sh -c r"(sleep 0.15; kill -TERM $PPID) >/dev/null 2>&1 &"
    let _ = fs.copy_file(p"f", p"g")
    print "on"
  }
}
print "never"
