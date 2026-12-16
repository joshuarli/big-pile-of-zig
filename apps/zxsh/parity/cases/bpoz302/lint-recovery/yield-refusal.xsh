##! Yield delegation refusal fixture.
proc close() [io] { print "close" }
stream doubled(values: List[Int]) [] -> Stream[Int] {
  for item in values {
    yield item * 2
  }
}
stream conditional(values: List[Int]) [] -> Stream[Int] {
  for item in values {
    if item > 0 { yield item }
  }
}
stream reported(values: List[Int]) [] -> Stream[Int] {
  for item in values {
    print $item
    yield item
  }
}
stream deferred(values: List[Int]) [io, error] -> Stream[Int] {
  for item in values {
    defer close()
    yield item
  }
}
stream broken(values: List[Int]) [] -> Stream[Int] {
  for item in values {
    yield item
    break
  }
}
stream commented(values: List[Int]) [] -> Stream[Int] {
  for item in values {
    # current item
    yield item
  }
}
stream result(values: Result[List[Int]]) [error] -> Stream[Int] { for item in values { yield item } }
stream piped(values: Stream[Int]) [] -> Stream[Int] { for item in values |> map { |number| number + 1 } { yield item } }
