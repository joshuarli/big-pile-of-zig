proc exercise() [] {
  for round in [1, 2] {
    defer {
      var count = 0
      while true {
        count += 1
        break when count == 3
      }
      print f"cleanup:{round}:{count}"
    }
    print f"body:{round}"
  }
}
exercise()
