type Item = {name: Str}
pure replace(value, replacement) { var local = value; local = replacement; local }
pure reversed(replacement, value) { var local = value; local = replacement; local }
pure forward(value, replacement) { replace(value, replacement) }
let explicit: Item? = null
assert replace(null, {name: "new"}) == {name: "new"}
assert reversed({name: "second"}, null) == {name: "second"}
assert replace(replacement: {name: "named"}, value: null) == {name: "named"}
assert forward(explicit, {name: "forwarded"}) == {name: "forwarded"}
let record = replace({name: "first"}, {name: "last"})
print ${record.name}
