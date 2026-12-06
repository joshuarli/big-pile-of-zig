let h = spawn run /bin/sh -c "sleep 0.2; kill -TERM \$PPID; sleep 0.6; touch late" ?
defer {
  time.sleep(800ms)
  print (p"late".exists()?)
}
time.sleep(4s)
print "after"
