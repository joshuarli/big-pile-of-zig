proc counted() -> Unit { print "counted" }
proc reported() [error] { print "reported" }
proc choose(flag: Bool) [error] {
  let outcome = {
    if flag { counted() } else { reported() }
  }
  print (outcome is Ok(_))
}
choose(true)
choose(false)
