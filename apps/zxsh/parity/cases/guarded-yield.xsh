proc source() [io] -> List[Int] { print "source"; return [1, 2] }
stream rows() [io] -> Stream[Int] {
  var enabled = true
  yield @source() unless enabled
  yield @source() when enabled
  enabled = false
  yield @source() when enabled
  yield @source() unless enabled
}
proc main() [io] {
  let empty = rows() |> take(0) |> collect()
  print f"empty {empty.len()}"
  for row in rows() { print f"row {row}" }
}
