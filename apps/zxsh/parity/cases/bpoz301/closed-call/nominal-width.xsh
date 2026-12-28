nominal type Wide = {n: Int, label: Str}
type Narrow = {n: Int}
pure invoke_value(row: Narrow) -> Int { row.n }
let f: pure(row: Narrow) -> Int = invoke_value
let x = Wide(n: 4, label: "z")
print f(x)
