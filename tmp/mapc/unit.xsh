pure u() -> Unit {
  var v = [1]
  v[0] = 2
}
pure e() -> Unit {}
assert u() == e()
print "ok"
