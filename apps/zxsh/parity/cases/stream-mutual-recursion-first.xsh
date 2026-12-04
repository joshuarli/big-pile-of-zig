stream left(value, count) { if count > 0 { yield @right(value, count - 1) }; yield value }
stream right(value, count) { if count > 0 { yield @left(value, count - 1) }; yield value }
let values: List[Int] = left(3, 2) |> collect()
assert values == [3, 3, 3]
