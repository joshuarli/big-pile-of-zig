type Item = {name: Str}
pure present(value: Item?) -> Bool { value != null }
pure replace(value, replacement) {
  var local = value
  local = replacement
  let _ = present(value)
  local
}
let result = replace(null, {name: "kept", extra: 1})
let _ = result?.extra
