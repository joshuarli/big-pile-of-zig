type Item = {name: Str}
pure replace(value) {
  var local = value
  local = {name: "updated"}
  {original: value, local}
}
let present: Item? = {name: "source"}
let absent: Item? = null
let direct = replace(null)
let known = replace(present)
let missing = replace(absent)
assert direct.original == null
assert direct.local == {name: "updated"}
assert known.original?.name == "source"
assert known.local == {name: "updated"}
assert missing.original == null
assert missing.local == {name: "updated"}
print ${known.local?.name ?? "missing"}
assert replace({name: "source"}).local.name == "updated"
