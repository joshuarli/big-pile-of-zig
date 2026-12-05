error Step = Bad(message: Str)
proc step(fail: Bool) -> Result[Unit, Step] { if fail { return Err(Step.Bad("stopped")) } }
proc forwarded(flag: Bool) -> Result[Unit] { if flag { step(true) } else { step(false) } }
print ${forwarded(false) is Ok(_)}
