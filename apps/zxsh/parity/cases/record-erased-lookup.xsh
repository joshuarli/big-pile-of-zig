pure lookup(row: Record, key: Str) -> Result[Any] { row.get(key) }
let input = {a: 3}
let hidden: Record = input
assert lookup(hidden, "a")? == 3
