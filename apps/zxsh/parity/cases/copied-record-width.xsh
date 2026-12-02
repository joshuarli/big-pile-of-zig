type Item = {name: Str}
pure present(value: Item?) -> Bool { value != null }
pure replace(value, replacement) {
  var local = value
  local = replacement
  let seen = present(value)
  {seen, local}
}
let result = replace(null, {name: "kept", extra: 1})
assert !result.seen
assert (result.local?.name ?? "") == "kept"
assert result.local != {name: "kept"}
