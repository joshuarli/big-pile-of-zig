proc g() -> Result[Int] { Err(error.failure("inner")) }
proc f(d: Int) {
  if let Err(e) = g() { return Err(e) }
  print "x"
}
let r = f(1)
if let Err(e) = r { print "err ${e.message}" }
f(2)
