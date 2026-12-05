error Step = Bad(message: Str)
proc step() -> Result[Unit, Step] { }
proc work(flag: Bool) -> Result[Unit, Step] {
  if flag { step()? } else { step()? }
}
work(false)
print "ok"
