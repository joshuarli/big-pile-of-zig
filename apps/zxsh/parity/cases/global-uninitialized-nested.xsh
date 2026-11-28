print "start"
outer()
let n = 5
pure inner() -> Int {
  n + 1
}
proc outer() {
  let v = inner()
  print $v
}
