type Renderer = pure(value: Int) -> Int
pure double(value: Int) -> Int { value * 2 }
pure triple(value: Int) -> Int { value * 3 }
proc factory(flag: Bool) -> Result[Renderer] {
  if flag { return double }
  fail "no renderer"
}
proc pick(flag: Bool) -> Result[Renderer] {
  let chosen = factory(flag)?
  Ok(chosen)
}
let found = pick(true)?
print $found(4)
let missing = pick(false)
if let Err(e) = missing { print f"failed: {e.message}" }
let fallback = pick(false) ?? triple
print $fallback(4)
let r = factory(true)
print "done"
