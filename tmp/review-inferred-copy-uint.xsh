type Row = {name: Str, count: UInt}
pure copied(row, count: Int) -> Row { {...row, count: count} }
let original: Row = {name: "before", count: 1}
let _ = copied(original, -1)
