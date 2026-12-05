proc bad() [] {
  while true {
    defer { break }
    break
  }
}
bad()
