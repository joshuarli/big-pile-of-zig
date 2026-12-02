type Item = {name: Str}
pure known(value: Item?) -> Bool { value != null }
pure replace(value, replacement) {
  var local = value
  local = replacement
  let _ = known(value)
  local
}
let _ = replace(null, {name: 7})
