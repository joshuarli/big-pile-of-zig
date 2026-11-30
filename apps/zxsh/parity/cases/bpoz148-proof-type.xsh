type R = {x: Any}
let r: R = {x: "ok"}
let text = r.x is Str
guard text else { exit 1 }
let value: Str = r.x
print $value
