error Again = again(message: Str)
proc attempt(n: Int) [error] -> Result[Int] {
  if n == 0 { return Err(Again.again(message: "later")) }
  Ok(n)
}
proc driver() [time] -> Int {
  var n = 0
  let result = retry [1ms] { let value = n; n += 1; attempt(value)? }
  result ?? -1
}
print (driver())
