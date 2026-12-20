proc close() [io] { print "closed" }
stream numbers() [io, error] -> Stream[Int] {
  defer close()
  yield 1
  yield 2
}
proc main() [io, error] {
  let xs = numbers() |> tee { |n| print $n } |> where . > 0 |> take(1) |> collect()
  assert xs == [1]
}
