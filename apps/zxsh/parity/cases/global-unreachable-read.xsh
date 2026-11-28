# XSH checks the globals a function names when it is called, so a read that
# would not run still fails while its binding is uninitialized.
maybe(false)
let later = "now"
proc maybe(flag: Bool) {
  if flag {
    print $later
  }
  print "maybe done"
}
