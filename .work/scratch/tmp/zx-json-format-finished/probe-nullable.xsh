pure values(flag: Bool) -> List[Str]? {
  return [] unless flag
  ["ok"]
}
assert values(false) == []
