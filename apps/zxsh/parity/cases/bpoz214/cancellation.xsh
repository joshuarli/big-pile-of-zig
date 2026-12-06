proc work() {
  errdefer { print "function error" }
  defer { print "function defer" }
  {
    errdefer { print "block error" }
    run sh -c r"kill -TERM $PPID; exec sleep 1"
  }
  print "never"
}

errdefer { print "script error" }
work()
