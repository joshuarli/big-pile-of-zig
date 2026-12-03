pure attempt(flag, value) {
  if flag { return Err("stop") }
  if !flag { return Err(error.failure("structured")) }
  Ok(value)
}
let result = attempt(true, 7)
