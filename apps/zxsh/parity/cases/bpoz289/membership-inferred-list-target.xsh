proc f() [error] -> Unit {
  var seen = []
  if 1 not in seen { print "x" }
  let names: List[Str] = seen
}

f()
