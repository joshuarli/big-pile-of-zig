error Step = Bad(message: Str)
pure step(fail: Bool) -> Result[Unit, Step] { if fail { return Err(Step.Bad("stopped")) } }
pure inferred(fail: Bool) { step(fail); Ok(1) }
print ${inferred(false)?} ${inferred(true) is Err(_)}
