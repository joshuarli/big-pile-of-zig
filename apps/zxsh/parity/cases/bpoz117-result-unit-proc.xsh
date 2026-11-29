pure step() -> Result[Unit] {
  fail "broken"
}
proc go() [error] {
  step()
}
go()
