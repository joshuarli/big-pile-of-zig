pure step() -> Result[Unit] {
  fail "broken"
}
proc go() [io] -> Result[Unit] {
  step()?
}
go()
