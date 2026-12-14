error Failure = Bad
pure f(first: Bool, second: Bool) {
  return Err(Failure.Bad()) when first
  return Ok(1) when second
  1
}
print "before"
let _ = f(false, false)
