proc stamp() [time, error] -> Result[Int, Error] {
  Ok(time.monotonic()?)
}
let first = stamp()?
let second = time.monotonic()?
let third = time.monotonic()
print ${first >= 0} ${second >= first}
match third {
  Ok(n) => print ${n >= second}
  Err(e) => print failed
}
