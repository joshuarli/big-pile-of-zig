stream rows() [] -> Stream[Int] {
  yield 1
  yield 2
  yield 3
}
proc main() [io] {
  for item in rows() { print $item }
  print "done"
}
