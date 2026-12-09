error Step = Bad(message: Str)
proc step() -> Result[Unit, Step] { Err(Step.Bad("stopped")) }
proc forwarded(flag: Bool) -> Result[Unit] { if flag { step() } else { Ok() } }
print ${forwarded(true) is Err(_)} ${forwarded(false) is Ok(_)}
