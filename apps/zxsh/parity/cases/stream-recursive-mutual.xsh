stream left(value, count = 1) {
  if count > 0 { yield value; yield @right(count: count - 1, value: value) }
}
stream right(value, count = 1) {
  if count > 0 { yield value; yield @left(count: count - 1, value: value) }
}
let integers: List[Int] = left(7, 3) |> collect()
let words: List[Str] = right("row", 2) |> collect()
assert integers == [7, 7, 7]
assert words == ["row", "row"]
