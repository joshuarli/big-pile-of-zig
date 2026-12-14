proc f(x: Int) {
  defer { print "cleanup" }
  match x {
    1 => print "one"
    2 => print "two"
  }
  print "after"
}
f(3)
