proc f(d: Int) {
  return Err("stopped") when d == 2
  print "x"
}
f(1)
