error E = Owned(code: Int)
error F = Owned(code: Int)
proc fail() [error] -> Result[Int, E] { return Err(E.Owned(code: 1)) }
proc main() [error] {
  if let Err(F.Owned {code: c}) = fail() { print "f" } else { print "no" }
  if let Err(Nope.Owned {code: c}) = fail() { print "f" } else { print "no" }
  if let Err(E.Missing {code: c}) = fail() { print "f" } else { print "no" }
}
main()
