proc f(d: Int) {
  return when d == 0
  return Ok() when d == 1
  print "x"
}
f(2)
let r = f(1)
print "done"
