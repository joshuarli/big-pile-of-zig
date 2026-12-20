proc left(depth: Int) {
  let a = 0
  right(depth - 1)
  return Ok(depth) when depth == 3
  return when depth == 0
}
proc right(depth: Int) {
  left(depth)
}
