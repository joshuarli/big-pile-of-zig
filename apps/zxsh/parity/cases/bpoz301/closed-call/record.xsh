pure half(v: UInt) -> Int { v / 2 }
type Holder = {run: pure(v: UInt) -> Int}
let p: Holder = {run: half}
let x: Int = 6
print p.run(x)
