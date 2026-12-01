proc choose(marker, early: Bool) {
  return Ok(2) when early
  "wrong"
}
let _ = choose(1, false)
