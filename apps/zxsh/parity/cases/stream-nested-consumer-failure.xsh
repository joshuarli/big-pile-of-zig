stream child() [io] -> Stream[Int] {
  defer { print "child-close" }
  yield 1
}
stream parent() [io] -> Stream[Int] {
  defer { print "parent-close" }
  yield @child()
}
proc main() [io] {
  for item in parent() {
    print $item
    let zero = 0
    let _ = 1 / zero
  }
}
