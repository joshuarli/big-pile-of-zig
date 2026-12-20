proc close() [io] { print "closed" }

stream numbers() [io, error] -> Stream[Int] {
  defer close()
  yield 1
  yield "bad".parse_int()?
}

proc main() [io, error] {
  let counted = numbers() |> map { |n| n + 1 } |> where . > 0 |> count()
  print f"counted={counted}"
}
