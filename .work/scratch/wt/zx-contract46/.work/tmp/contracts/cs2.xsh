use variance
type C = module { export pure show(s: Str) -> Str }
let m: C = variance
print m.show("ok")
