use variance
use shapes
type C = module { export pure give() -> Int }
let m: C = variance
print "accepted"
