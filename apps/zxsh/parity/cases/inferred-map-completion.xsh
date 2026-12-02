pure first(value) {
  let ignored = [value] |> map { |item| return item }
  value
}
assert first("word") == "word"
assert first(7) == 7
var visits = 0
proc visit(value: Int) [] -> Int { visits += 1; value }
proc ordered(marker) -> Result[Int] {
  let _ = marker
  defer { print "closed" }
  [visit(3), visit(4)] |> map { |item| return item }
  0
}
assert ordered("marker")? == 3
assert visits == 2
print "complete"
