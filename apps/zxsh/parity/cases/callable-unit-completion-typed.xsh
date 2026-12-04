error F = Rejected(code: Int)
proc quiet() [error] {
  print "q"
}
type Runner = proc() [error] -> Result[Unit, F]
let r: Runner = quiet
assert r() is Ok(_)
print "typed ok"
