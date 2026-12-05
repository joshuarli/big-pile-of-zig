proc exercise() [] {
  defer {
    for item in [1, 2] {
      defer { print f"inner:{item}" }
      continue when item == 1
      print f"last:{item}"
    }
  }
  print "body"
}
exercise()
