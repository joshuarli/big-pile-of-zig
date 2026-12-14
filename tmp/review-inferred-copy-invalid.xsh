type Row = {name: Str, count: UInt}
pure copied(row, name) -> Row { {...row, name: name, count: 2} }
print "before"
let original: Row = {name: "before", count: 1}
let _ = copied(original, 7)
