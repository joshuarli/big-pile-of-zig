type R = {a: Int}
let x: Any = {a: "bad"}
let _ = x.require(R)?
