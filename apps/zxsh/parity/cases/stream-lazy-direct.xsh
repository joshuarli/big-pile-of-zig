var stage = 0
stream rows() [] -> Stream[Int] {
  stage = 1
  yield 10
  stage = 2
  yield 20
  stage = 3
}
proc main() [io] {
  for item in rows() {
    print $item $stage
    break
  }
  print $stage
}
