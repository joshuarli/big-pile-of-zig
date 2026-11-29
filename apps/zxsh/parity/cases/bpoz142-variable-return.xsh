type Inner = {y: UInt}
type R = {x: UInt}
pure f(n: Int) -> R { {x: n} }
let r = f(-1)
print "ok"
