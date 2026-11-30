type R = {x: Str?}
let r: R = {x: "x"}
let a = r.x != null
let b = a and r.x != ""
guard a else { exit 1 }
