defer {
  p"ready".write("")?
  time.sleep(400ms)
  p"step2".write("x")?
  print "cleanup done"
}
print "body"
