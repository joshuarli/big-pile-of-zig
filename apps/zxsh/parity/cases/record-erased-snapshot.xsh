var row: Record = {a: 1}
proc key() -> Str { row = {a: 2}; "a" }
let result = row[key()]
assert result == 1
