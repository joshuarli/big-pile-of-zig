pure ordered(groups: Map[Str, Int], insertion: List[Str]) -> List[Str] {
  var names = []
  for name in insertion {
    var index = 0
    while index < names.len() and groups[names[index]] > groups[name] { index += 1 }
    names = [@names[..index], name, @names[index..]]
  }
  names
}
assert ordered({a: 1, b: 2}, ["a", "b"]) == ["b", "a"]
pure filter(values: List[Str]?) -> Set[Str] {
  let names = if let selected = values { set.from([item for item in selected]) } else { set.empty() }
  names
}
assert filter(null).is_empty()
assert "abc" in filter(["abc"])
type Migration = {name: Str, command: Str?}
pure plan(n: Int) -> Migration? {
  let action: Migration? = if n == 0 { {name: "a", command: "run"} } else if n == 1 { {name: "b", command: null} } else { null }
  action
}
assert plan(1) != null
assert plan(2) == null
