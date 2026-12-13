stream values() [] -> Stream[Int] {
  defer { print "close" }
  print "first"
  yield 1
  print "second"
  yield 2
  print "third"
  yield 3
}
let taken = values() |> drop(1) |> take(1) |> collect()
print ${taken[0]}
let empty = values() |> drop(1) |> take(0) |> collect()
print ${empty.len()}
