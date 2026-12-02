pure replace(value, enabled) {
  if enabled != null {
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
let absent: Null = replace(null, null)
assert absent == null
pure reversed(value, enabled) {
  if enabled == null { value } else {
    var copy = value
    copy = {name: "patched"}
    copy
  }
}
pure expression(value, enabled) {
  let result = if enabled == null { value } else {
    var copy = value
    copy = {name: "patched"}
    copy
  }
  result
}
assert reversed(42, null) == 42
assert reversed(null, enabled) == {name: "patched"}
assert expression(42, null) == 42
assert expression(null, enabled) == {name: "patched"}
