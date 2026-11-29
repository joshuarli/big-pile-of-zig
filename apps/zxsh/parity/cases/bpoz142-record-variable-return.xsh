type R = {x: UInt}
type S = {x: Int}
let v = {x: -1}
pure f(v: S) -> R { v }
let r = f(v)
