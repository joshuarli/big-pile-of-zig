pure keep(value) { value }
type Input = {x: Str?}
let input: Input = {x: null}
let item = keep(Err(input.x))
print "not reached"
