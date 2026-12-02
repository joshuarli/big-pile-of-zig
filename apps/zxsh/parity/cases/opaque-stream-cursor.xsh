proc close() [io] { print "closed" }
stream child() [io, error] -> Stream[Int] {
  defer close()
  yield @[1, 2, 3]
}
stream wrap(input: Stream[Int]) -> Stream[Int] { yield @input }
proc pull(input: Stream[Int]) [io, error] {
  for item in input { print f"item {item}"; break }
}
proc main() [io, error] {
  let input = child()
  let wrapped = wrap(input)
  pull(wrapped)
  for item in input { print f"unexpected {item}" }
}
