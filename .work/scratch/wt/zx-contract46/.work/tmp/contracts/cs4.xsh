use variance
type C = module { export pure takes(xs: Any) -> Int }
let m: C = variance
print m.takes(["s"])
