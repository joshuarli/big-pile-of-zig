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
