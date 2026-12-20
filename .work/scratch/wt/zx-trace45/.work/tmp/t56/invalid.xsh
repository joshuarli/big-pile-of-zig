stream numbers() [] -> Stream[Int] { yield 1 }
proc main() [error] {
  let values = numbers() |> map { |n| "bad".parse_int()? + n } |> take(1) |> collect()
}
