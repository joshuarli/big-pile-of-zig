type R = {x: Str?}
pure accept(s: Str) -> Bool { s != "" }
let r: R = {x: "x"}
let a = r.x != null
let b = a and accept(r.x)
pure f(x: Bool, y: Bool) -> Bool { x and y }
