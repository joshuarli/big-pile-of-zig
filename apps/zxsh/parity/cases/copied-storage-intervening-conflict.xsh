type Item = {name: Str}
pure known(value: Item?) -> Bool { value != null }
pure copied(value) {
  var local = value
  let present = known(value)
  local = {name: 7}
  {present, local}
}
let _ = copied({name: "original"})
