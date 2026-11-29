type Inner = {y: UInt}
type R = {x: UInt}
pure f() -> R { {x: "bad"} }
let r = f()
print "ok"
