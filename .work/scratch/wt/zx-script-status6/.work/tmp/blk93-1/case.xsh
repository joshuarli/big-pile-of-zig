proc counted() -> Unit { print "counted" }
proc reported() [error] { print "reported" }
proc choose(flag: Bool) [error] {
  let outcome = {
    if flag { reported() } else { reported() }
  }
  print (outcome is Ok(_))
}
choose(true)
