pure filter(values: List[Str]?) -> Set[Str] {
  let names = if let selected = values { set.from([item for item in selected]) } else { set.empty() }
  names
}
assert filter(null).is_empty()
assert "abc" in filter(["abc"])
