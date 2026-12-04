proc demonstrate() [io] {
  defer { print "cleanup" }
  print "before"
  match 3 {
    1 => print "one"
    2 => print "two"
  }
  print "after"
}
demonstrate()
