proc replace(items, key: Int, value) [error] { var copy = items; copy[key] = value; copy }
var table: Map[UInt, Str] = {}
let changed = replace(table, 0, "zero")?
print ${changed[0]}
let other = replace(table, 9223372036854775807, "last")?
print ${other[9223372036854775807]}
let _ = replace(table, -1, "bad")?
