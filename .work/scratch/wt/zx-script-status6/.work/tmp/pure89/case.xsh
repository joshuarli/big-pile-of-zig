error Step = Bad(message: Str)
pure step(fail: Bool) -> Result[Unit, Step] {
  if fail { return Err(Step.Bad("stopped")) }
}
pure length(fail: Bool) -> Int {
  if fail {
    step(fail)
  }
  step(fail) ?? { |_|
    step(fail)
    step(false)?
  }
  1
}
print ${length(false)}
let caught = try { length(true) }
print ${caught is Err(_)}
print ${length(true)}
