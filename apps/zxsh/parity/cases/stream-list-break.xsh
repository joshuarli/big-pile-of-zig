var stage = 0
stream rows() [] -> Stream[Int] {
  stage = 1
  yield @[1, 2, 3]
  stage = 2
  yield 4
}
proc main() [io] {
  for n in rows() { print $n $stage; break }
  print $stage
}
