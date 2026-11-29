type Inner = {y: UInt}
type R = {x: List[UInt]}
pure f(r: R) -> Bool { true }
print f({x: [-1]})
