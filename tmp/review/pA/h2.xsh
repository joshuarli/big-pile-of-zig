pure keep(value) { value }
type Input = {x: Str?}
let absent: Input = {x: null}
let r = keep(Err(absent.x))
let s = keep(Err(absent.x))
assert r == s
print "eq"
