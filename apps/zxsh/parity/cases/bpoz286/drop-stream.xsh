stream values() [] -> Stream[Int] {
  defer { print "close" }
  yield 1
  yield 2
  yield 3
}
let remaining = values() |> drop(1) |> collect()
print ${remaining[0]} ${remaining[1]}
