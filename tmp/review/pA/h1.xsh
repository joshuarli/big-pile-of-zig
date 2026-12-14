pure keep(value) { value }
type Input = {x: Str?}
let absent: Input = {x: null}
let r = keep(Err(absent.x))
print "made"
if let Err(e) = r { print "err" } else { print "ok" }
