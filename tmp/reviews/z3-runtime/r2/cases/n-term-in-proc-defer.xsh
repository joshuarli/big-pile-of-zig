proc f() [io, fs, time, error] -> Result[Unit] {
  defer {
    p"ready".write("")?
    time.sleep(400ms)
    print "inner cleanup done"
  }
  print "body"
}
f()?
print "after f"
