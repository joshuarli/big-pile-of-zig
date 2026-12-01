proc check(done: Bool) [io] -> Result[Unit] {
  return when done
  print "continued"
}
check(true)?
check(false)?
