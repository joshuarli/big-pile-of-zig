error Step = Bad(message: Str)
proc work(flag: Bool) -> Result[Unit, Step] {
  if flag { Ok() } else { print "done" }
}
work(false)
