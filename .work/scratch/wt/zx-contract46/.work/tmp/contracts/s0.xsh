use variance
use shapes
type C = module { export pure take(s: Any) -> Int }
let m: C = variance
print "accepted"
