pure attempt(flag, value) {
  if flag { return Err("stop") }
  Ok(value)
}
let result = attempt(true, 7)
