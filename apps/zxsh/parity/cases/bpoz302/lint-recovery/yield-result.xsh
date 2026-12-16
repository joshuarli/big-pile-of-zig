##! Yield delegation from result fixture.
stream rows(values: Result[List[Int]]) [error] -> Stream[Int] {
  for item in Ok(values)? {
    yield item
  }
}
