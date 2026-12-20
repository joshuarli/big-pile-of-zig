use variance
type C = module { export pure take(s: Any) -> Int }
let m: C = variance
print m.take("s")
