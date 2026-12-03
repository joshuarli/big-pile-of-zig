stream numbers() [io] -> Stream[Int] {
  defer { print "source closed" }
  for item in [1, 0, 2] { print f"pull {item}"; yield item }
}
let outcome: Result[Int] = try {
  numbers() |> fold(0) { |acc, item|
    defer { print f"callback closed {item}" }
    acc + 10 / item
  }
}
let _ = outcome
