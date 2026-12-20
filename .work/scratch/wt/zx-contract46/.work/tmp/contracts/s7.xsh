use variance
type C = module { export pure take(s: Any = 4) -> Int }
let m: C = variance
print "accepted"
