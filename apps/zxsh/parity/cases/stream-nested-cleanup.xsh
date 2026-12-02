stream child() [io] -> Stream[Int] {
  defer { print "child-close" }
  print "child-start"
  yield 1
  yield 2
}
stream parent() [io] -> Stream[Int] {
  defer { print "parent-close" }
  print "parent-start"
  yield @child()
  print "parent-after"
}
proc main() [io] {
  for n in parent() { print $n; break }
  print "after"
}
