error Step = Bad(message: Str)
proc step() -> Result[Unit, Step] { }
proc work(flag: Bool) -> Result[Unit, Step] {
  if flag { Err(Step.Bad("stopped")) } else { step()?; return }
}
print ${work(false) is Ok(_)} ${work(true) is Err(_)}
