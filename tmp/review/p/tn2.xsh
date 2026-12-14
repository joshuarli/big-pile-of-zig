pure keep(value) { value }
type Input = {x: Str?}
let missing: Input = {x: null}
let r = keep(Err(missing.x))
print "before"
match r {
  Ok(v) => print "ok"
  Err(e) => print (e ?? "was null")
}
