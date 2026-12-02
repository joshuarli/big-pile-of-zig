type Item = {name: Str}
pure known(value: Item?) -> Bool { value != null }
pure copied(value) {
  var local = value
  let present = known(value)
  local = {name: "changed"}
  {present, local}
}
let value: Item? = {name: "original"}
let absent = copied(null)
let present = copied(value)
assert !absent.present and present.present and value?.name == "original"
assert absent.local == {name: "changed"} and present.local == {name: "changed"}
