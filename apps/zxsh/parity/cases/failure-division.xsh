proc outer(x: Int) {
  inner(x - 1)
}
proc inner(y: Int) {
  print "dividing by" $y
  let q = 10 / y
  print $q
}
outer(2)
outer(1)
