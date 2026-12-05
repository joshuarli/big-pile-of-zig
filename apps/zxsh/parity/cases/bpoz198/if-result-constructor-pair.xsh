error Step = Bad(message: Str)
proc work(flag: Bool) -> Result[Unit, Step] {
  if flag { Err(Step.Bad("stopped")) } else { Ok() }
}
print ${work(false) is Ok(_)} ${work(true) is Err(_)}
