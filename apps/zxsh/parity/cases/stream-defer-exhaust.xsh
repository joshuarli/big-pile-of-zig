stream rows() [io] -> Stream[Int] {
  defer { print "closed" }
  yield 1
  yield 2
}
proc main() [io] {
  for item in rows() { print $item }
  print "after"
}
