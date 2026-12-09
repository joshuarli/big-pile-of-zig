on TERM [io, fs, error] { print (p"marker".exists()?) }
defer {
  time.sleep(1s)
  print "cleanup done"
}
run /bin/sh -c "(sleep 0.3; kill -TERM \$PPID; sleep 0.3; touch marker) >/dev/null 2>&1 &"
print "body"
