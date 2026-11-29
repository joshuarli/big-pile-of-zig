type Inner = {y: UInt}
type R = {x: List[UInt]}
pure f() -> R { {x: [-1]} }
let r = f()
print "ok"
