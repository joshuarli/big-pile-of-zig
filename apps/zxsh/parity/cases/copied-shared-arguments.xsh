type Item = {name: Str}
pure replace(first, second, replacement) {
  var local = first
  local = replacement
  let _ = [first, second]
  {first, local}
}
let forward = replace({name: "original"}, null, {name: "updated"})
let reverse = replace(null, {name: "original"}, {name: "updated"})
let first: Item? = forward.first
assert first?.name == "original" and forward.local?.name == "updated"
assert reverse.first == null and reverse.local?.name == "updated"
pure keep(first, second) {
  var local = first
  local = first
  let _ = [first, second]
  local
}
assert keep([1], []) == [1] and keep([], [1]) == []
