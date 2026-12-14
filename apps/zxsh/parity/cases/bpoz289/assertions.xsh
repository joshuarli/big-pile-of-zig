##! Checks.
## Check a value.
export proc positive(value: Int) [error] -> Result[Unit, AssertionError] {
  test.eq(value, 1)
}
