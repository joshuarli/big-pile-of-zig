pure step() -> Result[Unit] {
  fail "broken"
}
proc go() [error] -> Result[Unit] {
  step()
  print "unreachable"
}
go()
