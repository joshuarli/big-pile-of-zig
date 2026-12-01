stream rows() [] -> Stream[Int] { yield 1; yield 2 }
proc main() [io] {
  let values = rows() |> collect
  for value in values { print $value }
}
