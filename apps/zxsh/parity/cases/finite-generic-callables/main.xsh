use left_handler
use right_handler
pure dispatch(left: Bool, value) -> Str {
  let handler = if left { left_handler.relay } else { right_handler.relay }
  handler(value)
}
pure project(left: Bool, value) {
  let handler = if left { left_handler.relay_parent } else { right_handler.relay_parent }
  handler(value)
}
for left in [true, false] {
  let guarded = if left { left_handler.guarded } else { right_handler.guarded }
  let guarded_expected = if left { "left:other" } else { "right:other" }
  assert guarded(3, "other") == guarded_expected
  let chosen = if left { left_handler.render } else { right_handler.render }
  let prefix = if left { "left:" } else { "right:" }
  assert chosen(7) == prefix + "7"
  assert chosen("text") == prefix + "text"
  assert chosen(null) == prefix + "null"
  assert dispatch(left, 42) == prefix + "42"
  assert dispatch(left, "value") == prefix + "value"
  let relative: RelPath = p"parent/child"
  let parent: RelPath = project(left, relative)
  assert parent == p"parent"
  let absent: Null = project(left, null)
  assert absent == null
}
let handlers = [left_handler.render, right_handler.render]
assert handlers[0](17) == "left:17"
assert handlers[1]("list") == "right:list"
assert handlers[1](null) == "right:null"
print "ok"
