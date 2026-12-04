pure name(value) { value?.name }
pure forward(value) { name(value) }
type Name = {name: Str}
type Count = {name: Int}
type OptionalName = {name: Str?}
let text: Name? = {name: "row"}
let number: Count? = {name: 7}
let absent: Name? = null
let nullable: OptionalName? = {name: null}
assert (name(text) ?? "none") == "row"
assert (name(number) ?? 0) == 7
assert name(absent) == null
assert name(nullable) == null
assert (forward(text) ?? "none") == "row"
print "optional projection preserved"
