let value = loop {
  for item in [1] {
    break 2
  }
  break 3
}
print $value
