pure names(x: Any, groups: Map[Str, List[Str]]) -> List[Str] {
  let empty = []
  let items = x.require(List[Any]) ?? empty
  let missing = []
  [@groups.get("key") ?? missing, @[i.require(Str) ?? "" for i in items if i is Str]]
}
let groups: Map[Str, List[Str]] = {}
assert names(3, groups).is_empty()
assert names(["ok"], groups) == ["ok"]
