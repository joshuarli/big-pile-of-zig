##! Validate worker inputs.

## Require a nonzero item.
export proc check(n: Int) [error] -> Int {
  let details = f"worker input was {n}"
  assert n != 0, details
  n
}
