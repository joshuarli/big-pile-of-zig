let values = ["only"]
stream numbers() [] -> Stream[Int] { yield 1 }
proc main() [error] {
  let expanded = numbers() |> flat-map { |index| [values[index]] } |> collect()
}
