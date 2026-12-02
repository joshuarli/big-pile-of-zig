pure replace(value, first, last) { var local = value; local = first; local = last; local }
let new = replace(null, {name: "first"}, {name: "last"})
let changed = replace({name: "initial"}, {name: "one"}, {name: "two"})
assert new == {name: "last"}
assert changed.name == "two"
print ${new?.name ?? "missing"}
