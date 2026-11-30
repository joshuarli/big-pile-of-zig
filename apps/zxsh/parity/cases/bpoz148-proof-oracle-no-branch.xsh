type R = {x: Str?}
pure accept(s: Str) -> Bool { s != "" }
let r: R = {x: "ready"}
let available = r.x != null
let accepted = available and accept(r.x)
print $accepted
