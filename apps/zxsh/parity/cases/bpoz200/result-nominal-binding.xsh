error Step = Bad(message: Str)
proc step() -> Result[Unit, Step] { Err(Step.Bad("fail")) }
let value: Result[Unit] = step()
print ${value is Err(_)}
