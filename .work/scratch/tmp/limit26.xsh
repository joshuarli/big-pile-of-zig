pure prefix(rows: List[Int], limit: UInt) -> List[Int] {
  rows |> take(limit)
}
assert prefix([4, 5, 6], 2) == [4, 5]
assert prefix([4], 0) == []
assert prefix([4], 10) == [4]
