var attempts = 0
proc tick() -> Result[Int] { attempts += 1; attempts }
let _ = retry [0ms, 0ms] {
  assert tick()? == 3
  let _ = attempts
}?
assert attempts == 3
