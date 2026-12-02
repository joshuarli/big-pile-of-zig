type Entry = {item: Str?}
pure choose(value: Str?) -> Str {
  if let item = value { value } else { "absent" }
}
pure inferred(value) -> Str {
  if let item = value {
    let typed: Str = item
    typed
  } else { "absent" }
}
let present: Entry = {item: "ready"}
let absent: Entry = {item: null}
if let item = present.item {
  assert item == "ready"
  assert present.item.byte_len() == 5
}
if let _ = absent.item { print "unexpected" } else { print "absent" }
assert choose(present.item) == "ready"
assert choose(absent.item) == "absent"
assert inferred("plain") == "plain"
assert inferred(present.item) == "ready"
assert inferred(absent.item) == "absent"
assert inferred(null) == "absent"
let selected = if let item = present.item { item } else { "absent" }
assert selected == "ready"
var remaining: Str? = "once"
while let item = remaining {
  assert item == "once"
  remaining = null
}
assert remaining == null
