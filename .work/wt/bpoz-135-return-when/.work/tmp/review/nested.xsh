proc choose(value, flag: Bool) {
  return Ok(Ok(value)) when flag
  Ok(value)
}
let a = choose(3, true)?
let b = choose(4, false)?
print ${a?} ${b?}
