stream rows() [io] -> Stream[Int] {
  defer { print "closed" }
  print "started"
  yield 1
}
proc main() [io] {
  let source = rows()
  print "created"
}
