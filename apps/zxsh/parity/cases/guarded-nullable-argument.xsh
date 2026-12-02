type Item = {name: Str}
pure known(value: Item?) -> Bool { value != null }
pure selected(value, gate) { if gate != null { known(value) } else { false } }
pure forward(value, gate) { selected(value, gate) }
pure statement(value, gate) -> Bool {
  var matched = false
  if gate == null { matched = false } else { matched = known(value) }
  matched
}
pure expression(value, gate) -> Bool {
  let matched = if gate == null { false } else { known(value) }
  matched
}
let allowed: Int? = 1
let denied: Int? = null
let item: Item = {name: "yes"}
assert selected(item, allowed)
assert !selected(null, allowed)
assert !selected(item, denied)
assert forward(item, allowed)
assert !forward(7, null)
assert statement(item, allowed)
assert !statement(7, null)
assert expression(item, allowed)
assert !expression(7, null)
print "guarded nullable argument matched"
