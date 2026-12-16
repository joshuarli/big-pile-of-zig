##! Yield delegation fixture.
stream rows(values: List[Int]) [error] -> Stream[Int] {
  for item in values {
    yield item
  }
}
