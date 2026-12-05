proc bad() [] {
  for item in [1, 2] {
    defer { continue }
    print $item
  }
}
bad()
