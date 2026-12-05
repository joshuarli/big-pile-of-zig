error Step = Bad(message: Str)
proc step(flag: Bool) -> Result[Unit, Step] {
  if flag { return Err(Step.Bad("stopped")) }
}
proc work(flag: Bool) [] -> Result[Unit, Step] {
  if flag { step(true) } else { step(false) }
}
print ${work(false) is Ok(_)} ${work(true) is Err(_)}
