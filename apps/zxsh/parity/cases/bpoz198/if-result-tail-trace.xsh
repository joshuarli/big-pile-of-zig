error Step = Bad(message: Str)
proc step() -> Result[Unit, Step] { return Err(Step.Bad("stopped")) }
proc work(flag: Bool) -> Result[Unit, Step] {
  if flag {
    step()
  } else {
    step()?
  }
}
work(true)
