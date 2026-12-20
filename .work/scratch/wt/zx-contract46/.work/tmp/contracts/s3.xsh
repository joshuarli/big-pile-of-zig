use variance
use shapes
type C = module { export pure apply(f: pure(x: Int) -> Int) -> Int }
let m: C = variance
print "accepted"
