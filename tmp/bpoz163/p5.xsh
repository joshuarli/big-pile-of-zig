proc descend(depth: Int) {
  return when depth == 0
  descend(depth - 1)
  return Ok(depth) when depth == 3
}
descend(2)
