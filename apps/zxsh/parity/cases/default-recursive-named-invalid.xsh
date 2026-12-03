pure depth(value = 0) -> Int {
  if value < 2 { depth(value: "bad") } else { value }
}
print ${depth()}
