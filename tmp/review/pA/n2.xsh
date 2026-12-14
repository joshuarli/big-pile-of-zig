pure f(flag: Bool) {
  var found = null
  if flag { found = "x" }
  found = 3
  found
}
print "unreached"
