pure keep(value) { value }
type Input = {x: Str?}
let missing: Input = {x: null}
let r = keep(Err(missing.x))
print "before"
let v: Int = r?
print "after"
