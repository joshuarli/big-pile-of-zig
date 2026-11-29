type S = {x: Int}
type R = {x: UInt}
let raw: Any = {a: 99, x: -1}
let v: S = raw.require(S)?
let r: R = v
