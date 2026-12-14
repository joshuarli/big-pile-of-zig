defer {
  p"ready".write("")?
  let s = run.status /bin/sleep 1
  print "cleanup done"
}
print "body"
