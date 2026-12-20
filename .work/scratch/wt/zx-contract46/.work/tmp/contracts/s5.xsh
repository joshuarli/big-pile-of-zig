use variance
use shapes
type C = module { export pure rec(r: shapes.RA) -> Int }
let m: C = variance
print "accepted"
