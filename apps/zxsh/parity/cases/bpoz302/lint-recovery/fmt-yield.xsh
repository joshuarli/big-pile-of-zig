stream rows() -> Stream[Int] {
  yield @[1, 2]
  yield @([3]) when true
}
