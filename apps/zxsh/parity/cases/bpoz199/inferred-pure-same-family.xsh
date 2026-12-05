error Step = Bad(message: Str)
pure step(fail: Bool) -> Result[Unit, Step] { if fail { return Err(Step.Bad("stopped")) } }
pure inferred(fail: Bool) {
  step(fail)
  let selected: Result[Int, Step] = Ok(1)
  selected
}
print ${inferred(false) is Ok(_)} ${inferred(true) is Err(_)}
