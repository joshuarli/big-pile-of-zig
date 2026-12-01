stream rows() [io] -> Stream[Int] {
  defer { print "closed" }
  print "started"
  yield 1
  print "later"
  yield 2
}
proc main() [io] {
  for item in rows() { print $item; break }
  print "after"
}
