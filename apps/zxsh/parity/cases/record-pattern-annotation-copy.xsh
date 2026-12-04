type Holder = {maybe: Int?, label: Str}
let original = {maybe: 12, label: "value"}
let {maybe, label}: Holder = original
assert maybe == 12
print $label
