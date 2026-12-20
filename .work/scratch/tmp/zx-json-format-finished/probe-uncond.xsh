pure sorted_keys(items: Map[Str, Int]) -> List[Str] {
  return (items.keys() |> sort |> collect())
}
assert sorted_keys({}) == []
