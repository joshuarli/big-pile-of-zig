pure unit() -> Unit {}
pure keep(u: Unit) -> Unit { u }
let u = unit()
for x in [1] {
  u
}
let v = {
  print "block"
  u
}
assert keep(u) == v
print "tail"
