type R = {x: Str?}
pure accept(s: Str) -> Bool { s != "" }
let r: R = {x: "ready"}
let available = r.x != null
let accepted = r.x != null and accept(r.x)
guard accepted else { exit 1 }
let checked: Str = r.x
print $checked
