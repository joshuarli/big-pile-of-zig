pure half(v: UInt) -> Int { v / 2 }
type F = pure(v: UInt) -> Int
let p: F? = null
let x: Int = 6
if p != null { print p(x) } else { print "none" }
