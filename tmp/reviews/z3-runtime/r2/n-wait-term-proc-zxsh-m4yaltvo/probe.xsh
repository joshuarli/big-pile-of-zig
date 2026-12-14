proc f() [process, error, fs] -> Result[Unit] {
  let h = spawn run /bin/sleep 3 ?
  p"ready".write("")?
  let st = wait h?
  print "after"
}
f()?
