stream items() [io] {
  defer { print "closed" }
  yield "valid"
  yield "too long"
  print "unexpected pull"
  yield "skip"
}
let _ = items() |> batch(count: 2, max_bytes: 5)
