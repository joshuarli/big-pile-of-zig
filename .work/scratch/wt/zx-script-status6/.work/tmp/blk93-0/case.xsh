proc counted() -> Unit { print "counted" }
proc reported() [error] { print "reported" }
proc choose(flag: Bool) [error] {
  let outcome = {
    if flag { reported() } else { counted() }
  }
  print (outcome is Ok(_))
}
