proc descend(depth: Int) {
  let rest = descend(depth - 1)
  return Ok(depth) when depth == 3
  return when depth == 0
}
