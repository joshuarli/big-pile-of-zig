type R = {x: Str?}
pure accept(s: Str) -> Bool { s != "" }
let r: R = {x: "x"}
let a = r.x != null
let b = a and accept(r.x)
pure f() -> Int { if true { 1 } else { 2 } }
