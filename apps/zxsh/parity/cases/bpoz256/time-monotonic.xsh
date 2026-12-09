let a = time.monotonic()?
let b = time.monotonic()?
print ${a >= 0}
print ${b >= a}
proc elapsed() [time, error] -> Result[Int] {
  let start = time.monotonic()?
  Ok(time.monotonic()? - start)
}
print ${elapsed()? >= 0}
