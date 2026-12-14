proc work() [process, error, io] -> Result[Unit] {
  run /bin/sh -c "kill -TERM \$PPID; sleep 2"
  print "after"
}
defer { print "cleanup" }
work()?
