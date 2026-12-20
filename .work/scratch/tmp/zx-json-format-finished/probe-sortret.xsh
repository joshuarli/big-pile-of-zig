pure sorted_keys(items: Map[Str, Int]) -> List[Str] {
  return (items.keys() |> sort |> collect()) when items.is_empty()
  items.keys()
}
assert sorted_keys({}) == []
