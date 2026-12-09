let value = loop {
  defer { break 1 }
  break 2
}
print $value
