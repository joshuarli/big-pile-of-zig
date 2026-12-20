use variance
use shapes
type C = module { export pure takes(xs: List[Any]) -> Int }
let m: C = variance
print "accepted"
