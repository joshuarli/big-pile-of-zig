pure depth(value = 0, other = 0) -> Int {
  if value < 2 { depth(value: 1, value: 2) } else { other }
}
print ${depth()}
