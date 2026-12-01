stream rows() [io] -> Stream[Int] {
  defer { let zero = 0; let _ = 1 / zero }
  yield 1
}
proc main() [io] {
  for item in rows() { print $item; break }
  print "after"
}
