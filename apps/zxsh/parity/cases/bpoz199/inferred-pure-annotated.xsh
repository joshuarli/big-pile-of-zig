error Step = Bad(message: Str)
pure step(fail: Bool) -> Result[Unit, Step] { if fail { return Err(Step.Bad("stopped")) } }
pure inferred(fail: Bool) -> Int { step(fail); 1 }
print ${inferred(false)}
