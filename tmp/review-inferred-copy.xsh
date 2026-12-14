type Row = {name: Str, count: UInt}
pure copied(row, name) -> Row { {...row, name: name, count: 2} }
let original: Row = {name: "before", count: 1}
let after = copied(original, "after")
assert original.name == "before"
assert after.name == "after"
assert after.count == 2
