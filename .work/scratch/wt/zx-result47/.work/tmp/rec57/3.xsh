proc left(depth: Int) {
  return when depth == 0
  right(depth - 1)
  return Ok(depth) when depth == 3
}
proc right(depth: Int) {
  left(depth)
}
