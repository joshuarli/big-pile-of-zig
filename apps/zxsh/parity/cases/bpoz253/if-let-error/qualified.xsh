error E = Owned(code: Int) | Other(text: Str)
proc fail(n: Int) [error] -> Result[Int, E] {
  if n == 0 { return Err(E.Owned(code: 7)) }
  return Err(E.Other(text: "x"))
}
proc main() [error] {
  let a = fail(0)
  if let Err(E.Owned {code: c}) = a { print f"owned {c}" } else { print "no" }
  if let Err(.Owned {code}) = a { print f"short {code}" } else { print "no" }
  let b = fail(1)
  if let Err(E.Owned {code: c}) = b { print f"owned {c}" } else { print "not owned" }
  let t = try { fail(0)? }
  if let Err(E.Owned {code: c}) = t { print f"via try {c}" } else { print "no" }
}
main()
