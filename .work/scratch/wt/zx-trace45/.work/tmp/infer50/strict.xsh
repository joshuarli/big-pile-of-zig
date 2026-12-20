proc fill(table: Map[UInt, Str], key: Int) [error] { var copy = table; copy[key] = "bad"; copy }
var table: Map[UInt, Str] = {}
let _ = fill(table, -1)
