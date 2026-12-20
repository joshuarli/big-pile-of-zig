use settings
use honest
type Good = module { export pure num(n: Int) -> Int }
type C = module { export pure num(n: settings.Port) -> Int }
let g: Good = honest
pure up(x: Good) -> C { x }
print "accepted"
