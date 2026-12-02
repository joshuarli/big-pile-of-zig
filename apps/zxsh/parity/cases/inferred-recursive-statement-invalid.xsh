proc descend(value, depth: Int) {
  if depth > 0 { descend(value, depth - 1) }
  return value
}
descend(42, 2)
