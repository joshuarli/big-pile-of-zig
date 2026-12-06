error E = Owned(code: Int) | Other(text: Str)
proc fail(n: Int) [error] -> Result[Int, E] {
  if n == 0 { return Err(E.Owned(code: 7)) }
  return Err(E.Other(text: "x"))
}
proc generic(n: Int) [error] -> Result[Int] {
  if n == 2 { return Err(error.failure("plain")) }
  let v = fail(n)?
  return Ok(v)
}
proc main() [error] {
  for n in [0, 1, 2] {
    if let Err(E.Owned {code: c}) = generic(n) { print f"{n} owned {c}" } else { print f"{n} other" }
  }
  if let Err(E.Other {text: t}) = generic(1) { print f"text {t}" }
}
main()
