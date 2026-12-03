stream rows() [] -> Stream[Int] {
  defer { print "cleanup" }
  yield 1
}
proc main() [io] {
  print "before"
  for item in rows() { print $item }
}
