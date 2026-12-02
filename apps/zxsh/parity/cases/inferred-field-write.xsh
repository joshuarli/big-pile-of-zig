type OptionalLabel = {label: Str?, weight: Int}
type OptionalCount = {count: UInt?, label: Str}
pure renamed(source, name) {
  var copy = source
  copy.label = name
  copy
}
pure nested(source) {
  var copy = source
  copy.child.count = 4
  copy
}
pure update_if_counted(source) {
  var copy = source
  if copy.count != null {
    copy.label = "counted"
    let count: UInt = copy.count
    if count == 1 { copy.label = "updated" }
  }
  copy
}
pure forwarded(source, name) { renamed(source, name) }
let original = {label: "before", weight: 9}
let changed = renamed(original, "after")
assert changed == {label: "after", weight: 9}
assert original.label == "before"
assert forwarded(original, "forwarded").label == "forwarded"
let optional: OptionalLabel = {label: "present", weight: 2}
assert renamed(optional, null).label == null
let count: UInt = 1
let result = nested({child: {count}, name: "nested"})
assert result.child.count == 4
assert result.name == "nested"
let counted: OptionalCount = {count, label: "counted"}
let uncounted: OptionalCount = {count: null, label: "uncounted"}
assert update_if_counted(counted).label == "updated"
assert update_if_counted(uncounted).label == "uncounted"
print "updated"
