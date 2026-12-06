use errs
error F = Owned(code: Int)
proc main() [error] {
  let a = errs.fail(0)
  if let Err(errs.ChildError.Owned {code: c}) = a { print f"owned {c}" } else { print "no" }
  if let Err(errs.ChildError.Other {text}) = errs.fail(1) { print f"other {text}" } else { print "no" }
}
main()
