use variance
type C = module { export pure take(s: Any) -> Int }
let m: C = variance
let a: Any = "str"
print m.take(a)
