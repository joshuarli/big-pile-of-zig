type R = {a: Int}
let x: Any = {b: 1}
let _ = x.require(R)?
