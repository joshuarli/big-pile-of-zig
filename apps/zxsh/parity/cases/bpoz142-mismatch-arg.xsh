type Inner = {y: UInt}
type R = {x: UInt}
pure f(r: R) -> Bool { true }
print f({x: "bad"})
