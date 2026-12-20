use variance
type C = module { export pure take(s: Any) -> Int }
let m: C = variance
let a: Any = 41
print m.take(a)
