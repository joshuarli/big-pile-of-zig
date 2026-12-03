pure depth(value = 0) -> Int {
  if value < 1200 {
    let next = depth
    next(value: value + 1)
  } else { value }
}
print ${depth()}
