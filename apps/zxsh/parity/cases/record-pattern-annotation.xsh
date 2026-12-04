type Holder = {maybe: Int?, label: Str}
let {maybe, label}: Holder = {maybe: 12, label: "value"}
assert maybe == 12
print $label
var {label: name, ..}: Holder = {maybe: null, label: "before"}
name = "after"
print $name
