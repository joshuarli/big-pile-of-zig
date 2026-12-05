error Step = Bad(message: Str)
proc step(flag: Bool) -> Result[Int, Step] {
  if flag { Err(Step.Bad("stopped")) } else { Ok(7) }
}
print ${step(false) is Ok(7)} ${step(true) is Err(_)}
