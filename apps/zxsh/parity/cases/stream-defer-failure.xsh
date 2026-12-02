stream rows() [io] -> Stream[Int] {
  defer { print "closed" }
  yield 1
  let zero = 0
  yield 1 / zero
}
proc main() [io] { for item in rows() { print $item } }
