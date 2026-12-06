proc f() [error] -> Unit {
  var seen = []
  if 1 in seen { print "x" }
  seen += ["a"]
}

f()
