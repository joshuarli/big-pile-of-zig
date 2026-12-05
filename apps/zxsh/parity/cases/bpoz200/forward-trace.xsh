error Step = Bad(message: Str)
proc step(fail: Bool) -> Result[Unit, Step] { if fail { return Err(Step.Bad("stopped")) } }
proc work() -> Result[Unit, Step] { step(true) }
proc outer(flag: Bool) [error] -> Result[Unit] { if flag { work() } else { step(false) } }
outer(true)
