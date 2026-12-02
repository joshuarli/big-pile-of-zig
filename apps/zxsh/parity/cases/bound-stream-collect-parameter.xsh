proc drain(source: Stream[Int]) [] -> List[Int] {
  source |> collect()
}
stream numbers() [] -> Stream[Int] { yield @[2, 4] }
proc main() [io] {
  let source = numbers()
  let rows = drain(source)
  print f"{rows.len()} {rows[1]}"
}
