stream values() -> Stream[Int] {
  defer { print "closed" }
  yield 3
  yield 4
}
let total = values() |> sum()
assert total == 7
assert ([1, 2] |> sum()) == 3
