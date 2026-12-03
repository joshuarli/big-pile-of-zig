stream rows() [] -> Stream[Int] {
  yield 0
  yield @[]
  yield @[1, 2]
  yield @[3, 4]
  yield 5
}
proc main() [io, error] {
  let values = rows() |> collect()
  for n in values { print f"{n}" }
}
