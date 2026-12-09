error TarError = Invalid
proc f() [error] -> Result[Int] { Err(TarError.Invalid("x")) }
match f() {
  Ok(_) => print "ok"
  Err(failure) => {
    if let TarError.Invalid {nope} = failure { print "x" }
    if let TarError.Missing = failure { print "y" }
  }
}
let direct = TarError.Invalid("direct")
if let TarError.Invalid {other} = direct { print "z" }
