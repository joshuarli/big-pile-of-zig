proc f() [io] {
  var l = []
  print "in"
  for x in l { print "never" }
}
f()
