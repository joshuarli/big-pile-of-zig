pure apply_at_two_types(callback, integer, text) {
  let first = callback(integer)
  let second = callback(text)
  first
}
pure identity(value) { value }
let result = apply_at_two_types(identity, 42, "demo")
