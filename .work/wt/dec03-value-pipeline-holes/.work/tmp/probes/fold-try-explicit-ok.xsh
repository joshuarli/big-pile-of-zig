error CombineError = Stop(item: Int)
pure combine(acc: Int, item: Int) -> Result[Int, CombineError] {
  if item == 2 { return Err(CombineError.Stop(item)) }
  Ok(acc + item)
}
stream numbers() [io] -> Stream[Int] {
  defer { print "source closed" }
  for item in [1, 2, 3] {
    print f"pull {item}"
    yield item
  }
}
let outcome = try {
  numbers() |> fold(0) { |acc, item|
    defer { print f"callback closed {item}" }
    combine(acc, item)?
  }
}
match outcome {
  Err(CombineError.Stop {item: 2}) => print "caught"
  else => print "unexpected"
}
