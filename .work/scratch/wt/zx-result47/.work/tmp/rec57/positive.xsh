proc descend(depth: Int) {
  return when depth == 0
  descend(depth - 1)
}
proc left(depth: Int) {
  return when depth == 0
  right(depth - 1)
}
proc right(depth: Int) { left(depth) }
descend(2)
left(3)
