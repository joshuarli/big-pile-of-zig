enum NodeKind { Import, ImportFrom, Other(Int) }
const kinds: List[NodeKind] = [.Import, .ImportFrom, .Other(4)]
assert kinds[0] == .Import
assert kinds[2] == .Other(4)
pure names(flag: Bool) -> Set[Str] {
  return set.from([]) when flag
  set.empty()
}
assert names(false).is_empty()
assert names(true).is_empty()
pure sorted_keys(items: Map[Str, Int]) -> List[Str] {
  return (items.keys() |> sort |> collect()) when items.is_empty()
  items.keys()
}
assert sorted_keys({}) == []
