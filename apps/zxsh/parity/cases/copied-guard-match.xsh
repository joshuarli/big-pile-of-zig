pure replace(value, enabled) {
  if let flag = enabled {
    var copy = value
    copy = {name: "patched"}
    copy
  } else { value }
}
let disabled: Int? = null
let enabled: Int? = 1
assert replace(null, disabled) == null
assert replace(null, enabled) == {name: "patched"}
assert replace(42, null) == 42
