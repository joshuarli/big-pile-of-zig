pure half(v: UInt) -> Int { v / 2 }
type Holder = {run: pure(v: UInt) -> Int}
let p: Holder = {run: half}
let x: Int = -1
print p.run(x)
