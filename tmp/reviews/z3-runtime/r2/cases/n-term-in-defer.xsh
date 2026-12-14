defer {
  p"ready".write("")?
  time.sleep(1s)
  print "cleanup done"
}
print "body"
