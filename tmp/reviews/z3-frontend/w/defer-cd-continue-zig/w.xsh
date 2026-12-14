for i in [1, 2] {
  cd (p"/") {
    defer { print "d${i}" }
    if i == 1 { continue }
    print "body${i}"
  }
}
