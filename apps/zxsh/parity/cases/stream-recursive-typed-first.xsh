stream values(count: Int) {
  if count > 0 { yield @values(count - 1) }
  yield count
}
let result: List[Int] = values(2) |> collect()
assert result == [0, 1, 2]
