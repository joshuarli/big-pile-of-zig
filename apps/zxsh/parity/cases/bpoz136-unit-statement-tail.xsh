pure unit() -> Unit {}
pure keep(u: Unit) -> Unit { u }
let u = unit()
for x in [1] {
  u
}
if true {
  u
}
let v = {
  print "block"
  u
}
assert keep(u) == v
print "tail"
