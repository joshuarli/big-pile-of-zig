proc exercise() [] {
  for item in [1, 2] {
    defer {
      defer { print "nested" }
      var count = 0
      while count < 2 {
        count += 1
        continue when count == 1
        break
      }
      print f"cleanup:{item}:{count}"
    }
    print f"body:{item}"
    continue when item == 1
    break
  }
  print "done"
}
exercise()
