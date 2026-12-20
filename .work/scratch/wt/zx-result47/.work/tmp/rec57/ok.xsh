proc descend(depth: Int) {
  let rest = descend(depth - 1)
  return Ok() when depth == 3
  return when depth == 0
}
