type Inner = {y: UInt}
type R = {x: Inner}
pure f() -> R { {x: {y: -1}} }
let r = f()
print "ok"
