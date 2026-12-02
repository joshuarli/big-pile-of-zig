stream rows() [io] -> Stream[Int] {
  defer { print "closed" }
  yield 1
}
proc main() [io] {
  for item in rows() {
    print $item
    let zero = 0
    let _ = 1 / zero
  }
}
