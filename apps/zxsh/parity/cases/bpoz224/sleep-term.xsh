let start = time.now()
defer {
  let elapsed = time.now() - start
  print (elapsed < 2000)
}
run /bin/sh -c "(sleep 0.2; kill -TERM \$PPID) >/dev/null 2>&1 &"
time.sleep(4s)
print "after"
