pure replace(value, enabled) {
  if enabled != null {
    var copy = value
    copy = {name: "patched"}
    copy
  } else { value }
}
let disabled: Int? = null
let _ = replace(42, disabled)
