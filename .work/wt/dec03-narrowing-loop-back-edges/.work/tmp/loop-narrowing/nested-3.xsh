
error Again = again(message: Str)
pure attempt(count: Int) -> Result[Int, Again] {
  if count < 2 { return Err(Again.again(message: "x")) }
  Ok(count)
}
proc label(start: Int?) [error, time] -> Int {
  var cur = start
  var total = 0
  var n = 0
  if cur != null {
    let r = retry [0ms] { total += cur; cur = null; n += 1; attempt(n)? }?
  }
  total
}
print (label(1))
