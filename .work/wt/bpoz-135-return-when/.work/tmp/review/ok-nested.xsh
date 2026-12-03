pure inner() -> Result[Int] { Ok(4) }
proc choose(value, flag: Bool) {
  return Ok(inner()) when flag
  inner()
}
let _ = choose(0, true)
