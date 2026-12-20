type Sources = {cargo: Str?, npm: Str?}
pure set_source(current: Sources, npm: Bool, source: Str) -> Sources? {
  if npm { {...current, npm: source} } else { {...current, cargo: source} }
}
let current = Sources(cargo: null, npm: null)
assert set_source(current, false, "here") == Sources(cargo: "here", npm: null)
pure desired(flag: Bool, original: Map[Str, Any]) -> Map[Str, Any] {
  var output = original
  let tags = ["one"]
  output = if flag { original } else { {tags} }
  output
}
assert desired(false, {}).len() == 1
var value: Any = []
value = {required_status_checks: {contexts: ["CI"], checks: []}}
assert json.encode(value)? == "{\"required_status_checks\":{\"checks\":[],\"contexts\":[\"CI\"]}}"
pure longest(roots: List[Str]) -> Str? {
  var selected = null
  for root in roots {
    if selected == null or root.count_chars() > selected.count_chars() { selected = root }
  }
  selected
}
assert longest(["a", "abc"]) == "abc"
pure items(flag: Bool) -> List[Str] {
  let rows = if flag { ["a"] } else { let _ = flag; [] }
  rows
}
assert items(false) == []
