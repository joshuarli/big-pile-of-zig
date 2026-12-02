stream rows() [io] -> Stream[Int] {
  defer { print "closed" }
  yield 1
  yield 2
}
proc first() [io] -> Int {
  for item in rows() { return item }
  return 0
}
proc main() [io] { print ${first()} }
