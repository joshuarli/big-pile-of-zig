##! Errors for probes.

## A child error.
export error ChildError = Owned(code: Int) | Other(text: Str)

## Fails.
export proc fail(n: Int) [error] -> Result[Int, ChildError] {
  if n == 0 { return Err(ChildError.Owned(code: 7)) }
  return Err(ChildError.Other(text: "x"))
}
