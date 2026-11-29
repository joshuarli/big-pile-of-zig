type Inner = {y: UInt}
type R = {x: Inner}
pure f(r: R) -> Bool { true }
print f({x: {y: -1}})
