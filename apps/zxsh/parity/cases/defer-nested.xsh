proc work() {
  defer { print "outer" }
  defer {
    defer { print "nested" }
    print "inner"
  }
}
work()
