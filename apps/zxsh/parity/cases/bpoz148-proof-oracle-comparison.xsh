type R = {x: Str?}
let r: R = {x: "x"}
let a = r.x != null
let b = a and r.x != ""
guard b else { exit 1 }
