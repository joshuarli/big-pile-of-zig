proc work() {
  defer { print "outer" }
  if true {
    defer { print "first" }
    defer { print "second" }
    print "body"
  }
  print "after"
}
work()
