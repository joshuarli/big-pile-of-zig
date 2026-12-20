stream numbers() [] -> Stream[Int] {
  if false { yield 1 }
  if false { yield 1 }
}
proc main() [io, error] {
  let taken = numbers() |> tee { |n| print f"seen={n}" } |> where . > 0 |> take(1) |> collect()
  print f"count={taken.len()}"
}
