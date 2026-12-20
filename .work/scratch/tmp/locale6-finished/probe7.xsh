pure f(x: Any, groups: Map[Str, List[Str]]) -> List[Str] {
  let empty = []
  let items = x.require(List[Any]) ?? empty
  let names = []
  [@groups.get("key") ?? names, @[i.require(Str) ?? "" for i in items if i is Str]]
}
let groups: Map[Str, List[Str]] = {}
assert f(3, groups).is_empty()
assert f(["ok"], groups) == ["ok"]
