pure sorted_keys(items: Map[Str, Int]) -> List[Str] {
  (items.keys() |> sort |> collect())
}
assert sorted_keys({}) == []
