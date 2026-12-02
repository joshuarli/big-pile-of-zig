proc cleanup() [io] { print "closed" }
stream numbers() [io, error] -> Stream[Int] {
  defer cleanup()
  yield @[1, 2, 3]
}
stream wrap(source: Stream[Int]) -> Stream[Int] { yield @source }
proc main() [io, error] {
  let first = numbers()
  let wrapper = wrap(first)
  for item in wrapper { print f"first {item}"; break }
  let left = first |> collect()
  print f"left {left.len()}"
  let fresh = numbers()
  let all = fresh |> collect()
  print f"all {all.len()} {all[2]}"
}
