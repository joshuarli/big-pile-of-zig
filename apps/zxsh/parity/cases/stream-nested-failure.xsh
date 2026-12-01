stream child() [io] -> Stream[Int] {
  defer { print "child-close" }
  yield 1
  let zero = 0
  yield 1 / zero
}
stream parent() [io] -> Stream[Int] {
  defer { print "parent-close" }
  yield @child()
}
proc main() [io] {
  for item in parent() { print $item }
}
