error CombineError = Stop(item: Int)
pure combine(acc: Int, item: Int) -> Result[Int, CombineError] {
  if item == 2 { return Err(CombineError.Stop(item)) }
  Ok(acc + item)
}
stream numbers() [io] -> Stream[Int] {
  defer { print "source closed" }
  for item in [1, 2, 3] {
    yield item
  }
}
let outcome: Result[Int, CombineError] = try {
  numbers() |> fold(0) { |acc, item|
    defer { print f"callback closed {item}" }
    combine(acc, item)?
  }
}
pure classify(result: Result[Int, CombineError]) -> Str {
  match result {
    Err(CombineError.Stop {item: 2}) => "retained payload"
    else => "missing payload"
  }
}
print classify(outcome)
