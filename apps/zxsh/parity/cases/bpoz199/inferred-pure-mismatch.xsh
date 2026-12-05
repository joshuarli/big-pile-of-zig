error Step = Bad(message: Str)
error Other = Different(message: Str)
pure step(fail: Bool) -> Result[Unit, Step] { if fail { return Err(Step.Bad("stopped")) } }
pure inferred(fail: Bool) {
  step(fail)
  let selected: Result[Int, Other] = Ok(1)
  selected
}
